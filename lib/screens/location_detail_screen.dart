import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/location.dart';
import '../models/log.dart';
import '../utils/scroll_insets.dart';
import '../utils/watched_when.dart';
import '../providers/companions_provider.dart';
import '../providers/locations_provider.dart';
import '../services/places_service.dart';
import '../utils/location_map_config.dart';
import '../utils/map_marker_icons.dart';
import '../widgets/edit_location_dialog.dart';
import '../widgets/frosted_circle_button.dart';
import '../widgets/log_list_tile.dart';
import 'log_detail_screen.dart';

// ── helpers ───────────────────────────────────────────────────────────────────

/// Returns the key with the highest count, or null if the map is empty.
K? _topKey<K>(Map<K, int> counts) {
  if (counts.isEmpty) return null;
  return counts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
}

/// Sentinel for filtering logs with no house (null or empty).
const _noHouseFilter = '__no_house__';

bool _logHasNoHouse(Log log) => log.house == null || log.house!.isEmpty;

bool _logMatchesHouseFilter(Log log, String? filterHouse) {
  if (filterHouse == null) return true;
  if (filterHouse == _noHouseFilter) return _logHasNoHouse(log);
  return log.house == filterHouse;
}

String _houseSeatKey(Log log) {
  final house = _logHasNoHouse(log) ? '' : log.house!;
  return '$house|${log.mySeat}';
}

// ── screen ────────────────────────────────────────────────────────────────────

class LocationDetailScreen extends ConsumerStatefulWidget {
  const LocationDetailScreen({super.key, required this.location});
  final Location location;

  @override
  ConsumerState<LocationDetailScreen> createState() =>
      _LocationDetailScreenState();
}

