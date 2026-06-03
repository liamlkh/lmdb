import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;

class PlaceResult {
  const PlaceResult({
    required this.placeId,
    required this.name,
    required this.address,
    this.latitude,
    this.longitude,
  });

  final String placeId;
  final String name;
  final String address;
  final double? latitude;
  final double? longitude;
}

class PlaceCoordinates {
  const PlaceCoordinates({required this.latitude, required this.longitude});

  final double latitude;
  final double longitude;
}

class _LatLng {
  const _LatLng(this.lat, this.lng);
  final double lat;
  final double lng;
}

/// Header image for a location, plus an optional setup hint when preview fails.
class LocationPreview {
  const LocationPreview({this.imageUrl, this.setupHint, this.isRealPhoto = false});
  final String? imageUrl;
  final String? setupHint;
  /// True only when [imageUrl] is a real place photo (not a static map tile).
  final bool isRealPhoto;

  static const mapsKeyRestrictionHint =
      'Map preview is blocked for this API key. In Google Cloud Console → '
      'Credentials → your API key → API restrictions, add Maps Static API. '
      '(Geocoding API too if you search by raw address.) '
      'Or set restrictions to "Don\'t restrict key" while testing.';
}

class PlacesService {
  PlacesService._();
  static final PlacesService instance = PlacesService._();

  static const _base = 'https://maps.googleapis.com/maps/api/place';
  static const _geocodeBase = 'https://maps.googleapis.com/maps/api/geocode';

  String? get _apiKey {
    final k = dotenv.maybeGet('GOOGLE_PLACES_API_KEY');
    return (k == null || k.isEmpty) ? null : k;
  }

  bool get isConfigured => _apiKey != null;

  /// `GOOGLE_MAP_STYLE=cloud` uses [googleMapId]; otherwise embedded dark JSON.
  bool get useCloudMapStyle =>
      dotenv.maybeGet('GOOGLE_MAP_STYLE')?.trim().toLowerCase() == 'cloud';

  /// Cloud Console map ID for the current platform (linked to your map style).
  ///
  /// Map IDs are per-platform in Google Cloud — use [GOOGLE_MAP_ID_IOS] /
  /// [GOOGLE_MAP_ID_ANDROID], or a single [GOOGLE_MAP_ID] fallback.
  String? get googleMapId {
    final platformKey = switch (defaultTargetPlatform) {
      TargetPlatform.iOS => 'GOOGLE_MAP_ID_IOS',
      TargetPlatform.android => 'GOOGLE_MAP_ID_ANDROID',
      _ => null,
    };
    final candidates = [
      if (platformKey != null) dotenv.maybeGet(platformKey),
      dotenv.maybeGet('GOOGLE_MAP_ID'),
    ];
    for (final raw in candidates) {
      if (raw == null) continue;
      final id = raw.trim();
      if (id.isNotEmpty) return id;
    }
    return null;
  }

  /// Resolves coordinates for a linked Google place id.
  Future<PlaceCoordinates?> coordinatesForPlaceId(String placeId) async {
    final key = _apiKey;
    if (key == null || placeId.isEmpty) return null;
    final coords = await _coordsFromPlaceId(placeId, key);
    if (coords == null) return null;
    return PlaceCoordinates(latitude: coords.lat, longitude: coords.lng);
  }

  /// Preview image for a linked place: venue photo when available, otherwise a
  /// static map centred on the address (typical for geocoded street addresses).
  Future<String?> getPhotoUrl(String placeId, {int maxWidth = 800}) async {
    final preview = await getLocationPreview(placeId, maxWidth: maxWidth);
    return preview.imageUrl;
  }

  Future<LocationPreview> getLocationPreview(
    String placeId, {
    int maxWidth = 800,
  }) async {
    final key = _apiKey;
    if (key == null) {
      return const LocationPreview(setupHint: 'Google Maps API key is missing.');
    }

    try {
      final details = await _fetchPlaceDetails(placeId, key);
      if (details != null) {
        final photoUrl = await _photoUrlFromDetails(details, key, maxWidth);
        if (photoUrl != null) {
          return LocationPreview(imageUrl: photoUrl, isRealPhoto: true);
        }
      }

      final coords = details?.coords ?? await _coordsFromPlaceId(placeId, key);
      if (coords == null) {
        return const LocationPreview(
          setupHint:
              'Could not resolve this place. Re-link it via Find on Google Maps.',
        );
      }

      final mapUrl = _staticMapUrl(
        lat: coords.lat,
        lng: coords.lng,
        maxWidth: maxWidth,
        key: key,
      );
      if (await _staticMapServesImage(mapUrl)) {
        return LocationPreview(imageUrl: mapUrl);
      }
      return const LocationPreview(
        setupHint: LocationPreview.mapsKeyRestrictionHint,
      );
    } catch (_) {
      return const LocationPreview(
        setupHint: 'Could not load map preview. Check your network and API key.',
      );
    }
  }

