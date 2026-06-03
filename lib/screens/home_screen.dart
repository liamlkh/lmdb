import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gradient_blur/gradient_blur.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/companion.dart';
import '../models/location.dart';
import '../models/log.dart';
import '../models/ocr_data.dart';
import '../providers/auth_provider.dart';
import '../providers/companions_provider.dart';
import '../providers/locations_provider.dart';
import '../providers/logs_provider.dart';
import '../services/ocr_service.dart';
import '../utils/scroll_insets.dart';
import '../utils/watched_when.dart';
import '../widgets/edit_location_dialog.dart';
import '../widgets/expandable_floating_search.dart';
import '../widgets/frosted_circle_button.dart';
import '../widgets/half_star_rating.dart';
import '../widgets/list_search_field.dart';
import '../widgets/log_list_tile.dart';
import '../widgets/locations_map_view.dart';
import 'companion_detail_screen.dart';
import 'location_detail_screen.dart';
import 'log_detail_screen.dart';
import 'log_screen.dart';

String _formatHomeDateHeader(DateTime day) =>
    DateFormat('d MMM yyyy, EEE').format(day).toUpperCase();

const _homeHeaderInset = 58.0;

double _locationsMapPanelHeight(BuildContext context) =>
    (MediaQuery.sizeOf(context).height * 0.34).clamp(220.0, 300.0);

bool _matchesNameSearch(String name, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  return name.toLowerCase().contains(q);
}

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

enum _CalendarView { year, month }

class _LogFilterCriteria {
  const _LogFilterCriteria({
    this.from,
    this.to,
    this.house,
    this.seat,
    this.locationType,
    this.locationId,
    this.releaseYearFrom,
    this.releaseYearTo,
    this.minRating,
    this.maxRating,
    this.soloOnly = false,
    this.companionId,
  });

  final DateTime? from;
  final DateTime? to;
  final String? house;
  final String? seat;
  final LocationType? locationType;
  final String? locationId;
  final int? releaseYearFrom;
  final int? releaseYearTo;
  final double? minRating;
  final double? maxRating;
  final bool soloOnly;
  final String? companionId;

  bool get isActive =>
      from != null ||
      to != null ||
      house != null ||
      seat != null ||
      locationType != null ||
      locationId != null ||
      releaseYearFrom != null ||
      releaseYearTo != null ||
      minRating != null ||
      maxRating != null ||
      soloOnly ||
      companionId != null;
}

enum _LogSortOption {
  watchedDesc('MOST RECENT'),
  watchedAsc('LEAST RECENT'),
  ratingDesc('HIGHEST RATED'),
  ratingAsc('LOWEST RATED'),
  titleAsc('TITLE A–Z'),
  titleDesc('TITLE Z–A');

  const _LogSortOption(this.label);

  final String label;

  bool get groupsByDate => switch (this) {
        watchedDesc || watchedAsc => true,
        _ => false,
      };
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _picker = ImagePicker();
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _logsScrollController = ScrollController();
  final _locationsScrollController = ScrollController();
  final _companionsScrollController = ScrollController();
  final _logSearchCtrl = TextEditingController();
  final _locationSearchCtrl = TextEditingController();
  final _companionSearchCtrl = TextEditingController();
  final _logSearchFocus = FocusNode();
  final _locationSearchFocus = FocusNode();
  final _companionSearchFocus = FocusNode();
  bool _logsSearchExpanded = false;
  bool _locationsSearchExpanded = false;
  bool _companionsSearchExpanded = false;

  bool _galleryImportInFlight = false;
  int _tab = 0;

  // Logs tab: false = card list (default), true = calendar
  bool _showCalendar = false;

  _CalendarView _view = _CalendarView.month;
  late DateTime _focus;

  _LogFilterCriteria _filters = const _LogFilterCriteria();
  _LogSortOption _logSort = _LogSortOption.watchedDesc;
  Map<String, Set<String>> _companionIdsByLog = {};
  bool _companionIndexReady = false;
  _LocationSortOption _locationSort = _LocationSortOption.lastVisitDesc;
  _LocationTypeFilterOption _locationTypeFilter = _LocationTypeFilterOption.all;

  bool get _hasActiveFilters => _filters.isActive;
  bool get _hasActiveLocationTypeFilter =>
      _locationTypeFilter != _LocationTypeFilterOption.all;

  Future<void> _ensureCompanionIndex({bool reload = false}) async {
    if (_companionIndexReady && !reload) return;
    final rows = await Supabase.instance.client
        .from('log_companions')
        .select('log_id, companion_id');
    final map = <String, Set<String>>{};
    for (final row in rows as List) {
      final logId = row['log_id'] as String?;
      final companionId = row['companion_id'] as String?;
      if (logId == null || companionId == null) continue;
      map.putIfAbsent(logId, () => {}).add(companionId);
    }
    if (mounted) {
      setState(() {
        _companionIdsByLog = map;
        _companionIndexReady = true;
      });
    }
  }