class _LocationDetailScreenState
    extends ConsumerState<LocationDetailScreen> {
  late Location _location;

  // Stats — loaded once from all logs at this location
  List<Log> _statsLogs = [];
  bool _statsLoading = true;

  // Pagination (filtered view)
  static const _pageSize = 20;
  final List<Log> _logs = [];
  bool _loading = false;
  bool _hasMore = true;

  // Active filters
  String? _filterHouse;
  String? _filterSeat;

  // Google Maps preview
  String? _photoUrl;
  String? _photoSetupHint;
  bool _photoLoading = false;
  bool _photoUnavailable = false;

  final _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    _location = widget.location;
    _scrollCtrl.addListener(_onScroll);
    _loadStats();
    _loadPage();
    if (_location.googlePlaceId != null) _fetchPhoto();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  // ── scroll ────────────────────────────────────────────────────────────────

  void _onScroll() {
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 120) {
      _loadPage();
    }
  }

  // ── data ──────────────────────────────────────────────────────────────────

  Future<void> _fetchPhoto() async {
    final placeId = _location.googlePlaceId;
    if (placeId == null || placeId.isEmpty) return;

    setState(() {
      _photoLoading = true;
      _photoUnavailable = false;
      _photoSetupHint = null;
    });

    final preview =
        await PlacesService.instance.getLocationPreview(placeId);
    if (!mounted) return;
    setState(() {
      _photoUrl = preview.isRealPhoto ? preview.imageUrl : null;
      _photoSetupHint = preview.setupHint;
      _photoLoading = false;
      _photoUnavailable = preview.imageUrl == null;
    });
  }

  /// Loads ALL logs for this location once — used for stats & filter options.
  Future<void> _loadStats() async {
    setState(() => _statsLoading = true);
    try {
      final rows = await Supabase.instance.client
          .from('logs')
          .select()
          .eq('location_id', _location.id)
          .order('watched_date', ascending: false)
          .order('watched_time', ascending: false);
      if (!mounted) return;
      setState(() {
        _statsLogs = (rows as List)
            .map((r) => Log.fromJson(r as Map<String, dynamic>))
            .toList();
        _statsLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _statsLoading = false);
    }
  }

  Future<void> _loadPage() async {
    if (_loading || !_hasMore) return;
    setState(() => _loading = true);
    try {
      final offset = _logs.length;
      var q = Supabase.instance.client
          .from('logs')
          .select()
          .eq('location_id', _location.id);

      if (_filterHouse != null) {
        if (_filterHouse == _noHouseFilter) {
          q = q.or('house.is.null,house.eq.');
        } else {
          q = q.eq('house', _filterHouse!);
        }
      }
      if (_filterSeat != null) q = q.eq('my_seat', _filterSeat!);

      final rows = await q
          .order('watched_date', ascending: false)
          .order('watched_time', ascending: false)
          .range(offset, offset + _pageSize - 1);

      if (!mounted) return;
      final newLogs = (rows as List)
          .map((r) => Log.fromJson(r as Map<String, dynamic>))
          .toList();

      setState(() {
        _logs.addAll(newLogs);
        _hasMore = newLogs.length >= _pageSize;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _refresh() async {
    setState(() {
      _logs.clear();
      _hasMore = true;
      _statsLogs = [];
      _statsLoading = true;
    });
    await Future.wait([_loadStats(), _loadPage()]);
  }

  // ── computed stats ────────────────────────────────────────────────────────

  /// house → visit count
  Map<String, int> get _houseCounts {
    final counts = <String, int>{};
    for (final l in _statsLogs) {
      if (l.house?.isNotEmpty == true) {
        counts[l.house!] = (counts[l.house!] ?? 0) + 1;
      }
    }
    return counts;
  }

  /// "house|seat" → visit count (empty house = no house).
  Map<String, int> get _houseSeatCounts {
    final counts = <String, int>{};
    for (final l in _statsLogs) {
      if (l.mySeat?.isNotEmpty == true) {
        final key = _houseSeatKey(l);
        counts[key] = (counts[key] ?? 0) + 1;
      }
    }
    return counts;
  }

  Set<String> get _allHouses =>
      _statsLogs.where((l) => l.house?.isNotEmpty == true).map((l) => l.house!).toSet();

  bool get _locationHasHouses =>
      _statsLogs.any((l) => l.house?.isNotEmpty == true);

  bool get _locationHasSeats =>
      _statsLogs.any((l) => l.mySeat?.isNotEmpty == true);

  bool get _showFilterBar => _locationHasHouses || _locationHasSeats;

  bool get _showSeatFilter =>
      _locationHasSeats && (!_locationHasHouses || _filterHouse != null);

  /// Seats scoped to the current house filter (or all seats when no houses).
  Set<String> get _seatsForFilter => _statsLogs
      .where((l) =>
          _logMatchesHouseFilter(l, _filterHouse) &&
          l.mySeat?.isNotEmpty == true)
      .map((l) => l.mySeat!)
      .toSet();

  // ── filters ───────────────────────────────────────────────────────────────

  void _setFilterHouse(String? house) {
    if (_filterHouse == house) return;
    setState(() {
      _filterHouse = house;
      _filterSeat = null; // reset seat when house changes
      _logs.clear();
      _hasMore = true;
    });
    _loadPage();
  }

  void _setFilterSeat(String? seat) {
    if (_filterSeat == seat) return;
    setState(() {
      _filterSeat = seat;
      _logs.clear();
      _hasMore = true;
    });
    _loadPage();
  }

  void _setHouseAndSeatFilters(String house, String seat) {
    if (_filterHouse == house && _filterSeat == seat) return;
    setState(() {
      _filterHouse = house;
      _filterSeat = seat;
      _logs.clear();
      _hasMore = true;
    });
    _loadPage();
  }

  void _clearFilters() {
    if (_filterHouse == null && _filterSeat == null) return;
    setState(() {
      _filterHouse = null;
      _filterSeat = null;
      _logs.clear();
      _hasMore = true;
    });
    _loadPage();
  }

  // ── delete ────────────────────────────────────────────────────────────────

  Future<void> _deleteLocation() async {
    // Check before confirming
    try {
      final count = await Supabase.instance.client
          .from('logs')
          .select()
          .eq('location_id', _location.id)
          .count();
      if (!mounted) return;
      if (count.count > 0) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '${count.count} log${count.count == 1 ? '' : 's'} at this location — remove them first.'),
        ));
        return;
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$e')));
      return;
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete location?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await Supabase.instance.client
        .from('locations')
        .delete()
        .eq('id', _location.id);
    ref.invalidate(locationsProvider);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  // ── edit ──────────────────────────────────────────────────────────────────

  Future<void> _editLocation() async {
    final updated = await showModalBottomSheet<Location>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(ctx).bottom,
        ),
        child: EditLocationDialog(location: _location),
      ),
    );
    if (updated == null || !mounted) return;
    setState(() {
      _location = updated;
      if (updated.googlePlaceId == null) {
        _photoUrl = null;
        _photoSetupHint = null;
        _photoUnavailable = false;
        _photoLoading = false;
      }
    });
    ref.invalidate(locationsProvider);
    if (updated.googlePlaceId != null) {
      _fetchPhoto();
    }
  }

  // ── count summary ────────────────────────────────────────────────────────

  Widget _buildCountSummary(ThemeData theme, ColorScheme cs) {
    final now = DateTime.now();
    final thisMonth = _statsLogs
        .where((l) =>
            l.watchedDate != null &&
            l.watchedDate!.year == now.year &&
            l.watchedDate!.month == now.month)
        .length;
    final thisYear = _statsLogs
        .where((l) => l.watchedDate != null && l.watchedDate!.year == now.year)
        .length;
    final total = _statsLogs.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _CountBadge(value: total, label: 'Total'),
            const SizedBox(width: 10),
            _CountBadge(value: thisYear, label: 'This year'),
            const SizedBox(width: 10),
            _CountBadge(value: thisMonth, label: 'This month'),
          ],
        ),
      ],
    );
  }

  String get _houseFilterLabel {
    if (_filterHouse == null) return 'House';
    if (_filterHouse == _noHouseFilter) return 'No house';
    return _filterHouse!;
  }

  Widget _buildFilterControls(List<String> allHouses) {
    final hasNoHouseLogs = _statsLogs.any(_logHasNoHouse);

    return Row(
      children: [
        if (_locationHasHouses) ...[
          PopupMenuButton<String>(
            tooltip: 'Filter by house',
            onSelected: (v) => _setFilterHouse(v.isEmpty ? null : v),
            itemBuilder: (_) => [
              if (_filterHouse != null)
                const PopupMenuItem(
                  value: '',
                  child: Text('All houses'),
                ),
              for (final h in allHouses)
                CheckedPopupMenuItem(
                  value: h,
                  checked: _filterHouse == h,
                  child: Text(h),
                ),
              if (hasNoHouseLogs)
                CheckedPopupMenuItem(
                  value: _noHouseFilter,
                  checked: _filterHouse == _noHouseFilter,
                  child: const Text('No house'),
                ),
            ],
            child: _FilterButton(
              icon: Icons.meeting_room_outlined,
              label: _houseFilterLabel,
              active: _filterHouse != null,
            ),
          ),
        ],
        if (_showSeatFilter) ...[
          if (_locationHasHouses) const SizedBox(width: 8),
          PopupMenuButton<String>(
            tooltip: 'Filter by seat',
            onSelected: (v) => _setFilterSeat(v.isEmpty ? null : v),
            itemBuilder: (_) {
              final seats = _seatsForFilter.toList()..sort();
              return [
                if (_filterSeat != null)
                  const PopupMenuItem(
                    value: '',
                    child: Text('Any seat'),
                  ),
                for (final s in seats)
                  CheckedPopupMenuItem(
                    value: s,
                    checked: _filterSeat == s,
                    child: Text(s),
                  ),
              ];
            },
            child: _FilterButton(
              icon: Icons.event_seat_outlined,
              label: _filterSeat ?? 'Seat',
              active: _filterSeat != null,
            ),
          ),
        ],
        if (_filterHouse != null || _filterSeat != null) ...[
          const SizedBox(width: 4),
          IconButton(
            onPressed: _clearFilters,
            icon: const Icon(Icons.close, size: 18),
            visualDensity: VisualDensity.compact,
            tooltip: 'Clear filters',
          ),
        ],
      ],
    );
  }

  // ── build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    final houseCounts = _houseCounts;
    final houseSeatCounts = _houseSeatCounts;
    final topHouse = _topKey(houseCounts);
    final topHouseSeatKey = _topKey(houseSeatCounts);
    String? topSeat;
    String? topSeatHouse;
    if (topHouseSeatKey != null) {
      final pipe = topHouseSeatKey.indexOf('|');
      if (pipe >= 0) {
        topSeatHouse = topHouseSeatKey.substring(0, pipe);
        topSeat = topHouseSeatKey.substring(pipe + 1);
      }
    }
    final favSeatDisplay = topSeat == null
        ? null
        : (topSeatHouse?.isEmpty ?? true)
            ? topSeat
            : '$topSeatHouse · $topSeat';

    final allHouses = _allHouses.toList()..sort();

    final topPadding = MediaQuery.of(context).padding.top;

    return Scaffold(
      body: Stack(
        children: [
          Column(
            children: [
              // ── fixed header (map / photo) ────────────────────────────
              SizedBox(
                height: 190 + topPadding,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(color: cs.surfaceContainerHighest),
                    // Priority: blank while photo loads → photo if available
                    // → map if no photo (either no placeId or photo failed).
                    if (_photoLoading && _location.googlePlaceId != null)
                      const SizedBox.shrink()
                    else if (_photoUrl != null)
                      Image.network(
                        _photoUrl!,
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        errorBuilder: (_, __, ___) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) {
                              setState(() {
                                _photoUrl = null;
                                _photoUnavailable = true;
                                _photoSetupHint ??=
                                    LocationPreview.mapsKeyRestrictionHint;
                              });
                            }
                          });
                          return const SizedBox.shrink();
                        },
                      )
                    else if (_location.hasCoordinates)
                      _DetailMapView(location: _location)
                    else if (_photoUnavailable &&
                        _location.googlePlaceId != null)
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.map_outlined,
                                size: 48,
                                color: cs.onSurfaceVariant
                                    .withValues(alpha: 0.4),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _photoSetupHint ??
                                    LocationPreview.mapsKeyRestrictionHint,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: cs.onSurfaceVariant
                                      .withValues(alpha: 0.7),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    // Gradient for legibility
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Color(0xA6000000)],
                          stops: [0.45, 1.0],
                        ),
                      ),
                    ),
                    // Name + type overlay — bottom left
                    Positioned(
                      left: 16,
                      right: 112,
                      bottom: 14,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_location.type != null)
                            Container(
                              margin: const EdgeInsets.only(bottom: 6),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.grey.withValues(alpha: 0.6),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                    color: Colors.white54, width: 1),
                              ),
                              child: Text(
                                _location.type!.label.toUpperCase(),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.5,
                                ),
                              ),
                            ),
                          Text(
                            _location.name,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              shadows: [
                                Shadow(blurRadius: 8, color: Colors.black54),
                              ],
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (_location.notes?.isNotEmpty == true) ...[
                            const SizedBox(height: 4),
                            Text(
                              _location.notes!,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.82),
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                height: 1.3,
                                shadows: const [
                                  Shadow(blurRadius: 8, color: Colors.black54),
                                ],
                              ),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ],
                      ),
                    ),
                    // Last visit — bottom right
                    if (!_statsLoading)
                      Builder(builder: (context) {
                        final last = _statsLogs
                            .map((l) => combinedWatchedDateTime(l))
                            .whereType<DateTime>()
                            .fold<DateTime?>(
                                null,
                                (a, b) =>
                                    a == null || b.isAfter(a) ? b : a);
                        if (last == null) return const SizedBox.shrink();
                        return Positioned(
                          right: 12,
                          bottom: 5,
                          child: Row(
                            children: [
                              Text(
                                'LAST LOGGED',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.65),
                                  fontSize: 9,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.2,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                DateFormat('d MMM yyyy')
                                    .format(last)
                                    .toUpperCase(),
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.9),
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.8,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                  ],
                ),
              ),

              // ── fixed stats ───────────────────────────────────────────
              if (_statsLoading)
                const LinearProgressIndicator(minHeight: 2)
              else if (_statsLogs.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: _buildCountSummary(theme, cs),
                ),
                if (topHouse != null || topSeat != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                    child: Row(
                      children: [
                        if (topHouse != null)
                          Expanded(
                            child: _StatTile(
                              icon: Icons.meeting_room_outlined,
                              label: 'Favourite house',
                              value: topHouse,
                              count: houseCounts[topHouse]!,
                              onTap: () => _setFilterHouse(topHouse),
                            ),
                          ),
                        if (topHouse != null && topSeat != null)
                          const SizedBox(width: 8),
                        if (topSeat != null && favSeatDisplay != null)
                          Expanded(
                            child: _StatTile(
                              icon: Icons.event_seat_outlined,
                              label: 'Favourite seat',
                              value: favSeatDisplay,
                              count: houseSeatCounts[topHouseSeatKey!]!,
                              onTap: () {
                                final seat = topSeat;
                                if (seat == null) return;
                                if (_locationHasHouses) {
                                  final house = topSeatHouse;
                                  _setHouseAndSeatFilters(
                                    house == null || house.isEmpty
                                        ? _noHouseFilter
                                        : house,
                                    seat,
                                  );
                                } else {
                                  _setFilterSeat(seat);
                                }
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
              const SizedBox(height: 6),

              // ── scrollable body ───────────────────────────────────────
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _refresh,
                  child: CustomScrollView(
                    controller: _scrollCtrl,
                    slivers: [
                      // ── house filter (sticky) ─────────────────────────
                      if (_showFilterBar)
                        SliverPersistentHeader(
                          pinned: true,
                          delegate: _StickyFilterHeaderDelegate(
                            child: Padding(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 8, 16, 8),
                              child: _buildFilterControls(allHouses),
                            ),
                          ),
                        ),

                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'FILMS WATCHED HERE',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 2,
                                ),
                              ),
                              const SizedBox(height: 12),
                              const Divider(height: 1),
                            ],
                          ),
                        ),
                      ),

                      // ── log list ──────────────────────────────────────
                      if (_logs.isEmpty && !_loading && !_hasMore)
                        const SliverFillRemaining(
                          child: Center(
                              child: Text('No logs at this location yet.')),
                        )
                      else
                        SliverPadding(
                          padding: EdgeInsets.only(
                              bottom: scrollBottomInset(context)),
                          sliver: SliverList(
                            delegate: SliverChildBuilderDelegate(
                              (_, i) {
                                if (i < _logs.length) {
                                  return LogListTile(
                                    log: _logs[i],
                                    onTap: () async {
                                      await Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => LogDetailScreen(
                                              logId: _logs[i].id!),
                                        ),
                                      );
                                      ref.invalidate(
                                          companionSeatsByLogProvider);
                                      _refresh();
                                    },
                                  );
                                }
                                if (_loading) {
                                  return const Padding(
                                    padding: EdgeInsets.all(24),
                                    child: Center(
                                        child: CircularProgressIndicator()),
                                  );
                                }
                                return const SizedBox.shrink();
                              },
                              childCount: _logs.length + 1,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          // Back button — top left
          Positioned(
            top: topPadding + 8,
            left: 12,
            child: FrostedCircleButton(
              icon: Icons.arrow_back,
              tooltip: 'Back',
              onTap: () => Navigator.of(context).pop(),
            ),
          ),
          // Edit + delete — top right, horizontal
          Positioned(
            top: topPadding + 8,
            right: 12,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FrostedCircleButton(
                  icon: Icons.edit_outlined,
                  tooltip: 'Edit',
                  onTap: _editLocation,
                ),
                const SizedBox(width: 8),
                FrostedCircleButton(
                  icon: Icons.delete_outline,
                  tooltip: 'Delete',
                  onTap: _deleteLocation,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ── sticky filter header ─────────────────────────────────────────────────────

class _StickyFilterHeaderDelegate extends SliverPersistentHeaderDelegate {
  _StickyFilterHeaderDelegate({required this.child});

  final Widget child;

  static const _height = 56.0;

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      elevation: overlapsContent ? 1 : 0,
      shadowColor: Colors.black26,
      child: Align(
        alignment: Alignment.centerLeft,
        child: child,
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _StickyFilterHeaderDelegate oldDelegate) =>
      oldDelegate.child != child;
}

// ── filter button ────────────────────────────────────────────────────────────

class _FilterButton extends StatelessWidget {
  const _FilterButton({
    required this.icon,
    required this.label,
    required this.active,
  });
  final IconData icon;
  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: active ? cs.primaryContainer : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: active ? cs.primary : cs.outlineVariant,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon,
              size: 14,
              color:
                  active ? cs.onPrimaryContainer : cs.onSurfaceVariant),
          const SizedBox(width: 6),
          Text(
            label.toUpperCase(),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
              color: active ? cs.onPrimaryContainer : cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 2),
          Icon(Icons.arrow_drop_down,
              size: 16,
              color:
                  active ? cs.onPrimaryContainer : cs.onSurfaceVariant),
        ],
      ),
    );
  }
}

