/// Normalizes cinema seat codes to a compact form without hyphens.
///
/// Examples: `J-14` → `J14`, `j 14` → `J14`.
String? normalizeSeat(String? raw) {
  if (raw == null) return null;
  var s = raw.trim();
  if (s.isEmpty) return null;

  s = s.replaceAllMapped(
    RegExp(r'([A-Za-z])\s*-\s*(\d)', caseSensitive: false),
    (m) => '${m.group(1)}${m.group(2)}',
  );
  s = s.replaceAllMapped(
    RegExp(r'(\d)\s*-\s*([A-Za-z])', caseSensitive: false),
    (m) => '${m.group(1)}${m.group(2)}',
  );
  s = s.replaceAllMapped(
    RegExp(r'([A-Za-z])\s+(\d)', caseSensitive: false),
    (m) => '${m.group(1)}${m.group(2)}',
  );

  final rowSeat = RegExp(r'^([A-Za-z]+)(\d+)$', caseSensitive: false)
      .firstMatch(s);
  if (rowSeat != null) {
    return '${rowSeat.group(1)!.toUpperCase()}${rowSeat.group(2)}';
  }

  return s;
}
