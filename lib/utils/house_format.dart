/// Normalizes screen/hall labels to `#N` when a number is present.
///
/// Examples: `House 3` → `#3`, `Salle #15` → `#15`, `Screen 12` → `#12`.
String? normalizeHouse(String? raw) {
  if (raw == null) return null;
  final s = raw.trim();
  if (s.isEmpty) return null;

  final hashMatch = RegExp(r'#\s*(\d+)').firstMatch(s);
  if (hashMatch != null) return '#${hashMatch.group(1)}';

  final numbers =
      RegExp(r'\d+').allMatches(s).map((m) => m.group(0)!).toList();
  if (numbers.isNotEmpty) return '#${numbers.last}';

  return s;
}
