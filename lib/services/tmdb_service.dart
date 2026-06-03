import 'dart:convert';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;

import '../utils/tmdb_language.dart';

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

  TmdbMatch copyWith({
    String? posterPath,
    String? title,
    String? releaseDate,
    double? voteAverage,
    String? overview,
  }) =>
      TmdbMatch(
        id: id,
        title: title ?? this.title,
        posterPath: posterPath ?? this.posterPath,
        releaseDate: releaseDate ?? this.releaseDate,
        voteAverage: voteAverage ?? this.voteAverage,
        overview: overview ?? this.overview,
      );

  factory TmdbMatch.fromJson(Map<String, dynamic> j) => TmdbMatch(
        id: j['id'] as int,
        title: (j['title'] as String?) ?? (j['original_title'] as String?) ?? '',
        posterPath: j['poster_path'] as String?,
        releaseDate: j['release_date'] as String?,
        voteAverage: (j['vote_average'] as num?)?.toDouble(),
        overview: j['overview'] as String?,
      );
}

/// A poster variant available for a TMDB film (by language or locale).
class TmdbPosterOption {
  TmdbPosterOption({
    required this.languageKey,
    required this.label,
    required this.posterPath,
    required this.sortOrder,
  });

  final String languageKey;
  final String label;
  final String posterPath;

  /// Stable display order (see [sectionPriority]).
  final int sortOrder;

  String posterUrl() => 'https://image.tmdb.org/t/p/w342$posterPath';

  /// Group title for section headers — regional labels stay as-is; numbered
  /// variants collapse to e.g. "Chinese" instead of "Chinese (3)".
  String get groupTitle {
    if (languageKey.contains('-')) return label;
    return label.replaceFirst(RegExp(r' \(\d+\)$'), '');
  }

  int get variantNumber {
    final match = RegExp(r' \((\d+)\)$').firstMatch(label);
    return match != null ? int.parse(match.group(1)!) : 1;
  }

  static bool _isChineseGroupTitle(String title) =>
      title == 'Chinese' || title.startsWith('Chinese (');

  /// Order within the Chinese block (original zh films show all Chinese first).
  static int _chinesePosterPriority(String groupTitle) {
    const order = {
      'Chinese': 0,
      'Chinese (Taiwan)': 1,
      'Chinese (Simplified)': 2,
      'Chinese (Hong Kong)': 3,
      'Chinese (Singapore)': 4,
    };
    return order[groupTitle] ?? 5;
  }

  int sectionPriority(String? movieOriginalLanguage) {
    if (isChineseOriginalLanguage(movieOriginalLanguage) &&
        _isChineseGroupTitle(groupTitle)) {
      return _chinesePosterPriority(groupTitle);
    }
    if (movieOriginalLanguage != null &&
        matchesMovieOriginalLanguage(movieOriginalLanguage)) {
      return 0;
    }
    if (groupTitle == 'No language') return 200;
    if (groupTitle == 'English') return 10;
    if (groupTitle == 'Chinese (Taiwan)') return 20;
    const otherChinese = {
      'Chinese (Simplified)': 21,
      'Chinese (Hong Kong)': 22,
      'Chinese (Singapore)': 23,
      'Chinese': 24,
    };
    if (otherChinese.containsKey(groupTitle)) {
      return otherChinese[groupTitle]!;
    }
    return 100;
  }

  /// Whether this poster belongs to the film's [originalLanguage] (ISO 639-1).
  /// Untagged TMDB posters (`none`) are not treated as original.
  /// Chinese regional locales are included when [originalLanguage] is `zh`.
  bool matchesMovieOriginalLanguage(String originalLanguage) {
    if (languageKey == 'none') return false;
    if (isChineseOriginalLanguage(originalLanguage)) return false;

    const chineseRegional = {'zh-CN', 'zh-TW', 'zh-HK', 'zh-SG'};
    if (chineseRegional.contains(languageKey)) return false;

    if (languageKey.contains('-')) {
      return languageKey.split('-').first == originalLanguage;
    }
    return languageKey.split('#').first == originalLanguage;
  }
}

/// Thin client around TMDB's v3 search endpoint.
///
/// Configured via `TMDB_API_KEY` in the bundled .env file. If the key is
/// missing we fail soft (return empty results) rather than crashing — the
/// app is still useful without movie enrichment.
///
/// Search passes a `language` locale inferred from the query script so
/// posters and metadata match the user's search language when TMDB has them.
class TmdbService {
  TmdbService._();
  static final TmdbService instance = TmdbService._();

  static const _base = 'https://api.themoviedb.org/3';
  static const _timeout = Duration(seconds: 8);

