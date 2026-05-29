import 'simplified_chinese_chars.dart';

/// Maps a search query's script to a TMDB `language` locale for search.
///
/// TMDB uses this to localize metadata and bias [poster_path] toward that
/// locale. Falls back to [en-US] for Latin and unknown scripts.
///
/// For Chinese, defaults to [zh-TW] when script is ambiguous — only uses
/// [zh-CN] when simplified-only characters are present (OpenCC 1:1 pairs).
String tmdbLanguageForQuery(String query) {
  final text = query.trim();
  if (text.isEmpty) return 'en-US';

  var hiragana = 0;
  var katakana = 0;
  var hangul = 0;
  var cjk = 0;
  var cyrillic = 0;
  var thai = 0;
  var arabic = 0;
  var devanagari = 0;

  for (final code in text.runes) {
    if (code >= 0x3040 && code <= 0x309F) {
      hiragana++;
    } else if (code >= 0x30A0 && code <= 0x30FF) {
      katakana++;
    } else if (code >= 0xAC00 && code <= 0xD7AF) {
      hangul++;
    } else if ((code >= 0x4E00 && code <= 0x9FFF) ||
        (code >= 0x3400 && code <= 0x4DBF)) {
      cjk++;
    } else if (code >= 0x0400 && code <= 0x04FF) {
      cyrillic++;
    } else if (code >= 0x0E00 && code <= 0x0E7F) {
      thai++;
    } else if ((code >= 0x0600 && code <= 0x06FF) ||
        (code >= 0x0750 && code <= 0x077F)) {
      arabic++;
    } else if (code >= 0x0900 && code <= 0x097F) {
      devanagari++;
    }
  }

  if (hiragana + katakana > 0) return 'ja-JP';
  if (hangul > 0) return 'ko-KR';
  if (cjk > 0) {
    return containsSimplifiedChinese(text) ? 'zh-CN' : 'zh-TW';
  }
  if (cyrillic > 0) return 'ru-RU';
  if (thai > 0) return 'th-TH';
  if (arabic > 0) return 'ar-SA';
  if (devanagari > 0) return 'hi-IN';

  return 'en-US';
}

/// TMDB sometimes uses `cn` instead of ISO 639-1 `zh` for Chinese films.
String? normalizeTmdbOriginalLanguage(String? code) {
  if (code == null || code.isEmpty) return null;
  if (code == 'cn') return 'zh';
  return code;
}

bool isChineseOriginalLanguage(String? code) {
  final normalized = normalizeTmdbOriginalLanguage(code);
  return normalized == 'zh';
}
