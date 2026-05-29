import '../models/location.dart';

String normalizeLocationName(String value) {
  return value
      .toLowerCase()
      .replaceAll(RegExp(r'[^\w\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// Best-effort match of an OCR venue string to a saved location.
Location? matchLocationByOcrName(String? ocrName, List<Location> locations) {
  final raw = ocrName?.trim();
  if (raw == null || raw.isEmpty || locations.isEmpty) return null;

  final lower = raw.toLowerCase();
  final normalized = normalizeLocationName(raw);

  for (final location in locations) {
    if (location.name.toLowerCase() == lower) return location;
  }

  for (final location in locations) {
    if (normalizeLocationName(location.name) == normalized) return location;
  }

  Location? best;
  var bestScore = -1;

  for (final location in locations) {
    final nameLower = location.name.toLowerCase();
    final nameNormalized = normalizeLocationName(location.name);
    final score = _containsMatchScore(
      ocrLower: lower,
      ocrNormalized: normalized,
      candidateLower: nameLower,
      candidateNormalized: nameNormalized,
    );
    if (score > bestScore) {
      bestScore = score;
      best = location;
    }
  }

  return bestScore > 0 ? best : null;
}

int _containsMatchScore({
  required String ocrLower,
  required String ocrNormalized,
  required String candidateLower,
  required String candidateNormalized,
}) {
  if (candidateLower.isEmpty || candidateNormalized.isEmpty) return -1;

  if (ocrLower.contains(candidateLower) || candidateLower.contains(ocrLower)) {
    return candidateLower.length;
  }
  if (ocrNormalized.contains(candidateNormalized) ||
      candidateNormalized.contains(ocrNormalized)) {
    return candidateNormalized.length;
  }
  return -1;
}
