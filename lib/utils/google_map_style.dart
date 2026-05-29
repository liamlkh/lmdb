import 'dart:convert';

import 'package:flutter/material.dart';

/// Dark minimal Google Maps JSON style (embedded; no Cloud Map ID required).
abstract final class GoogleMapStyle {
  GoogleMapStyle._();

  /// App-matched dark palette (see theme seed in [main.dart]).
  static const _canvas = Color(0xFF1A1110);
  static const _land = Color(0xFF231918);
  static const _roadLocal = Color(0xFF271D1C);
  static const _roadArterial = Color(0xFF322826);
  static const _roadHighway = Color(0xFF3D3231);
  static const _water = Color(0xFF171A21);
  static const _labelPrimary = Color(0xFFF1DEDC);
  static const _labelMuted = Color(0xFF6C5F5E);

  /// Fixed dark style — use when cloud Map ID is unavailable or unwanted.
  static String get darkJson {
    const canvas = _canvas;
    const land = _land;
    const road = _roadLocal;
    const roadArterial = _roadArterial;
    const roadHighway = _roadHighway;
    const water = _water;
    const label = _labelPrimary;
    const labelMuted = _labelMuted;

    return jsonEncode([
      {'elementType': 'geometry', 'stylers': [{'color': _hex(canvas)}]},
      {'elementType': 'labels.text.fill', 'stylers': [{'color': _hex(labelMuted)}]},
      {'elementType': 'labels.text.stroke', 'stylers': [{'color': _hex(canvas)}]},
      {
        'featureType': 'administrative',
        'elementType': 'geometry.stroke',
        'stylers': [{'color': _hex(roadArterial)}],
      },
      {
        'featureType': 'administrative.land_parcel',
        'elementType': 'labels.text.fill',
        'stylers': [{'color': _hex(labelMuted)}],
      },
      {
        'featureType': 'administrative.locality',
        'elementType': 'labels.text.fill',
        'stylers': [{'color': _hex(label)}],
      },
      {
        'featureType': 'landscape',
        'elementType': 'geometry',
        'stylers': [{'color': _hex(land)}],
      },
      {
        'featureType': 'poi',
        'elementType': 'geometry',
        'stylers': [{'color': _hex(land)}],
      },
      {
        'featureType': 'poi',
        'elementType': 'labels.icon',
        'stylers': [{'visibility': 'off'}],
      },
      {
        'featureType': 'poi.business',
        'elementType': 'labels.icon',
        'stylers': [{'visibility': 'off'}],
      },
      {
        'featureType': 'poi.medical',
        'elementType': 'geometry',
        'stylers': [{'color': _hex(land)}],
      },
      {
        'featureType': 'poi.park',
        'elementType': 'geometry',
        'stylers': [{'color': _hex(land)}],
      },
      {
        'featureType': 'poi.school',
        'elementType': 'geometry',
        'stylers': [{'color': _hex(land)}],
      },
      {
        'featureType': 'poi.sports_complex',
        'elementType': 'geometry',
        'stylers': [{'color': _hex(land)}],
      },
      {
        'featureType': 'road',
        'elementType': 'geometry',
        'stylers': [{'color': _hex(road)}],
      },
      {
        'featureType': 'road',
        'elementType': 'geometry.stroke',
        'stylers': [{'color': _hex(road)}],
      },
      {
        'featureType': 'road.arterial',
        'elementType': 'geometry',
        'stylers': [{'color': _hex(roadArterial)}],
      },
      {
        'featureType': 'road.highway',
        'elementType': 'geometry',
        'stylers': [{'color': _hex(roadHighway)}],
      },
      {
        'featureType': 'road.highway',
        'elementType': 'geometry.stroke',
        'stylers': [{'color': _hex(roadHighway)}],
      },
      {
        'featureType': 'road.local',
        'elementType': 'labels',
        'stylers': [{'visibility': 'off'}],
      },
      {
        'featureType': 'transit',
        'elementType': 'geometry',
        'stylers': [{'color': _hex(roadArterial)}],
      },
      {
        'featureType': 'transit.line',
        'elementType': 'geometry',
        'stylers': [{'color': _hex(roadArterial)}],
      },
      {
        'featureType': 'transit.station',
        'elementType': 'geometry',
        'stylers': [{'color': _hex(land)}],
      },
      {
        'featureType': 'transit.station',
        'elementType': 'labels.icon',
        'stylers': [{'visibility': 'off'}],
      },
      {
        'featureType': 'water',
        'elementType': 'geometry',
        'stylers': [{'color': _hex(water)}],
      },
      {
        'featureType': 'water',
        'elementType': 'labels.text.fill',
        'stylers': [{'color': _hex(labelMuted)}],
      },
    ]);
  }

  static String _hex(Color c) =>
      '#${c.toARGB32().toRadixString(16).substring(2).toUpperCase()}';
}