// ── count badge ───────────────────────────────────────────────────────────────

class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.value, required this.label});
  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            Text(
              '$value',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
                color: cs.primary,
              ),
            ),
            Text(label.toUpperCase(),
                style: theme.textTheme.labelSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2)),
          ],
        ),
      ),
    );
  }
}

// ── stat tile ─────────────────────────────────────────────────────────────────

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.count,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final int count;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Material(
      color: cs.primaryContainer.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(icon, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label.toUpperCase(),
                        style: theme.textTheme.labelSmall?.copyWith(
                            color: cs.onSurfaceVariant,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2)),
                    Text(value,
                        style: theme.textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.w700),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                    Text(
                      (count == 1 ? '1 log' : '$count logs').toUpperCase(),
                      style: theme.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.8),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── detail map ────────────────────────────────────────────────────────────────

/// Non-interactive map shown in the fixed header when no photo is available.
/// Uses the same cloud Map ID and custom marker as the locations tab.
class _DetailMapView extends StatefulWidget {
  const _DetailMapView({required this.location});
  final Location location;

  @override
  State<_DetailMapView> createState() => _DetailMapViewState();
}

class _DetailMapViewState extends State<_DetailMapView> {
  static const _zoom = 16.5;

  // Resolved once at init — never updated on parent rebuilds so the
  // GoogleMap widget's mapId/style props stay constant and the cloud
  // style is not inadvertently cleared by Flutter's diff algorithm.
  late final String? _mapId;
  late final String? _style;

  BitmapDescriptor? _markerIcon;

  @override
  void initState() {
    super.initState();
    final config = LocationMapStyleConfig.resolve();
    _mapId = config.mapId;
    _style = config.style;
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadMarker());
  }

  Future<void> _loadMarker() async {
    if (!mounted) return;
    final cs = Theme.of(context).colorScheme;
    final icons = await MapMarkerIcons.create(cs);
    if (mounted) setState(() => _markerIcon = icons.icon);
  }

  @override
  Widget build(BuildContext context) {
    final target = LatLng(widget.location.latitude!, widget.location.longitude!);

    return GoogleMap(
      initialCameraPosition: CameraPosition(target: target, zoom: _zoom),
      mapId: _mapId,
      style: _style,
      mapType: MapType.normal,
      scrollGesturesEnabled: false,
      zoomGesturesEnabled: false,
      rotateGesturesEnabled: false,
      tiltGesturesEnabled: false,
      myLocationButtonEnabled: false,
      zoomControlsEnabled: false,
      compassEnabled: false,
      buildingsEnabled: true,
      markers: {
        Marker(
          markerId: const MarkerId('detail-pin'),
          position: target,
          icon: _markerIcon ?? BitmapDescriptor.defaultMarker,
          anchor: MapMarkerIcons.anchor,
        ),
      },
    );
  }
}

// ── log row ───────────────────────────────────────────────────────────────────

