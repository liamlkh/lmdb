import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/location.dart';
import '../models/log.dart';
import '../providers/companions_provider.dart';
import '../providers/logs_provider.dart';
import '../services/deep_link_service.dart';
import '../services/tmdb_service.dart';
import '../utils/scroll_insets.dart';
import '../utils/tmdb_language.dart';
import '../utils/watched_when.dart';
import '../widgets/frosted_circle_button.dart';
import 'companion_detail_screen.dart';
import 'location_detail_screen.dart';
import 'log_screen.dart';

const _logDetailHeaderHeight = 350.0;
const _posterAspectHeightFactor = 1.5; // 2:3 poster
const _tmdbPosterSizeCard = 'w154';
const _tmdbPosterSizePreview = 'w342';
const _tmdbPosterSizeFull = 'original';

String _tmdbPosterUrl(String path, {required String size}) =>
    'https://image.tmdb.org/t/p/$size$path';

class LogDetailScreen extends ConsumerStatefulWidget {
  const LogDetailScreen({
    super.key,
    required this.logId,
    this.posterPath,
  });

  final String logId;
  /// Cached card thumbnail path — shown immediately while log data loads.
  final String? posterPath;

  @override
  ConsumerState<LogDetailScreen> createState() =>
      _LogDetailScreenState();
}

class _LogDetailScreenState extends ConsumerState<LogDetailScreen> {
  Location? _location;
  int? _summaryTmdbId;
  String? _summary;
  bool _summaryLoading = false;
  String? _preloadedPosterPath;

  void _maybePreloadOriginalPoster(String? path) {
    if (path == null || path == _preloadedPosterPath) return;
    _preloadedPosterPath = path;
    precacheImage(
      NetworkImage(_tmdbPosterUrl(path, size: _tmdbPosterSizeFull)),
      context,
    ).ignore();
  }

  void _maybeFetchSummary(Log log) {
    final tmdbId = log.tmdbId;
    if (tmdbId == null) return;
    if (_summaryTmdbId == tmdbId) return;
    _summaryTmdbId = tmdbId;
    _fetchSummary(log);
  }

  Future<void> _fetchSummary(Log log) async {
    final tmdbId = log.tmdbId!;
    if (!TmdbService.instance.isConfigured) return;
    setState(() {
      _summaryLoading = true;
      _summary = null;
    });
    final match = await TmdbService.instance.fetchMovie(
      tmdbId,
      language: tmdbLanguageForQuery(log.title),
    );
    if (!mounted || _summaryTmdbId != tmdbId) return;
    final overview = match?.overview?.trim();
    setState(() {
      _summaryLoading = false;
      _summary = overview != null && overview.isNotEmpty ? overview : null;
    });
  }

  Log? _findLog(List<Log> logs) =>
      logs.where((l) => l.id == widget.logId).firstOrNull;

  Future<void> _loadLocation(String locationId) async {
    if (_location?.id == locationId) return;
    final row = await Supabase.instance.client
        .from('locations')
        .select()
        .eq('id', locationId)
        .maybeSingle();
    if (!mounted || row == null) return;
    setState(() => _location = Location.fromJson(row));
  }

