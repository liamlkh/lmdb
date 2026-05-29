import 'package:flutter/material.dart';

/// Height of the home-screen add-log bar (excluding the system safe area).
const homeAddLogBarOverlayHeight = 100.0;

/// Height of a bottom-right FAB on home tabs (excluding the system safe area).
const homeFabOverlayHeight = 68.0;

/// Bottom padding for scroll content so the last item clears fixed overlays
/// and the home indicator.
double scrollBottomInset(
  BuildContext context, {
  double overlayHeight = 0,
  double extra = 16,
}) {
  return MediaQuery.paddingOf(context).bottom + overlayHeight + extra;
}
