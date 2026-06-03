import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/companion.dart';
import '../models/location.dart';
import '../models/log.dart';
import '../models/ocr_data.dart';
import '../providers/companions_provider.dart';
import '../providers/locations_provider.dart';
import '../providers/logs_provider.dart';
import '../services/tmdb_service.dart';
import '../utils/scroll_insets.dart';
import '../utils/tmdb_language.dart';
import '../utils/watched_when.dart';
import '../widgets/edit_location_dialog.dart';
import '../widgets/frosted_circle_button.dart';
import '../widgets/half_star_rating.dart';
import '../widgets/list_search_field.dart';
import '../utils/house_format.dart';
import '../utils/location_match.dart';
import '../utils/seat_format.dart';
import 'log_detail_screen.dart';

const _locationPickAddNew = '__new__';
const _locationPickClear = '__clear__';

/// Used both for confirming OCR results and for editing an existing log.
/// Pass [log] to edit an existing entry, [ocrData] for a ticket import,
/// or neither for a blank manual log.
class LogScreen extends ConsumerStatefulWidget {
  const LogScreen({
    super.key,
    this.log,
    this.ocrData,
  });

  final Log? log;
  final OcrData? ocrData;

  @override
  ConsumerState<LogScreen> createState() => _LogScreenState();
}

/// A companion entry in-progress (not yet persisted).
class _CompanionEntry {
  _CompanionEntry({
    required this.name,
    this.seat,
    this.existingId,
    this.pendingCompanion = false,
  });

  final String name;
  final String? seat;
  final String? existingId;

  /// OCR assigned a seat; user still needs to pick who sat there.
  final bool pendingCompanion;
}

class _LogScreenState extends ConsumerState<LogScreen> {
  late final TextEditingController _title;
  late final TextEditingController _house;
  late final TextEditingController _mySeat;
  late final TextEditingController _note;

  DateTime? _watchedDate;
  TimeOfDay? _watchedTime;
  double? _rating;
  TmdbMatch? _tmdb;
  bool _searchingTmdb = false;
  bool _refreshingTmdbMeta = false;
  bool _tmdbSelectionLocked = false;
  Timer? _tmdbDebounce;
  String _titleText = '';

  // Location state
  Location? _selectedLocation;
  bool _ocrLocationMatched = false;

  // Companions
  final List<_CompanionEntry> _companions = [];

  /// When OCR finds multiple seats, user picks theirs before the rest go to companions.
  List<String>? _ocrSeatOptions;

  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final log = widget.log;
    final ocr = widget.ocrData;

