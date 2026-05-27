import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../models/companion.dart';
import '../models/location.dart';
import '../models/log.dart';
import '../models/ocr_data.dart';
import '../providers/auth_provider.dart';
import '../providers/companions_provider.dart';
import '../providers/locations_provider.dart';
import '../providers/logs_provider.dart';
import '../services/ocr_service.dart';
import '../widgets/edit_location_dialog.dart';
import 'companion_detail_screen.dart';
import 'location_detail_screen.dart';
import 'log_detail_screen.dart';
import 'log_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

enum _CalendarView { year, month }

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _picker = ImagePicker();

  bool _galleryImportInFlight = false;
  int _tab = 0;

  // Logs tab: false = card list (default), true = calendar
  bool _showCalendar = false;

  _CalendarView _view = _CalendarView.month;
  late DateTime _focus;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _focus = DateTime(now.year, now.month, 1);
  }

  Map<DateTime, List<Log>> _byDay(List<Log> logs) {
    final map = <DateTime, List<Log>>{};
    for (final l in logs) {
      final dt = l.watchedAt;
      if (dt == null) continue;
      final key = DateTime(dt.year, dt.month, dt.day);
      map.putIfAbsent(key, () => []).add(l);
    }
    return map;
  }

  void _stepBack() {
    setState(() {
      switch (_view) {
        case _CalendarView.year:
          _focus = DateTime(_focus.year - 1, 1, 1);
        case _CalendarView.month:
          _focus = DateTime(_focus.year, _focus.month - 1, 1);
      }
    });
  }

  void _stepForward() {
    setState(() {
      switch (_view) {
        case _CalendarView.year:
          _focus = DateTime(_focus.year + 1, 1, 1);
        case _CalendarView.month:
          _focus = DateTime(_focus.year, _focus.month + 1, 1);
      }
    });
  }

  String get _headerText {
    switch (_view) {
      case _CalendarView.year:
        return _focus.year.toString();
      case _CalendarView.month:
        return DateFormat('MMMM yyyy').format(_focus);
    }
  }

  Future<void> _addManual() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const LogScreen()),
    );
    if (saved == true) ref.invalidate(logsProvider);
  }

  void _importScreenshot() {
    if (_galleryImportInFlight) return;
    _galleryImportInFlight = true;
    FocusManager.instance.primaryFocus?.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        _galleryImportInFlight = false;
        return;
      }
      _runGalleryImportFlow();
    });
  }

  Future<XFile?> _pickScreenshotImage() async {
    if (kIsWeb) {
      if (!mounted) return null;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Importing ticket screenshots is not supported on web.'),
        ),
      );
      return null;
    }

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (!mounted) return null;
    }

    return _picker.pickImage(
      source: ImageSource.gallery,
      requestFullMetadata: false,
      maxWidth: 4096,
      maxHeight: 4096,
      imageQuality: 92,
    );
  }

  Future<void> _runGalleryImportFlow() async {
    try {
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (!mounted) return;

      final XFile? picked = await _pickScreenshotImage();
      if (picked == null) return;
      if (!mounted) return;

      showDialog<void>(
        context: context,
        barrierDismissible: false,
        useRootNavigator: true,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );

      OcrData ocrData;
      try {
        ocrData = await OcrService.instance.extractFromImage(picked.path);
      } catch (e) {
        if (mounted) Navigator.of(context, rootNavigator: true).pop();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not read screenshot: $e')),
        );
        return;
      }

      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();

      final saved = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => LogScreen(ocrData: ocrData),
        ),
      );
      if (saved == true) ref.invalidate(logsProvider);
    } finally {
      _galleryImportInFlight = false;
    }
  }


  Future<void> _addLocation() async {
    final result = await showDialog<Location>(
      context: context,
      builder: (_) => const EditLocationDialog(),
    );
    if (result != null) ref.invalidate(locationsProvider);
  }

  Future<void> _addCompanionQuick() async {
    final nameCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New companion'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name *'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: notesCtrl,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Notes',
                hintText: 'Optional',
              ),
              maxLines: 3,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    final name = nameCtrl.text.trim();
    final notes = notesCtrl.text.trim();
    if (confirmed != true || name.isEmpty) return;
    try {
      await ref.read(companionsProvider.notifier).create(
            name,
            notes: notes.isEmpty ? null : notes,
          );
      ref.invalidate(companionCountsProvider);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not add companion: $e')));
    }
  }

  Future<void> _openLog(Log l) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LogDetailScreen(logId: l.id!),
      ),
    );
    ref.invalidate(logsProvider);
  }

  void _onDayTap(DateTime day, List<Log> logs) {
    if (logs.isEmpty) return;
    if (logs.length == 1) {
      _openLog(logs.first);
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      builder: (_) => _DayLogsSheet(
        day: day,
        logs: logs,
        onLogTap: _openLog,
      ),
    );
  }

  void _onMonthTap(DateTime month) {
    setState(() {
      _focus = DateTime(month.year, month.month, 1);
      _view = _CalendarView.month;
    });
  }

  @override
  Widget build(BuildContext context) {
    final logsAsync = ref.watch(logsProvider);

    return Scaffold(
      appBar: null,
      drawer: NavigationDrawer(
        selectedIndex: _tab,
        onDestinationSelected: (i) {
          Navigator.pop(context);
          if (i == 3) {
            ref.read(authNotifierProvider.notifier).signOut();
          } else {
            setState(() => _tab = i);
          }
        },
        children: [
          const NavigationDrawerDestination(
            icon: Icon(Icons.movie_outlined),
            selectedIcon: Icon(Icons.movie),
            label: Text('LOGS',
                style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 1.5)),
          ),
          const NavigationDrawerDestination(
            icon: Icon(Icons.place_outlined),
            selectedIcon: Icon(Icons.place),
            label: Text('LOCATIONS',
                style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 1.5)),
          ),
          const NavigationDrawerDestination(
            icon: Icon(Icons.people_outline),
            selectedIcon: Icon(Icons.people),
            label: Text('COMPANIONS',
                style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 1.5)),
          ),
          const Divider(indent: 16, endIndent: 16),
          const NavigationDrawerDestination(
            icon: Icon(Icons.logout),
            label: Text('SIGN OUT',
                style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 1.5)),
          ),
        ],
      ),
      body: Builder(
        builder: (ctx) => switch (_tab) {
          1 => _buildLocationsTab(ctx),
          2 => _buildCompanionsTab(ctx),
          _ => _buildLogsTab(logsAsync, ctx),
        },
      ),
    );
  }

  Widget _buildLogsTab(AsyncValue<List<Log>> logsAsync, BuildContext scaffoldCtx) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: SafeArea(
            child: _showCalendar
                ? _buildCalendarView(logsAsync)
                : _buildListView(logsAsync),
          ),
        ),
        // Floating menu button — top left
        Positioned(
          top: MediaQuery.of(scaffoldCtx).padding.top + 8,
          left: 12,
          child: _FloatButton(
            icon: Icons.menu,
            tooltip: 'Menu',
            onTap: () => Scaffold.of(scaffoldCtx).openDrawer(),
          ),
        ),
        // Floating calendar/list toggle — top right
        Positioned(
          top: MediaQuery.of(scaffoldCtx).padding.top + 8,
          right: 12,
          child: _FloatButton(
            icon: _showCalendar
                ? Icons.list_rounded
                : Icons.calendar_month_outlined,
            tooltip: _showCalendar ? 'List view' : 'Calendar view',
            onTap: () => setState(() => _showCalendar = !_showCalendar),
          ),
        ),
        // Add log bar — bottom
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _AddLogBar(
            onImport: _importScreenshot,
            onManual: _addManual,
          ),
        ),
      ],
    );
  }

  Widget _buildLocationsTab(BuildContext scaffoldCtx) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: SafeArea(child: _LocationsTab(topPadding: 58)),
        ),
        Positioned(
          top: MediaQuery.of(scaffoldCtx).padding.top + 8,
          left: 12,
          child: _FloatButton(
            icon: Icons.menu,
            tooltip: 'Menu',
            onTap: () => Scaffold.of(scaffoldCtx).openDrawer(),
          ),
        ),
        Positioned(
          top: MediaQuery.of(scaffoldCtx).padding.top + 14,
          right: 16,
          child: Text(
            'LOCATIONS',
            style: Theme.of(scaffoldCtx).textTheme.titleMedium?.copyWith(
              letterSpacing: 4,
              fontWeight: FontWeight.w800,
              color: Theme.of(scaffoldCtx).colorScheme.onSurface.withValues(alpha: 0.65),
            ),
          ),
        ),
        // Add location FAB — bottom right
        Positioned(
          right: 20,
          bottom: MediaQuery.of(scaffoldCtx).padding.bottom + 20,
          child: SizedBox(
            width: 48,
            height: 48,
            child: FloatingActionButton(
              heroTag: 'add_location',
              onPressed: _addLocation,
              elevation: 4,
              shape: const CircleBorder(),
              backgroundColor: Theme.of(scaffoldCtx).colorScheme.secondaryContainer,
              foregroundColor: Theme.of(scaffoldCtx).colorScheme.onSecondaryContainer,
              child: const Icon(Icons.add, size: 24),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCompanionsTab(BuildContext scaffoldCtx) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: SafeArea(child: _CompanionsTab(topPadding: 58)),
        ),
        Positioned(
          top: MediaQuery.of(scaffoldCtx).padding.top + 8,
          left: 12,
          child: _FloatButton(
            icon: Icons.menu,
            tooltip: 'Menu',
            onTap: () => Scaffold.of(scaffoldCtx).openDrawer(),
          ),
        ),
        Positioned(
          top: MediaQuery.of(scaffoldCtx).padding.top + 14,
          right: 16,
          child: Text(
            'COMPANIONS',
            style: Theme.of(scaffoldCtx).textTheme.titleMedium?.copyWith(
              letterSpacing: 4,
              fontWeight: FontWeight.w800,
              color: Theme.of(scaffoldCtx).colorScheme.onSurface.withValues(alpha: 0.65),
            ),
          ),
        ),
        // Add companion FAB — bottom right
        Positioned(
          right: 20,
          bottom: MediaQuery.of(scaffoldCtx).padding.bottom + 20,
          child: SizedBox(
            width: 48,
            height: 48,
            child: FloatingActionButton(
              heroTag: 'add_companion',
              onPressed: _addCompanionQuick,
              elevation: 4,
              shape: const CircleBorder(),
              backgroundColor: Theme.of(scaffoldCtx).colorScheme.secondaryContainer,
              foregroundColor: Theme.of(scaffoldCtx).colorScheme.onSecondaryContainer,
              child: const Icon(Icons.add, size: 24),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildListView(AsyncValue<List<Log>> logsAsync) {
    return logsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error: $e')),
      data: (logs) {
        if (logs.isEmpty) {
          return const Center(
            child: Text('No films logged yet.\nTap + to get started.',
                textAlign: TextAlign.center),
          );
        }
        final entries = _logListEntries(logs);
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(logsProvider),
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 58, 12, 110),
            itemCount: entries.length,
            itemBuilder: (_, i) {
              final entry = entries[i];
              if (entry.isHeader) {
                return _LogListDateHeader(
                  day: entry.day!,
                  top: i == 0 ? 0 : 16,
                );
              }
              final log = entry.log!;
              return _LogCard(log: log, onTap: () => _openLog(log));
            },
          ),
        );
      },
    );
  }

  Widget _buildCalendarView(AsyncValue<List<Log>> logsAsync) {
    return Column(
      children: [
        const SizedBox(height: 50),
        _ViewSwitcher(
          value: _view,
          onChanged: (v) => setState(() => _view = v),
        ),
        _HeaderBar(
          label: _headerText,
          onPrev: _stepBack,
          onNext: _stepForward,
        ),
        Expanded(
          child: logsAsync.when(
            loading: () =>
                const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
            data: (logs) => _buildCurrentView(logs),
          ),
        ),
      ],
    );
  }

  Widget _buildCurrentView(List<Log> logs) {
    final byDay = _byDay(logs);
    // Sort descending for the list sections
    final sorted = [...logs]..sort((a, b) {
        final at = a.watchedAt, bt = b.watchedAt;
        if (at == null && bt == null) return 0;
        if (at == null) return 1;
        if (bt == null) return -1;
        return bt.compareTo(at);
      });
    switch (_view) {
      case _CalendarView.year:
        final yearLogs = sorted
            .where((l) => l.watchedAt?.year == _focus.year)
            .toList();
        return _YearView(
          year: _focus.year,
          byDay: byDay,
          logs: yearLogs,
          onMonthTap: _onMonthTap,
          onLogTap: _openLog,
          onRefresh: () async => ref.invalidate(logsProvider),
        );
      case _CalendarView.month:
        final monthLogs = sorted.where((l) {
          final dt = l.watchedAt;
          return dt != null &&
              dt.year == _focus.year &&
              dt.month == _focus.month;
        }).toList();
        return _MonthView(
          monthStart: _focus,
          byDay: byDay,
          logs: monthLogs,
          onDayTap: _onDayTap,
          onLogTap: _openLog,
          onRefresh: () async => ref.invalidate(logsProvider),
        );
    }
  }
}

