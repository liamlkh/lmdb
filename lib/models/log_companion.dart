import 'companion.dart';

/// Junction row linking a log to a companion, with an optional seat.
/// When fetched with a join, [companion] is populated.
class LogCompanion {
  const LogCompanion({
    required this.logId,
    required this.companionId,
    this.seat,
    this.companion,
  });

  final String logId;
  final String companionId;
  final String? seat;
  final Companion? companion;

  Map<String, dynamic> toJson() => {
        'log_id': logId,
        'companion_id': companionId,
        if (seat?.isNotEmpty == true) 'seat': seat,
      };

  factory LogCompanion.fromJson(Map<String, dynamic> json) => LogCompanion(
        logId: json['log_id'] as String,
        companionId: json['companion_id'] as String,
        seat: json['seat'] as String?,
        companion: json['companions'] != null
            ? Companion.fromJson(json['companions'] as Map<String, dynamic>)
            : null,
      );
}