    if (log != null) {
      _title = TextEditingController(text: log.title);
      _house = TextEditingController(text: normalizeHouse(log.house) ?? '');
      _mySeat =
          TextEditingController(text: normalizeSeat(log.mySeat) ?? '');
      _note = TextEditingController(text: log.note ?? '');
      _watchedDate = log.watchedDate;
      _watchedTime = log.watchedTime;
      _rating = log.rating;
      if (log.tmdbId != null) {
        _tmdb = TmdbMatch(
          id: log.tmdbId!,
          title: log.title,
          posterPath: log.posterPath,
          releaseDate: log.releaseYear?.toString(),
          voteAverage: null,
        );
        _tmdbSelectionLocked = true;
        WidgetsBinding.instance
            .addPostFrameCallback((_) => _refreshTmdbMetadata());
      } else {
        WidgetsBinding.instance
            .addPostFrameCallback((_) => _runTmdbLookup());
      }
      // Load location name and companions asynchronously.
      if (log.locationId != null) _loadLocationForLog(log.locationId!);
      if (log.id != null) _loadCompanionsForLog(log.id!);
    } else {
      _title = TextEditingController(text: ocr?.title ?? '');
      _house = TextEditingController(text: normalizeHouse(ocr?.house) ?? '');
      final ocrSeats = ocr?.seats ?? const [];
      if (ocrSeats.length > 1) {
        _ocrSeatOptions = List.from(ocrSeats);
        _mySeat = TextEditingController();
      } else {
        _mySeat = TextEditingController(
          text: ocrSeats.isNotEmpty ? ocrSeats.first : '',
        );
      }
      _note = TextEditingController(text: ocr?.note ?? '');
      _watchedDate = ocr?.watchedDate;
      _watchedTime = ocr?.watchedTime;
      WidgetsBinding.instance.addPostFrameCallback((_) => _runTmdbLookup());
    }
    _titleText = _title.text;
    _title.addListener(_onTitleChanged);
  }

  void _onTitleChanged() {
    final newText = _title.text;
    if (newText != _titleText) {
      setState(() => _titleText = newText);
    }
    if (_tmdbSelectionLocked) {
      setState(() => _tmdbSelectionLocked = false);
    }
    _tmdbDebounce?.cancel();
    _tmdbDebounce = Timer(const Duration(milliseconds: 600), () {
      if (mounted) _runTmdbLookup();
    });
  }

  void _selectTmdb(TmdbMatch match) {
    setState(() {
      _tmdb = match;
      _tmdbSelectionLocked = true;
    });
  }

  Future<void> _loadLocationForLog(String locationId) async {
    final rows = await Supabase.instance.client
        .from('locations')
        .select()
        .eq('id', locationId)
        .maybeSingle();
    if (!mounted || rows == null) return;
    final loc = Location.fromJson(rows);
    setState(() {
      _selectedLocation = loc;
    });
  }

  Future<void> _loadCompanionsForLog(String logId) async {
    final rows = await Supabase.instance.client
        .from('log_companions')
        .select('log_id, companion_id, seat, companions(id, user_id, name, notes)')
        .eq('log_id', logId);
    if (!mounted) return;
    final entries = rows.map((r) {
      final map = r;
      final comp = map['companions'] as Map<String, dynamic>?;
      return _CompanionEntry(
        name: comp?['name'] as String? ?? '',
        seat: normalizeSeat(map['seat'] as String?),
        existingId: map['companion_id'] as String?,
      );
    }).toList();
    setState(() {
      _companions
        ..clear()
        ..addAll(entries);
    });
  }

  @override
  void dispose() {
    _tmdbDebounce?.cancel();
    _title.removeListener(_onTitleChanged);
    _title.dispose();
    _house.dispose();
    _mySeat.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _refreshTmdbMetadata() async {
    final current = _tmdb;
    if (current == null || !TmdbService.instance.isConfigured) return;

    setState(() => _refreshingTmdbMeta = true);
    final fresh = await TmdbService.instance.fetchMovie(
      current.id,
      language: tmdbLanguageForQuery(_title.text.trim()),
    );
    if (!mounted) return;
    setState(() {
      _refreshingTmdbMeta = false;
      if (fresh != null) {
        _tmdb = current.copyWith(
          title: fresh.title,
          posterPath: current.posterPath ?? fresh.posterPath,
          releaseDate: fresh.releaseDate ?? current.releaseDate,
          voteAverage: fresh.voteAverage,
          overview: fresh.overview,
        );
      }
    });
  }

  Future<void> _runTmdbLookup() async {
    if (_tmdbSelectionLocked) return;
    final q = _title.text.trim();
    if (q.isEmpty) {
      setState(() {
        _tmdb = null;
        _searchingTmdb = false;
      });
      return;
    }
    if (!TmdbService.instance.isConfigured) return;
    setState(() => _searchingTmdb = true);
    final match = await TmdbService.instance.bestMatch(q);
    if (!mounted) return;
    setState(() {
      _tmdb = match;
      _searchingTmdb = false;
    });
  }

  Future<void> _openTmdbPicker() async {
    final q = _title.text.trim();
    if (q.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a film title to search TMDB.')),
      );
      return;
    }
    if (!TmdbService.instance.isConfigured) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('TMDB API key is not configured.')),
      );
      return;
    }

    final picked = await showModalBottomSheet<TmdbMatch>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _TmdbPickerSheet(
        initialQuery: q,
        selectedId: _tmdb?.id,
      ),
    );
    if (picked != null && mounted) _selectTmdb(picked);
  }

  Future<void> _openPosterPicker() async {
    final match = _tmdb;
    if (match == null) return;
    if (!TmdbService.instance.isConfigured) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('TMDB API key is not configured.')),
      );
      return;
    }

    final picked = await showModalBottomSheet<TmdbPosterOption>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _PosterLanguageSheet(
        movieId: match.id,
        currentPosterPath: match.posterPath,
      ),
    );
    if (picked != null && mounted) {
      setState(() => _tmdb = match.copyWith(posterPath: picked.posterPath));
    }
  }

  Future<void> _pickWatchedDate() async {
    final now = DateTime.now();
    final initial = _watchedDate ?? now;
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 10),
      lastDate: DateTime(now.year + 2),
    );
    if (date == null || !mounted) return;
    setState(() => _watchedDate = date);
  }

  Future<void> _pickWatchedTime() async {
    final initial = _watchedTime ?? TimeOfDay.now();
    final time = await showTimePicker(
      context: context,
      initialTime: initial,
    );
    if (time == null || !mounted) return;
    setState(() => _watchedTime = time);
  }

  void _clearWatchedTime() {
    if (_watchedTime == null) return;
    setState(() => _watchedTime = null);
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Film title is required.')),
      );
      return;
    }
    if (_tmdb == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please look up a TMDB match before saving.'),
        ),
      );
      return;
    }
    if (_watchedDate == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Watch date is required.')),
      );
      return;
    }
    if (_ocrSeatOptions != null && _ocrSeatOptions!.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select which seat is yours.')),
      );
      return;
    }
    if (_companions.any((c) => c.pendingCompanion)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Assign a companion for each seat from the ticket.'),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final db = Supabase.instance.client;
      final uid = db.auth.currentUser!.id;

      final locationId = _selectedLocation?.id;

      final releaseYear = _tmdb?.releaseDate != null
          ? int.tryParse(_tmdb!.releaseDate!.split('-').first)
          : null;

      final log = Log(
        id: widget.log?.id,
        userId: uid,
        tmdbId: _tmdb!.id,
        title: _title.text.trim(),
        posterPath: _tmdb!.posterPath,
        releaseYear: releaseYear,
        watchedDate: _watchedDate,
        watchedTime: _watchedTime,
        locationId: locationId,
        house: normalizeHouse(_emptyToNull(_house.text)),
        mySeat: normalizeSeat(_emptyToNull(_mySeat.text)),
        note: _emptyToNull(_note.text),
        rating: _rating,
        sourceImagePath: widget.ocrData?.sourceImagePath ??
            widget.log?.sourceImagePath,
      );

      final savedLog = widget.log?.id == null
          ? await ref.read(logsProvider.notifier).create(log)
          : await ref.read(logsProvider.notifier).updateLog(log);

      // Save companions.
      if (_companions.isNotEmpty) {
        final companionEntries = <({String companionId, String? seat})>[];
        for (final entry in _companions) {
          final companionId = entry.existingId ??
              (await ref
                      .read(companionsProvider.notifier)
                      .upsert(entry.name))
                  .id;
          companionEntries.add((
            companionId: companionId,
            seat: normalizeSeat(entry.seat),
          ));
        }
        await saveLogCompanions(db, savedLog.id!, companionEntries);
      } else if (widget.log?.id != null) {
        // Clear existing companions if the list is now empty.
        await saveLogCompanions(db, savedLog.id!, []);
      }

      ref.invalidate(logsProvider);
      ref.invalidate(companionSeatsByLogProvider);

      if (!mounted) return;
      final logId = savedLog.id!;
      if (widget.log?.id == null) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => LogDetailScreen(
              logId: logId,
              posterPath: savedLog.posterPath,
            ),
          ),
        );
      } else {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Save failed: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _emptyToNull(String s) => s.trim().isEmpty ? null : s.trim();

  void _applyOcrLocationMatch(List<Location> locations) {
    final name = widget.ocrData?.locationName?.trim();
    if (name == null || name.isEmpty) return;

    final match = matchLocationByOcrName(name, locations);
    if (match != null) {
      setState(() => _selectedLocation = match);
    } else {
      // No match — open the add sheet immediately so the user can confirm.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openAddLocationDialog(initialName: name);
      });
    }
  }

  void _scheduleOcrLocationMatch(List<Location> locations) {
    if (_ocrLocationMatched || widget.ocrData == null) return;
    _ocrLocationMatched = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _applyOcrLocationMatch(locations);
    });
  }

  Future<void> _pickLocation(List<Location> locations) async {
    final allLocations = [...locations];
    if (_selectedLocation != null &&
        !allLocations.any((l) => l.id == _selectedLocation!.id)) {
      allLocations.add(_selectedLocation!);
    }
    final latestByLocation =
        latestWatchByLocation(ref.read(logsProvider).value ?? const []);
    allLocations.sort((a, b) => compareByLastLogged(
          aLatest: latestByLocation[a.id],
          bLatest: latestByLocation[b.id],
          aName: a.name,
          bName: b.name,
        ));

    final result = await showModalBottomSheet<Object?>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: _LocationPickerSheet(
          locations: allLocations,
          selectedId: _selectedLocation?.id,
        ),
      ),
    );
    if (!mounted || result == null) return;
    if (result == _locationPickAddNew) {
      await _openAddLocationDialog();
    } else if (result == _locationPickClear) {
      setState(() => _selectedLocation = null);
    } else if (result is Location) {
      setState(() => _selectedLocation = result);
    }
  }

  Future<void> _openAddLocationDialog({String? initialName}) async {
    final created = await showModalBottomSheet<Location>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: EditLocationDialog(initialName: initialName),
      ),
    );
    if (created != null && mounted) {
      setState(() {
        _selectedLocation = created;
      });
      ref.invalidate(locationsProvider);
    }
  }

  void _pickMySeatFromOcr(String seat) {
    final options = _ocrSeatOptions!;
    setState(() {
      _mySeat.text = normalizeSeat(seat) ?? seat;
      _ocrSeatOptions = null;
      _companions.removeWhere((c) => c.pendingCompanion);
      for (final s in options.where((o) => o != seat)) {
        _companions.add(_CompanionEntry(
          name: '',
          seat: normalizeSeat(s),
          pendingCompanion: true,
        ));
      }
    });
  }

  Future<void> _assignCompanion(_CompanionEntry pending) async {
    final all = ref.read(companionsProvider).value ?? [];
    final alreadyAddedIds = _companions
        .where((c) => !c.pendingCompanion && c.existingId != null)
        .map((e) => e.existingId!)
        .toSet();
    final available =
        all.where((c) => !alreadyAddedIds.contains(c.id)).toList();

    final result = await _showCompanionPicker(
      companions: available,
      initialSeat: pending.seat,
      lockSeat: true,
    );
    if (result == null || !mounted) return;

    setState(() {
      final idx = _companions.indexOf(pending);
      if (idx >= 0) _companions[idx] = result;
    });
  }

  Future<void> _editCompanion(_CompanionEntry entry) async {
    final all = ref.read(companionsProvider).value ?? [];
    final alreadyAddedIds = _companions
        .where((c) => c != entry && c.existingId != null)
        .map((c) => c.existingId!)
        .toSet();
    final available =
        all.where((c) => !alreadyAddedIds.contains(c.id)).toList();

    final result = await _showCompanionPicker(
      companions: available,
      initialSeat: entry.seat,
      initialSelectedId: entry.existingId,
      initialNewName: entry.existingId == null ? entry.name : null,
    );
    if (result == null || !mounted) return;
    setState(() {
      final idx = _companions.indexOf(entry);
      if (idx >= 0) _companions[idx] = result;
    });
  }

  Future<void> _addCompanion() async {
    final all = ref.read(companionsProvider).value ?? [];
    final alreadyAddedIds = _companions
        .map((e) => e.existingId)
        .whereType<String>()
        .toSet();
    final available =
        all.where((c) => !alreadyAddedIds.contains(c.id)).toList();

    final result = await _showCompanionPicker(
      companions: available,
    );
    if (result == null || !mounted) return;

    final duplicate = _companions.any((c) =>
        !c.pendingCompanion &&
        ((result.existingId != null && c.existingId == result.existingId) ||
            c.name.toLowerCase() == result.name.toLowerCase()));
    if (duplicate) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${result.name} is already on this log.')),
      );
      return;
    }
    setState(() => _companions.add(result));
  }

  Future<_CompanionEntry?> _showCompanionPicker({
    required List<Companion> companions,
    String? initialSeat,
    String? initialSelectedId,
    String? initialNewName,
    bool lockSeat = false,
  }) async {
    final lastWatched = await ref.read(companionLastWatchedProvider.future);
    final sorted = [...companions]..sort(
          (a, b) => compareByLastLogged(
            aLatest: lastWatched[a.id],
            bLatest: lastWatched[b.id],
            aName: a.name,
            bName: b.name,
          ),
        );
    if (!mounted) return null;
    return showModalBottomSheet<_CompanionEntry>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: _CompanionPickerSheet(
          companions: sorted,
          initialSeat: initialSeat,
          initialSelectedId: initialSelectedId,
          initialNewName: initialNewName,
          lockSeat: lockSeat,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final locationsAsync = ref.watch(locationsProvider);

    if (widget.ocrData != null && !_ocrLocationMatched) {
      ref.listen(locationsProvider, (_, next) {
        next.whenData(_scheduleOcrLocationMatch);
      });
      locationsAsync.whenData(_scheduleOcrLocationMatch);
    }

    return Scaffold(
      body: Stack(
        children: [
          ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(
                16,
                MediaQuery.paddingOf(context).top + 56,
                16,
                scrollBottomInset(context),
              ),
          children: [
            TextField(
              controller: _title,
              decoration: InputDecoration(
                labelText: 'Film title *',
                suffixIcon: _searchingTmdb
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : IconButton(
                        tooltip: 'Search TMDB and pick a film',
                        icon: const Icon(Icons.search),
                        onPressed: _openTmdbPicker,
                      ),
              ),
            ),
            const SizedBox(height: 12),
            if (_searchingTmdb && _tmdb == null)
              const _TmdbSearchPlaceholder()
            else if (_tmdb != null)
              _PosterCard(
                match: _tmdb!,
                loadingMetadata: _refreshingTmdbMeta,
                onChange: _openTmdbPicker,
                onChangePoster: TmdbService.instance.isConfigured
                    ? _openPosterPicker
                    : null,
              )
            else if (_titleText.trim().isNotEmpty &&
                TmdbService.instance.isConfigured)
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      const Icon(Icons.movie_outlined, size: 40),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'No TMDB match for "${_titleText.trim()}".',
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      TextButton(
                        onPressed: _openTmdbPicker,
                        child: const Text('Search'),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 12),
            // Location
            locationsAsync.when(
              loading: () => const ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('Location'),
                subtitle: Text('Loading…'),
              ),
              error: (e, _) => Text('Could not load locations: $e'),
              data: (locations) => ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Location'),
                subtitle: Text(
                  _selectedLocation?.name ?? 'None',
                  style: TextStyle(
                    color: _selectedLocation == null
                        ? Theme.of(context).colorScheme.onSurfaceVariant
                        : null,
                  ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _pickLocation(locations),
              ),
            ),
            const SizedBox(height: 12),
            // Date & time
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Watch date'),
              subtitle: Text(
                _watchedDate == null
                    ? 'Not set'
                    : DateFormat('d MMM yyyy, EEEE').format(_watchedDate!),
              ),
              trailing: const Icon(Icons.event),
              onTap: _pickWatchedDate,
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Watch time'),
              subtitle: Text(
                _watchedTime == null
                    ? 'Optional — not set'
                    : formatTimeOfDay(_watchedTime!),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_watchedTime != null)
                    IconButton(
                      tooltip: 'Clear time',
                      icon: const Icon(Icons.clear, size: 20),
                      onPressed: _clearWatchedTime,
                    ),
                  const Icon(Icons.schedule),
                ],
              ),
              onTap: _pickWatchedTime,
            ),
            const SizedBox(height: 12),
            // House
            TextField(
              controller: _house,
              decoration: const InputDecoration(
                labelText: 'House / Screen',
                hintText: '#3',
              ),
            ),
            const SizedBox(height: 12),
            // Seat
            if (_ocrSeatOptions != null && _ocrSeatOptions!.length > 1) ...[
              Text(
                'Which seat is yours?',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final seat in _ocrSeatOptions!)
                    ChoiceChip(
                      label: Text(seat),
                      selected: _mySeat.text == seat,
                      onSelected: (_) => _pickMySeatFromOcr(seat),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Other seats will be added as companions to assign.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ] else
              TextField(
                controller: _mySeat,
                decoration: const InputDecoration(
                  labelText: 'Seat',
                  hintText: 'J23',
                ),
              ),
            const SizedBox(height: 20),
            // Rating
            Text('Your rating',
                style: Theme.of(context).textTheme.titleMedium),
            HalfStarRating(
              value: _rating,
              onChanged: (v) => setState(() => _rating = v),
            ),
            const SizedBox(height: 12),
            // Notes
            TextField(
              controller: _note,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Notes',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 20),
            // Companions
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    'Companions',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                TextButton.icon(
                  onPressed: _addCompanion,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    minimumSize: Size.zero,
                  ),
                  icon: const Icon(Icons.person_add_outlined, size: 18),
                  label: const Text('Add'),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_companions.isEmpty)
                  Text('No companions added.',
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 13)),
                for (final c in _companions)
                  _CompanionChip(
                    entry: c,
                    onTap: c.pendingCompanion
                        ? () => _assignCompanion(c)
                        : () => _editCompanion(c),
                    onRemove: () => setState(() => _companions.remove(c)),
                  ),
              ],
            ),
            const SizedBox(height: 32),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: const Text(
                  'SAVE',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 3,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
          // Back — top left
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 12,
            child: FrostedCircleButton(
              icon: Icons.arrow_back,
              tooltip: 'Back',
              onTap: () => Navigator.of(context).pop(),
            ),
          ),
          // Save — top right
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            right: 12,
            child: _saving
                ? FrostedCircleButton(
                    icon: Icons.hourglass_empty,
                    tooltip: 'Saving…',
                    onTap: () {},
                  )
                : FrostedCircleButton(
                    icon: Icons.check,
                    tooltip: 'Save',
                    onTap: _save,
                  ),
          ),
        ],
      ),
    );
  }
}