// ---------------- Reusable bits ----------------

class _ViewSwitcher extends StatelessWidget {
  const _ViewSwitcher({required this.value, required this.onChanged});
  final _CalendarView value;
  final ValueChanged<_CalendarView> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: SegmentedButton<_CalendarView>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(value: _CalendarView.year, label: Text('Year')),
          ButtonSegment(value: _CalendarView.month, label: Text('Month')),
        ],
        selected: {value},
        onSelectionChanged: (s) => onChanged(s.first),
      ),
    );
  }
}

class _HeaderBar extends StatelessWidget {
  const _HeaderBar({
    required this.label,
    required this.onPrev,
    required this.onNext,
  });
  final String label;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          IconButton(onPressed: onPrev, icon: const Icon(Icons.chevron_left)),
          Expanded(
            child: Center(
              child: Text(
                label,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ),
          IconButton(onPressed: onNext, icon: const Icon(Icons.chevron_right)),
        ],
      ),
    );
  }
}

class _LocationsTab extends ConsumerWidget {
  const _LocationsTab({this.topPadding = 0});
  final double topPadding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locationsAsync = ref.watch(locationsProvider);

    return locationsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error: $e')),
      data: (locations) {
        if (locations.isEmpty) {
          return const Center(
            child: Text(
              'No locations saved yet.\nAdd one when logging a film.',
              textAlign: TextAlign.center,
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: () async => ref.invalidate(locationsProvider),
          child: ListView.separated(
            padding: EdgeInsets.only(top: topPadding, bottom: 8),
            itemCount: locations.length,
            separatorBuilder: (_, __) => const Divider(height: 1, indent: 16, endIndent: 16),
            itemBuilder: (_, i) {
              final l = locations[i];
              return ListTile(
                leading: Icon(switch (l.type) {
                  LocationType.cinema => Icons.movie_outlined,
                  LocationType.residential => Icons.home_outlined,
                  _ => Icons.place_outlined,
                }),
                title: Text(l.name,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: l.type != null
                    ? Text(l.type!.label.toUpperCase(),
                        style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 1.2))
                    : null,
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => LocationDetailScreen(location: l),
                    ),
                  );
                  ref.invalidate(locationsProvider);
                },
              );
            },
          ),
        );
      },
    );
  }
}

