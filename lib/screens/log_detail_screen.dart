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
import 'companion_detail_screen.dart';
import 'location_detail_screen.dart';
import 'log_screen.dart';

class LogDetailScreen extends ConsumerStatefulWidget {
  const LogDetailScreen({super.key, required this.logId});
  final String logId;

  @override
  ConsumerState<LogDetailScreen> createState() =>
      _LogDetailScreenState();
}

class _LogDetailScreenState extends ConsumerState<LogDetailScreen> {
  Location? _location;

  @override
  void initState() {
    super.initState();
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

    if (log?.locationId != null) {
      _loadLocation(log!.locationId!);
    }

    final companionsAsync = ref.watch(logCompanionsProvider(widget.logId));

    final posterUrl = log?.posterPath == null
        ? null
        : 'https://image.tmdb.org/t/p/w500${log!.posterPath}';

    return Scaffold(
      body: log == null
          ? const Center(child: CircularProgressIndicator())
          : Stack(
              children: [
                CustomScrollView(
                  slivers: [
                    // ── poster header ──────────────────────────────────────
                    SliverAppBar(
                      expandedHeight: 350,
                      pinned: true,
                      automaticallyImplyLeading: false,
                      title: null,
                      flexibleSpace: FlexibleSpaceBar(
                        background: Stack(
                          fit: StackFit.expand,
                          children: [
                            Container(color: Theme.of(context).colorScheme.surfaceContainerHighest),
                            if (posterUrl != null)
                              Image.network(
                                posterUrl,
                                fit: BoxFit.cover,
                                gaplessPlayback: true,
                                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                              ),
                            const DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [Colors.transparent, Color(0xCC000000)],
                                  stops: [0.4, 1.0],
                                ),
                              ),
                            ),
                            // Title + year — bottom left
                            Positioned(
                              left: 16,
                              right: 100,
                              bottom: 14,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (log.releaseYear != null)
                                    Text(
                                      '${log.releaseYear}',
                                      style: TextStyle(
                                        color: Colors.white.withValues(alpha: 0.7),
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 1.2,
                                      ),
                                    ),
                                  Text(
                                    log.title,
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
                            // Rating — bottom right
                            if (log.rating != null)
                              Positioned(
                                right: 16,
                                bottom: 14,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.star_rounded,
                                        color: Theme.of(context).colorScheme.primary, size: 22),
                                    Text(
                                      log.rating!.toStringAsFixed(1),
                                      style: TextStyle(
                                        color: Theme.of(context).colorScheme.primary,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w800,
                                        shadows: const [Shadow(blurRadius: 6, color: Colors.black54)],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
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
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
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
                              'Date & time',
                              log.watchedAt == null
                                  ? null
                                  : DateFormat('EEE d MMM yyyy · HH:mm')
                                      .format(log.watchedAt!),
                            ),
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
                  child: _CircleButton(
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
                        _CircleButton(
                          icon: Icons.edit_outlined,
                          tooltip: 'Edit',
                          onTap: () => _edit(log),
                        ),
                        const SizedBox(width: 8),
                        _CircleButton(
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