class _CompanionChip extends StatelessWidget {
  const _CompanionChip({
    required this.entry,
    required this.onTap,
    required this.onRemove,
  });
  final _CompanionEntry entry;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isPending = entry.pendingCompanion;
    final label = isPending
        ? 'Assign companion'
        : entry.seat?.isNotEmpty == true
            ? '${entry.name} (${entry.seat})'
            : entry.name;

    return Material(
      color: isPending
          ? cs.secondaryContainer
          : cs.primaryContainer.withValues(alpha: 0.6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(
          color: isPending
              ? cs.secondary
              : cs.primary.withValues(alpha: 0.3),
          width: 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.only(left: 12, right: 4, top: 6, bottom: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isPending ? cs.onSecondaryContainer : cs.onPrimaryContainer,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 2),
              GestureDetector(
                onTap: onRemove,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.close,
                    size: 14,
                    color: isPending
                        ? cs.onSecondaryContainer
                        : cs.onPrimaryContainer,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LocationPickerSheet extends StatefulWidget {
  const _LocationPickerSheet({
    required this.locations,
    this.selectedId,
  });

  final List<Location> locations;
  final String? selectedId;

  @override
  State<_LocationPickerSheet> createState() => _LocationPickerSheetState();
}

class _LocationPickerSheetState extends State<_LocationPickerSheet> {
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<Location> get _filtered {
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return widget.locations;
    return widget.locations
        .where((l) => l.name.toLowerCase().contains(q))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final filtered = _filtered;
    final maxH = MediaQuery.sizeOf(context).height * 0.85;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: ListSearchField(
              controller: _searchCtrl,
              hintText: 'Search locations',
              onChanged: (_) => setState(() {}),
              onClear: () => setState(_searchCtrl.clear),
            ),
          ),
          Expanded(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.only(
                left: 4,
                right: 4,
                bottom: scrollBottomInset(context),
              ),
              children: [
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.block, size: 20),
                  title: const Text('No location'),
                  selected: widget.selectedId == null,
                  onTap: () => Navigator.pop(context, _locationPickClear),
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.add, size: 20),
                  title: const Text('Add new location…'),
                  onTap: () => Navigator.pop(context, _locationPickAddNew),
                ),
                if (filtered.isEmpty && _searchCtrl.text.trim().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(
                      'No locations match your search.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                for (final loc in filtered)
                  ListTile(
                    dense: true,
                    leading: Icon(loc.icon, size: 20),
                    title: Text(loc.name),
                    selected: loc.id == widget.selectedId,
                    onTap: () => Navigator.pop(context, loc),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CompanionPickerSheet extends StatefulWidget {
  const _CompanionPickerSheet({
    required this.companions,
    this.initialSeat,
    this.initialSelectedId,
    this.initialNewName,
    this.lockSeat = false,
  });

  final List<Companion> companions;
  final String? initialSeat;
  final String? initialSelectedId;
  final String? initialNewName;
  final bool lockSeat;

  @override
  State<_CompanionPickerSheet> createState() => _CompanionPickerSheetState();
}

class _CompanionPickerSheetState extends State<_CompanionPickerSheet> {
  String? _selectedId;
  bool _showNewName = false;
  final _searchCtrl = TextEditingController();
  final _newNameCtrl = TextEditingController();
  final _seatCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.initialSeat != null) {
      _seatCtrl.text = widget.initialSeat!;
    }
    if (widget.initialSelectedId != null &&
        widget.companions.any((c) => c.id == widget.initialSelectedId)) {
      _selectedId = widget.initialSelectedId;
    } else if (widget.initialNewName != null) {
      _showNewName = true;
      _newNameCtrl.text = widget.initialNewName!;
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _newNameCtrl.dispose();
    _seatCtrl.dispose();
    super.dispose();
  }

  String get _actionLabel => widget.lockSeat
      ? 'ASSIGN'
      : (widget.initialSelectedId != null || widget.initialNewName != null)
          ? 'SAVE'
          : 'ADD';

  List<Companion> get _filtered {
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return widget.companions;
    return widget.companions
        .where((c) => c.name.toLowerCase().contains(q))
        .toList();
  }

  void _submit() {
    final seat = normalizeSeat(_seatCtrl.text);

    if (_showNewName) {
      final name = _newNameCtrl.text.trim();
      if (name.isEmpty) return;
      Navigator.pop(
        context,
        _CompanionEntry(name: name, seat: seat),
      );
      return;
    }

    if (_selectedId == null) return;
    final companion =
        widget.companions.firstWhere((c) => c.id == _selectedId);
    Navigator.pop(
      context,
      _CompanionEntry(
        name: companion.name,
        seat: seat,
        existingId: companion.id,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final filtered = _filtered;
    final maxH = MediaQuery.sizeOf(context).height * 0.85;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
              children: [
                if (!_showNewName)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: ListSearchField(
                      controller: _searchCtrl,
                      hintText: 'Search companions',
                      onChanged: (_) => setState(() {}),
                      onClear: () => setState(_searchCtrl.clear),
                    ),
                  )
                else ...[
                  TextField(
                    controller: _newNameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'New name *',
                      isDense: true,
                    ),
                    textCapitalization: TextCapitalization.words,
                    autofocus: true,
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => setState(() {
                        _showNewName = false;
                        _newNameCtrl.clear();
                      }),
                      child: const Text('Choose existing companion'),
                    ),
                  ),
                ],
                if (!_showNewName) ...[
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.person_add_outlined, size: 20),
                    title: const Text('Add new companion…'),
                    onTap: () => setState(() {
                      _showNewName = true;
                      _selectedId = null;
                      _newNameCtrl.clear();
                    }),
                  ),
                  if (filtered.isEmpty && _searchCtrl.text.trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'No companions match your search.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                  for (final c in filtered)
                    ListTile(
                      dense: true,
                      leading: const Icon(Icons.person_outline, size: 20),
                      title: Text(c.name),
                      selected: _selectedId == c.id,
                      onTap: () => setState(() {
                        _showNewName = false;
                        _selectedId = c.id;
                        _newNameCtrl.clear();
                      }),
                    ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
            child: TextField(
              controller: _seatCtrl,
              readOnly: widget.lockSeat,
              decoration: InputDecoration(
                labelText: 'Seat (optional)',
                isDense: true,
                filled: widget.lockSeat,
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              12,
              20,
              scrollBottomInset(context),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                FrostedTextButton(
                  label: 'CANCEL',
                  onTap: () => Navigator.pop(context),
                ),
                FrostedTextButton(
                  label: _actionLabel,
                  accent: true,
                  onTap: _submit,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TmdbSearchPlaceholder extends StatelessWidget {
  const _TmdbSearchPlaceholder();

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Row(
          children: [
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 16),
            Text(
              'Searching TMDB…',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}

class _PosterCard extends StatelessWidget {
  const _PosterCard({
    required this.match,
    required this.onChange,
    this.onChangePoster,
    this.loadingMetadata = false,
  });

  final TmdbMatch match;
  final VoidCallback onChange;
  final VoidCallback? onChangePoster;
  final bool loadingMetadata;

  @override
  Widget build(BuildContext context) {
    final poster = match.posterUrl();
    final year = match.releaseDate?.isNotEmpty == true
        ? match.releaseDate!.split('-').first
        : null;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 80,
              height: 120,
              child: poster == null
                  ? const Icon(Icons.movie, size: 60)
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Image.network(poster, fit: BoxFit.cover),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    match.title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  if (year != null)
                    Text(
                      year,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (match.voteAverage != null) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        const Icon(Icons.star,
                            color: Colors.amber, size: 16),
                        const SizedBox(width: 4),
                        Text(
                          '${match.voteAverage!.toStringAsFixed(1)} (TMDB)',
                        ),
                      ],
                    ),
                  ],
                  if (loadingMetadata &&
                      (match.overview == null || match.overview!.isEmpty))
                    const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: LinearProgressIndicator(minHeight: 2),
                    )
                  else if (match.overview?.isNotEmpty == true) ...[
                    const SizedBox(height: 6),
                    Text(
                      match.overview!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 4,
                    runSpacing: 0,
                    children: [
                      TextButton.icon(
                        onPressed: onChange,
                        icon: const Icon(Icons.swap_horiz, size: 18),
                        label: const Text('Pick different film'),
                      ),
                      if (onChangePoster != null)
                        TextButton.icon(
                          onPressed: onChangePoster,
                          icon: const Icon(Icons.image_outlined, size: 18),
                          label: const Text('Change poster'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PosterLanguageSheet extends StatefulWidget {
  const _PosterLanguageSheet({
    required this.movieId,
    this.currentPosterPath,
  });

  final int movieId;
  final String? currentPosterPath;

  @override
  State<_PosterLanguageSheet> createState() => _PosterLanguageSheetState();
}

class _PosterLanguageSheetState extends State<_PosterLanguageSheet> {
  List<TmdbPosterOption> _options = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final options =
        await TmdbService.instance.posterOptionsForMovie(widget.movieId);
    if (!mounted) return;
    setState(() {
      _options = options;
      _loading = false;
      _error = options.isEmpty ? 'No alternate posters found.' : null;
    });
  }

  List<({String title, List<TmdbPosterOption> options})> _groupedOptions() {
    final groups = <String, List<TmdbPosterOption>>{};
    for (final option in _options) {
      groups.putIfAbsent(option.groupTitle, () => []).add(option);
    }

    final order = groups.keys.toList()
      ..sort((a, b) {
        final minA = groups[a]!
            .map((o) => o.sortOrder)
            .reduce((x, y) => x < y ? x : y);
        final minB = groups[b]!
            .map((o) => o.sortOrder)
            .reduce((x, y) => x < y ? x : y);
        return minA.compareTo(minB);
      });

    return [
      for (final title in order)
        (
          title: title,
          options: groups[title]!
            ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)),
        ),
    ];
  }

  Widget _posterTile(TmdbPosterOption option) {
    final selected = option.posterPath == widget.currentPosterPath;
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    const radius = 8.0;

    return InkWell(
      onTap: () => Navigator.pop(context, option),
      borderRadius: BorderRadius.circular(radius),
      child: AspectRatio(
        aspectRatio: 2 / 3,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            border: selected ? Border.all(color: primary, width: 3) : null,
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: primary.withValues(alpha: 0.45),
                      blurRadius: 8,
                      spreadRadius: 1,
                    ),
                  ]
                : null,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(selected ? radius - 3 : radius),
                child: Image.network(
                  option.posterUrl(),
                  fit: BoxFit.cover,
                ),
              ),
              if (selected)
                Positioned(
                  top: 6,
                  right: 6,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: primary,
                      shape: BoxShape.circle,
                      border: Border.all(color: theme.colorScheme.surface, width: 2),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.4),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                    child: Icon(
                      Icons.check,
                      size: 16,
                      color: theme.colorScheme.onPrimary,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _posterGrid(List<TmdbPosterOption> options) {
    const columns = 3;
    const spacing = 12.0;
    final rows = <Widget>[];

    for (var i = 0; i < options.length; i += columns) {
      final rowItems = options.sublist(
        i,
        i + columns > options.length ? options.length : i + columns,
      );
      rows.add(
        Padding(
          padding: EdgeInsets.only(bottom: i + columns < options.length ? spacing : 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var j = 0; j < columns; j++) ...[
                if (j > 0) const SizedBox(width: spacing),
                Expanded(
                  child: j < rowItems.length
                      ? _posterTile(rowItems[j])
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Column(children: rows);
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (_, scrollCtrl) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Change poster',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            _error!,
                            style: Theme.of(context).textTheme.bodyLarge,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    : Builder(
                        builder: (context) {
                          final groups = _groupedOptions();
                          return ListView.builder(
                            controller: scrollCtrl,
                            padding:
                                const EdgeInsets.fromLTRB(16, 0, 16, 16),
                            itemCount: groups.length,
                            itemBuilder: (_, i) {
                              final group = groups[i];
                              return Padding(
                                padding:
                                    EdgeInsets.only(top: i == 0 ? 0 : 20),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      group.title,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall,
                                    ),
                                    const SizedBox(height: 10),
                                    _posterGrid(group.options),
                                  ],
                                ),
                              );
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class _TmdbPickerSheet extends StatefulWidget {
  const _TmdbPickerSheet({
    required this.initialQuery,
    this.selectedId,
  });

  final String initialQuery;
  final int? selectedId;

  @override
  State<_TmdbPickerSheet> createState() => _TmdbPickerSheetState();
}

class _TmdbPickerSheetState extends State<_TmdbPickerSheet> {
  late final TextEditingController _queryCtrl;
  List<TmdbMatch> _results = [];
  bool _loading = true;
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _queryCtrl = TextEditingController(text: widget.initialQuery);
    _queryCtrl.addListener(_onQueryChanged);
    _search();
  }

  void _onQueryChanged() {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 400), _search);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _queryCtrl.removeListener(_onQueryChanged);
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _queryCtrl.text.trim();
    if (q.isEmpty) {
      setState(() {
        _results = [];
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    final results = await TmdbService.instance.search(q, limit: 15);
    if (!mounted) return;
    setState(() {
      _results = results;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (_, scrollCtrl) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Pick a film',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              controller: _queryCtrl,
              decoration: const InputDecoration(
                labelText: 'Search TMDB',
                hintText: 'Film title',
              ),
              textInputAction: TextInputAction.search,
              onSubmitted: (_) {
                _searchDebounce?.cancel();
                _search();
              },
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _results.isEmpty
                    ? Center(
                        child: Text(
                          _queryCtrl.text.trim().isEmpty
                              ? 'Enter a title to search.'
                              : 'No results.',
                          style: Theme.of(context).textTheme.bodyLarge,
                        ),
                      )
                    : ListView.builder(
                        controller: scrollCtrl,
                        itemCount: _results.length,
                        itemBuilder: (_, i) {
                          final m = _results[i];
                          final poster = m.posterUrl();
                          final year = m.releaseDate?.isNotEmpty == true
                              ? m.releaseDate!.split('-').first
                              : null;
                          final selected = m.id == widget.selectedId;
                          return ListTile(
                            leading: SizedBox(
                              width: 44,
                              height: 66,
                              child: poster == null
                                  ? const Icon(Icons.movie_outlined)
                                  : ClipRRect(
                                      borderRadius: BorderRadius.circular(4),
                                      child: Image.network(
                                        poster,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                            ),
                            title: Text(m.title),
                            subtitle: year != null ? Text(year) : null,
                            trailing: selected
                                ? const Icon(Icons.check_circle)
                                : null,
                            selected: selected,
                            onTap: () => Navigator.pop(context, m),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