  /// Locales fetched via movie details to distinguish regional posters (e.g.
  /// zh-CN vs zh-TW) that share the same ISO 639-1 code in the images API.
  static const _posterDetailLocales = [
    'en-US',
    'zh-CN',
    'zh-TW',
    'zh-HK',
    'zh-SG',
    'ja-JP',
    'ko-KR',
    'fr-FR',
    'de-DE',
    'es-ES',
    'it-IT',
    'pt-BR',
    'ru-RU',
    'th-TH',
    'ar-SA',
    'hi-IN',
  ];

  static const _iso639Labels = {
    'en': 'English',
    'zh': 'Chinese',
    'ja': 'Japanese',
    'ko': 'Korean',
    'fr': 'French',
    'de': 'German',
    'es': 'Spanish',
    'it': 'Italian',
    'pt': 'Portuguese',
    'ru': 'Russian',
    'th': 'Thai',
    'ar': 'Arabic',
    'hi': 'Hindi',
    'cn': 'Chinese',
    'cs': 'Czech',
    'da': 'Danish',
    'el': 'Greek',
    'fi': 'Finnish',
    'he': 'Hebrew',
    'hu': 'Hungarian',
    'id': 'Indonesian',
    'ms': 'Malay',
    'nl': 'Dutch',
    'no': 'Norwegian',
    'pl': 'Polish',
    'ro': 'Romanian',
    'sv': 'Swedish',
    'tr': 'Turkish',
    'uk': 'Ukrainian',
    'vi': 'Vietnamese',
  };

  static const _localeLabels = {
    'en-US': 'English',
    'zh-CN': 'Chinese (Simplified)',
    'zh-TW': 'Chinese (Taiwan)',
    'zh-HK': 'Chinese (Hong Kong)',
    'zh-SG': 'Chinese (Singapore)',
    'ja-JP': 'Japanese',
    'ko-KR': 'Korean',
    'fr-FR': 'French',
    'de-DE': 'German',
    'es-ES': 'Spanish',
    'it-IT': 'Italian',
    'pt-BR': 'Portuguese (Brazil)',
    'ru-RU': 'Russian',
    'th-TH': 'Thai',
    'ar-SA': 'Arabic',
    'hi-IN': 'Hindi',
  };

  String? get _apiKey {
    final k = dotenv.maybeGet('TMDB_API_KEY');
    return (k == null || k.isEmpty) ? null : k;
  }

  bool get isConfigured => _apiKey != null;