  List<Log> _applyLogFilters(List<Log> logs) {
    final titleQ = _logSearchCtrl.text.trim();
    final hasTitleFilter = titleQ.isNotEmpty;
    if (!_hasActiveFilters && !hasTitleFilter) return logs;
    final f = _filters;
    return logs.where((l) {
      if (hasTitleFilter &&
          !l.title.toLowerCase().contains(titleQ.toLowerCase())) {
        return false;
      }
      final day = l.watchedDate;
      if (f.from != null || f.to != null) {
        if (day == null) return false;
        final dayOnly = DateTime(day.year, day.month, day.day);
        if (f.from != null) {
          final from = DateTime(f.from!.year, f.from!.month, f.from!.day);
          if (dayOnly.isBefore(from)) return false;
        }
        if (f.to != null) {
          final to = DateTime(f.to!.year, f.to!.month, f.to!.day);
          if (dayOnly.isAfter(to)) return false;
        }
      }
      if (f.locationType != null) {
        final allLocs = ref.read(locationsProvider).value ?? const [];
        final loc = allLocs.where((loc) => loc.id == l.locationId).firstOrNull;
        if (loc?.type != f.locationType) return false;
      }
      if (f.locationId != null && l.locationId != f.locationId) return false;
      if (f.house != null && l.house != f.house) return false;
      if (f.seat != null && l.mySeat != f.seat) return false;
      if (f.releaseYearFrom != null || f.releaseYearTo != null) {
        if (l.releaseYear == null) return false;
        if (f.releaseYearFrom != null &&
            l.releaseYear! < f.releaseYearFrom!) {
          return false;
        }
        if (f.releaseYearTo != null && l.releaseYear! > f.releaseYearTo!) {
          return false;
        }
      }
      if (f.minRating != null || f.maxRating != null) {
        if (l.rating == null) return false;
        if (f.minRating != null && l.rating! < f.minRating!) return false;
        if (f.maxRating != null && l.rating! > f.maxRating!) return false;
      }
      if (f.soloOnly) {
        if (l.id != null && (_companionIdsByLog[l.id]?.isNotEmpty ?? false)) {
          return false;
        }
      } else if (f.companionId != null) {
        if (l.id == null) return false;
        if (!(_companionIdsByLog[l.id]?.contains(f.companionId) ?? false)) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  List<Log> _sortLogs(List<Log> logs) {
    final sorted = [...logs];
    switch (_logSort) {
      case _LogSortOption.watchedDesc:
        sorted.sort(compareLogsByWatched);
      case _LogSortOption.watchedAsc:
        sorted.sort((a, b) => compareLogsByWatched(b, a));
      case _LogSortOption.titleAsc:
        sorted.sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );
      case _LogSortOption.titleDesc:
        sorted.sort(
          (a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()),
        );
      case _LogSortOption.ratingDesc:
        sorted.sort((a, b) {
          final ar = a.rating;
          final br = b.rating;
          if (ar == null && br == null) return compareLogsByWatched(a, b);
          if (ar == null) return 1;
          if (br == null) return -1;
          final cmp = br.compareTo(ar);
          return cmp != 0 ? cmp : compareLogsByWatched(a, b);
        });
      case _LogSortOption.ratingAsc:
        sorted.sort((a, b) {
          final ar = a.rating;
          final br = b.rating;
          if (ar == null && br == null) return compareLogsByWatched(a, b);
          if (ar == null) return 1;
          if (br == null) return -1;
          final cmp = ar.compareTo(br);
          return cmp != 0 ? cmp : compareLogsByWatched(a, b);
        });
    }
    return sorted;
  }

  List<_LogListEntry> _buildLogListEntries(List<Log> logs) {
    final sorted = _sortLogs(logs);
    if (_logSort.groupsByDate) return _logListEntries(sorted);
    return sorted.map(_LogListEntry.log).toList();
  }

  Future<void> _showLogSortMenu(BuildContext anchorContext) async {
    final box = anchorContext.findRenderObject() as RenderBox?;
    if (box == null || !mounted) return;
    final position = box.localToGlobal(Offset.zero);
    final selected = await showMenu<_LogSortOption>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy + box.size.height + 4,
        position.dx + box.size.width,
        position.dy + box.size.height + 4,
      ),
      items: [
        for (final option in _LogSortOption.values)
          PopupMenuItem(
            value: option,
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: _logSort == option
                      ? Icon(Icons.check,
                          size: 18,
                          color: Theme.of(context).colorScheme.primary)
                      : null,
                ),
                Expanded(
                  child: Text(
                    option.label,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    if (selected != null && selected != _logSort && mounted) {
      setState(() => _logSort = selected);
      _scrollListToTop(_logsScrollController);
    }
  }

  Future<void> _showLogFilterSheet() async {
    await Future.wait([
      _ensureCompanionIndex(reload: true),
      ref.read(companionsProvider.future),
    ]);
    if (!mounted) return;
    final logs = ref.read(logsProvider).value ?? [];
    final locations = ref.read(locationsProvider).value ?? [];
    final companions = ref.read(companionsProvider).value ?? [];
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: _LogFilterSheet(
          logs: logs,
          locations: locations,
          companions: companions,
          companionIdsByLog: _companionIdsByLog,
          initial: _filters,
          onApply: (criteria) {
            setState(() => _filters = criteria);
            if (criteria.soloOnly || criteria.companionId != null) {
              _ensureCompanionIndex();
            }
          },
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _focus = DateTime(now.year, now.month, 1);
    if (_filters.soloOnly || _filters.companionId != null) {
      _ensureCompanionIndex();
    }
    _logSearchFocus.addListener(() {
      if (!_logSearchFocus.hasFocus && _logsSearchExpanded) {
        setState(() => _logsSearchExpanded = false);
      }
    });
    _locationSearchFocus.addListener(() {
      if (!_locationSearchFocus.hasFocus && _locationsSearchExpanded) {
        setState(() => _locationsSearchExpanded = false);
      }
    });
    _companionSearchFocus.addListener(() {
      if (!_companionSearchFocus.hasFocus && _companionsSearchExpanded) {
        setState(() => _companionsSearchExpanded = false);
      }
    });
  }

  @override
  void dispose() {
    _logsScrollController.dispose();
    _locationsScrollController.dispose();
    _companionsScrollController.dispose();
    _logSearchCtrl.dispose();
    _locationSearchCtrl.dispose();
    _companionSearchCtrl.dispose();
    _logSearchFocus.dispose();
    _locationSearchFocus.dispose();
    _companionSearchFocus.dispose();
    super.dispose();
  }

  void _expandLogSearch() {
    setState(() => _logsSearchExpanded = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _logSearchFocus.requestFocus();
    });
  }

  void _collapseLogSearch() {
    setState(() => _logsSearchExpanded = false);
    _logSearchFocus.unfocus();
  }

  void _onLogSearchChanged(String _) {
    _scrollListToTop(_logsScrollController);
  }

  void _clearLogSearch() {
    _logSearchCtrl.clear();
    _scrollListToTop(_logsScrollController);
  }

  void _expandLocationSearch() {
    setState(() => _locationsSearchExpanded = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _locationSearchFocus.requestFocus();
    });
  }

  void _collapseLocationSearch() {
    setState(() => _locationsSearchExpanded = false);
    _locationSearchFocus.unfocus();
  }

  void _expandCompanionSearch() {
    setState(() => _companionsSearchExpanded = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _companionSearchFocus.requestFocus();
    });
  }

  void _collapseCompanionSearch() {
    setState(() => _companionsSearchExpanded = false);
    _companionSearchFocus.unfocus();
  }

  void _onLocationSearchChanged(String _) {
    setState(() {});
    _scrollListToTop(_locationsScrollController);
  }

  void _clearLocationSearch() {
    setState(_locationSearchCtrl.clear);
    _scrollListToTop(_locationsScrollController);
  }

  void _onCompanionSearchChanged(String _) {
    setState(() {});
    _scrollListToTop(_companionsScrollController);
  }

  void _clearCompanionSearch() {
    setState(_companionSearchCtrl.clear);
    _scrollListToTop(_companionsScrollController);
  }

  static const _scrollToTopMaxAttempts = 30;

  void _scrollListToTop(ScrollController controller) {
    void attempt(int tries) {
      if (!mounted) return;
      if (controller.hasClients) {
        final position = controller.position;
        if (position.pixels <= position.minScrollExtent) return;
        position.jumpTo(position.minScrollExtent);
        return;
      }
      if (tries >= _scrollToTopMaxAttempts) return;
      WidgetsBinding.instance.addPostFrameCallback((_) => attempt(tries + 1));
    }

    attempt(0);
  }

  void _openDrawer() => _scaffoldKey.currentState?.openDrawer();

  void _closeDrawer() => _scaffoldKey.currentState?.closeDrawer();

  void _onDrawerDestinationSelected(int index) {
    _closeDrawer();
    setState(() => _tab = index);
  }

  void _signOutFromDrawer() {
    _closeDrawer();
    ref.read(authNotifierProvider.notifier).signOut();
  }

  Map<DateTime, List<Log>> _byDay(List<Log> logs) {
    final map = <DateTime, List<Log>>{};
    for (final l in logs) {
      final day = l.watchedDate;
      if (day == null) continue;
      final key = DateTime(day.year, day.month, day.day);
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

  int _periodLogCount(List<Log> logs) {
    return logs.where((l) {
      final day = l.watchedDate;
      if (day == null) return false;
      return switch (_view) {
        _CalendarView.year => day.year == _focus.year,
        _CalendarView.month =>
          day.year == _focus.year && day.month == _focus.month,
      };
    }).length;
  }

  String _formatPeriodTotal(int count) =>
      count == 1 ? '1 log' : '$count logs';

  Future<void> _addManual() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const LogScreen()),
    );
    if (saved == true) {
      ref.invalidate(logsProvider);
      ref.invalidate(companionSeatsByLogProvider);
    }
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
      if (saved == true) {
        ref.invalidate(logsProvider);
        ref.invalidate(companionSeatsByLogProvider);
      }
    } finally {
      _galleryImportInFlight = false;
    }
  }


  Future<void> _addLocation() async {
    final result = await showModalBottomSheet<Location>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: const EditLocationDialog(),
      ),
    );
    if (result != null) ref.invalidate(locationsProvider);
  }

  Future<void> _showLocationSortMenu(BuildContext anchorContext) async {
    final box = anchorContext.findRenderObject() as RenderBox?;
    if (box == null || !mounted) return;
    final position = box.localToGlobal(Offset.zero);
    final selected = await showMenu<_LocationSortOption>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy + box.size.height + 4,
        position.dx + box.size.width,
        position.dy + box.size.height + 4,
      ),
      items: [
        for (final option in _LocationSortOption.values)
          PopupMenuItem(
            value: option,
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: _locationSort == option
                      ? Icon(Icons.check,
                          size: 18,
                          color: Theme.of(context).colorScheme.primary)
                      : null,
                ),
                Expanded(
                  child: Text(
                    option.label,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    if (selected != null && selected != _locationSort && mounted) {
      setState(() => _locationSort = selected);
      _scrollListToTop(_locationsScrollController);
    }
  }

  Future<void> _showLocationTypeFilterMenu(BuildContext anchorContext) async {
    final box = anchorContext.findRenderObject() as RenderBox?;
    if (box == null || !mounted) return;
    final position = box.localToGlobal(Offset.zero);
    final selected = await showMenu<_LocationTypeFilterOption>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy + box.size.height + 4,
        position.dx + box.size.width,
        position.dy + box.size.height + 4,
      ),
      items: [
        for (final option in _LocationTypeFilterOption.values)
          PopupMenuItem(
            value: option,
            child: Row(
              children: [
                SizedBox(
                  width: 24,
                  child: _locationTypeFilter == option
                      ? Icon(Icons.check,
                          size: 18,
                          color: Theme.of(context).colorScheme.primary)
                      : null,
                ),
                if (option != _LocationTypeFilterOption.all) ...[
                  Icon(option.icon, size: 18),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Text(
                    option.label,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    if (selected != null && mounted) {
      setState(() => _locationTypeFilter = selected);
    }
  }

  Future<void> _addCompanionQuick() async {
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: const _AddCompanionSheet(),
      ),
    );
    if (created != true || !mounted) return;
    ref.invalidate(companionCountsProvider);
    ref.invalidate(companionSeatsByLogProvider);
  }

  Future<void> _openLog(Log l) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => LogDetailScreen(
          logId: l.id!,
          posterPath: l.posterPath,
        ),
      ),
    );
    ref.invalidate(logsProvider);
    ref.invalidate(companionSeatsByLogProvider);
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
    return Scaffold(
      key: _scaffoldKey,
      appBar: null,
      drawer: NavigationDrawer(
        selectedIndex: _tab,
        onDestinationSelected: _onDrawerDestinationSelected,
        footer: SafeArea(
          top: false,
          child: ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
            leading: const Icon(Icons.logout, size: 20),
            title: const Text(
              'SIGN OUT',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
              ),
            ),
            onTap: _signOutFromDrawer,
          ),
        ),
        children: const [
          NavigationDrawerDestination(
            icon: Icon(Icons.movie_outlined, size: 22),
            selectedIcon: Icon(Icons.movie, size: 22),
            label: Text(
              'LOGS',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
              ),
            ),
          ),
          NavigationDrawerDestination(
            icon: Icon(Icons.place_outlined, size: 22),
            selectedIcon: Icon(Icons.place, size: 22),
            label: Text(
              'LOCATIONS',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
              ),
            ),
          ),
          NavigationDrawerDestination(
            icon: Icon(Icons.people_outline, size: 22),
            selectedIcon: Icon(Icons.people, size: 22),
            label: Text(
              'COMPANIONS',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
              ),
            ),
          ),
        ],
      ),
      body: Builder(
        builder: (ctx) => switch (_tab) {
          1 => _buildLocationsTab(ctx),
          2 => _buildCompanionsTab(ctx),
          _ => Consumer(
            builder: (_, ref, __) =>
                _buildLogsTab(ref.watch(logsProvider), ctx),
          ),
        },
      ),
    );
  }

  Widget _buildLogsTab(AsyncValue<List<Log>> logsAsync, BuildContext scaffoldCtx) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: _showCalendar
              ? _buildCalendarView(logsAsync, scaffoldCtx)
              : _buildListView(logsAsync, scaffoldCtx),
        ),
        // Blur + fade gradient under the status bar / buttons
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _TopBlurGradient(
            height: MediaQuery.of(scaffoldCtx).padding.top + _homeHeaderInset + 32,
          ),
        ),
        // Floating menu button — top left
        Positioned(
          top: MediaQuery.of(scaffoldCtx).padding.top + 8,
          left: 12,
          child: FrostedCircleButton(
            icon: Icons.menu,
            tooltip: 'Menu',
            onTap: _openDrawer,
          ),
        ),
        // Search, sort, filter, calendar — top right
        Positioned(
          top: MediaQuery.of(scaffoldCtx).padding.top + 8,
          left: 56,
          right: 12,
          child: LayoutBuilder(
            builder: (context, constraints) => Align(
              alignment: Alignment.centerRight,
              child: AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.centerRight,
                clipBehavior: Clip.none,
                child: _logsSearchExpanded
                    ? SizedBox(
                        width: constraints.maxWidth,
                        child: ExpandableFloatingSearchBar(
                          controller: _logSearchCtrl,
                          focusNode: _logSearchFocus,
                          hintText: 'Search logs',
                          blurBackground: false,
                          onChanged: _onLogSearchChanged,
                          onClose: _collapseLogSearch,
                          onClear: _clearLogSearch,
                        ),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ListenableBuilder(
                            listenable: _logSearchCtrl,
                            builder: (_, __) => FrostedCircleButton(
                              icon: Icons.search,
                              tooltip: 'Search logs',
                              active: _logSearchCtrl.text.isNotEmpty,
                              blurBackground: false,
                              onTap: _expandLogSearch,
                            ),
                          ),
                          if (!_showCalendar) ...[
                            const SizedBox(width: 8),
                            Builder(
                              builder: (sortCtx) => FrostedCircleButton(
                                icon: Icons.sort,
                                tooltip: 'Sort logs',
                                active:
                                    _logSort != _LogSortOption.watchedDesc,
                                blurBackground: false,
                                onTap: () => _showLogSortMenu(sortCtx),
                              ),
                            ),
                          ],
                          const SizedBox(width: 8),
                          FrostedCircleButton(
                            icon: _hasActiveFilters
                                ? Icons.filter_alt
                                : Icons.filter_list,
                            tooltip: 'Filter logs',
                            active: _hasActiveFilters,
                            blurBackground: false,
                            onTap: _showLogFilterSheet,
                          ),
                          const SizedBox(width: 8),
                          FrostedCircleButton(
                            icon: _showCalendar
                                ? Icons.list_rounded
                                : Icons.calendar_month_outlined,
                            tooltip: _showCalendar
                                ? 'List view'
                                : 'Calendar view',
                            blurBackground: false,
                            onTap: () =>
                                setState(() => _showCalendar = !_showCalendar),
                          ),
                        ],
                      ),
              ),
            ),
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
          child: SafeArea(
            top: false,
            bottom: false,
            child: _LocationsTab(
              mapHeaderPadding: _homeHeaderInset,
              scrollController: _locationsScrollController,
              sortField: _locationSort.field,
              sortDescending: _locationSort.descending,
              typeFilter: _locationTypeFilter,
              searchQuery: _locationSearchCtrl.text,
            ),
          ),
        ),
        Positioned(
          top: MediaQuery.of(scaffoldCtx).padding.top + 8,
          left: 12,
          child: FrostedCircleButton(
            icon: Icons.menu,
            tooltip: 'Menu',
            blurBackground: false,
            onTap: _openDrawer,
          ),
        ),
        Positioned(
          top: MediaQuery.of(scaffoldCtx).padding.top + 8,
          left: 56,
          right: 12,
          child: LayoutBuilder(
            builder: (context, constraints) => Align(
              alignment: Alignment.centerRight,
              child: AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.centerRight,
                clipBehavior: Clip.none,
                child: _locationsSearchExpanded
                    ? SizedBox(
                        width: constraints.maxWidth,
                        child: ExpandableFloatingSearchBar(
                          controller: _locationSearchCtrl,
                          focusNode: _locationSearchFocus,
                          hintText: 'Search locations',
                          blurBackground: false,
                          onChanged: _onLocationSearchChanged,
                          onClose: _collapseLocationSearch,
                          onClear: _clearLocationSearch,
                        ),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FrostedCircleButton(
                            icon: Icons.search,
                            tooltip: 'Search locations',
                            active: _locationSearchCtrl.text.isNotEmpty,
                            blurBackground: false,
                            onTap: _expandLocationSearch,
                          ),
                          const SizedBox(width: 8),
                          Builder(
                            builder: (sortCtx) => FrostedCircleButton(
                              icon: Icons.sort,
                              tooltip: 'Sort locations',
                              active: _locationSort !=
                                  _LocationSortOption.lastVisitDesc,
                              blurBackground: false,
                              onTap: () => _showLocationSortMenu(sortCtx),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Builder(
                            builder: (filterCtx) => FrostedCircleButton(
                              icon: _hasActiveLocationTypeFilter
                                  ? Icons.filter_alt
                                  : Icons.filter_list,
                              tooltip: 'Filter by type',
                              active: _hasActiveLocationTypeFilter,
                              blurBackground: false,
                              onTap: () =>
                                  _showLocationTypeFilterMenu(filterCtx),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
        // Add location FAB — bottom right
        Positioned(
          right: 20,
          bottom: MediaQuery.of(scaffoldCtx).padding.bottom + 20,
          child: FrostedCircleButton(
            icon: Icons.add,
            iconSize: 24,
            padding: 12,
            tooltip: 'Add location',
            blurBackground: false,
            onTap: _addLocation,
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
          child: _CompanionsTab(
            topPadding: MediaQuery.of(scaffoldCtx).padding.top + _homeHeaderInset,
            scrollController: _companionsScrollController,
            searchQuery: _companionSearchCtrl.text,
          ),
        ),
        // Blur + fade gradient under the status bar / buttons
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: _TopBlurGradient(
            height: MediaQuery.of(scaffoldCtx).padding.top + _homeHeaderInset + 32,
          ),
        ),
        Positioned(
          top: MediaQuery.of(scaffoldCtx).padding.top + 8,
          left: 12,
          child: FrostedCircleButton(
            icon: Icons.menu,
            tooltip: 'Menu',
            onTap: _openDrawer,
          ),
        ),
        Positioned(
          top: MediaQuery.of(scaffoldCtx).padding.top + 8,
          left: 56,
          right: 12,
          child: LayoutBuilder(
            builder: (context, constraints) => Align(
              alignment: Alignment.centerRight,
              child: AnimatedSize(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.centerRight,
                clipBehavior: Clip.none,
                child: _companionsSearchExpanded
                    ? SizedBox(
                        width: constraints.maxWidth,
                        child: ExpandableFloatingSearchBar(
                          controller: _companionSearchCtrl,
                          focusNode: _companionSearchFocus,
                          hintText: 'Search companions',
                          onChanged: _onCompanionSearchChanged,
                          onClose: _collapseCompanionSearch,
                          onClear: _clearCompanionSearch,
                        ),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FrostedCircleButton(
                            icon: Icons.search,
                            tooltip: 'Search companions',
                            active: _companionSearchCtrl.text.isNotEmpty,
                            onTap: _expandCompanionSearch,
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
        // Add companion FAB — bottom right
        Positioned(
          right: 20,
          bottom: MediaQuery.of(scaffoldCtx).padding.bottom + 20,
          child: FrostedCircleButton(
            icon: Icons.add,
            iconSize: 24,
            padding: 12,
            tooltip: 'Add companion',
            onTap: _addCompanionQuick,
          ),
        ),
      ],
    );
  }

  Map<String, String?> _companionSeatsLabelsByLogId(
    Map<String, List<String>> seatsByLog,
  ) {
    return {
      for (final e in seatsByLog.entries)
        e.key: e.value.isEmpty ? null : e.value.join(', '),
    };
  }

  Widget _buildListView(AsyncValue<List<Log>> logsAsync, BuildContext scaffoldCtx) {
    final topPad = MediaQuery.of(scaffoldCtx).padding.top + _homeHeaderInset;
    return logsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error: $e')),
      data: (logs) {
        if (logs.isEmpty) {
          return _HomeLogsEmptyState(
            message: 'No films logged yet.\nTap + to get started.',
            onRefresh: () async => ref.invalidate(logsProvider),
          );
        }
        return Consumer(
          builder: (_, ref, __) {
            final locationById = {
              for (final l
                  in ref.watch(locationsProvider).value ?? const <Location>[])
                l.id: l,
            };
            final seatsByLog =
                ref.watch(companionSeatsByLogProvider).value ?? const {};
            final companionSeatsLabels =
                _companionSeatsLabelsByLogId(seatsByLog);
            return ListenableBuilder(
              listenable: _logSearchCtrl,
              builder: (_, __) {
                final filtered = _applyLogFilters(logs);
                if (filtered.isEmpty) {
                  final message = _hasActiveFilters ||
                          _logSearchCtrl.text.trim().isNotEmpty
                      ? 'No films match these filters.'
                      : 'No films logged yet.\nTap + to get started.';
                  return _HomeLogsEmptyState(
                    message: message,
                    onRefresh: () async => ref.invalidate(logsProvider),
                  );
                }
                return _HomeLogsListView(
                  entries: _buildLogListEntries(filtered),
                  locationById: locationById,
                  companionSeatsLabelsByLogId: companionSeatsLabels,
                  scrollController: _logsScrollController,
                  topPadding: topPad,
                  onLogTap: _openLog,
                  onRefresh: () async => ref.invalidate(logsProvider),
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildCalendarView(AsyncValue<List<Log>> logsAsync, BuildContext scaffoldCtx) {
    final topInset = MediaQuery.of(scaffoldCtx).padding.top;
    final filteredLogs = logsAsync.maybeWhen(
      data: (logs) => _applyLogFilters(logs),
      orElse: () => null,
    );
    final periodTotalLabel = filteredLogs == null
        ? null
        : _formatPeriodTotal(_periodLogCount(filteredLogs));

    return Column(
      children: [
        SizedBox(height: topInset + _homeHeaderInset),
        _ViewSwitcher(
          value: _view,
          onChanged: (v) => setState(() => _view = v),
        ),
        _HeaderBar(
          label: _headerText,
          totalLabel: periodTotalLabel,
          onPrev: _stepBack,
          onNext: _stepForward,
        ),
        Expanded(
          child: logsAsync.when(
            loading: () =>
                const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('Error: $e')),
            data: (logs) => _buildCurrentView(_applyLogFilters(logs)),
          ),
        ),
      ],
    );
  }

  Widget _buildCurrentView(List<Log> logs) {
    final byDay = _byDay(logs);
    // Sort descending for the list sections
    final sorted = [...logs]..sort(compareLogsByWatched);
    switch (_view) {
      case _CalendarView.year:
        final yearLogs = sorted
            .where((l) => l.watchedDate?.year == _focus.year)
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
          final day = l.watchedDate;
          return day != null &&
              day.year == _focus.year &&
              day.month == _focus.month;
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
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 2),
      child: SegmentedButton<_CalendarView>(
        showSelectedIcon: false,
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: WidgetStateProperty.all(
            const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          ),
          minimumSize: WidgetStateProperty.all(const Size(0, 28)),
          textStyle: WidgetStateProperty.all(
            theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
            ),
          ),
        ),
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
    this.totalLabel,
  });
  final String label;
  final String? totalLabel;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        children: [
          IconButton(onPressed: onPrev, icon: const Icon(Icons.chevron_left)),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                  ),
                ),
                if (totalLabel != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    totalLabel!.toUpperCase(),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.2,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(onPressed: onNext, icon: const Icon(Icons.chevron_right)),
        ],
      ),
    );
  }
}

// ---------------- Add companion sheet ----------------

class _AddCompanionSheet extends ConsumerStatefulWidget {
  const _AddCompanionSheet();

  @override
  ConsumerState<_AddCompanionSheet> createState() => _AddCompanionSheetState();
}

class _AddCompanionSheetState extends ConsumerState<_AddCompanionSheet> {
  final _nameCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    setState(() => _saving = true);
    try {
      final notes = _notesCtrl.text.trim();
      await ref.read(companionsProvider.notifier).create(
            name,
            notes: notes.isEmpty ? null : notes,
          );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not add companion: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final maxH = MediaQuery.sizeOf(context).height * 0.85;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'NEW COMPANION',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.2,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _nameCtrl,
                    autofocus: true,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Name *'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _notesCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Notes',
                      hintText: 'Optional',
                    ),
                    maxLines: 3,
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              scrollBottomInset(context),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                FrostedTextButton(
                  label: 'CANCEL',
                  onTap: _saving ? () {} : () => Navigator.pop(context),
                ),
                FrostedTextButton(
                  label: _saving ? 'ADDING…' : 'ADD',
                  accent: true,
                  onTap: _saving ? () {} : _save,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------- Locations / companions tabs ----------------

enum _LocationSortField { lastVisit, total }

enum _LocationTypeFilterOption {
  all('ALL TYPES'),
  cinema('CINEMA', LocationType.cinema),
  residential('RESIDENTIAL', LocationType.residential),
  flight('FLIGHT', LocationType.flight),
  other('OTHER', LocationType.other);

  const _LocationTypeFilterOption(this.label, [this.type]);

  final String label;
  final LocationType? type;

  IconData get icon => switch (this) {
        _LocationTypeFilterOption.all => Icons.filter_list,
        _ => type!.icon,
      };

  bool matches(Location location) => switch (this) {
        _LocationTypeFilterOption.all => true,
        _ => location.type == type,
      };
}

enum _LocationSortOption {
  lastVisitDesc(
    'MOST RECENT',
    field: _LocationSortField.lastVisit,
    descending: true,
  ),
  lastVisitAsc(
    'LEAST RECENT',
    field: _LocationSortField.lastVisit,
    descending: false,
  ),
  totalDesc(
    'MOST LOGS',
    field: _LocationSortField.total,
    descending: true,
  ),
  totalAsc(
    'LEAST LOGS',
    field: _LocationSortField.total,
    descending: false,
  );

  const _LocationSortOption(
    this.label, {
    required this.field,
    required this.descending,
  });

  final String label;
  final _LocationSortField field;
  final bool descending;
}

int _compareByVisitCount({
  required int aCount,
  required int bCount,
  required String aName,
  required String bName,
  bool descending = true,
}) {
  if (aCount != bCount) {
    return descending ? bCount.compareTo(aCount) : aCount.compareTo(bCount);
  }
  return aName.compareTo(bName);
}

Map<String, int> _visitCountByLocation(List<Log> logs) {
  final counts = <String, int>{};
  for (final log in logs) {
    final locationId = log.locationId;
    if (locationId == null) continue;
    counts[locationId] = (counts[locationId] ?? 0) + 1;
  }
  return counts;
}

List<Location> _sortedLocationsList({
  required List<Location> locations,
  required List<Log> logs,
  required _LocationTypeFilterOption typeFilter,
  required String searchQuery,
  required _LocationSortField sortField,
  required bool sortDescending,
}) {
  final latestByLocation = latestWatchByLocation(logs);
  final countsByLocation = _visitCountByLocation(logs);
  final filtered = typeFilter == _LocationTypeFilterOption.all
      ? locations
      : locations.where(typeFilter.matches).toList();
  final searched =
      filtered.where((l) => _matchesNameSearch(l.name, searchQuery)).toList();

  return [...searched]..sort((a, b) {
        switch (sortField) {
          case _LocationSortField.lastVisit:
            return compareByLastLogged(
              aLatest: latestByLocation[a.id],
              bLatest: latestByLocation[b.id],
              aName: a.name,
              bName: b.name,
              descending: sortDescending,
            );
          case _LocationSortField.total:
            return _compareByVisitCount(
              aCount: countsByLocation[a.id] ?? 0,
              bCount: countsByLocation[b.id] ?? 0,
              aName: a.name,
              bName: b.name,
              descending: sortDescending,
            );
        }
      });
}

class _LocationListMetaLine extends StatelessWidget {
  const _LocationListMetaLine({
    required this.visitCount,
    required this.lastVisit,
  });

  final int visitCount;
  final DateTime? lastVisit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (visitCount == 0) {
      return Text(
        'No logs yet',
        style: TextStyle(
          fontSize: 10,
          color: cs.onSurfaceVariant.withValues(alpha: 0.75),
        ),
      );
    }
    if (lastVisit == null) return const SizedBox.shrink();
    final date = DateFormat('d MMM yyyy').format(lastVisit!);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: 'Last logged ',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w500,
              color: cs.onSurfaceVariant.withValues(alpha: 0.65),
            ),
          ),
          TextSpan(
            text: date,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: cs.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _LocationLogCountColumn extends StatelessWidget {
  const _LocationLogCountColumn({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final muted = count == 0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          '$count',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.w800,
            height: 1.0,
            color: muted ? cs.onSurfaceVariant : cs.onSurface,
          ),
        ),
        Text(
          count == 1 ? 'log' : 'logs',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            height: 1.1,
            color: cs.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _LocationListRow extends StatelessWidget {
  const _LocationListRow({
    required this.location,
    required this.visitCount,
    required this.lastVisit,
    required this.selectedListenable,
    required this.onTap,
    required this.onOpenDetail,
  });

  final Location location;
  final int visitCount;
  final DateTime? lastVisit;
  final ValueNotifier<String?> selectedListenable;
  final VoidCallback onTap;
  final VoidCallback onOpenDetail;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return ValueListenableBuilder<String?>(
      valueListenable: selectedListenable,
      builder: (context, selectedLocationId, child) {
        final selected = selectedLocationId == location.id;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: selected
                ? cs.primary.withValues(alpha: 0.08)
                : Colors.transparent,
            border: Border(
              left: BorderSide(
                color: selected ? cs.primary : Colors.transparent,
                width: 3,
              ),
              bottom: BorderSide(
                color: cs.outlineVariant.withValues(alpha: 0.35),
              ),
            ),
          ),
          child: SizedBox.expand(child: child),
        );
      },
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(location.icon, size: 24),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.max,
                  children: [
                    Text(
                      location.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (location.type != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        location.type!.label.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ],
                    if (visitCount == 0 || lastVisit != null) ...[
                      const SizedBox(height: 2),
                      _LocationListMetaLine(
                        visitCount: visitCount,
                        lastVisit: lastVisit,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              _LocationLogCountColumn(count: visitCount),
              IconButton(
                onPressed: onOpenDetail,
                tooltip: 'View details',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.chevron_right,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LocationsTab extends ConsumerStatefulWidget {
  const _LocationsTab({
    required this.mapHeaderPadding,
    this.scrollController,
    required this.sortField,
    required this.sortDescending,
    required this.typeFilter,
    required this.searchQuery,
  });

  final double mapHeaderPadding;
  final ScrollController? scrollController;
  final _LocationSortField sortField;
  final bool sortDescending;
  final _LocationTypeFilterOption typeFilter;
  final String searchQuery;

  @override
  ConsumerState<_LocationsTab> createState() => _LocationsTabState();
}

class _LocationsTabState extends ConsumerState<_LocationsTab> {
  static const _locationRowHeight = 96.0;
  static const _locationRowSeparatorHeight = 1.0;
  static const _maxScrollRevealAttempts = 30;

  final _selectedLocationId = ValueNotifier<String?>(null);
  final _itemKeys = <String, GlobalKey>{};
  final _locationsMapKey = GlobalKey<LocationsMapPanelState>();

  @override
  void dispose() {
    _selectedLocationId.dispose();
    super.dispose();
  }

  void _selectLocation(String? locationId) {
    _selectedLocationId.value = locationId;
  }

  void _clearSelection() => _selectLocation(null);

  bool _includeLocation(Location location) =>
      widget.typeFilter.matches(location) &&
      _matchesNameSearch(location.name, widget.searchQuery);

  List<Location> _sortedLocations() {
    final locations = ref.read(locationsProvider).value;
    if (locations == null) return const [];

    final logs = ref.read(logsProvider).value ?? const [];
    return _sortedLocationsList(
      locations: locations,
      logs: logs,
      typeFilter: widget.typeFilter,
      searchQuery: widget.searchQuery,
      sortField: widget.sortField,
      sortDescending: widget.sortDescending,
    );
  }

  Location? _locationById(String locationId) {
    final locations = ref.read(locationsProvider).value;
    if (locations == null) return null;
    for (final location in locations) {
      if (location.id == locationId) return location;
    }
    return null;
  }

  void _onInitialLocationFocused(String locationId) {
    _selectLocation(locationId);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      for (var attempt = 0; attempt < _maxScrollRevealAttempts; attempt++) {
        if (!mounted) return;
        if (attempt > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 32));
        }
        if (_selectedLocationId.value != locationId) {
          _selectLocation(locationId);
        }
        await _scrollToLocation(locationId);
        if (_ensureLocationVisible(locationId)) return;
      }
    });
  }

  void _onMapLocationSelected(String locationId) {
    _selectLocation(locationId);
    final location = _locationById(locationId);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (location != null) {
        _locationsMapKey.currentState?.focusOnLocation(location);
      }
      await Future<void>.delayed(const Duration(milliseconds: 32));
      if (!mounted) return;
      await _scrollToLocation(locationId);
    });
  }

  void _onListLocationTapped(Location location) {
    if (!location.hasCoordinates) return;
    _selectLocation(location.id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _locationsMapKey.currentState?.focusOnLocation(location);
    });
  }

  Future<void> _openLocationDetail(Location location) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LocationDetailScreen(location: location),
      ),
    );
    ref.invalidate(locationsProvider);
  }

  Future<void> _scrollToLocation(String locationId) async {
    final index = _sortedLocations().indexWhere((l) => l.id == locationId);
    if (index < 0) return;

    const stride = _locationRowHeight + _locationRowSeparatorHeight;

    for (var attempt = 0; attempt < _maxScrollRevealAttempts; attempt++) {
      if (!mounted) return;
      if (attempt > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }

      final controller = widget.scrollController;
      if (controller == null || !controller.hasClients) continue;

      final position = controller.position;
      final targetOffset = (index * stride - position.viewportDimension * 0.25)
          .clamp(0.0, position.maxScrollExtent);

      if ((position.pixels - targetOffset).abs() > 1) {
        controller.jumpTo(targetOffset);
        continue;
      }

      if (_ensureLocationVisible(locationId)) return;

      // Row should be on screen but not built yet — nudge toward index.
      final estimatedIndex = (position.pixels / stride).floor();
      if (estimatedIndex < index) {
        controller.jumpTo(
          (position.pixels + stride * 2).clamp(0.0, position.maxScrollExtent),
        );
      } else {
        controller.jumpTo(targetOffset);
      }
    }
  }

  bool _ensureLocationVisible(String locationId) {
    final key = _itemKeys[locationId];
    final context = key?.currentContext;
    if (context == null) return false;
    Scrollable.ensureVisible(
      context,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      alignment: 0.25,
    );
    return true;
  }

  Widget _buildListContent({
    required BuildContext context,
    required List<Location> sorted,
    required Map<String, int> countsByLocation,
    required Map<String, DateTime?> latestByLocation,
    required String emptyMessage,
  }) {
    if (sorted.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Text(
                emptyMessage,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return ListView.builder(
      controller: widget.scrollController,
      cacheExtent: 600,
      padding: EdgeInsets.only(
        bottom: scrollBottomInset(
          context,
          overlayHeight: homeFabOverlayHeight,
        ),
      ),
      itemCount: sorted.length,
      itemBuilder: (_, i) {
        final l = sorted[i];
        final visitCount = countsByLocation[l.id] ?? 0;
        final lastVisit = latestByLocation[l.id];
        final key = _itemKeys.putIfAbsent(l.id, GlobalKey.new);
        return SizedBox(
          key: key,
          height: _locationRowHeight + _locationRowSeparatorHeight,
          child: _LocationListRow(
            location: l,
            visitCount: visitCount,
            lastVisit: lastVisit,
            selectedListenable: _selectedLocationId,
            onTap: () => _onListLocationTapped(l),
            onOpenDetail: () => _openLocationDetail(l),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final locationsAsync = ref.watch(locationsProvider);
    final logs = ref.watch(logsProvider).value ?? const [];
    final topInset = MediaQuery.paddingOf(context).top;
    final mapHeight = _locationsMapPanelHeight(context) + topInset;
    final mapHeaderPadding = widget.mapHeaderPadding + topInset;

    return locationsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error: $e')),
      data: (locations) {
        final latestByLocation = latestWatchByLocation(logs);
        final countsByLocation = _visitCountByLocation(logs);
        final sorted = _sortedLocationsList(
          locations: locations,
          logs: logs,
          typeFilter: widget.typeFilter,
          searchQuery: widget.searchQuery,
          sortField: widget.sortField,
          sortDescending: widget.sortDescending,
        );

        final typeFiltered = widget.typeFilter == _LocationTypeFilterOption.all
            ? locations
            : locations.where(widget.typeFilter.matches).toList();

        final emptyMessage = locations.isEmpty
            ? 'No locations saved yet.\nAdd one when logging a film.'
            : typeFiltered.isEmpty
                ? 'No locations match this type.'
                : 'No locations match your search.';

        return Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: mapHeight,
                  child: LocationsMapPanel(
                    key: _locationsMapKey,
                    locations: locations,
                    headerPadding: mapHeaderPadding,
                    includeLocation: _includeLocation,
                    onLocationSelected: _onMapLocationSelected,
                    onSelectionCleared: _clearSelection,
                    onInitialLocationFocused: _onInitialLocationFocused,
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () async {
                      ref.invalidate(locationsProvider);
                      ref.invalidate(logsProvider);
                    },
                    child: _buildListContent(
                      context: context,
                      sorted: sorted,
                      countsByLocation: countsByLocation,
                      latestByLocation: latestByLocation,
                      emptyMessage: emptyMessage,
                    ),
                  ),
                ),
              ],
            ),
            // Thin shadow line at the map/list boundary.
            Positioned(
              top: mapHeight - 1,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Container(
                  height: 8,
                  decoration: BoxDecoration(
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.18),
                        blurRadius: 6,
                        offset: const Offset(0, -2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CompanionsTab extends ConsumerWidget {
  const _CompanionsTab({
    this.topPadding = 0,
    this.scrollController,
    required this.searchQuery,
  });
  final double topPadding;
  final ScrollController? scrollController;
  final String searchQuery;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final companionsAsync = ref.watch(companionsProvider);
    final counts = ref.watch(companionCountsProvider).value ?? {};
    final lastWatched = ref.watch(companionLastWatchedProvider).value ?? {};

    return companionsAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => Center(child: Text('Error: $e')),
      data: (companions) {
        if (companions.isEmpty) {
          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(companionsProvider);
              ref.invalidate(companionCountsProvider);
              ref.invalidate(companionSeatsByLogProvider);
              ref.invalidate(companionLastWatchedProvider);
              ref.invalidate(logsProvider);
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(child: SizedBox(height: topPadding)),
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      'No companions yet.\nAdd one when logging a film.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.only(
                    bottom: scrollBottomInset(
                      context,
                      overlayHeight: homeFabOverlayHeight,
                    ),
                  ),
                  sliver: const SliverToBoxAdapter(child: SizedBox.shrink()),
                ),
              ],
            ),
          );
        }
        final searched = companions
            .where((c) => _matchesNameSearch(c.name, searchQuery))
            .toList();
        if (searched.isEmpty) {
          return RefreshIndicator(
            onRefresh: () async {
              ref.invalidate(companionsProvider);
              ref.invalidate(companionCountsProvider);
              ref.invalidate(companionSeatsByLogProvider);
              ref.invalidate(companionLastWatchedProvider);
              ref.invalidate(logsProvider);
            },
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverToBoxAdapter(child: SizedBox(height: topPadding)),
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      'No companions match your search.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.only(
                    bottom: scrollBottomInset(
                      context,
                      overlayHeight: homeFabOverlayHeight,
                    ),
                  ),
                  sliver: const SliverToBoxAdapter(child: SizedBox.shrink()),
                ),
              ],
            ),
          );
        }
        final sorted = [...searched]..sort(
            (a, b) => compareByLastLogged(
              aLatest: lastWatched[a.id],
              bLatest: lastWatched[b.id],
              aName: a.name,
              bName: b.name,
            ),
          );
        final maxFilmCount = sorted.fold<int>(
          0,
          (max, c) => max > (counts[c.id] ?? 0) ? max : (counts[c.id] ?? 0),
        );
        return RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(companionsProvider);
            ref.invalidate(companionCountsProvider);
            ref.invalidate(companionSeatsByLogProvider);
            ref.invalidate(companionLastWatchedProvider);
            ref.invalidate(logsProvider);
          },
          child: GridView.builder(
            controller: scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              12,
              topPadding + 8,
              12,
              scrollBottomInset(
                context,
                overlayHeight: homeFabOverlayHeight,
              ),
            ),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
              childAspectRatio: 0.92,
            ),
            itemCount: sorted.length,
            itemBuilder: (context, i) {
              final c = sorted[i];
              final filmCount = counts[c.id] ?? 0;
              return _CompanionGridTile(
                companion: c,
                filmCount: filmCount,
                maxFilmCount: maxFilmCount,
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => CompanionDetailScreen(companion: c),
                    ),
                  );
                },
              );
            },
          ),
        );
      },
    );
  }
}

