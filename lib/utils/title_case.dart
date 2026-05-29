const _smallWords = {
  'a',
  'an',
  'the',
  'and',
  'but',
  'or',
  'nor',
  'for',
  'yet',
  'so',
  'in',
  'on',
  'at',
  'to',
  'from',
  'by',
  'of',
  'as',
  'vs',
  'via',
};

/// True when the title uses uppercase letters only (ignoring punctuation/digits).
bool isAllCapsTitle(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return false;

  var hasLetter = false;
  for (final unit in trimmed.codeUnits) {
    if (_isAsciiLetter(unit)) {
      hasLetter = true;
      if (_isAsciiLowercase(unit)) return false;
    }
  }
  return hasLetter;
}

/// Converts scan titles like `A MAN` to `A Man`; leaves mixed case unchanged.
String normalizeScannedTitle(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty || !isAllCapsTitle(trimmed)) return trimmed;
  return toTitleCase(trimmed);
}

String toTitleCase(String value) {
  final words = value.trim().split(RegExp(r'\s+'));
  if (words.isEmpty) return value;

  final out = <String>[];
  for (var i = 0; i < words.length; i++) {
    final word = words[i];
    final afterBreak = i > 0 && _endsWithSubtitleBreak(words[i - 1]);
    final capitalize = i == 0 ||
        i == words.length - 1 ||
        afterBreak ||
        !_isSmallWord(word);
    out.add(_formatWord(word, capitalize: capitalize));
  }
  return out.join(' ');
}

bool _endsWithSubtitleBreak(String word) {
  return RegExp(r'[:;]$').hasMatch(word);
}

bool _isSmallWord(String word) {
  final letters = RegExp(r'[A-Za-z]+').firstMatch(word)?.group(0);
  if (letters == null) return false;
  return _smallWords.contains(letters.toLowerCase());
}

String _formatWord(String word, {required bool capitalize}) {
  return word.replaceAllMapped(RegExp(r'[A-Za-z]+'), (match) {
    final text = match.group(0)!;
    if (capitalize) {
      return '${text[0].toUpperCase()}${text.substring(1).toLowerCase()}';
    }
    return text.toLowerCase();
  });
}

bool _isAsciiLetter(int unit) =>
    (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A);

bool _isAsciiLowercase(int unit) => unit >= 0x61 && unit <= 0x7A;
