import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// Frosted-glass circle button used for floating overlay actions.
///
/// Set [accent] to true for the primary screenshot import button only.
class FrostedCircleButton extends StatelessWidget {
  const FrostedCircleButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.active = false,
    this.accent = false,
    this.iconSize = 22,
    this.padding = 11,
    this.blurBackground = true,
  });

  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  final bool active;
  final bool accent;
  final double iconSize;
  final double padding;
  /// Backdrop blur does not work over platform views (e.g. GoogleMap).
  final bool blurBackground;

  Widget _accentButton(ColorScheme cs) {
    return Material(
      color: cs.primary,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        splashColor: cs.onPrimary.withValues(alpha: 0.16),
        highlightColor: cs.onPrimary.withValues(alpha: 0.08),
        child: Padding(
          padding: EdgeInsets.all(padding),
          child: Icon(icon, size: iconSize, color: cs.onPrimary),
        ),
      ),
    );
  }

  Widget _defaultButton(ColorScheme cs) {
    final fill = active
        ? cs.primaryContainer.withValues(alpha: blurBackground ? 0.58 : 0.72)
        : cs.surface.withValues(alpha: blurBackground ? 0.28 : 0.55);
    final content = DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: fill,
        border: Border.all(
          color: Colors.white.withValues(alpha: active ? 0.28 : 0.18),
          width: 1.5,
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          splashColor: cs.primary.withValues(alpha: 0.18),
          highlightColor: cs.onSurface.withValues(alpha: 0.1),
          child: Padding(
            padding: EdgeInsets.all(padding),
            child: Icon(
              icon,
              size: iconSize,
              color: active ? cs.onPrimaryContainer : cs.onSurface,
            ),
          ),
        ),
      ),
    );

    if (!blurBackground) {
      return ClipOval(child: content);
    }

    return ClipOval(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: content,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final button = accent ? _accentButton(cs) : _defaultButton(cs);

    if (tooltip == null) return button;
    return Tooltip(message: tooltip!, child: button);
  }
}

/// Frosted pill text button — same visual language as [FrostedCircleButton].
class FrostedTextButton extends StatelessWidget {
  const FrostedTextButton({
    super.key,
    required this.label,
    required this.onTap,
    this.accent = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool accent;

  static const BorderRadius _radius = BorderRadius.all(Radius.circular(20));

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      letterSpacing: 1,
      color: accent ? cs.onPrimary : cs.onSurface,
    );
    final child = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Text(label, style: textStyle),
    );

    if (accent) {
      return Material(
        color: cs.primary,
        borderRadius: _radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: _radius,
          splashColor: cs.onPrimary.withValues(alpha: 0.16),
          highlightColor: cs.onPrimary.withValues(alpha: 0.08),
          child: child,
        ),
      );
    }

    return ClipRRect(
      borderRadius: _radius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: _radius,
            color: cs.surface.withValues(alpha: 0.28),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.18),
              width: 1.5,
            ),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              borderRadius: _radius,
              splashColor: cs.primary.withValues(alpha: 0.18),
              highlightColor: cs.onSurface.withValues(alpha: 0.1),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
