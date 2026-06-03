import 'package:flutter/material.dart';

enum LocationType {
  cinema,
  residential,
  flight,
  other;

  String get label => switch (this) {
        LocationType.cinema => 'Cinema',
        LocationType.residential => 'Residential',
        LocationType.flight => 'Flight',
        LocationType.other => 'Other',
      };

  IconData get icon => switch (this) {
        LocationType.cinema => Icons.movie_outlined,
        LocationType.residential => Icons.home_outlined,
        LocationType.flight => Icons.flight_outlined,
        LocationType.other => Icons.place_outlined,
      };

  // Schema stores 'others'; Dart uses 'other' for clean naming.
  String get dbValue => this == LocationType.other ? 'others' : name;

  static LocationType? fromDbString(String? s) {
    if (s == null) return null;
    if (s == 'others') return LocationType.other;
    return LocationType.values.where((e) => e.name == s).firstOrNull;
  }
}

/// A venue row from the `locations` table.
class Location {
  const Location({
    required this.id,
    required this.name,
    this.type,
    this.googlePlaceId,
    this.latitude,
    this.longitude,
    this.notes,
    this.imageUrl,
    this.createdAt,
  });

  final String id;
  final String name;
  final LocationType? type;
  final String? googlePlaceId;
  final double? latitude;
  final double? longitude;
  final String? notes;
  final String? imageUrl;
  final DateTime? createdAt;

  bool get hasCoordinates => latitude != null && longitude != null;

  IconData get icon {
    if (type != null) return type!.icon;
    if (name.toLowerCase() == 'flight') return LocationType.flight.icon;
    return Icons.place_outlined;
  }

  /// Used when inserting a new location (no id yet).
  Map<String, dynamic> toInsertJson() => {
        'name': name,
        if (type != null) 'type': type!.dbValue,
        if (googlePlaceId != null && googlePlaceId!.isNotEmpty)
          'google_place_id': googlePlaceId,
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        if (notes != null && notes!.isNotEmpty) 'notes': notes,
        if (imageUrl != null) 'image_url': imageUrl,
      };

  factory Location.fromJson(Map<String, dynamic> json) => Location(
        id: json['id'] as String,
        name: json['name'] as String,
        type: LocationType.fromDbString(json['type'] as String?),
        googlePlaceId: json['google_place_id'] as String?,
        latitude: (json['latitude'] as num?)?.toDouble(),
        longitude: (json['longitude'] as num?)?.toDouble(),
        notes: json['notes'] as String?,
        imageUrl: json['image_url'] as String?,
        createdAt: json['created_at'] != null
            ? DateTime.tryParse(json['created_at'] as String)
            : null,
      );

  Location copyWith({
    String? id,
    String? name,
    LocationType? type,
    String? googlePlaceId,
    double? latitude,
    double? longitude,
    Object? notes = _unset,
    Object? imageUrl = _unset,
  }) =>
      Location(
        id: id ?? this.id,
        name: name ?? this.name,
        type: type ?? this.type,
        googlePlaceId: googlePlaceId ?? this.googlePlaceId,
        latitude: latitude ?? this.latitude,
        longitude: longitude ?? this.longitude,
        notes: identical(notes, _unset) ? this.notes : notes as String?,
        imageUrl: identical(imageUrl, _unset) ? this.imageUrl : imageUrl as String?,
        createdAt: createdAt,
      );
}

const _unset = Object();
