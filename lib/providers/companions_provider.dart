import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/companion.dart';
import '../models/log_companion.dart';
import '../utils/watched_when.dart';
import 'logs_provider.dart';

class CompanionsNotifier extends AsyncNotifier<List<Companion>> {
  SupabaseClient get _db => Supabase.instance.client;

  @override
  Future<List<Companion>> build() async {
    final rows =
        await _db.from('companions').select().order('name');
    return rows.map(Companion.fromJson).toList();
  }

  /// Deletes a companion. Throws if they appear in any log_companions rows.
  Future<void> delete(String companionId) async {
    final count = await _db
        .from('log_companions')
        .select()
        .eq('companion_id', companionId)
        .count();
    if (count.count > 0) {
      throw Exception(
          '${count.count} log${count.count == 1 ? '' : 's'} with this companion — remove them first.');
    }
    await _db.from('companions').delete().eq('id', companionId);
    ref.invalidateSelf();
  }

  /// Inserts a brand-new companion and returns it.
  Future<Companion> create(String name, {String? notes}) async {
    final uid = _db.auth.currentUser!.id;
    final row = await _db
        .from('companions')
        .insert({'user_id': uid, 'name': name, if (notes != null) 'notes': notes})
        .select()
        .single();
    ref.invalidateSelf();
    return Companion.fromJson(row);
  }

  /// Updates name and/or notes on an existing companion.
  Future<Companion> save(Companion companion) async {
    final row = await _db
        .from('companions')
        .update({
          'name': companion.name,
          'notes': companion.notes,
        })
        .eq('id', companion.id)
        .select()
        .single();
    ref.invalidateSelf();
    return Companion.fromJson(row);
  }

  /// Inserts or finds an existing companion by name (unique per user).
  Future<Companion> upsert(String name) async {
    final uid = _db.auth.currentUser!.id;
    final row = await _db
        .from('companions')
        .upsert(
          {'user_id': uid, 'name': name},
          onConflict: 'user_id,name',
        )
        .select()
        .single();
    ref.invalidateSelf();
    return Companion.fromJson(row);
  }
}

final companionsProvider =
    AsyncNotifierProvider<CompanionsNotifier, List<Companion>>(
        CompanionsNotifier.new);

/// Companions attached to a specific log (includes seat from the junction row).
final logCompanionsProvider =
    FutureProvider.family<List<LogCompanion>, String>((ref, logId) async {
  final rows = await Supabase.instance.client
      .from('log_companions')
      .select('log_id, companion_id, seat, companions(id, user_id, name, notes)')
      .eq('log_id', logId);
  return rows.map(LogCompanion.fromJson).toList();
});

/// log_id → companion seat labels for that log (non-empty seats only).
final companionSeatsByLogProvider =
    FutureProvider<Map<String, List<String>>>((ref) async {
  final rows = await Supabase.instance.client
      .from('log_companions')
      .select('log_id, seat');
  final map = <String, List<String>>{};
  for (final r in rows as List) {
    final logId = r['log_id'] as String?;
    final seat = r['seat'] as String?;
    if (logId == null || seat == null || seat.isEmpty) continue;
    map.putIfAbsent(logId, () => []).add(seat);
  }
  return map;
});

/// companion_id → number of logs shared with them.
final companionCountsProvider = FutureProvider<Map<String, int>>((ref) async {
  final rows = await Supabase.instance.client
      .from('log_companions')
      .select('companion_id');
  final counts = <String, int>{};
  for (final r in rows as List) {
    final id = r['companion_id'] as String;
    counts[id] = (counts[id] ?? 0) + 1;
  }
  return counts;
});

/// companion_id → most recent watch date among shared logs.
final companionLastWatchedProvider =
    FutureProvider<Map<String, DateTime>>((ref) async {
  final logs = await ref.watch(logsProvider.future);
  final watchedByLogId = {
    for (final l in logs)
      if (l.id != null && l.watchedDate != null)
        l.id!: combinedWatchedDateTime(l)!,
  };
  final rows = await Supabase.instance.client
      .from('log_companions')
      .select('log_id, companion_id');
  final latest = <String, DateTime>{};
  for (final r in rows as List) {
    final logId = r['log_id'] as String?;
    final companionId = r['companion_id'] as String?;
    final watched = logId != null ? watchedByLogId[logId] : null;
    if (companionId == null || watched == null) continue;
    final prev = latest[companionId];
    if (prev == null || watched.isAfter(prev)) {
      latest[companionId] = watched;
    }
  }
  return latest;
});

/// Replaces all log_companions rows for [logId] with [entries].
Future<void> saveLogCompanions(
  SupabaseClient db,
  String logId,
  List<({String companionId, String? seat})> entries,
) async {
  await db.from('log_companions').delete().eq('log_id', logId);
  if (entries.isEmpty) return;
  await db.from('log_companions').insert([
    for (final e in entries)
      {
        'log_id': logId,
        'companion_id': e.companionId,
        if (e.seat?.isNotEmpty == true) 'seat': e.seat,
      }
  ]);
}