  Future<void> _edit(Log log) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => LogScreen(log: log)),
    );
    if (changed == true) {
      ref.invalidate(logsProvider);
      ref.invalidate(logCompanionsProvider(widget.logId));
      ref.invalidate(companionSeatsByLogProvider);
    }
  }

  Future<void> _openLetterboxd(Log log) async {
    try {
      final ok = await DeepLinkService.instance.openLetterboxd(log);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open Letterboxd.')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open Letterboxd: $e')),
      );
    }
  }

  Future<void> _openImdb(Log log) async {
    try {
      final ok = await DeepLinkService.instance.openImdb(log);
      if (!ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open IMDb.')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open IMDb: $e')),
      );
    }
  }

  Future<void> _delete(Log log) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Delete log?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(logsProvider.notifier).delete(log.id!);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final logsAsync = ref.watch(logsProvider);
    final log = logsAsync.value == null ? null : _findLog(logsAsync.value!);
    final posterPath = log?.posterPath ?? widget.posterPath;

    if (log != null) {
      _maybeFetchSummary(log);
    }
    _maybePreloadOriginalPoster(posterPath);

    if (log?.locationId != null) {
      _loadLocation(log!.locationId!);
    }

    final companionsAsync = ref.watch(logCompanionsProvider(widget.logId));

    if (log == null) {
      return Scaffold(
        body: posterPath == null
            ? const Center(child: CircularProgressIndicator())
            : Stack(
                children: [
                  CustomScrollView(
                    slivers: [
                      SliverAppBar(
                        expandedHeight: _logDetailHeaderHeight,
                        pinned: true,
                        automaticallyImplyLeading: false,
                        flexibleSpace: FlexibleSpaceBar(
                          background: _LogDetailPosterHeader(
                            posterPath: posterPath,
                          ),
                        ),
                      ),
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    ],
                  ),
                  Positioned(
                    top: MediaQuery.of(context).padding.top + 8,
                    left: 12,
                    child: FrostedCircleButton(
                      icon: Icons.arrow_back,
                      tooltip: 'Back',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                ],
              ),
      );
    }

    return Scaffold(
      body: Stack(
        children: [
          CustomScrollView(
                  slivers: [
                    // ── poster header ──────────────────────────────────────
                    SliverAppBar(
                      expandedHeight: _logDetailHeaderHeight,
                      pinned: true,
                      stretch: true,
                      automaticallyImplyLeading: false,
                      title: null,
                      flexibleSpace: FlexibleSpaceBar(
                        collapseMode: CollapseMode.parallax,
                        stretchModes: const [
                          StretchMode.zoomBackground,
                        ],
                        background: _LogDetailPosterHeader(
                          posterPath: log.posterPath,
                          log: log,
                        ),
                      ),
                    ),

                    // ── content ────────────────────────────────────────────
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _ExternalButton(
                              label: 'LETTERBOXD',
                              onTap: () => _openLetterboxd(log),
                            ),
                            const SizedBox(width: 10),
                            _ExternalButton(
                              label: 'IMDB',
                              onTap: () => _openImdb(log),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          8,
                          16,
                          scrollBottomInset(context),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (_location != null)
                              _kvWidget(
                                'Location',
                                _LinkedButton(
                                  label: _location!.name,
                                  onTap: () => Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => LocationDetailScreen(
                                          location: _location!),
                                    ),
                                  ),
                                ),
                              )
                            else
                              _kv('Location', null),
                            _kv(
                              'Watch date',
                              log.watchedDate == null
                                  ? null
                                  : DateFormat('d MMM yyyy, EEEE')
                                      .format(log.watchedDate!),
                            ),
                            _kv('Watch time', formatWatchedTime(log)),
                            _kv('House', log.house),
                            _kv('Seat', log.mySeat),
                            _kv('Notes', log.note),
                            companionsAsync.when(
                              loading: () => const SizedBox.shrink(),
                              error: (_, __) => const SizedBox.shrink(),
                              data: (companions) {
                                if (companions.isEmpty) return const SizedBox.shrink();
                                return _kvWidget(
                                  'Companions',
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: companions.map((lc) {
                                      final companion = lc.companion;
                                      final name = companion?.name ?? lc.companionId;
                                      final seat = lc.seat;
                                      return _LinkedButton(
                                        label: seat?.isNotEmpty == true
                                            ? '$name ($seat)'
                                            : name,
                                        onTap: companion == null
                                            ? null
                                            : () => Navigator.push(
                                                  context,
                                                  MaterialPageRoute(
                                                    builder: (_) =>
                                                        CompanionDetailScreen(
                                                            companion: companion),
                                                  ),
                                                ),
                                      );
                                    }).toList(),
                                  ),
                                );
                              },
                            ),
                            if (log.sourceImagePath != null &&
                                File(log.sourceImagePath!).existsSync()) ...[
                              const SizedBox(height: 24),
                              Text('SOURCE SCREENSHOT',
                                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 2,
                                  )),
                              const SizedBox(height: 8),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.file(File(log.sourceImagePath!)),
                              ),
                            ],
                            if (log.tmdbId != null) ...[
                              const SizedBox(height: 24),
                              Text(
                                'SUMMARY',
                                style: Theme.of(context)
                                    .textTheme
                                    .labelMedium
                                    ?.copyWith(
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 2,
                                    ),
                              ),
                              const SizedBox(height: 8),
                              if (_summaryLoading)
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 12),
                                  child: Center(
                                    child: SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                  ),
                                )
                              else if (_summary != null)
                                Text(
                                  _summary!,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(height: 1.45),
                                )
                              else
                                Text(
                                  'No summary available.',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                ),
                            ],
                            const SizedBox(height: 16),
                          ],
                        ),
                      ),
                    ),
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
          // Edit + delete — top right
          Positioned(
                    top: MediaQuery.of(context).padding.top + 8,
                    right: 12,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FrostedCircleButton(
                          icon: Icons.edit_outlined,
                          tooltip: 'Edit',
                          onTap: () => _edit(log),
                        ),
                        const SizedBox(width: 8),
                        FrostedCircleButton(
                          icon: Icons.delete_outline,
                          tooltip: 'Delete',
                          onTap: () => _delete(log),
                        ),
                      ],
                    ),
          ),
        ],
      ),
    );
  }

  static const _keyStyle = TextStyle(
    fontSize: 10,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.2,
  );

  Widget _kv(String k, String? v) {
    if (v == null || v.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 110, child: Text(k.toUpperCase(), style: _keyStyle)),
          Expanded(child: Text(v, style: const TextStyle(fontWeight: FontWeight.w500))),
        ],
      ),
    );
  }

  Widget _kvWidget(String k, Widget child) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(width: 110, child: Text(k.toUpperCase(), style: _keyStyle)),
          Flexible(fit: FlexFit.loose, child: child),
        ],
      ),
    );
  }
}