// ── companion grid tile ──────────────────────────────────────────────────────

Color _companionGridColor(ColorScheme cs, int filmCount, int maxFilmCount) {
  if (filmCount == 0) return cs.surfaceContainerHighest;
  final max = maxFilmCount.clamp(1, 999999);
  final linear = (filmCount / max).clamp(0.0, 1.0);
  // Steep curve: even a few shared films should read noticeably darker.
  final t = Curves.easeInCubic.transform(linear);
  return Color.lerp(cs.surfaceContainerHigh, cs.primary, 0.28 + (t * 0.72))!;
}

Color _companionGridForeground(ColorScheme cs, Color background) {
  return background.computeLuminance() < 0.42 ? cs.onPrimary : cs.onSurface;
}

class _CompanionGridTile extends StatelessWidget {
  const _CompanionGridTile({
    required this.companion,
    required this.filmCount,
    required this.maxFilmCount,
    required this.onTap,
  });
  final Companion companion;
  final int filmCount;
  final int maxFilmCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final background = _companionGridColor(cs, filmCount, maxFilmCount);
    final foreground = _companionGridForeground(cs, background);
    final firstName = companion.name.split(' ').first;

    return Material(
      color: background,
      elevation: filmCount == 0 ? 0 : 1,
      shadowColor: cs.primary.withValues(alpha: 0.35),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(24),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                firstName,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: foreground,
                  height: 1.1,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                filmCount == 0 ? '—' : '$filmCount',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: foreground.withValues(alpha: filmCount == 0 ? 0.45 : 0.72),
                  height: 1.0,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ---------------- Log filters ----------------

/// Frosted blur panel at the top of scrollable tabs (logs, companions).
/// Uses GradientBlur so the blur fades from strong at the top to none at the bottom.
class _TopBlurGradient extends StatelessWidget {
  const _TopBlurGradient({required this.height});
  final double height;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: GradientBlur(
        maxBlur: 3.0,
        minBlur: 0.0,
        slices: 80,
        curve: Curves.easeOutCubic,
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black, Colors.transparent],
          stops: [0.0, 1.0],
        ),
        child: SizedBox(height: height, width: double.infinity),
      ),
    );
  }
}

