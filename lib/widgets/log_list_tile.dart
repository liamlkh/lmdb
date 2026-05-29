import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/log.dart';
import '../providers/companions_provider.dart';
import '../utils/watched_when.dart';

/// Shared list-tile for displaying a [Log] row in location / calendar /
/// companion detail screens.
class LogListTile extends ConsumerWidget {
  const LogListTile({
    super.key,
    required this.log,
    required this.onTap,
    this.showDate = true,
    this.showTime = false,
    this.showSeats = true,
    this.contentPadding =
        const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
  });

  final Log log;
  final VoidCallback onTap;
  final bool showDate;
  final bool showTime;
  final bool showSeats;
  final EdgeInsetsGeometry contentPadding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final dateFmt = log.watchedDate == null
        ? null
        : formatWatchedWhen(log, uppercase: true);

    final companionSeats = !showSeats || log.id == null
        ? const <String>[]
        : ref.watch(companionSeatsByLogProvider).value?[log.id!] ??
            const <String>[];
    final companionSeatsLabel =
        companionSeats.isEmpty ? null : companionSeats.join(', ');

    final timeLabel = showTime ? formatWatchedTime(log) : null;

    final hasHouseSeat = showSeats &&
        (log.house?.isNotEmpty == true ||
            log.mySeat?.isNotEmpty == true ||
            companionSeatsLabel != null);

    return ListTile(
      contentPadding: contentPadding,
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
          if (showDate && dateFmt != null)
            Text(
              dateFmt,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
              ),
            ),
          if (timeLabel != null)
            Text(
              timeLabel,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.8,
                color: cs.onSurfaceVariant,
              ),
            ),
          if (hasHouseSeat)
            Row(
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
                    companionSeatsLabel != null)
                  const SizedBox(width: 10),
                if (companionSeatsLabel != null) ...[
                  Icon(Icons.event_seat_outlined,
                      size: 12, color: cs.primary),
                  const SizedBox(width: 3),
                  Flexible(
                    child: Text(
                      companionSeatsLabel,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.primary,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.5,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
        ],
      ),
      trailing: log.rating != null
          ? Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.star_rounded, color: cs.primary, size: 18),
                Text(
                  log.rating!.toStringAsFixed(1),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: cs.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            )
          : null,
      onTap: onTap,
    );
  }
}
