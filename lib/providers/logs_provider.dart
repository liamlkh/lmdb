import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/log.dart';

class LogsNotifier extends AsyncNotifier<List<Log>> {
  SupabaseClient get _db => Supabase.instance.client;
  String get _uid => _db.auth.currentUser!.id;

  @override
  Future<List<Log>> build() async {
    final rows = await _db
        .from('logs')
        .select()
        .order('watched_date', ascending: false)
        .order('watched_time', ascending: false);
    return rows.map(Log.fromJson).toList();
  }

  Future<Log> create(Log log) async {
    final row = await _db
        .from('logs')
        .insert(log.toInsertJson(_uid))
        .select()
        .single();
    ref.invalidateSelf();
    return Log.fromJson(row);
  }

  Future<Log> updateLog(Log log) async {
    final row = await _db
        .from('logs')
        .update(log.toUpdateJson())
        .eq('id', log.id!)
        .select()
        .single();
    ref.invalidateSelf();
    return Log.fromJson(row);
  }

  Future<void> delete(String id) async {
    await _db.from('logs').delete().eq('id', id);
    ref.invalidateSelf();
  }
}

final logsProvider =
    AsyncNotifierProvider<LogsNotifier, List<Log>>(LogsNotifier.new);