/// Soft fade from map into the location list (no hard edge).

class _AddLogBar extends StatelessWidget {
  const _AddLogBar({
    required this.onImport,
    required this.onManual,
  });
  final VoidCallback onImport;
  final VoidCallback onManual;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
        child: Stack(
          alignment: Alignment.center,
          children: [
            FrostedCircleButton(
              icon: Icons.add_a_photo_rounded,
              iconSize: 30,
              padding: 21,
              accent: true,
              tooltip: 'Import screenshot',
              onTap: onImport,
            ),
            Positioned(
              right: 0,
              child: FrostedCircleButton(
                icon: Icons.add,
                iconSize: 24,
                padding: 12,
                tooltip: 'Log manually',
                onTap: onManual,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------- Log filters ----------------

class _LogFilterSheet extends StatefulWidget {
  const _LogFilterSheet({
    required this.logs,
    required this.locations,
    required this.companions,
    required this.companionIdsByLog,
    required this.initial,
    required this.onApply,
  });

  final List<Log> logs;
  final List<Location> locations;
  final List<Companion> companions;
  final Map<String, Set<String>> companionIdsByLog;
  final _LogFilterCriteria initial;
  final ValueChanged<_LogFilterCriteria> onApply;

  @override
  State<_LogFilterSheet> createState() => _LogFilterSheetState();
}

class _LogFilterSheetState extends State<_LogFilterSheet> {
  late DateTime? _from;
  late DateTime? _to;
  late String? _house;
  late String? _seat;
  late LocationType? _locationType;
  late String? _locationId;
  late int? _releaseYearFrom;
  late int? _releaseYearTo;
  late double? _minRating;
  late double? _maxRating;
  late bool _soloOnly;
  late String? _companionId;

  @override
  void initState() {
    super.initState();
    final i = widget.initial;
    _from = i.from;
    _to = i.to;
    _house = i.house;
    _seat = i.seat;
    _locationType = i.locationType;
    _locationId = i.locationId;
    _releaseYearFrom = i.releaseYearFrom;
    _releaseYearTo = i.releaseYearTo;
    _minRating = i.minRating;
    _maxRating = i.maxRating;
    _soloOnly = i.soloOnly;
    _companionId = i.companionId;
  }

  Iterable<Log> get _logsForLocation {
    if (_locationId == null) return const [];
    return widget.logs.where((l) => l.locationId == _locationId);
  }

  List<String> get _houses {
    final s = <String>{};
    for (final l in _logsForLocation) {
      if (l.house?.isNotEmpty == true) s.add(l.house!);
    }
    final list = s.toList()..sort();
    return list;
  }

  bool get _canSelectHouse => _locationId != null && _houses.isNotEmpty;

  List<String> get _seats {
    if (_house == null) return const [];
    final s = <String>{};
    for (final l in _logsForLocation) {
      if (l.house != _house) continue;
      if (l.mySeat?.isNotEmpty == true) s.add(l.mySeat!);
    }
    final list = s.toList()..sort();
    return list;
  }

  bool get _canSelectSeat => _house != null && _seats.isNotEmpty;

  List<Location> get _usedLocations {
    final ids = widget.logs.map((l) => l.locationId).whereType<String>().toSet();
    return widget.locations.where((loc) => ids.contains(loc.id)).toList();
  }

  /// Locations narrowed to the selected type (or all used locations if no type).
  List<Location> get _filteredLocations => _locationType == null
      ? _usedLocations
      : _usedLocations.where((l) => l.type == _locationType).toList();

  List<Location> get _locationsSortedByLatest {
    final latest = latestWatchByLocation(widget.logs);
    return List<Location>.from(_filteredLocations)
      ..sort(
        (a, b) => compareByLastLogged(
          aLatest: latest[a.id],
          bLatest: latest[b.id],
          aName: a.name,
          bName: b.name,
        ),
      );
  }

  Map<String, DateTime> get _companionLatestById {
    final latest = <String, DateTime>{};
    for (final log in widget.logs) {
      final logId = log.id;
      final watched = combinedWatchedDateTime(log);
      if (logId == null || watched == null) continue;
      for (final companionId in widget.companionIdsByLog[logId] ?? const {}) {
        final prev = latest[companionId];
        if (prev == null || watched.isAfter(prev)) {
          latest[companionId] = watched;
        }
      }
    }
    return latest;
  }

  List<Companion> get _companionsSortedByLatest {
    final latest = _companionLatestById;
    return List<Companion>.from(widget.companions)
      ..sort(
        (a, b) => compareByLastLogged(
          aLatest: latest[a.id],
          bLatest: latest[b.id],
          aName: a.name,
          bName: b.name,
        ),
      );
  }

  Location? get _selectedLocation => _locationId == null
      ? null
      : _usedLocations.where((l) => l.id == _locationId).firstOrNull;

  List<int> get _releaseYears {
    final s = <int>{};
    for (final l in widget.logs) {
      if (l.releaseYear != null) s.add(l.releaseYear!);
    }
    final list = s.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  String get _companionLabel {
    if (_soloOnly) return 'Solo only';
    if (_companionId == null) return 'Anyone';
    return widget.companions
            .where((c) => c.id == _companionId)
            .firstOrNull
            ?.name ??
        'Companion';
  }

  String get _ratingSummary {
    if (_minRating != null && _maxRating != null) {
      return '${_minRating!.toStringAsFixed(1)} – ${_maxRating!.toStringAsFixed(1)}';
    }
    if (_minRating != null) return '${_minRating!.toStringAsFixed(1)}+';
    if (_maxRating != null) return 'Up to ${_maxRating!.toStringAsFixed(1)}';
    return 'Any rating';
  }

  void _setMinRating(double? value) {
    setState(() {
      _minRating = value;
      if (value != null &&
          _maxRating != null &&
          value > _maxRating!) {
        _maxRating = value;
      }
    });
  }

  void _setMaxRating(double? value) {
    setState(() {
      _maxRating = value;
      if (value != null &&
          _minRating != null &&
          value < _minRating!) {
        _minRating = value;
      }
    });
  }

  _LogFilterCriteria _buildCriteria() => _LogFilterCriteria(
        from: _from,
        to: _to,
        house: _house,
        seat: _seat,
        locationType: _locationType,
        locationId: _locationId,
        releaseYearFrom: _releaseYearFrom,
        releaseYearTo: _releaseYearTo,
        minRating: _minRating,
        maxRating: _maxRating,
        soloOnly: _soloOnly,
        companionId: _soloOnly ? null : _companionId,
      );

  Future<void> _pickDate({required bool isFrom}) async {
    final initial = (isFrom ? _from : _to) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isFrom) {
        _from = picked;
        if (_to != null && _to!.isBefore(picked)) _to = picked;
      } else {
        _to = picked;
        if (_from != null && _from!.isAfter(picked)) _from = picked;
      }
    });
  }

  Future<void> _pickLocation() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _FilterListPickerSheet(
        title: 'Location',
        searchHint: 'Search locations',
        selectedValue: _locationId ?? '',
        options: [
          const _FilterPickerOption(
            value: '',
            label: 'Any location',
            icon: Icons.place_outlined,
          ),
          for (final loc in _locationsSortedByLatest)
            _FilterPickerOption(
              value: loc.id,
              label: loc.name,
              icon: loc.icon,
            ),
        ],
      ),
    );
    if (!mounted || picked == null) return;
    setState(() {
      _locationId = picked.isEmpty ? null : picked;
      _house = null;
      _seat = null;
    });
  }

  Future<void> _pickCompanion() async {
    final selected = _soloOnly ? '__solo__' : (_companionId ?? '');
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _FilterListPickerSheet(
        title: 'Companion',
        searchHint: 'Search companions',
        selectedValue: selected,
        options: [
          const _FilterPickerOption(
            value: '',
            label: 'Anyone',
            icon: Icons.people_outline,
          ),
          const _FilterPickerOption(
            value: '__solo__',
            label: 'Solo only',
            icon: Icons.person_outline,
          ),
          for (final c in _companionsSortedByLatest)
            _FilterPickerOption(
              value: c.id,
              label: c.name,
              icon: Icons.person_outline,
            ),
        ],
      ),
    );
    if (!mounted || picked == null) return;
    setState(() {
      if (picked.isEmpty) {
        _companionId = null;
        _soloOnly = false;
      } else if (picked == '__solo__') {
        _companionId = null;
        _soloOnly = true;
      } else {
        _companionId = picked;
        _soloOnly = false;
      }
    });
  }

