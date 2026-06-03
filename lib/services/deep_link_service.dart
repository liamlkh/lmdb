import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

import '../models/log.dart';
import 'tmdb_service.dart';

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

  /// `/tmdb/<id>/` 302s to `/film/<slug>/`. The native app routes the canonical
  /// film URL more reliably on cold start than the redirect endpoint.
  Future<Uri> _letterboxdLaunchUrl(Log log) async {
    final seed = letterboxdUrlFor(log);
    if (log.tmdbId == null) return seed;
    final canonical = await _resolveLetterboxdFilmUrl(seed);
    return canonical ?? seed;
  }

  Future<Uri?> _resolveLetterboxdFilmUrl(Uri seed) async {
    final client = HttpClient();
    try {
      final request = await client
          .headUrl(seed)
          .timeout(const Duration(seconds: 5));
      request.followRedirects = false;
      final response = await request.close().timeout(const Duration(seconds: 5));
      if (response.statusCode >= 300 && response.statusCode < 400) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location != null) {
          final resolved = seed.resolve(location);
          if (resolved.pathSegments.contains('film')) return resolved;
        }
      }
    } on Object {
      // fall back to the seed URL
    } finally {
      client.close();
    }
    return null;
  }

  Future<bool> openLetterboxd(Log log) async {
    final uri = await _letterboxdLaunchUrl(log);
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// IMDb film pages use `/title/tt<id>/`. When we have a TMDB ID we look up
  /// the IMDb ID via TMDB's external_ids API; otherwise fall back to search.
  Uri imdbUrlFor(Log log) {
    final query = log.releaseYear != null
        ? '${log.title} ${log.releaseYear}'
        : log.title;
    return Uri.parse(
      'https://www.imdb.com/find?q=${Uri.encodeComponent(query)}&s=tt&ttype=ft',
    );
  }

  Uri imdbTitleUrl(String imdbId) =>
      Uri.parse('https://www.imdb.com/title/$imdbId/');

  Future<Uri> _imdbLaunchUrl(Log log) async {
    if (log.tmdbId != null && TmdbService.instance.isConfigured) {
      final imdbId = await TmdbService.instance.fetchImdbId(log.tmdbId!);
      if (imdbId != null) return imdbTitleUrl(imdbId);
    }
    return imdbUrlFor(log);
  }

  Future<bool> openImdb(Log log) async {
    final uri = await _imdbLaunchUrl(log);
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
