import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/companion.dart';
import '../models/log.dart';
import '../providers/companions_provider.dart';
import '../utils/scroll_insets.dart';
import '../utils/watched_when.dart';
import '../widgets/frosted_circle_button.dart';
import '../widgets/log_list_tile.dart';
import 'log_detail_screen.dart';

Widget _detailHeaderMetaRow(String label, String value) {
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        label,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.65),
          fontSize: 9,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
        ),
      ),
      const SizedBox(width: 6),
      Text(
        value,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.9),
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
        ),
      ),
    ],
  );
}

class CompanionDetailScreen extends ConsumerStatefulWidget {
  const CompanionDetailScreen({super.key, required this.companion});
  final Companion companion;

  @override
  ConsumerState<CompanionDetailScreen> createState() =>
      _CompanionDetailScreenState();
}

class _CompanionDetailScreenState
    extends ConsumerState<CompanionDetailScreen> {
  late Companion _companion;
  List<({Log log, String? seat})> _entries = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _companion = widget.companion;
    _load();
  }

  Future<void> _edit() async {
    final updated = await showDialog<Companion>(
      context: context,
      builder: (_) => _EditCompanionDialog(companion: _companion),
    );
    if (updated == null || !mounted) return;
    setState(() => _companion = updated);
    ref.invalidate(companionsProvider);
  }

  Future<void> _delete() async {
    // Check before confirming
    try {
      final count = await Supabase.instance.client
          .from('log_companions')
          .select()
          .eq('companion_id', _companion.id)
          .count();
      if (!mounted) return;
      if (count.count > 0) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '${count.count} log${count.count == 1 ? '' : 's'} with this companion — remove them first.'),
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
        title: const Text('Delete companion?'),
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
    await ref.read(companionsProvider.notifier).delete(_companion.id);
    ref.invalidate(companionCountsProvider);
    ref.invalidate(companionSeatsByLogProvider);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final rows = await Supabase.instance.client
          .from('log_companions')
          .select('seat, logs(*)')
          .eq('companion_id', widget.companion.id)
          .order('created_at', referencedTable: 'logs', ascending: false);

      if (!mounted) return;
      final entries = (rows as List).map((r) {
        final logJson = r['logs'] as Map<String, dynamic>;
        return (log: Log.fromJson(logJson), seat: r['seat'] as String?);
      }).toList();

      // Sort by watch date/time descending (nulls last).
      entries.sort((a, b) => compareLogsByWatched(a.log, b.log));

      setState(() {
        _entries = entries;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  // ── stats ──────────────────────────────────────────────────────────────────

  int get _total => _entries.length;

  int get _thisYear {
    final y = DateTime.now().year;
    return _entries
        .where((e) => e.log.watchedDate?.year == y)
        .length;
  }

  int get _thisMonth {
    final now = DateTime.now();
    return _entries
        .where((e) =>
            e.log.watchedDate?.year == now.year &&
            e.log.watchedDate?.month == now.month)
        .length;
  }

  // ── build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final topPadding = MediaQuery.of(context).padding.top;

    return Scaffold(
      body: Stack(
        children: [
          Column(
            children: [
              // ── fixed header ─────────────────────────────────────────
              SizedBox(
                height: 140 + topPadding,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Gradient background
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            cs.primaryContainer,
                            cs.primary.withValues(alpha: 0.8),
                          ],
                        ),
                      ),
                    ),
                    // Bottom scrim
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Colors.transparent, Color(0x80000000)],
                          stops: [0.5, 1.0],
                        ),
                      ),
                    ),
                    // Name — bottom left
                    Positioned(
                      left: 16,
                      right: 72,
                      bottom: 14,
                      child: Text(
                        _companion.name,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          shadows: [
                            Shadow(blurRadius: 6, color: Colors.black38),
                          ],
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    // Last together + avg rating — bottom right
                    if (!_loading)
                      Builder(builder: (context) {
                        final last = _entries
                            .map((e) => combinedWatchedDateTime(e.log))
                            .whereType<DateTime>()
                            .fold<DateTime?>(
                                null,
                                (a, b) =>
                                    a == null || b.isAfter(a) ? b : a);
                        final avg = averageLogRating(
                          _entries.map((e) => e.log),
                        );
                        if (last == null && avg == null) {
                          return const SizedBox.shrink();
                        }
                        return Positioned(
                          right: 16,
                          bottom: 14,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (avg != null)
                                _detailHeaderMetaRow(
                                  'AVG RATING',
                                  formatAverageRating(avg),
                                ),
                              if (last != null && avg != null)
                                const SizedBox(height: 4),
                              if (last != null)
                                _detailHeaderMetaRow(
                                  'LAST TOGETHER',
                                  DateFormat('d MMM yyyy')
                                      .format(last)
                                      .toUpperCase(),
                                ),
                            ],
                          ),
                        );
                      }),
                  ],
                ),
              ),

              // ── scrollable body ───────────────────────────────────────
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _load,
                  child: CustomScrollView(
                    slivers: [
                      if (_loading)
                        const SliverFillRemaining(
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else ...[
                        // ── stats (scroll away) ───────────────────────
                        SliverToBoxAdapter(
                          child: Padding(
                            padding:
                                const EdgeInsets.fromLTRB(16, 14, 16, 0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (_total > 0)
                                  Row(
                                    children: [
                                      _CountBadge(
                                          value: _total, label: 'Together'),
                                      const SizedBox(width: 10),
                                      _CountBadge(
                                          value: _thisYear,
                                          label: 'This year'),
                                      const SizedBox(width: 10),
                                      _CountBadge(
                                          value: _thisMonth,
                                          label: 'This month'),
                                    ],
                                  ),
                                if (_companion.notes?.isNotEmpty == true) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    _companion.notes!,
                                    style: theme.textTheme.bodyMedium
                                        ?.copyWith(
                                            color: cs.onSurfaceVariant),
                                  ),
                                ],
                                const SizedBox(height: 24),
                                Text(
                                  'FILMS WATCHED TOGETHER',
                                  style:
                                      theme.textTheme.labelMedium?.copyWith(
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

                        // ── log list ──────────────────────────────────
                        if (_entries.isEmpty)
                          const SliverFillRemaining(
                            child: Center(
                                child:
                                    Text('No films logged together yet.')),
                          )
                        else
                          SliverList(
                            delegate: SliverChildBuilderDelegate(
                              (_, i) {
                                final e = _entries[i];
                                return LogListTile(
                                  log: e.log,
                                  mode: LogListTileMode.companionDetail,
                                  onTap: () async {
                                    await Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => LogDetailScreen(
                                          logId: e.log.id!,
                                          posterPath: e.log.posterPath,
                                        ),
                                      ),
                                    );
                                    ref.invalidate(
                                        companionSeatsByLogProvider);
                                    _load();
                                  },
                                );
                              },
                              childCount: _entries.length,
                            ),
                          ),
                        SliverPadding(
                          padding: EdgeInsets.only(
                              bottom: scrollBottomInset(context)),
                          sliver:
                              const SliverToBoxAdapter(child: SizedBox.shrink()),
                        ),
                      ],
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
                  onTap: _edit,
                ),
                const SizedBox(width: 8),
                FrostedCircleButton(
                  icon: Icons.delete_outline,
                  tooltip: 'Delete',
                  onTap: _delete,
                ),
              ],
            ),
          ),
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

// ── log row ───────────────────────────────────────────────────────────────────

// ── edit dialog ───────────────────────────────────────────────────────────────

class _EditCompanionDialog extends ConsumerStatefulWidget {
  const _EditCompanionDialog({required this.companion});
  final Companion companion;

  @override
  ConsumerState<_EditCompanionDialog> createState() =>
      _EditCompanionDialogState();
}

class _EditCompanionDialogState
    extends ConsumerState<_EditCompanionDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _notesCtrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.companion.name);
    _notesCtrl = TextEditingController(text: widget.companion.notes ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Name is required.')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final updated = await ref
          .read(companionsProvider.notifier)
          .save(widget.companion.copyWith(
            name: name,
            notes: _notesCtrl.text.trim().isEmpty
                ? null
                : _notesCtrl.text.trim(),
          ));
      if (!mounted) return;
      Navigator.pop(context, updated);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not save: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Edit companion'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(labelText: 'Name *'),
            textCapitalization: TextCapitalization.words,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _notesCtrl,
            decoration: const InputDecoration(
              labelText: 'Notes',
              hintText: 'Optional',
            ),
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
          ),
        ],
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
              : const Text('Save'),
        ),
      ],
    );
  }
}
