import 'package:url_launcher/url_launcher.dart';

import '../models/log.dart';

/// Opens external apps/URLs for a log — Letterboxd today, extensible later.
class DeepLinkService {
  DeepLinkService._();
  static final DeepLinkService instance = DeepLinkService._();

  /// Letterboxd accepts `/tmdb/<id>/` and redirects to the canonical film page.
  /// Falls back to a title search if the log has no TMDB ID.
  Uri letterboxdUrlFor(Log log) {
    if (log.tmdbId != null) {
      return Uri.parse('https://letterboxd.com/tmdb/${log.tmdbId}/');
    }
    return Uri.parse(
      'https://letterboxd.com/search/films/${Uri.encodeComponent(log.title)}/',
    );
  }

  Future<bool> openLetterboxd(Log log) async {
    final uri = letterboxdUrlFor(log);
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// IMDb accepts `/title/tt<imdb_id>/`. Since we store the TMDB ID, we use
  /// the TMDB→IMDb redirect: `https://www.themoviedb.org/movie/<tmdb_id>/external`
  /// resolves IMDb IDs, but the simplest deep link is the TMDB find endpoint.
  /// We use IMDb's search as fallback when no TMDB ID is available.
  Uri imdbUrlFor(Log log) {
    final query = log.releaseYear != null
        ? '${log.title} ${log.releaseYear}'
        : log.title;
    return Uri.parse(
      'https://www.imdb.com/find?q=${Uri.encodeComponent(query)}&s=tt&ttype=ft',
    );
  }

  Future<bool> openImdb(Log log) async {
    final uri = imdbUrlFor(log);
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
