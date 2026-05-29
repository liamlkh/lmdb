import 'package:flutter/material.dart';

/// Parsed output from the OCR service — used to pre-fill the edit screen.
class OcrData {
  const OcrData({
    required this.title,
    this.locationName,
    this.house,
    this.watchedDate,
    this.watchedTime,
    this.seats = const [],
    this.note,
    this.sourceImagePath,
  });

  final String title;
  final String? locationName;
  final String? house;
  final DateTime? watchedDate;
  final TimeOfDay? watchedTime;
  final String? note;

  /// Every seat code found on the ticket (e.g. G12, G13).
  final List<String> seats;

  /// Single seat when [seats] has exactly one entry.
  String? get mySeat => seats.length == 1 ? seats.first : null;
  final String? sourceImagePath;
}