  /// Returns up to [limit] matches for the given query. Empty list if the
  /// API key isn't set or the request fails.
  Future<List<TmdbMatch>> search(String query, {int limit = 5}) async {
    final key = _apiKey;
    final trimmed = query.trim();
    if (key == null || trimmed.isEmpty) return const [];
    final uri = Uri.parse('$_base/search/movie').replace(
      queryParameters: {
        'api_key': key,
        'query': trimmed,
        'language': tmdbLanguageForQuery(trimmed),
      },
    );
    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const [];
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      return (body['results'] as List? ?? const [])
          .cast<Map<String, dynamic>>()
          .map(TmdbMatch.fromJson)
          .take(limit)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Convenience: returns the top search hit, or null if there are none.
  Future<TmdbMatch?> bestMatch(String query) async {
    final results = await search(query, limit: 1);
    return results.isEmpty ? null : results.first;
  }

  /// Fetches the IMDb ID (e.g. `tt0133093`) for a TMDB movie, if known.
  Future<String?> fetchImdbId(int tmdbId) async {
    final key = _apiKey;
    if (key == null) return null;
    final uri = Uri.parse('$_base/movie/$tmdbId/external_ids').replace(
      queryParameters: {'api_key': key},
    );
    try {
      final res = await http.get(uri).timeout(_timeout);
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final imdbId = body['imdb_id'] as String?;
      if (imdbId == null || imdbId.isEmpty) return null;
      return imdbId;
    } catch (_) {
      return null;
    }
  }

  /// Fetches localized movie metadata (overview, rating, etc.) by TMDB id.
  Future<TmdbMatch?> fetchMovie(int id, {String? language}) async {
    final key = _apiKey;
    if (key == null) return null;
    final uri = Uri.parse('$_base/movie/$id').replace(
      queryParameters: {
        'api_key': key,
        'language': language ?? 'en-US',
      },
    );
    try {
      final res = await http.get(uri).timeout(_timeout);
      if (res.statusCode != 200) return null;
      return TmdbMatch.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// All posters from TMDB's images API (multiple per ISO language), plus
  /// locale-specific detail lookups for regional variants (zh-TW / zh-HK, etc.).
  Future<List<TmdbPosterOption>> posterOptionsForMovie(int movieId) async {
    final key = _apiKey;
    if (key == null) return const [];

    try {
      final imagesUri = Uri.parse('$_base/movie/$movieId/images').replace(
        queryParameters: {'api_key': key},
      );
      final movieUri = Uri.parse('$_base/movie/$movieId').replace(
        queryParameters: {'api_key': key},
      );
      final detailUris = _posterDetailLocales.map(
        (locale) => Uri.parse('$_base/movie/$movieId').replace(
          queryParameters: {'api_key': key, 'language': locale},
        ),
      );

      final responses = await Future.wait([
        http.get(imagesUri).timeout(_timeout),
        http.get(movieUri).timeout(_timeout),
        ...detailUris.map((uri) => http.get(uri).timeout(_timeout)),
      ]);

      String? originalLanguage;
      if (responses[1].statusCode == 200) {
        final movieBody = jsonDecode(responses[1].body) as Map<String, dynamic>;
        originalLanguage = normalizeTmdbOriginalLanguage(
          movieBody['original_language'] as String?,
        );
      }

      final options = <TmdbPosterOption>[];
      final seenPaths = <String>{};
      var nextSortOrder = 0;

      void addOption({
        required String languageKey,
        required String label,
        required String posterPath,
      }) {
        if (posterPath.isEmpty || !seenPaths.add(posterPath)) return;
        options.add(TmdbPosterOption(
          languageKey: languageKey,
          label: label,
          posterPath: posterPath,
          sortOrder: nextSortOrder++,
        ));
      }

      String baseLabelForIsoLang(String? lang) => lang == null
          ? 'No language'
          : (_iso639Labels[lang] ?? lang.toUpperCase());

      for (var i = 0; i < _posterDetailLocales.length; i++) {
        final res = responses[i + 2];
        if (res.statusCode != 200) continue;
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        final path = body['poster_path'] as String?;
        if (path == null || path.isEmpty) continue;
        final locale = _posterDetailLocales[i];
        addOption(
          languageKey: locale,
          label: _localeLabels[locale] ?? locale,
          posterPath: path,
        );
      }

      final imagesRes = responses.first;
      if (imagesRes.statusCode == 200) {
        final body = jsonDecode(imagesRes.body) as Map<String, dynamic>;
        final posters = (body['posters'] as List? ?? const [])
            .cast<Map<String, dynamic>>();

        final byLang = <String, List<Map<String, dynamic>>>{};
        for (final poster in posters) {
          final path = poster['file_path'] as String?;
          if (path == null || path.isEmpty) continue;
          final lang = poster['iso_639_1'] as String?;
          final langKey = lang ?? 'none';
          byLang.putIfAbsent(langKey, () => []).add(poster);
        }

        for (final langKey in (byLang.keys.toList()
          ..sort((a, b) {
            if (a == 'none') return 1;
            if (b == 'none') return -1;
            return a.compareTo(b);
          }))) {
          final entry = MapEntry(langKey, byLang[langKey]!);
          final lang = entry.key == 'none' ? null : entry.key;
          final baseLabel = baseLabelForIsoLang(lang);
          final sorted = List<Map<String, dynamic>>.from(entry.value)
            ..sort(
              (a, b) => ((b['vote_average'] as num?)?.toDouble() ?? 0)
                  .compareTo((a['vote_average'] as num?)?.toDouble() ?? 0),
            );

          var added = 0;
          for (final poster in sorted) {
            final path = poster['file_path'] as String?;
            if (path == null || path.isEmpty || seenPaths.contains(path)) {
              continue;
            }
            added++;
            addOption(
              languageKey: added == 1 ? entry.key : '${entry.key}#$added',
              label: added == 1 ? baseLabel : '$baseLabel ($added)',
              posterPath: path,
            );
          }
        }
      }

      options.sort((a, b) {
        final section = a
            .sectionPriority(originalLanguage)
            .compareTo(b.sectionPriority(originalLanguage));
        if (section != 0) return section;
        if (a.sectionPriority(originalLanguage) >= 100) {
          final title = a.groupTitle
              .toLowerCase()
              .compareTo(b.groupTitle.toLowerCase());
          if (title != 0) return title;
        }
        final variant = a.variantNumber.compareTo(b.variantNumber);
        if (variant != 0) return variant;
        return a.label.toLowerCase().compareTo(b.label.toLowerCase());
      });

      return [
        for (var i = 0; i < options.length; i++)
          TmdbPosterOption(
            languageKey: options[i].languageKey,
            label: options[i].label,
            posterPath: options[i].posterPath,
            sortOrder: i,
          ),
      ];
    } catch (_) {
      return const [];
    }
  }
}
