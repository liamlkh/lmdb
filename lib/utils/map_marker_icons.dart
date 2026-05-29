import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// Theme-colored [Icons.location_on] bitmap markers for the locations map.
class MapMarkerIcons {
  MapMarkerIcons({required this.icon});

  final BitmapDescriptor icon;

  /// Pin tip at the coordinate.
  static const Offset anchor = Offset(0.5, 1.0);

  static const IconData markerIcon = Icons.location_on;

  static Future<MapMarkerIcons> create(ColorScheme cs) async {
    return MapMarkerIcons(icon: await _render(cs: cs));
  }

  static Future<BitmapDescriptor> _render({required ColorScheme cs}) async {
    const logicalWidth = 34.0;
    const logicalHeight = 42.0;
    const pixelRatio = 3.0;
    final width = (logicalWidth * pixelRatio).round();
    final height = (logicalHeight * pixelRatio).round();
    final fontSize = 32.0 * pixelRatio;

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    final textPainter = TextPainter(textDirection: TextDirection.ltr)
      ..text = TextSpan(
        text: String.fromCharCode(markerIcon.codePoint),
        style: TextStyle(
          fontSize: fontSize,
          fontFamily: markerIcon.fontFamily,
          package: markerIcon.fontPackage,
          color: cs.primary,
          shadows: [
            Shadow(
              color: Colors.black.withValues(alpha: 0.2),
              blurRadius: 2 * pixelRatio,
              offset: Offset(0, 1 * pixelRatio),
            ),
          ],
        ),
      )
      ..layout();

    textPainter.paint(
      canvas,
      Offset(
        (width - textPainter.width) / 2,
        height - textPainter.height - 2 * pixelRatio,
      ),
    );

    final picture = recorder.endRecording();
    final image = await picture.toImage(width, height);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return BitmapDescriptor.bytes(
      byteData!.buffer.asUint8List(),
      width: logicalWidth,
      height: logicalHeight,
    );
  }
}