class _CompanionsTab extends ConsumerWidget {
  const _CompanionsTab({this.topPadding = 0});
  final double topPadding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final companionsAsync = ref.watch(companionsProvider);
    final counts = ref.watch(companionCountsProvider).value ?? {};

    return companionsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error: $e')),
      data: (companions) {
        if (companions.isEmpty) {
          return const Center(
            child: Text(
              'No companions yet.\nAdd one when logging a film.',
              textAlign: TextAlign.center,
            ),
          );
        }
        return RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(companionsProvider);
            ref.invalidate(companionCountsProvider);
          },
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(16, topPadding + 8, 16, 80),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: MediaQuery.of(context).size.height,
              ),
              child: Wrap(
                spacing: 16,
                runSpacing: 24,
                alignment: WrapAlignment.spaceEvenly,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final c in companions)
                    _CompanionCircle(
                      companion: c,
                      filmCount: counts[c.id] ?? 0,
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                CompanionDetailScreen(companion: c),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ── companion circle ─────────────────────────────────────────────────────────

class _CompanionCircle extends StatelessWidget {
  const _CompanionCircle({
    required this.companion,
    required this.filmCount,
    required this.onTap,
  });
  final Companion companion;
  final int filmCount;
  final VoidCallback onTap;

  /// Radius grows with √count: 50 (0 films) → 80 (25+ films).
  double get _radius => (50 + (filmCount == 0 ? 0 : (filmCount * 4.8).clamp(0, 30))).toDouble();

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = _radius;
    final diameter = r * 2;

    // First word of name (keeps it readable inside small circles)
    final firstName = companion.name.split(' ').first;

    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: diameter,
        height: diameter,
        child: Material(
          shape: const CircleBorder(),
          color: cs.primaryContainer,
          clipBehavior: Clip.antiAlias,
          elevation: 2,
          child: InkWell(
            onTap: onTap,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      firstName,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: (r * 0.38).clamp(14, 22),
                        fontWeight: FontWeight.w700,
                        color: cs.onPrimaryContainer,
                        height: 1.1,
                      ),
                    ),
                    if (filmCount > 0) ...[
                      const SizedBox(height: 4),
                      Text(
                        '$filmCount',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: (r * 0.22).clamp(12, 16),
                          fontWeight: FontWeight.w700,
                          color: cs.onPrimaryContainer.withValues(alpha: 0.6),
                          height: 1.0,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── floating overlay button ──────────────────────────────────────────────────

class _FloatButton extends StatelessWidget {
  const _FloatButton({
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

class _AddLogBar extends StatelessWidget {
  const _AddLogBar({
    required this.onImport,
    required this.onManual,
  });
  final VoidCallback onImport;
  final VoidCallback onManual;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Large centre button — import screenshot
            SizedBox(
              width: 72,
              height: 72,
              child: FloatingActionButton.large(
                heroTag: 'import',
                onPressed: onImport,
                elevation: 6,
                shape: const CircleBorder(),
                backgroundColor: colors.primary,
                foregroundColor: colors.onPrimary,
                child: const Icon(Icons.add_a_photo_outlined, size: 30),
              ),
            ),
            // Small right button — log manually (+ icon)
            Positioned(
              right: 0,
              child: SizedBox(
                width: 48,
                height: 48,
                child: FloatingActionButton(
                  heroTag: 'manual',
                  onPressed: onManual,
                  elevation: 4,
                  shape: const CircleBorder(),
                  backgroundColor: colors.secondaryContainer,
                  foregroundColor: colors.onSecondaryContainer,
                  child: const Icon(Icons.add, size: 24),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------- Year view ----------------

class _YearView extends StatelessWidget {
  const _YearView({
    required this.year,
    required this.byDay,
    required this.logs,
    required this.onMonthTap,
    required this.onLogTap,
    required this.onRefresh,
  });
  final int year;
  final Map<DateTime, List<Log>> byDay;
  final List<Log> logs;
  final ValueChanged<DateTime> onMonthTap;
  final ValueChanged<Log> onLogTap;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final entries = _logListEntries(logs);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              childAspectRatio: 1.0,
            ),
            itemCount: 12,
            itemBuilder: (context, i) {
              final month = DateTime(year, i + 1, 1);
              return _MiniMonth(
                month: month,
                byDay: byDay,
                onTap: () => onMonthTap(month),
              );
            },
          ),
        ),
        if (logs.isNotEmpty) const Divider(height: 1),
        Expanded(
          child: RefreshIndicator(
            onRefresh: onRefresh,
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 110),
              itemCount: entries.isEmpty ? 1 : entries.length,
              itemBuilder: (_, i) {
                if (entries.isEmpty) return const SizedBox.shrink();
                final entry = entries[i];
                if (entry.isHeader) {
                  return _LogListDateHeader(
                    day: entry.day!,
                    top: i == 0 ? 12 : 16,
                    horizontal: 16,
                  );
                }
                final log = entry.log!;
                return _LogRow(log: log, onTap: () => onLogTap(log));
              },
            ),
          ),
        ),
      ],
    );
  }
}

class _MiniMonth extends StatelessWidget {
  const _MiniMonth({
    required this.month,
    required this.byDay,
    required this.onTap,
  });
  final DateTime month;
  final Map<DateTime, List<Log>> byDay;
  final VoidCallback onTap;

  List<Log> _monthLogs() {
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final result = <Log>[];
    for (var d = 1; d <= daysInMonth; d++) {
      result.addAll(byDay[DateTime(month.year, month.month, d)] ?? []);
    }
    return result;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final logs = _monthLogs();
    final count = logs.length;

    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Poster grid (or surface colour when no logs)
            if (logs.isNotEmpty)
              _PosterGrid(
                logs: logs,
                placeholder: colors.surfaceContainerHighest,
              )
            else
              Container(color: colors.surfaceContainerHighest),
            // Gradient scrim so text is always readable
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: logs.isNotEmpty ? 0.72 : 0.4),
                  ],
                  stops: const [0.4, 1.0],
                ),
              ),
            ),
            // Month name + count at bottom
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Text(
                        DateFormat('MMM').format(month).toUpperCase(),
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.5,
                        ),
                      ),
                    ),
                    if (count > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: colors.primary,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$count',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------- Month view ----------------

class _MonthView extends StatelessWidget {
  const _MonthView({
    required this.monthStart,
    required this.byDay,
    required this.logs,
    required this.onDayTap,
    required this.onLogTap,
    required this.onRefresh,
  });

  final DateTime monthStart;
  final Map<DateTime, List<Log>> byDay;
  final List<Log> logs;
  final void Function(DateTime, List<Log>) onDayTap;
  final ValueChanged<Log> onLogTap;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final days = _buildMonthGrid(monthStart);
    final colors = Theme.of(context).colorScheme;
    final entries = _logListEntries(logs);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: const ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN']
                .map((d) => Expanded(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(d,
                              style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.2)),
                        ),
                      ),
                    ))
                .toList(),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              childAspectRatio: 1.0,
            ),
            itemCount: days.length,
            itemBuilder: (_, i) {
              final d = days[i];
              if (d == null) return const SizedBox.shrink();
              final key = DateTime(d.year, d.month, d.day);
              final list = byDay[key] ?? const <Log>[];
              final isToday = _isSameDay(d, DateTime.now());
              final hasLogs = list.isNotEmpty;

              return GestureDetector(
                onTap: () => onDayTap(d, list),
                child: Container(
                  margin: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    border: isToday
                        ? Border.all(color: colors.primary, width: 1.5)
                        : null,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (hasLogs)
                        _PosterGrid(
                          logs: list,
                          placeholder: colors.surfaceContainerHighest,
                        )
                      else
                        Container(
                          color: colors.surfaceContainerHighest
                              .withValues(alpha: 0.3),
                        ),
                      if (hasLogs) Container(color: Colors.black26),
                      Positioned(
                        top: 2,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: Text(
                            '${d.day}',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: hasLogs ? Colors.white : colors.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        if (logs.isNotEmpty) const Divider(height: 1),
        Expanded(
          child: RefreshIndicator(
            onRefresh: onRefresh,
            child: ListView.builder(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.only(bottom: 110),
              itemCount: entries.isEmpty ? 1 : entries.length,
              itemBuilder: (_, i) {
                if (entries.isEmpty) return const SizedBox.shrink();
                final entry = entries[i];
                if (entry.isHeader) {
                  return _LogListDateHeader(
                    day: entry.day!,
                    top: i == 0 ? 12 : 16,
                    horizontal: 16,
                  );
                }
                final log = entry.log!;
                return _LogRow(log: log, onTap: () => onLogTap(log));
              },
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------- Day logs bottom sheet ----------------

class _DayLogsSheet extends StatelessWidget {
  const _DayLogsSheet({
    required this.day,
    required this.logs,
    required this.onLogTap,
  });
  final DateTime day;
  final List<Log> logs;
  final ValueChanged<Log> onLogTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DraggableScrollableSheet(
      initialChildSize: 0.45,
      minChildSize: 0.25,
      maxChildSize: 0.85,
      expand: false,
      builder: (_, ctrl) => Column(
        children: [
          const SizedBox(height: 12),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.3),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            child: Text(
              DateFormat('EEE d MMM').format(day).toUpperCase(),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: 1.5,
              ),
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: ListView.separated(
              controller: ctrl,
              itemCount: logs.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) => _LogRow(
                log: logs[i],
                onTap: () {
                  Navigator.pop(context);
                  onLogTap(logs[i]);
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------- Log list entries ----------------

class _LogListEntry {
  const _LogListEntry._({this.day, this.log});
  const _LogListEntry.header(DateTime day) : this._(day: day);
  const _LogListEntry.log(Log log) : this._(log: log);

  final DateTime? day;
  final Log? log;

  bool get isHeader => day != null;
}

class _LogListDateHeader extends StatelessWidget {
  const _LogListDateHeader({
    required this.day,
    this.top = 16,
    this.horizontal = 4,
  });
  final DateTime day;
  final double top;
  final double horizontal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(horizontal, top, horizontal, 4),
      child: Text(
        DateFormat('EEE d MMM yyyy').format(day).toUpperCase(),
        style: theme.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w800,
          letterSpacing: 1.5,
        ),
      ),
    );
  }
}

// ---------------- Log card ----------------

class _LogCard extends ConsumerWidget {
  const _LogCard({required this.log, required this.onTap});
  final Log log;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final locations = ref.watch(locationsProvider).value ?? const [];
    final locationName = log.locationId == null
        ? null
        : locations
            .where((l) => l.id == log.locationId)
            .firstOrNull
            ?.name;
    final dt = log.watchedAt;
    final timeStr = dt == null ? null : DateFormat('HH:mm').format(dt);
    final poster = log.posterPath == null
        ? null
        : 'https://image.tmdb.org/t/p/w154${log.posterPath}';

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Poster — fixed width, stretches to match content height
              SizedBox(
                width: 95,
                child: poster == null
                    ? Container(
                        color: colors.surfaceContainerHighest,
                        child: Icon(Icons.movie_outlined,
                            size: 36,
                            color: colors.onSurfaceVariant),
                      )
                    : Image.network(
                        poster,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                          color: colors.surfaceContainerHighest,
                          child: Icon(Icons.movie_outlined,
                              size: 36,
                              color: colors.onSurfaceVariant),
                        ),
                      ),
              ),
              // Details
              Expanded(
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        log.title.isEmpty ? '(untitled)' : log.title,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (log.releaseYear != null) ...[
                        const SizedBox(height: 2),
                        Text('${log.releaseYear}',
                            style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.5)),
                      ],
                      if (timeStr != null) ...[
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(Icons.schedule_outlined,
                                size: 12, color: colors.onSurfaceVariant),
                            const SizedBox(width: 4),
                            Text(timeStr,
                                style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.8)),
                          ],
                        ),
                      ],
                      if (locationName != null) ...[
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            Icon(Icons.place_outlined,
                                size: 12, color: colors.onSurfaceVariant),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(locationName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                      fontWeight: FontWeight.w600)),
                            ),
                          ],
                        ),
                      ],
                      if (log.house?.isNotEmpty == true ||
                          log.mySeat?.isNotEmpty == true) ...[
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            if (log.house?.isNotEmpty == true) ...[
                              Icon(Icons.meeting_room_outlined,
                                  size: 12, color: colors.onSurfaceVariant),
                              const SizedBox(width: 4),
                              Text(log.house!,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.5)),
                              const SizedBox(width: 10),
                            ],
                            if (log.mySeat?.isNotEmpty == true) ...[
                              Icon(Icons.event_seat_outlined,
                                  size: 12, color: colors.onSurfaceVariant),
                              const SizedBox(width: 4),
                              Text(log.mySeat!,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.5)),
                            ],
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              // Rating badge
              if (log.rating != null)
                Padding(
                  padding: const EdgeInsets.only(right: 14),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.star_rounded,
                            color: colors.primary, size: 20),
                        Text(
                          log.rating!.toStringAsFixed(1),
                          style: theme.textTheme.labelLarge?.copyWith(
                              color: colors.primary,
                              fontWeight: FontWeight.w700),
                        ),
                      ],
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

// ---------------- Log row tile ----------------

class _LogRow extends StatelessWidget {
  const _LogRow({required this.log, required this.onTap});
  final Log log;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dt = log.watchedAt;
    final timeStr = dt == null ? '—' : DateFormat('HH:mm').format(dt);
    final poster = log.posterPath == null
        ? null
        : 'https://image.tmdb.org/t/p/w154${log.posterPath}';

    return ListTile(
      onTap: onTap,
      leading: SizedBox(
        width: 44,
        height: 64,
        child: poster == null
            ? const Icon(Icons.local_movies_outlined, size: 36)
            : ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Image.network(
                  poster,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      const Icon(Icons.local_movies_outlined),
                ),
              ),
      ),
      title: Text(
        log.title.isEmpty ? '(untitled)' : log.title,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        [
          timeStr,
          if (log.mySeat?.isNotEmpty == true) 'Seat ${log.mySeat}',
        ].join(' · ').toUpperCase(),
        style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600, letterSpacing: 0.8),
      ),
      trailing: log.rating == null
          ? null
          : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.star, color: Colors.amber, size: 18),
                Text(log.rating!.toStringAsFixed(1)),
              ],
            ),
    );
  }
}

