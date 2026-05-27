import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/log.dart';

/// Shared list-tile for displaying a [Log] row in location / companion detail
/// screens.
///
/// Pass [companionSeat] to show the companion's seat highlighted in the
/// primary colour (used on the companion detail screen).
class LogListTile extends StatelessWidget {
  const LogListTile({
    super.key,
    required this.log,
    required this.onTap,
    this.companionSeat,
  });

  final Log log;
  final VoidCallback onTap;

  /// When non-null, an extra seat badge is appended in primary colour.
  final String? companionSeat;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final watchedAt = log.watchedAt;
    final dateFmt = watchedAt == null
        ? null
        : DateFormat('d MMM yyyy · HH:mm').format(watchedAt);

    final hasHouseSeat = log.house?.isNotEmpty == true ||
        log.mySeat?.isNotEmpty == true ||
        companionSeat?.isNotEmpty == true;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: log.posterPath != null
          ? ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: Image.network(
                'https://image.tmdb.org/t/p/w92${log.posterPath}',
                width: 36,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    const Icon(Icons.movie_outlined),
              ),
            )
          : const Icon(Icons.movie_outlined),
      title: Text(
        log.title,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dateFmt != null)
            Text(
              dateFmt.toUpperCase(),
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
              ),
            ),
          if (hasHouseSeat)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (log.house?.isNotEmpty == true) ...[
                  Icon(Icons.meeting_room_outlined,
                      size: 12, color: cs.onSurfaceVariant),
                  const SizedBox(width: 3),
                  Text(
                    log.house!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                if (log.mySeat?.isNotEmpty == true) ...[
                  Icon(Icons.event_seat_outlined,
                      size: 12, color: cs.onSurfaceVariant),
                  const SizedBox(width: 3),
                  Text(
                    log.mySeat!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
                if (log.mySeat?.isNotEmpty == true &&
                    companionSeat?.isNotEmpty == true)
                  const SizedBox(width: 10),
                if (companionSeat?.isNotEmpty == true) ...[
                  Icon(Icons.event_seat_outlined,
                      size: 12, color: cs.primary),
                  const SizedBox(width: 3),
                  Text(
                    companionSeat!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.primary,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ],
            ),
        ],
      ),
      trailing: log.rating != null
          ? Text(
              log.rating!.toStringAsFixed(1),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cs.primary,
                fontWeight: FontWeight.w600,
              ),
            )
          : null,
      onTap: onTap,
    );
  }
}
