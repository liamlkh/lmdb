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
import '../services/places_service.dart';
import '../services/tmdb_service.dart';
import '../widgets/places_picker_sheet.dart';
import '../utils/house_format.dart';
import '../utils/seat_format.dart';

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

  DateTime? _watchedAt;
  double? _rating;
  TmdbMatch? _tmdb;
  bool _searchingTmdb = false;
  bool _tmdbSelectionLocked = false;
  Timer? _tmdbDebounce;
  String _titleText = '';

  // Location state
  Location? _selectedLocation;
  bool _ocrLocationMatched = false;
  static const _addNewLocationValue = '__new__';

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
      _watchedAt = log.watchedAt;
      _rating = log.rating;
      if (log.tmdbId != null) {
        _tmdb = TmdbMatch(
          id: log.tmdbId!,
          title: log.title,
          posterPath: log.posterPath,
          releaseDate: log.releaseYear?.toString(),
          voteAverage: null,
        );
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
      _watchedAt = ocr?.watchedAt;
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

  Future<void> _pickDateTime() async {
    final now = DateTime.now();
    final initial = _watchedAt ?? now;
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 10),
      lastDate: DateTime(now.year + 2),
    );
    if (date == null) return;
    if (!mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null) return;
    setState(() {
      _watchedAt =
          DateTime(date.year, date.month, date.day, time.hour, time.minute);
    });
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
        watchedAt: _watchedAt,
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

      if (!mounted) return;
      Navigator.of(context).pop(true);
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

    final match = locations
        .where((l) => l.name.toLowerCase() == name.toLowerCase())
        .firstOrNull;
    if (match != null) {
      setState(() => _selectedLocation = match);
    } else {
      // No match — open the add dialog immediately so the user can confirm.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openAddLocationDialog(initialName: name);
      });
    }
  }

  Future<void> _openAddLocationDialog({String? initialName}) async {
    final created = await showDialog<Location>(
      context: context,
      builder: (_) => _AddLocationDialog(initialName: initialName),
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

    final result = await showDialog<_CompanionEntry>(
      context: context,
      builder: (_) => _AddCompanionDialog(
        companions: available,
        initialSeat: pending.seat,
        lockSeat: true,
      ),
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

    final result = await showDialog<_CompanionEntry>(
      context: context,
      builder: (_) => _AddCompanionDialog(
        companions: available,
        initialSeat: entry.seat,
        initialSelectedId: entry.existingId,
        initialNewName: entry.existingId == null ? entry.name : null,
      ),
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

    final result = await showDialog<_CompanionEntry>(
      context: context,
      builder: (_) => _AddCompanionDialog(companions: available),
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

  @override
  Widget build(BuildContext context) {
    final locationsAsync = ref.watch(locationsProvider);

    ref.listen(locationsProvider, (_, next) {
      if (_ocrLocationMatched || widget.ocrData == null) return;
      next.whenData((locations) {
        if (_ocrLocationMatched) return;
        _ocrLocationMatched = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _applyOcrLocationMatch(locations);
        });
      });
    });

    return Scaffold(
      body: Stack(
        children: [
          SafeArea(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                  16, MediaQuery.of(context).padding.top + 0, 16, 24),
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
                onChange: _openTmdbPicker,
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
            // Location: pick existing or add new
            locationsAsync.when(
              loading: () => const LinearProgressIndicator(),
              error: (e, _) => Text('Could not load locations: $e'),
              data: (locations) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String?>(
                    value: _selectedLocation == null
                        ? null
                        : (locations.any((l) => l.id == _selectedLocation!.id) ||
                                (_selectedLocation != null))
                            ? _selectedLocation!.id
                            : null,
                    hint: const Text('No location'),
                    decoration: const InputDecoration(labelText: 'Location'),
                    items: [
                      // Always include the selected location even if it
                      // hasn't appeared in the provider list yet.
                      if (_selectedLocation != null &&
                          !locations.any((l) => l.id == _selectedLocation!.id))
                        DropdownMenuItem(
                          value: _selectedLocation!.id,
                          child: Text(_selectedLocation!.name),
                        ),
                      ...locations.map(
                        (l) => DropdownMenuItem(
                          value: l.id,
                          child: Text(l.name),
                        ),
                      ),
                      const DropdownMenuItem(
                        value: _addNewLocationValue,
                        child: Text('Add new location…'),
                      ),
                    ],
                    onChanged: (value) {
                      if (value == _addNewLocationValue) {
                        _openAddLocationDialog();
                        return;
                      }
                      setState(() {
                        _selectedLocation = value == null
                            ? null
                            : locations.firstWhere((l) => l.id == value);
                      });
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            // Date & time
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Date & time'),
              subtitle: Text(
                _watchedAt == null
                    ? 'Not set'
                    : DateFormat('EEE d MMM yyyy · HH:mm')
                        .format(_watchedAt!),
              ),
              trailing: const Icon(Icons.event),
              onTap: _pickDateTime,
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
            _HalfStarRating(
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
              children: [
                Text('Companions',
                    style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                TextButton.icon(
                  onPressed: _addCompanion,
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
      ),
          // Back — top left
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 12,
            child: _CircleButton(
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
                ? _CircleButton(
                    icon: Icons.hourglass_empty,
                    tooltip: 'Saving…',
                    onTap: () {},
                  )
                : _CircleButton(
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

class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: cs.surface.withValues(alpha: 0.92),
        elevation: 3,
        shadowColor: Colors.black26,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Icon(icon, size: 22, color: cs.onSurface),
          ),
        ),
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

class _AddLocationDialog extends StatefulWidget {
  const _AddLocationDialog({this.initialName});

  final String? initialName;

  @override
  State<_AddLocationDialog> createState() => _AddLocationDialogState();
}

class _AddLocationDialogState extends State<_AddLocationDialog> {
  final _nameCtrl = TextEditingController();
  LocationType _type = LocationType.cinema;
  String? _placeId;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialName?.isNotEmpty == true) {
      _nameCtrl.text = widget.initialName!;
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _searchGoogleMaps() async {
    final result = await showModalBottomSheet<PlaceResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => PlacesPickerSheet(initialQuery: _nameCtrl.text.trim()),
    );
    if (result != null && mounted) {
      setState(() => _placeId = result.placeId);
    }
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Location name is required.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final loc = await createLocation(
        Supabase.instance.client,
        name,
        _type,
        _placeId,
      );
      if (!mounted) return;
      Navigator.pop(context, loc);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save location: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New location'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: 'Name *'),
              textCapitalization: TextCapitalization.words,
              autofocus: !PlacesService.instance.isConfigured,
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<LocationType>(
              value: _type,
              decoration: const InputDecoration(labelText: 'Location type'),
              items: LocationType.values
                  .map(
                    (t) => DropdownMenuItem(
                      value: t,
                      child: Text(t.label),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _type = v);
              },
            ),
            const SizedBox(height: 12),
            if (PlacesService.instance.isConfigured)
              OutlinedButton.icon(
                onPressed: _searchGoogleMaps,
                icon: const Icon(Icons.search),
                label: Text(
                  _placeId == null
                      ? 'Find on Google Maps'
                      : 'Change Google Maps link',
                ),
              )
            else
              Text(
                'Add GOOGLE_PLACES_API_KEY to .env to enable Google Maps search.',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            if (_placeId != null) ...[
              const SizedBox(height: 4),
              Row(
                children: [
                  const Icon(Icons.check_circle_outline,
                      size: 16, color: Colors.green),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Linked to Google Maps',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => _placeId = null),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('Remove'),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save location'),
        ),
      ],
    );
  }
}

class _AddCompanionDialog extends StatefulWidget {
  const _AddCompanionDialog({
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
  State<_AddCompanionDialog> createState() => _AddCompanionDialogState();
}

class _AddCompanionDialogState extends State<_AddCompanionDialog> {
  static const _addNewValue = '__new__';

  String? _selectedId;
  bool _showNewName = false;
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
    _newNameCtrl.dispose();
    _seatCtrl.dispose();
    super.dispose();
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
    return AlertDialog(
      title: Text(widget.lockSeat
          ? 'Assign companion'
          : (widget.initialSelectedId != null || widget.initialNewName != null)
              ? 'Edit companion'
              : 'Add companion'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DropdownButtonFormField<String?>(
              value: _showNewName ? _addNewValue : _selectedId,
              decoration: const InputDecoration(labelText: 'Companion'),
              items: [
                const DropdownMenuItem(
                  value: null,
                  child: Text('Select…'),
                ),
                ...widget.companions.map(
                  (c) => DropdownMenuItem(
                    value: c.id,
                    child: Text(c.name),
                  ),
                ),
                const DropdownMenuItem(
                  value: _addNewValue,
                  child: Text('Add new companion…'),
                ),
              ],
              onChanged: (value) {
                setState(() {
                  if (value == _addNewValue) {
                    _showNewName = true;
                    _selectedId = null;
                  } else {
                    _showNewName = false;
                    _selectedId = value;
                    _newNameCtrl.clear();
                  }
                });
              },
            ),
            if (_showNewName) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _newNameCtrl,
                decoration: const InputDecoration(labelText: 'New name *'),
                textCapitalization: TextCapitalization.words,
                autofocus: true,
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _seatCtrl,
              readOnly: widget.lockSeat,
              decoration: InputDecoration(
                labelText: 'Seat (optional)',
                filled: widget.lockSeat,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.lockSeat
              ? 'Assign'
              : (widget.initialSelectedId != null || widget.initialNewName != null)
                  ? 'Save'
                  : 'Add'),
        ),
      ],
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
  const _PosterCard({required this.match, required this.onChange});
  final TmdbMatch match;
  final VoidCallback onChange;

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
                  if (match.overview?.isNotEmpty == true) ...[
                    const SizedBox(height: 6),
                    Text(
                      match.overview!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: onChange,
                    icon: const Icon(Icons.swap_horiz, size: 18),
                    label: const Text('Pick different film'),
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

/// Letterboxd-style 5-star rating with half-star taps (0.5–5).
class _HalfStarRating extends StatelessWidget {
  const _HalfStarRating({required this.value, required this.onChanged});

  final double? value;
  final ValueChanged<double?> onChanged;

  static const _starSize = 40.0;

  void _select(double rating) {
    onChanged(value == rating ? null : rating);
  }

  @override
  Widget build(BuildContext context) {
    final starColor = Theme.of(context).colorScheme.primary;
    return Row(
      children: [
        for (var i = 0; i < 5; i++)
          _HalfStarButton(
            index: i,
            rating: value,
            color: starColor,
            size: _starSize,
            onSelect: _select,
          ),
        const SizedBox(width: 12),
        if (value != null)
          Text(
            value!.toStringAsFixed(1),
            style: Theme.of(context).textTheme.titleMedium,
          ),
      ],
    );
  }
}

class _HalfStarButton extends StatelessWidget {
  const _HalfStarButton({
    required this.index,
    required this.rating,
    required this.color,
    required this.size,
    required this.onSelect,
  });

  final int index;
  final double? rating;
  final Color color;
  final double size;
  final ValueChanged<double> onSelect;

  IconData _icon() {
    final star = index + 1;
    if (rating == null || rating! < index + 0.5) return Icons.star_border;
    if (rating! < star) return Icons.star_half;
    return Icons.star;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(_icon(), color: color, size: size * 0.9),
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect(index + 0.5),
                ),
              ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect((index + 1).toDouble()),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