// ---------------- Poster grid ----------------

/// Smallest NxN grid size that can hold [count] posters.
/// 1 → 1, 2-4 → 2, 5-9 → 3, 10+ → 4.
int _posterGridSize(int count) {
  if (count <= 1) return 1;
  if (count <= 4) return 2;
  if (count <= 9) return 3;
  return 4;
}

/// Fills a square with a grid of [logs] poster thumbnails.
/// 1 film → single full-bleed poster.
/// 2-4 films → 2×2 grid (empty slots show [placeholder]).
/// 5-9 films → 3×3, etc.
class _PosterGrid extends StatelessWidget {
  const _PosterGrid({required this.logs, required this.placeholder});
  final List<Log> logs;
  final Color placeholder;

  @override
  Widget build(BuildContext context) {
    final gridSize = _posterGridSize(logs.length);
    final slots = gridSize * gridSize;
    final urls = logs
        .take(slots)
        .map((l) => l.posterPath == null
            ? null
            : 'https://image.tmdb.org/t/p/w92${l.posterPath}')
        .toList();

    Widget cell(int i) {
      final url = i < urls.length ? urls[i] : null;
      return url == null
          ? Container(color: placeholder)
          : Image.network(
              url,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(color: placeholder),
            );
    }

    if (gridSize == 1) return cell(0);

    return GridView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: gridSize,
        mainAxisSpacing: 1,
        crossAxisSpacing: 1,
      ),
      itemCount: slots,
      itemBuilder: (_, i) => cell(i),
    );
  }
}

// ---------------- Shared helpers ----------------

List<_LogListEntry> _logListEntries(List<Log> logs) {
  final entries = <_LogListEntry>[];
  DateTime? lastDay;
  for (final log in logs) {
    final dt = log.watchedAt;
    final day = dt == null ? null : DateTime(dt.year, dt.month, dt.day);
    if (day != null && day != lastDay) {
      entries.add(_LogListEntry.header(day));
      lastDay = day;
    }
    entries.add(_LogListEntry.log(log));
  }
  return entries;
}

List<DateTime?> _buildMonthGrid(DateTime month) {
  final first = DateTime(month.year, month.month, 1);
  final leading = first.weekday - 1;
  final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
  final cells = <DateTime?>[];
  for (var i = 0; i < leading; i++) {
    cells.add(null);
  }
  for (var d = 1; d <= daysInMonth; d++) {
    cells.add(DateTime(month.year, month.month, d));
  }
  final rows = (cells.length + 6) ~/ 7;
  while (cells.length < rows * 7) {
    cells.add(null);
  }
  return cells;
}

bool _isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
