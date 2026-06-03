import 'dart:io';

import 'package:csv/csv.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/log.dart';
import '../utils/watched_when.dart';

/// Exports the log list to a CSV file and opens the native share sheet.
class CsvService {
  CsvService._();
  static final CsvService instance = CsvService._();

  static const _columns = <String>[
    'id',
    'title',
    'tmdb_id',
    'poster_path',
    'release_year',
    'watched_date',
    'watched_time',
    'location_id',
    'house',
    'my_seat',
    'rating',
    'note',
    'created_at',
  ];

  Future<File> exportToFile(List<Log> logs) async {
    final rows = <List<dynamic>>[
      _columns,
      for (final l in logs)
        [
          l.id ?? '',
          l.title,
          l.tmdbId ?? '',
          l.posterPath ?? '',
          l.releaseYear ?? '',
          l.watchedDate != null ? watchedDateToJson(l.watchedDate!) : '',
          l.watchedTime != null ? watchedTimeToJson(l.watchedTime!) : '',
          l.locationId ?? '',
          l.house ?? '',
          l.mySeat ?? '',
          l.rating ?? '',
          l.note ?? '',
          l.createdAt.toIso8601String(),
        ],
    ];

    final csvString = const ListToCsvConverter().convert(rows);
    final dir = await getApplicationDocumentsDirectory();
    final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final file = File(p.join(dir.path, 'film_logs_$stamp.csv'));
    await file.writeAsString(csvString);
    return file;
  }

  Future<void> exportAndShare(List<Log> logs) async {
    final file = await exportToFile(logs);
    await Share.shareXFiles(
      [XFile(file.path, mimeType: 'text/csv')],
      subject: 'LMDb — log export',
    );
  }
}