class _ProgressiveTmdbImage extends StatelessWidget {
  const _ProgressiveTmdbImage({
    required this.posterPath,
    required this.previewSize,
    required this.fullSize,
    required this.fit,
    this.width,
    this.height,
    this.alignment = Alignment.center,
  });

  final String posterPath;
  final String previewSize;
  final String fullSize;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final previewUrl = _tmdbPosterUrl(posterPath, size: previewSize);
    final fullUrl = _tmdbPosterUrl(posterPath, size: fullSize);

    final preview = Image.network(
      previewUrl,
      fit: fit,
      alignment: alignment,
      gaplessPlayback: true,
      filterQuality: FilterQuality.low,
      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
    );

    final full = Image.network(
      fullUrl,
      fit: fit,
      alignment: alignment,
      gaplessPlayback: true,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || frame != null) return child;
        return const SizedBox.shrink();
      },
      errorBuilder: (_, __, ___) => const SizedBox.shrink(),
    );

    final stack = Stack(
      fit: StackFit.expand,
      alignment: alignment,
      children: [preview, full],
    );

    if (width != null || height != null) {
      return SizedBox(width: width, height: height, child: stack);
    }
    return stack;
  }
}

class _LogDetailPosterHeader extends StatelessWidget {
  const _LogDetailPosterHeader({
    required this.posterPath,
    this.log,
  });

  final String? posterPath;
  final Log? log;

  void _openFullScreen(BuildContext context, String posterPath) {
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierDismissible: true,
        barrierColor: Colors.black,
        pageBuilder: (_, __, ___) => _FullScreenPoster(posterPath: posterPath),
        transitionsBuilder: (_, anim, __, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final posterHeight = width * _posterAspectHeightFactor;

    return GestureDetector(
      onTap: posterPath != null
          ? () => _openFullScreen(context, posterPath!)
          : null,
      behavior: HitTestBehavior.opaque,
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.hardEdge,
        children: [
          ColoredBox(color: cs.surfaceContainerHighest),
          if (posterPath != null)
            Align(
              alignment: Alignment.bottomCenter,
              child: _ProgressiveTmdbImage(
                posterPath: posterPath!,
                previewSize: _tmdbPosterSizeCard,
                fullSize: _tmdbPosterSizeFull,
                width: width,
                height: posterHeight,
                fit: BoxFit.cover,
                alignment: Alignment.bottomCenter,
              ),
            ),
          const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Color(0xCC000000)],
                  stops: [0.4, 1.0],
                ),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 100,
            bottom: 14,
            child: IgnorePointer(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (log?.releaseYear != null)
                    Text(
                      '${log!.releaseYear}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.7),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                      ),
                    ),
                  if (log != null)
                    Text(
                      log!.title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        shadows: [Shadow(blurRadius: 8, color: Colors.black54)],
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          ),
          if (log?.rating != null)
            Positioned(
              right: 16,
              bottom: 14,
              child: IgnorePointer(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.star_rounded,
                      color: cs.primary,
                      size: 22,
                    ),
                    Text(
                      log!.rating!.toStringAsFixed(1),
                      style: TextStyle(
                        color: cs.primary,
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        shadows: const [
                          Shadow(blurRadius: 6, color: Colors.black54),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LinkedButton extends StatelessWidget {
  const _LinkedButton({
    required this.label,
    this.onTap,
  });
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IntrinsicWidth(
      child: Material(
        color: cs.primaryContainer.withValues(alpha: 0.5),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: cs.primary.withValues(alpha: 0.35), width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: cs.onPrimaryContainer,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }
}

class _ExternalButton extends StatelessWidget {
  const _ExternalButton({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surfaceContainerHighest,
      shape: const StadiumBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 2,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _FullScreenPoster extends StatelessWidget {
  const _FullScreenPoster({required this.posterPath});
  final String posterPath;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: () => Navigator.of(context).pop(),
        child: SizedBox.expand(
          child: InteractiveViewer(
            minScale: 0.8,
            maxScale: 4.0,
            child: Center(
              child: _ProgressiveTmdbImage(
                posterPath: posterPath,
                previewSize: _tmdbPosterSizePreview,
                fullSize: _tmdbPosterSizeFull,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
