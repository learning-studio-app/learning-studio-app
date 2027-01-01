import 'dart:math' as math;
import 'dart:ui' show FlutterView;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Height iPadOS 26 takes at the top of a resizable window for its close,
/// minimise and full-screen controls.
const windowControlsHeight = 52.0;

/// An iPad app in a window smaller than the screen.
///
/// Flutter's iOS embedder reports only `safeAreaInsets`, which leave out the
/// window controls (UIKit has them in the corner-adapted safe area), so the
/// window is compared with the screen instead. An older iPadOS in Split View
/// matches too and only gains the same strip of margin.
bool windowedIPad(FlutterView view) {
  if (defaultTargetPlatform != TargetPlatform.iOS) return false;
  final screen = view.display.size / view.display.devicePixelRatio;
  if (screen.shortestSide < 600) return false;
  final window = view.physicalSize / view.devicePixelRatio;
  bool fills(Size s) =>
      window.width >= s.width - 1 && window.height >= s.height - 1;
  // The screen size does not turn with the device.
  return !fills(screen) && !fills(screen.flipped);
}

/// Reserves the top of a windowed iPad app for the window controls, so that
/// every `SafeArea` below (pages, headers, pushed routes) clears them.
class WindowControlsInset extends StatelessWidget {
  const WindowControlsInset({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    if (!windowedIPad(View.of(context))) return child;
    EdgeInsets reserve(EdgeInsets e) =>
        e.copyWith(top: math.max(e.top, windowControlsHeight));
    return MediaQuery(
      data: media.copyWith(
        padding: reserve(media.padding),
        viewPadding: reserve(media.viewPadding),
      ),
      child: child,
    );
  }
}