  void _clearAll() {
    setState(() {
      _from = null;
      _to = null;
      _house = null;
      _seat = null;
      _locationId = null;
      _releaseYearFrom = null;
      _releaseYearTo = null;
      _minRating = null;
      _maxRating = null;
      _soloOnly = false;
      _companionId = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dateFmt = DateFormat('d MMM yyyy');
    final maxH = MediaQuery.sizeOf(context).height * 0.85;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
          Text(
            'DATE',
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _HomeFilterChip(
                  icon: Icons.date_range_outlined,
                  label: _from == null ? 'From' : dateFmt.format(_from!),
                  active: _from != null,
                  onTap: () => _pickDate(isFrom: true),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HomeFilterChip(
                  icon: Icons.event_outlined,
                  label: _to == null ? 'To' : dateFmt.format(_to!),
                  active: _to != null,
                  onTap: () => _pickDate(isFrom: false),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'LOCATION',
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          _HomeFilterMenu(
            icon: _locationType?.icon ?? Icons.category_outlined,
            label: _locationType?.label ?? 'Any type',
            active: _locationType != null,
            items: [
              const _FilterMenuItem(value: '', label: 'Any type'),
              for (final t in LocationType.values)
                _FilterMenuItem(value: t.name, label: t.label),
            ],
            onSelected: (v) => setState(() {
              _locationType = v.isEmpty
                  ? null
                  : LocationType.values
                      .where((t) => t.name == v)
                      .firstOrNull;
              _locationId = null;
              _house = null;
              _seat = null;
            }),
          ),
          const SizedBox(height: 8),
          _HomeFilterPickerChip(
            icon: _selectedLocation?.icon ?? Icons.place_outlined,
            label: _locationId == null
                ? 'Any location'
                : _selectedLocation?.name ?? 'Location',
            active: _locationId != null,
            onTap: _pickLocation,
          ),
          const SizedBox(height: 16),
          Text(
            'HOUSE & SEAT',
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: cs.onSurfaceVariant,
            ),
          ),
          if (_locationId == null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Select a location to filter by house or seat.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontSize: 11,
                ),
              ),
            ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _HomeFilterMenu(
                  icon: Icons.meeting_room_outlined,
                  label: _house ?? 'House',
                  active: _house != null,
                  enabled: _canSelectHouse,
                  items: [
                    const _FilterMenuItem(value: '', label: 'Any house'),
                    for (final h in _houses)
                      _FilterMenuItem(value: h, label: h),
                  ],
                  onSelected: (v) => setState(() {
                    _house = v.isEmpty ? null : v;
                    if (_house == null) {
                      _seat = null;
                    } else if (_seat != null && !_seats.contains(_seat)) {
                      _seat = null;
                    }
                  }),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HomeFilterMenu(
                  icon: Icons.event_seat_outlined,
                  label: _seat ?? 'Seat',
                  active: _seat != null,
                  enabled: _canSelectSeat,
                  items: [
                    const _FilterMenuItem(value: '', label: 'Any seat'),
                    for (final s in _seats)
                      _FilterMenuItem(value: s, label: s),
                  ],
                  onSelected: (v) =>
                      setState(() => _seat = v.isEmpty ? null : v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'RELEASE YEAR',
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _HomeFilterMenu(
                  icon: Icons.movie_filter_outlined,
                  label: _releaseYearFrom?.toString() ?? 'From',
                  active: _releaseYearFrom != null,
                  enabled: _releaseYears.isNotEmpty,
                  items: [
                    const _FilterMenuItem(value: '', label: 'Any year'),
                    for (final y in _releaseYears)
                      _FilterMenuItem(value: '$y', label: '$y'),
                  ],
                  onSelected: (v) => setState(() {
                    _releaseYearFrom =
                        v.isEmpty ? null : int.tryParse(v);
                    if (_releaseYearFrom != null &&
                        _releaseYearTo != null &&
                        _releaseYearFrom! > _releaseYearTo!) {
                      _releaseYearTo = _releaseYearFrom;
                    }
                  }),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _HomeFilterMenu(
                  icon: Icons.movie_filter_outlined,
                  label: _releaseYearTo?.toString() ?? 'To',
                  active: _releaseYearTo != null,
                  enabled: _releaseYears.isNotEmpty,
                  items: [
                    const _FilterMenuItem(value: '', label: 'Any year'),
                    for (final y in _releaseYears)
                      _FilterMenuItem(value: '$y', label: '$y'),
                  ],
                  onSelected: (v) => setState(() {
                    _releaseYearTo = v.isEmpty ? null : int.tryParse(v);
                    if (_releaseYearFrom != null &&
                        _releaseYearTo != null &&
                        _releaseYearTo! < _releaseYearFrom!) {
                      _releaseYearFrom = _releaseYearTo;
                    }
                  }),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'RATING',
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          if (_minRating != null || _maxRating != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _ratingSummary,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Text(
            'FROM',
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          HalfStarRating(
            starSize: 36,
            value: _minRating,
            onChanged: _setMinRating,
          ),
          const SizedBox(height: 12),
          Text(
            'TO',
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          HalfStarRating(
            starSize: 36,
            value: _maxRating,
            onChanged: _setMaxRating,
          ),
          const SizedBox(height: 16),
          Text(
            'COMPANION',
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          _HomeFilterPickerChip(
            icon: Icons.people_outline,
            label: _companionLabel,
            active: _companionId != null || _soloOnly,
            onTap: _pickCompanion,
          ),
          if (widget.companions.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'No companions yet. Add one when logging a film.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                  fontSize: 11,
                ),
              ),
            ),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              scrollBottomInset(context),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                FrostedTextButton(
                  label: 'CLEAR',
                  onTap: _clearAll,
                ),
                FrostedTextButton(
                  label: 'APPLY',
                  accent: true,
                  onTap: () {
                    widget.onApply(_buildCriteria());
                    Navigator.pop(context);
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterMenuItem {
  const _FilterMenuItem({required this.value, required this.label});
  final String value;
  final String label;
}

class _FilterPickerOption {
  const _FilterPickerOption({
    required this.value,
    required this.label,
    this.icon,
  });

  final String value;
  final String label;
  final IconData? icon;
}

class _FilterListPickerSheet extends StatefulWidget {
  const _FilterListPickerSheet({
    required this.title,
    required this.searchHint,
    required this.options,
    required this.selectedValue,
  });

  final String title;
  final String searchHint;
  final List<_FilterPickerOption> options;
  final String selectedValue;

  @override
  State<_FilterListPickerSheet> createState() => _FilterListPickerSheetState();
}

class _FilterListPickerSheetState extends State<_FilterListPickerSheet> {
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<_FilterPickerOption> get _filtered {
    final q = _searchCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return widget.options;
    return widget.options
        .where((o) => o.label.toLowerCase().contains(q))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final maxH = MediaQuery.sizeOf(context).height * 0.85;
    final filtered = _filtered;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              widget.title.toUpperCase(),
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: ListSearchField(
              controller: _searchCtrl,
              hintText: widget.searchHint,
              onChanged: (_) => setState(() {}),
              onClear: () => setState(_searchCtrl.clear),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.separated(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.only(
                left: 8,
                right: 8,
                bottom: scrollBottomInset(context),
              ),
              itemCount: filtered.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) {
                final option = filtered[i];
                final selected = option.value == widget.selectedValue;
                return ListTile(
                  leading: option.icon != null
                      ? Icon(
                          option.icon,
                          size: 22,
                          color: selected ? cs.primary : cs.onSurfaceVariant,
                        )
                      : null,
                  title: Text(
                    option.label,
                    style: TextStyle(
                      fontWeight:
                          selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  trailing: selected
                      ? Icon(Icons.check, color: cs.primary, size: 20)
                      : null,
                  onTap: () => Navigator.pop(context, option.value),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _HomeFilterPickerChip extends StatelessWidget {
  const _HomeFilterPickerChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Opacity(
      opacity: enabled ? 1 : 0.38,
      child: Material(
        color: active ? cs.primaryContainer : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: _HomeFilterChip.chipPadding,
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    active ? label : label.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: active ? 12 : 11,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w700,
                      letterSpacing: active ? 0.5 : 0.8,
                      color: active
                          ? cs.onPrimaryContainer
                          : cs.onSurfaceVariant,
                    ),
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  size: 18,
                  color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeFilterChip extends StatelessWidget {
  const _HomeFilterChip({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  static const EdgeInsets chipPadding =
      EdgeInsets.symmetric(horizontal: 12, vertical: 10);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: active ? cs.primaryContainer : cs.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: chipPadding,
          child: Row(
            children: [
              Icon(
                icon,
                size: 16,
                color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color:
                        active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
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

class _HomeFilterMenu extends StatelessWidget {
  const _HomeFilterMenu({
    required this.icon,
    required this.label,
    required this.items,
    required this.onSelected,
    this.active = false,
    this.enabled = true,
  });

  final IconData icon;
  final String label;
  final List<_FilterMenuItem> items;
  final ValueChanged<String> onSelected;
  final bool active;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopupMenuButton<String>(
      enabled: enabled,
      tooltip: label,
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final item in items)
          PopupMenuItem(value: item.value, child: Text(item.label)),
      ],
      child: Opacity(
        opacity: enabled ? 1 : 0.38,
        child: Material(
          color: active ? cs.primaryContainer : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: _HomeFilterChip.chipPadding,
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                      color:
                          active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                    ),
                  ),
                ),
                Icon(
                  Icons.arrow_drop_down,
                  size: 18,
                  color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                ),
              ],
            ),
          ),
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
          padding: _calendarGridPadding,
          child: GridView.builder(
            shrinkWrap: true,
            primary: false,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              crossAxisSpacing: 8,
              mainAxisSpacing: 4,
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
        if (logs.isNotEmpty)
          Expanded(
            child: RefreshIndicator(
              onRefresh: onRefresh,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(
                  bottom: scrollBottomInset(
                    context,
                    overlayHeight: homeAddLogBarOverlayHeight,
                  ),
                ),
                itemCount: entries.length,
                itemBuilder: (_, i) {
                  final entry = entries[i];
                  if (entry.isHeader) {
                    return _LogListDateHeader(
                      day: entry.day!,
                      top: i == 0
                          ? _calendarDateHeaderTopFirst
                          : _calendarDateHeaderTop,
                      bottom: _calendarDateHeaderBottom,
                      horizontal: 16,
                      compact: true,
                    );
                  }
                  final log = entry.log!;
                  return LogListTile(
                    log: log,
                    mode: LogListTileMode.calendar,
                    contentPadding: _calendarLogListPadding,
                    onTap: () => onLogTap(log),
                  );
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
                          color: Colors.black.withValues(alpha: 0.82),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.25),
                          ),
                        ),
                        child: Text(
                          '$count',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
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
                          padding: const EdgeInsets.only(bottom: 2, top: 4),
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
          padding: _calendarGridPadding,
          child: _MonthCalendarGrid(
            days: days,
            byDay: byDay,
            onDayTap: onDayTap,
          ),
        ),
        if (logs.isNotEmpty)
          Expanded(
            child: RefreshIndicator(
              onRefresh: onRefresh,
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.only(
                  bottom: scrollBottomInset(
                    context,
                    overlayHeight: homeAddLogBarOverlayHeight,
                  ),
                ),
                itemCount: entries.length,
                itemBuilder: (_, i) {
                  final entry = entries[i];
                  if (entry.isHeader) {
                    return _LogListDateHeader(
                      day: entry.day!,
                      top: i == 0
                          ? _calendarDateHeaderTopFirst
                          : _calendarDateHeaderTop,
                      bottom: _calendarDateHeaderBottom,
                      horizontal: 16,
                      compact: true,
                    );
                  }
                  final log = entry.log!;
                  return LogListTile(
                    log: log,
                    mode: LogListTileMode.calendar,
                    contentPadding: _calendarLogListPadding,
                    onTap: () => onLogTap(log),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _MonthCalendarGrid extends StatelessWidget {
  const _MonthCalendarGrid({
    required this.days,
    required this.byDay,
    required this.onDayTap,
  });

  final List<DateTime?> days;
  final Map<DateTime, List<Log>> byDay;
  final void Function(DateTime, List<Log>) onDayTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final rows = <List<DateTime?>>[];
    for (var i = 0; i < days.length; i += 7) {
      rows.add(days.sublist(i, i + 7));
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final row in rows)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final d in row)
                Expanded(
                  child: d == null
                      ? const SizedBox.shrink()
                      : AspectRatio(
                          aspectRatio: 1,
                          child: _MonthDayCell(
                            day: d,
                            logs: byDay[
                                    DateTime(d.year, d.month, d.day)] ??
                                const <Log>[],
                            colors: colors,
                            onTap: () => onDayTap(
                              d,
                              byDay[DateTime(d.year, d.month, d.day)] ??
                                  const <Log>[],
                            ),
                          ),
                        ),
                ),
            ],
          ),
      ],
    );
  }
}

class _MonthDayCell extends StatelessWidget {
  const _MonthDayCell({
    required this.day,
    required this.logs,
    required this.colors,
    required this.onTap,
  });

  final DateTime day;
  final List<Log> logs;
  final ColorScheme colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isToday = _isSameDay(day, DateTime.now());
    final hasLogs = logs.isNotEmpty;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.all(1),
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
                logs: logs,
                placeholder: colors.surfaceContainerHighest,
              )
            else
              Container(
                color: colors.surfaceContainerHighest.withValues(alpha: 0.3),
              ),
            if (hasLogs) Container(color: Colors.black26),
            Positioned(
              top: 2,
              left: 0,
              right: 0,
              child: Center(
                child: Text(
                  '${day.day}',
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
              _formatHomeDateHeader(day),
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
              padding: EdgeInsets.only(
                bottom: scrollBottomInset(context),
              ),
              itemCount: logs.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (_, i) => LogListTile(
                log: logs[i],
                mode: LogListTileMode.calendar,
                contentPadding: _calendarLogListPadding,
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

const _calendarGridPadding = EdgeInsets.fromLTRB(12, 0, 12, 6);

const _calendarLogListPadding =
    EdgeInsets.fromLTRB(16, 2, 16, 4);

const _calendarDateHeaderTopFirst = 2.0;
const _calendarDateHeaderTop = 2.0;
const _calendarDateHeaderBottom = 0.0;

/// Recycled [ListView.builder] for the home logs tab — isolated from header chrome.
class _HomeLogsListView extends StatelessWidget {
  const _HomeLogsListView({
    required this.entries,
    required this.locationById,
    required this.companionSeatsLabelsByLogId,
    required this.scrollController,
    required this.topPadding,
    required this.onLogTap,
    required this.onRefresh,
  });

  final List<_LogListEntry> entries;
  final Map<String, Location> locationById;
  final Map<String, String?> companionSeatsLabelsByLogId;
  final ScrollController scrollController;
  final double topPadding;
  final void Function(Log log) onLogTap;
  final Future<void> Function() onRefresh;

  static const _listCacheExtent = 720.0;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.builder(
        controller: scrollController,
        addAutomaticKeepAlives: false,
        cacheExtent: _listCacheExtent,
        padding: EdgeInsets.fromLTRB(
          12,
          topPadding,
          12,
          scrollBottomInset(
            context,
            overlayHeight: homeAddLogBarOverlayHeight,
          ),
        ),
        itemCount: entries.length,
        itemBuilder: (context, i) {
          final entry = entries[i];
          if (entry.isHeader) {
            return _LogListDateHeader(
              key: ValueKey('h-${entry.day!.millisecondsSinceEpoch}'),
              day: entry.day!,
              top: i == 0 ? 0 : 16,
            );
          }
          final log = entry.log!;
          final logId = log.id;
          return RepaintBoundary(
            child: _LogCard(
              key: ValueKey('log-${logId ?? '${log.title}-$i'}'),
              log: log,
              onTap: () => onLogTap(log),
              location: log.locationId == null
                  ? null
                  : locationById[log.locationId],
              companionSeatsLabel: logId == null
                  ? null
                  : companionSeatsLabelsByLogId[logId],
            ),
          );
        },
      ),
    );
  }
}

class _HomeLogsEmptyState extends StatelessWidget {
  const _HomeLogsEmptyState({
    required this.message,
    required this.onRefresh,
  });

  final String message;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.only(
              bottom: scrollBottomInset(
                context,
                overlayHeight: homeAddLogBarOverlayHeight,
              ),
            ),
            sliver: const SliverToBoxAdapter(child: SizedBox.shrink()),
          ),
        ],
      ),
    );
  }
}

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
    super.key,
    required this.day,
    this.top = 16,
    this.bottom = 8,
    this.horizontal = 4,
    this.compact = false,
  });
  final DateTime day;
  final double top;
  final double bottom;
  final double horizontal;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(horizontal, top, horizontal, bottom),
      child: Text(
        _formatHomeDateHeader(day),
        style: compact
            ? theme.textTheme.labelSmall?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
                height: 1.0,
                fontSize: 11,
              )
            : theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
                height: 1.0,
              ),
      ),
    );
  }
}

// ---------------- Log card ----------------

class _LogCardMetaRow extends StatelessWidget {
  const _LogCardMetaRow({
    required this.icon,
    required this.text,
    required this.colors,
    required this.theme,
    this.top = 0,
    this.expanded = false,
  });

  final IconData icon;
  final String text;
  final ColorScheme colors;
  final ThemeData theme;
  final double top;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: Row(
        children: [
          Icon(icon, size: 12, color: colors.onSurfaceVariant),
          const SizedBox(width: 4),
          if (expanded)
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.5,
                ),
              ),
            )
          else
            Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.5,
              ),
            ),
        ],
      ),
    );
  }
}

class _LogCard extends StatelessWidget {
  const _LogCard({
    super.key,
    required this.log,
    required this.onTap,
    this.location,
    this.companionSeatsLabel,
  });
  final Log log;
  final VoidCallback onTap;
  final Location? location;
  final String? companionSeatsLabel;

  static const _posterWidth = 95.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final timeStr = formatWatchedTime(log);
    final posterUrl = log.posterPath == null
        ? null
        : 'https://image.tmdb.org/t/p/w154${log.posterPath}';
    final posterCacheWidth =
        (_posterWidth * MediaQuery.devicePixelRatioOf(context)).round();

    // Use a Stack instead of IntrinsicHeight+Row to avoid the double layout pass.
    // The Positioned poster fills the card height set by the content column.
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Stack(
          children: [
            // Poster — fills full card height via Positioned
            Positioned(
              top: 0,
              left: 0,
              bottom: 0,
              width: _posterWidth,
              child: posterUrl == null
                  ? ColoredBox(
                      color: colors.surfaceContainerHighest,
                      child: Center(
                        child: Icon(Icons.movie_outlined,
                            size: 36, color: colors.onSurfaceVariant),
                      ),
                    )
                  : Image.network(
                      posterUrl,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      filterQuality: FilterQuality.low,
                      cacheWidth: posterCacheWidth,
                      errorBuilder: (_, __, ___) => ColoredBox(
                        color: colors.surfaceContainerHighest,
                        child: Center(
                          child: Icon(Icons.movie_outlined,
                              size: 36, color: colors.onSurfaceVariant),
                        ),
                      ),
                    ),
            ),
            // Content — left-padded past poster width; its height drives the card
            Padding(
              padding: const EdgeInsets.only(left: _posterWidth),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
              // Details
              Expanded(
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        log.title.isEmpty ? '(untitled)' : log.title,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (log.releaseYear != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          '${log.releaseYear}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.5,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      if (timeStr != null)
                        _LogCardMetaRow(
                          icon: Icons.schedule_outlined,
                          text: timeStr,
                          colors: colors,
                          theme: theme,
                        ),
                      if (location case final loc?)
                        _LogCardMetaRow(
                          icon: loc.icon,
                          text: loc.name,
                          colors: colors,
                          theme: theme,
                          top: 6,
                          expanded: true,
                        ),
                      if (log.house?.isNotEmpty == true ||
                          log.mySeat?.isNotEmpty == true ||
                          companionSeatsLabel != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Row(
                            children: [
                              if (log.house?.isNotEmpty == true) ...[
                                Icon(Icons.meeting_room_outlined,
                                    size: 12,
                                    color: colors.onSurfaceVariant),
                                const SizedBox(width: 4),
                                Text(
                                  log.house!,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                                const SizedBox(width: 10),
                              ],
                              if (log.mySeat?.isNotEmpty == true) ...[
                                Icon(Icons.event_seat_outlined,
                                    size: 12,
                                    color: colors.onSurfaceVariant),
                                const SizedBox(width: 4),
                                Text(
                                  log.mySeat!,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.onSurfaceVariant,
                                    fontWeight: FontWeight.w600,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ],
                              if (log.mySeat?.isNotEmpty == true &&
                                  companionSeatsLabel != null)
                                const SizedBox(width: 10),
                              if (companionSeatsLabel case final seatsLabel?) ...[
                                Icon(Icons.event_seat_outlined,
                                    size: 12, color: colors.primary),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    seatsLabel,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.primary,
                                      fontWeight: FontWeight.w600,
                                      letterSpacing: 0.5,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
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
          ],
        ),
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
      primary: false,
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
    final day = log.watchedDate == null
        ? null
        : DateTime(log.watchedDate!.year, log.watchedDate!.month, log.watchedDate!.day);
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
  while (cells.length > 7 &&
      cells.sublist(cells.length - 7).every((d) => d == null)) {
    cells.removeRange(cells.length - 7, cells.length);
  }
  return cells;
}

bool _isSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