  Future<bool> _staticMapServesImage(String url) async {
    try {
      final res = await http.get(Uri.parse(url)).timeout(
            const Duration(seconds: 10),
          );
      if (res.statusCode != 200) return false;
      final contentType = res.headers['content-type'] ?? '';
      return contentType.startsWith('image/');
    } catch (_) {
      return false;
    }
  }

  Future<_PlaceDetails?> _fetchPlaceDetails(String placeId, String key) async {
    final uri = Uri.parse(
      '$_base/details/json'
      '?place_id=${Uri.encodeQueryComponent(placeId)}'
      '&fields=photos,geometry'
      '&key=$key',
    );
    final res = await http.get(uri).timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) return null;
    final body = jsonDecode(res.body) as Map<String, dynamic>;
    if (body['status'] != 'OK') return null;
    final result = body['result'] as Map<String, dynamic>?;
    if (result == null) return null;

    final photos = (result['photos'] as List?) ?? const [];
    final location =
        (result['geometry'] as Map<String, dynamic>?)?['location']
            as Map<String, dynamic>?;
    final lat = (location?['lat'] as num?)?.toDouble();
    final lng = (location?['lng'] as num?)?.toDouble();

    return _PlaceDetails(
      photos: photos.cast<Map<String, dynamic>>(),
      coords: lat != null && lng != null ? _LatLng(lat, lng) : null,
    );
  }

  Future<_LatLng?> _coordsFromPlaceId(String placeId, String key) async {
    final uri = Uri.parse(
      '$_geocodeBase/json'
      '?place_id=${Uri.encodeQueryComponent(placeId)}'
      '&key=$key',
    );
    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      if (body['status'] != 'OK') return null;
      final results = (body['results'] as List?) ?? const [];
      if (results.isEmpty) return null;
      final location = ((results.first as Map<String, dynamic>)['geometry']
          as Map<String, dynamic>?)?['location'] as Map<String, dynamic>?;
      final lat = (location?['lat'] as num?)?.toDouble();
      final lng = (location?['lng'] as num?)?.toDouble();
      if (lat == null || lng == null) return null;
      return _LatLng(lat, lng);
    } catch (_) {
      return null;
    }
  }

  /// Returns up to [maxCount] resolved photo URLs for a place.
  /// The Places API returns at most 10 photos; pass maxCount = 10 to get all.
  /// Returns an empty list if no API key, no photos, or fetch fails.
  Future<List<String>> fetchPhotoUrls(
    String placeId, {
    int maxCount = 10,
    int maxWidth = 800,
  }) async {
    final key = _apiKey;
    if (key == null) return const [];
    try {
      final details = await _fetchPlaceDetails(placeId, key);
      if (details == null || details.photos.isEmpty) return const [];
      final refs = details.photos
          .take(maxCount)
          .map((p) => p['photo_reference'] as String?)
          .whereType<String>()
          .toList();

      // Resolve all photo redirects in parallel for faster loading.
      Future<String> resolve(String ref) async {
        final apiUrl = Uri.parse('$_base/photo').replace(
          queryParameters: {
            'maxwidth': '$maxWidth',
            'photo_reference': ref,
            'key': key,
          },
        );
        try {
          final res =
              await http.get(apiUrl).timeout(const Duration(seconds: 12));
          if (res.statusCode == 200) {
            return res.request?.url.toString() ?? apiUrl.toString();
          }
        } catch (_) {}
        return apiUrl.toString();
      }

      final results = await Future.wait(
        refs.map(resolve),
        eagerError: false,
      );
      return results;
    } catch (_) {
      return const [];
    }
  }

  /// Resolves the Places photo redirect to a direct image URL.
  Future<String?> _photoUrlFromDetails(
    _PlaceDetails details,
    String key,
    int maxWidth,
  ) async {
    if (details.photos.isEmpty) return null;
    final ref = details.photos.first['photo_reference'] as String?;
    if (ref == null) return null;

    final apiUrl = Uri.parse('$_base/photo').replace(
      queryParameters: {
        'maxwidth': '$maxWidth',
        'photo_reference': ref,
        'key': key,
      },
    );

    try {
      final res = await http.get(apiUrl).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        return res.request?.url.toString() ?? apiUrl.toString();
      }
    } catch (_) {
      // Fall through to API URL — Image.network may still follow redirects.
    }
    return apiUrl.toString();
  }

  String _staticMapUrl({
    required double lat,
    required double lng,
    required int maxWidth,
    required String key,
  }) {
    final width = maxWidth.clamp(100, 640);
    final height = (width * 0.55).round().clamp(100, 640);
    return Uri.parse('https://maps.googleapis.com/maps/api/staticmap').replace(
      queryParameters: {
        'center': '$lat,$lng',
        'zoom': '16',
        'size': '${width}x$height',
        'scale': '2',
        'maptype': 'roadmap',
        'markers': 'color:red|$lat,$lng',
        'key': key,
      },
    ).toString();
  }

  /// Venue and address search via Places Autocomplete plus Text Search (which
  /// includes permanently closed businesses), with Geocoding fallback when both
  /// return nothing (e.g. a street address with no listing).
  Future<List<PlaceResult>> search(String input) async {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return const [];

    final results = await Future.wait([
      autocomplete(trimmed),
      textSearch(trimmed),
    ]);
    final merged = _mergePlaceResults([...results[0], ...results[1]]);
    if (merged.isNotEmpty) return merged;
    return geocode(trimmed);
  }

  List<PlaceResult> _mergePlaceResults(List<PlaceResult> items) {
    final seen = <String>{};
    final out = <PlaceResult>[];
    for (final item in items) {
      if (seen.add(item.placeId)) out.add(item);
    }
    return out;
  }

  String _displayName(String name, String? businessStatus) {
    switch (businessStatus) {
      case 'CLOSED_PERMANENTLY':
        return '$name (Closed)';
      case 'CLOSED_TEMPORARILY':
        return '$name (Temporarily closed)';
      default:
        return name;
    }
  }

  /// Finds venues by name, including businesses marked closed in Google Maps.
  Future<List<PlaceResult>> textSearch(String input) async {
    final key = _apiKey;
    if (key == null || input.trim().isEmpty) return const [];

    final uri = Uri.parse(
      '$_base/textsearch/json'
      '?query=${Uri.encodeQueryComponent(input)}'
      '&key=$key',
    );

    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const [];
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      if (body['status'] != 'OK' && body['status'] != 'ZERO_RESULTS') {
        return const [];
      }
      final results = (body['results'] as List? ?? const [])
          .cast<Map<String, dynamic>>();
      return results.map((r) {
        final placeId = r['place_id'] as String? ?? '';
        if (placeId.isEmpty) return null;
        final rawName = r['name'] as String? ?? '';
        final status = r['business_status'] as String?;
        final formatted = r['formatted_address'] as String? ?? '';
        final loc =
            (r['geometry'] as Map<String, dynamic>?)?['location']
                as Map<String, dynamic>?;
        final lat = (loc?['lat'] as num?)?.toDouble();
        final lng = (loc?['lng'] as num?)?.toDouble();
        return PlaceResult(
          placeId: placeId,
          name: _displayName(
            rawName.isNotEmpty ? rawName : formatted,
            status,
          ),
          address: formatted,
          latitude: lat,
          longitude: lng,
        );
      }).whereType<PlaceResult>().toList();
    } catch (_) {
      return const [];
    }
  }

  Future<List<PlaceResult>> autocomplete(String input) async {
    final key = _apiKey;
    if (key == null || input.trim().isEmpty) return const [];

    final uri = Uri.parse(
      '$_base/autocomplete/json'
      '?input=${Uri.encodeQueryComponent(input)}'
      '&key=$key',
    );

    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const [];
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      if (body['status'] != 'OK' && body['status'] != 'ZERO_RESULTS') {
        return const [];
      }
      final predictions = (body['predictions'] as List? ?? const [])
          .cast<Map<String, dynamic>>();
      return predictions.map((p) {
        final structured =
            p['structured_formatting'] as Map<String, dynamic>? ?? {};
        return PlaceResult(
          placeId: p['place_id'] as String,
          name: (structured['main_text'] as String?) ??
              p['description'] as String,
          address: (structured['secondary_text'] as String?) ?? '',
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Resolves a raw address string when Places Autocomplete has no match.
  Future<List<PlaceResult>> geocode(String address) async {
    final key = _apiKey;
    if (key == null || address.trim().isEmpty) return const [];

    final uri = Uri.parse(
      '$_geocodeBase/json'
      '?address=${Uri.encodeQueryComponent(address)}'
      '&key=$key',
    );

    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const [];
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      if (body['status'] != 'OK') return const [];
      final results = (body['results'] as List? ?? const [])
          .cast<Map<String, dynamic>>();
      return results.map((r) {
        final formatted = r['formatted_address'] as String? ?? '';
        final placeId = r['place_id'] as String? ?? '';
        if (placeId.isEmpty) return null;
        final loc =
            (r['geometry'] as Map<String, dynamic>?)?['location']
                as Map<String, dynamic>?;
        final lat = (loc?['lat'] as num?)?.toDouble();
        final lng = (loc?['lng'] as num?)?.toDouble();
        final parts = formatted.split(',');
        final name = parts.isNotEmpty ? parts.first.trim() : formatted;
        final rest = parts.length > 1
            ? parts.sublist(1).join(',').trim()
            : '';
        return PlaceResult(
          placeId: placeId,
          name: name.isNotEmpty ? name : formatted,
          address: rest,
          latitude: lat,
          longitude: lng,
        );
      }).whereType<PlaceResult>().toList();
    } catch (_) {
      return const [];
    }
  }
}

class _PlaceDetails {
  const _PlaceDetails({required this.photos, this.coords});
  final List<Map<String, dynamic>> photos;
  final _LatLng? coords;
}
