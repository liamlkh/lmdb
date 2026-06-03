import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/log.dart';

TimeOfDay? parseWatchedTime(dynamic value) {
  if (value == null) return null;
  final parts = value.toString().split(':');
  if (parts.length < 2) return null;
  final hour = int.tryParse(parts[0]);
  final minute = int.tryParse(parts[1]);
  if (hour == null || minute == null) return null;
  return TimeOfDay(hour: hour, minute: minute);
}

String watchedDateToJson(DateTime date) {
  final y = date.year;
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

String watchedTimeToJson(TimeOfDay time) {
  final h = time.hour.toString().padLeft(2, '0');
  final m = time.minute.toString().padLeft(2, '0');
  return '$h:$m:00';
}

DateTime? parseWatchedDate(dynamic value) {
  if (value == null) return null;
  final parsed = DateTime.tryParse(value.toString());
  if (parsed == null) return null;
  return DateTime(parsed.year, parsed.month, parsed.day);
}

/// Combined date/time for sorting and comparisons. Date-only logs use midnight.
DateTime? combinedWatchedDateTime(Log log) {
  final date = log.watchedDate;
  if (date == null) return null;
  final time = log.watchedTime;
  if (time == null) {
    return DateTime(date.year, date.month, date.day);
  }
  return DateTime(date.year, date.month, date.day, time.hour, time.minute);
}

/// Sort key: watched_date desc, watched_time desc nulls last.
int compareLogsByWatched(Log a, Log b) {
  final da = a.watchedDate;
  final db = b.watchedDate;
  if (da == null && db == null) return 0;
  if (da == null) return 1;
  if (db == null) return -1;

  final dayA = DateTime(da.year, da.month, da.day);
  final dayB = DateTime(db.year, db.month, db.day);
  final dayCmp = dayB.compareTo(dayA);
  if (dayCmp != 0) return dayCmp;

  final ta = a.watchedTime;
  final tb = b.watchedTime;
  if (ta == null && tb == null) return 0;
  if (ta == null) return 1;
  if (tb == null) return -1;

  final ma = ta.hour * 60 + ta.minute;
  final mb = tb.hour * 60 + tb.minute;
  return mb.compareTo(ma);
}

/// location_id → most recent combined watch datetime.
Map<String, DateTime> latestWatchByLocation(Iterable<Log> logs) {
  final latest = <String, DateTime>{};
  for (final log in logs) {
    final locationId = log.locationId;
    final watched = combinedWatchedDateTime(log);
    if (locationId == null || watched == null) continue;
    final prev = latest[locationId];
    if (prev == null || watched.isAfter(prev)) {
      latest[locationId] = watched;
    }
  }
  return latest;
}

/// Sort by last logged watch date, then name. Never-logged items sort last.
int compareByLastLogged({
  required DateTime? aLatest,
  required DateTime? bLatest,
  required String aName,
  required String bName,
  bool descending = true,
}) {
  if (aLatest != null && bLatest != null) {
    final byDate = descending
        ? bLatest.compareTo(aLatest)
        : aLatest.compareTo(bLatest);
    if (byDate != 0) return byDate;
  } else if (aLatest != null) {
    return descending ? -1 : 1;
  } else if (bLatest != null) {
    return descending ? 1 : -1;
  }
  return aName.compareTo(bName);
}

String formatWatchedWhen(Log log, {bool uppercase = false}) {
  final date = log.watchedDate;
  if (date == null) return '—';

  final time = log.watchedTime;
  final formatted = time == null
      ? DateFormat('d MMM yyyy, EEE').format(date)
      : DateFormat('d MMM yyyy, EEE, HH:mm').format(
          DateTime(date.year, date.month, date.day, time.hour, time.minute),
        );
  return uppercase ? formatted.toUpperCase() : formatted;
}

String? formatWatchedTime(Log log) {
  final time = log.watchedTime;
  if (time == null) return null;
  return formatTimeOfDay(time);
}

String formatTimeOfDay(TimeOfDay time) {
  final h = time.hour.toString().padLeft(2, '0');
  final m = time.minute.toString().padLeft(2, '0');
  return '$h:$m';
}

/// Split an ISO-ish datetime string into date + time.
/// Date-only strings (no `T` or `:` time portion) → date with no time.
/// If a time is present in the string (including `T00:00:00`), it is kept.
({DateTime? date, TimeOfDay? time}) splitWatchedDateTimeFromIso(String? iso) {
  if (iso == null || iso.trim().isEmpty) return (date: null, time: null);
  final trimmed = iso.trim();
  final parsed = DateTime.tryParse(trimmed);
  if (parsed == null) return (date: null, time: null);
  final date = DateTime(parsed.year, parsed.month, parsed.day);
  final hasTime = trimmed.contains('T') ||
      RegExp(r'\d{1,2}:\d{2}').hasMatch(trimmed);
  if (!hasTime) return (date: date, time: null);
  return (date: date, time: TimeOfDay.fromDateTime(parsed));
}

/// Average of non-null log ratings, or null when none are rated.
double? averageLogRating(Iterable<Log> logs) {
  var sum = 0.0;
  var count = 0;
  for (final log in logs) {
    final rating = log.rating;
    if (rating == null) continue;
    sum += rating;
    count++;
  }
  return count == 0 ? null : sum / count;
}

/// Display text for [averageLogRating], e.g. `4.2` or `—`.
String formatAverageRating(double? average) =>
    average == null ? '—' : average.toStringAsFixed(1);
