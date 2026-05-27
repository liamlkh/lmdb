import 'dart:convert';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;

/// One TMDB search hit, narrowed to the fields the app actually uses.
class TmdbMatch {
  TmdbMatch({
    required this.id,
    required this.title,
    this.posterPath,
    this.releaseDate,
    this.voteAverage,
    this.overview,
  });

  final int id;
  final String title;
  final String? posterPath;
  final String? releaseDate;
  final double? voteAverage;
  final String? overview;

  /// Full URL for the poster (w342, decent quality for list/detail views).
  String? posterUrl() => posterPath == null
      ? null
      : 'https://image.tmdb.org/t/p/w342$posterPath';

  factory TmdbMatch.fromJson(Map<String, dynamic> j) => TmdbMatch(
        id: j['id'] as int,
        title: (j['title'] as String?) ?? (j['original_title'] as String?) ?? '',
        posterPath: j['poster_path'] as String?,
        releaseDate: j['release_date'] as String?,
        voteAverage: (j['vote_average'] as num?)?.toDouble(),
        overview: j['overview'] as String?,
      );
}

/// Thin client around TMDB's v3 search endpoint.
///
/// Configured via `TMDB_API_KEY` in the bundled .env file. If the key is
/// missing we fail soft (return empty results) rather than crashing — the
/// app is still useful without movie enrichment.
class TmdbService {
  TmdbService._();
  static final TmdbService instance = TmdbService._();

  static const _base = 'https://api.themoviedb.org/3';

  String? get _apiKey {
    final k = dotenv.maybeGet('TMDB_API_KEY');
    return (k == null || k.isEmpty) ? null : k;
  }

  bool get isConfigured => _apiKey != null;

  /// Returns up to [limit] matches for the given query. Empty list if the
  /// API key isn't set or the request fails.
  Future<List<TmdbMatch>> search(String query, {int limit = 5}) async {
    final key = _apiKey;
    if (key == null || query.trim().isEmpty) return const [];
    final uri = Uri.parse(
      '$_base/search/movie?api_key=$key&query=${Uri.encodeQueryComponent(query)}',
    );
    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const [];
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final results = (body['results'] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .map(TmdbMatch.fromJson)
          .toList();
      return results.take(limit).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Convenience: returns the top match, or null if there are none.
  Future<TmdbMatch?> bestMatch(String query) async {
    final results = await search(query, limit: 1);
    return results.isEmpty ? null : results.first;
  }
}
