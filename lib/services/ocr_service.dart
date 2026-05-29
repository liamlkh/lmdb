import 'dart:convert';
import 'dart:io';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;

import '../models/ocr_data.dart';
import '../utils/house_format.dart';
import '../utils/seat_format.dart';
import '../utils/title_case.dart';
import '../utils/watched_when.dart';

/// Sends a ticket screenshot to Gemini 2.5 Flash and parses the structured
/// JSON response into an [OcrData] record for pre-filling the edit screen.
///
/// Requires `GEMINI_API_KEY` in the bundled `.env` file.
class OcrService {
  OcrService._();
  static final OcrService instance = OcrService._();

  static const _endpoint =
      'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent';

  static const _prompt =
      'You are extracting log details from a cinema ticket screenshot. '
      'Return ONLY valid JSON with exactly these keys (use null for any field '
      'you cannot find):\n'
      '{\n'
      '  "movieTitle": string — the clean film title only, with no format or '
      'language qualifiers (e.g. "Attack on Titan: THE LAST ATTACK", never '
      '"Attack on Titan: THE LAST ATTACK (Japanese w/ e.s.t)"),\n'
      '  "screeningNote": string or null — any format/language/version info '
      'found in parentheses or brackets after the title, e.g. '
      '"Japanese w/ e.s.t", "IMAX", "Dubbed", "Subtitled" — omit if none,\n'
      '  "locationName": string (cinema/venue name),\n'
      '  "house": string (screen number only, e.g. "3" or "#15"; not full labels),\n'
      '  "showDateTime": "YYYY-MM-DDTHH:MM:SS" or null,\n'
      '  "seats": array of strings (every seat code on the ticket, compact '
      'form without hyphens, e.g. ["J14","J15"]) or null\n'
      '}\n'
      'Do not include any explanation, markdown, or text outside the JSON object.';

  Future<OcrData> extractFromImage(String imagePath) async {
    final apiKey = dotenv.maybeGet('GEMINI_API_KEY');
    if (apiKey == null || apiKey.isEmpty) {
      throw Exception('GEMINI_API_KEY is not set. Add it to your .env file.');
    }

    final imageBytes = await File(imagePath).readAsBytes();
    final base64Image = base64Encode(imageBytes);

    final requestBody = jsonEncode({
      'contents': [
        {
          'parts': [
            {
              'inlineData': {
                'mimeType': _mimeType(imagePath),
                'data': base64Image,
              },
            },
            {'text': _prompt},
          ],
        },
      ],
      'generationConfig': {
        'responseMimeType': 'application/json',
        'temperature': 0,
      },
    });

    final response = await http.post(
      Uri.parse('$_endpoint?key=$apiKey'),
      headers: {'Content-Type': 'application/json'},
      body: requestBody,
    );

    if (response.statusCode != 200) {
      throw Exception(
        'Gemini API error ${response.statusCode}: ${response.body}',
      );
    }

    final jsonText = _extractText(
      jsonDecode(response.body) as Map<String, dynamic>,
    );
    return _ocrDataFromJson(jsonText, sourceImagePath: imagePath);
  }

  String _extractText(Map<String, dynamic> response) {
    try {
      final candidates = response['candidates'] as List;
      final parts = candidates[0]['content']['parts'] as List;
      return parts[0]['text'] as String;
    } catch (_) {
      return '';
    }
  }

  OcrData _ocrDataFromJson(String jsonText,
      {required String sourceImagePath}) {
    try {
      final map = jsonDecode(jsonText.trim()) as Map<String, dynamic>;
      final when = splitWatchedDateTimeFromIso(map['showDateTime'] as String?);
      return OcrData(
        title: normalizeScannedTitle((map['movieTitle'] as String?) ?? ''),
        locationName: _readLocationName(map),
        house: normalizeHouse(map['house'] as String?),
        watchedDate: when.date,
        watchedTime: when.time,
        seats: _parseSeats(map),
        note: map['screeningNote'] as String?,
        sourceImagePath: sourceImagePath,
      );
    } catch (_) {
      return OcrData(title: '', sourceImagePath: sourceImagePath);
    }
  }

  String? _readLocationName(Map<String, dynamic> map) {
    for (final key in ['locationName', 'location', 'venue', 'cinema']) {
      final value = map[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    return null;
  }

  List<String> _parseSeats(Map<String, dynamic> map) {
    final seen = <String>{};
    final out = <String>[];

    void add(String? raw) {
      final s = normalizeSeat(raw);
      if (s == null) return;
      final key = s.toLowerCase();
      if (seen.add(key)) out.add(s);
    }

    final list = map['seats'];
    if (list is List) {
      for (final item in list) {
        add(item?.toString());
      }
    }
    // Legacy single-seat field from older prompts.
    add(map['mySeat'] as String?);
    return out;
  }

  String _mimeType(String path) {
    final ext = path.split('.').last.toLowerCase();
    return switch (ext) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      'heic' || 'heif' => 'image/heic',
      _ => 'image/jpeg',
    };
  }
}
