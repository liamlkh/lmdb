import 'package:flutter/material.dart';

/// Letterboxd-style 5-star rating with half-star taps (0.5–5).
class HalfStarRating extends StatelessWidget {
  const HalfStarRating({
    super.key,
    required this.value,
    required this.onChanged,
    this.starSize = 40,
    this.valueSuffix,
  });

  final double? value;
  final ValueChanged<double?> onChanged;
  final double starSize;
  final String? valueSuffix;

  void _select(double rating) {
    onChanged(value == rating ? null : rating);
  }

  @override
  Widget build(BuildContext context) {
    final starColor = Theme.of(context).colorScheme.primary;
    return Row(
      children: [
        for (var i = 0; i < 5; i++)
          _HalfStarButton(
            index: i,
            rating: value,
            color: starColor,
            size: starSize,
            onSelect: _select,
          ),
        if (value != null) ...[
          const SizedBox(width: 12),
          Text(
            '${value!.toStringAsFixed(1)}${valueSuffix ?? ''}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ],
      ],
    );
  }
}

class _HalfStarButton extends StatelessWidget {
  const _HalfStarButton({
    required this.index,
    required this.rating,
    required this.color,
    required this.size,
    required this.onSelect,
  });

  final int index;
  final double? rating;
  final Color color;
  final double size;
  final ValueChanged<double> onSelect;

  IconData _icon() {
    final star = index + 1;
    if (rating == null || rating! < index + 0.5) return Icons.star_border;
    if (rating! < star) return Icons.star_half;
    return Icons.star;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(_icon(), color: color, size: size * 0.9),
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect(index + 0.5),
                ),
              ),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect((index + 1).toDouble()),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
