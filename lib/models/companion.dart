/// A person you watch films with — one row in the `companions` table.
class Companion {
  const Companion({
    required this.id,
    required this.userId,
    required this.name,
    this.notes,
    this.createdAt,
  });

  final String id;
  final String userId;
  final String name;
  final String? notes;
  final DateTime? createdAt;

  Companion copyWith({String? name, String? notes}) => Companion(
        id: id,
        userId: userId,
        name: name ?? this.name,
        notes: notes ?? this.notes,
        createdAt: createdAt,
      );

  factory Companion.fromJson(Map<String, dynamic> json) => Companion(
        id: json['id'] as String,
        userId: json['user_id'] as String,
        name: json['name'] as String,
        notes: json['notes'] as String?,
        createdAt: json['created_at'] != null
            ? DateTime.tryParse(json['created_at'] as String)
            : null,
      );
}
