enum LocationType {
  cinema,
  residential,
  other;

  String get label => switch (this) {
        LocationType.cinema => 'Cinema',
        LocationType.residential => 'Residential',
        LocationType.other => 'Other',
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
    this.createdAt,
  });

  final String id;
  final String name;
  final LocationType? type;
  final String? googlePlaceId;
  final DateTime? createdAt;

  /// Used when inserting a new location (no id yet).
  Map<String, dynamic> toInsertJson() => {
        'name': name,
        if (type != null) 'type': type!.dbValue,
        if (googlePlaceId != null && googlePlaceId!.isNotEmpty)
          'google_place_id': googlePlaceId,
      };

  factory Location.fromJson(Map<String, dynamic> json) => Location(
        id: json['id'] as String,
        name: json['name'] as String,
        type: LocationType.fromDbString(json['type'] as String?),
        googlePlaceId: json['google_place_id'] as String?,
        createdAt: json['created_at'] != null
            ? DateTime.tryParse(json['created_at'] as String)
            : null,
      );

  Location copyWith({
    String? id,
    String? name,
    LocationType? type,
    String? googlePlaceId,
  }) =>
      Location(
        id: id ?? this.id,
        name: name ?? this.name,
        type: type ?? this.type,
        googlePlaceId: googlePlaceId ?? this.googlePlaceId,
        createdAt: createdAt,
      );
}
