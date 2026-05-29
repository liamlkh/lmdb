import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// Frosted pill search field — same height as [FrostedCircleButton].
///
/// Collapses automatically when the keyboard is dismissed (focus lost).
/// No explicit close button — tap elsewhere or press Enter/Done to close.
class ExpandableFloatingSearchBar extends StatelessWidget {
  const ExpandableFloatingSearchBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hintText,
    required this.onChanged,
    this.onClose,
    this.onClear,
    this.blurBackground = true,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hintText;
  final ValueChanged<String> onChanged;
  final VoidCallback? onClose;
  final VoidCallback? onClear;
  final bool blurBackground;

  static const barHeight = 44.0;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w500,
      color: cs.onSurface,
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(barHeight / 2),
      child: blurBackground
          ? BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
              child: _barContent(cs, textStyle),
            )
          : _barContent(cs, textStyle),
    );
  }

  Widget _barContent(ColorScheme cs, TextStyle textStyle) {
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(barHeight / 2),
        color: cs.surface.withValues(alpha: blurBackground ? 0.32 : 0.55),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.2),
          width: 1.5,
        ),
      ),
      child: SizedBox(
        height: barHeight,
        child: Row(
          children: [
            const SizedBox(width: 12),
            Icon(Icons.search, size: 18, color: cs.onSurface),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                style: textStyle,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: hintText,
                  hintStyle: textStyle.copyWith(
                    color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                  ),
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                ),
                onChanged: onChanged,
                onSubmitted: (_) => focusNode.unfocus(),
              ),
            ),
            if (controller.text.isNotEmpty)
              IconButton(
                icon: Icon(Icons.close, size: 18, color: cs.onSurfaceVariant),
                tooltip: 'Clear search',
                onPressed: onClear,
                visualDensity: VisualDensity.compact,
              ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }
}
