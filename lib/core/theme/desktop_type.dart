import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;

import '../platform/android_tv_platform.dart';
import '../widgets/root_shell_layout.dart';

/// Variable font aliases are private to the Flutter engine.
abstract final class DesktopType {
  static const latin = 'KoyzeInter';
  static const chinese = 'KoyzeHan';

  static bool get supported =>
      !kIsWeb &&
      !AndroidTvPlatform.compileTimeForced &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);

  static bool enabled(BuildContext context) =>
      supported && !DesktopShellScope.isTvOf(context);

  static TextStyle pageTitle(BuildContext context, TextStyle original) {
    if (!enabled(context)) return original;
    return original.copyWith(
      fontSize: 17,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.15,
      height: height(context, 17, 1.3),
    );
  }

  // Round the line box, not the em size. This keeps baselines stable at
  // fractional display scales without overriding accessibility text scaling.
  static double height(BuildContext context, double size, double ratio) {
    final pixels = size * MediaQuery.devicePixelRatioOf(context);
    if (pixels <= 0) return ratio;
    return (pixels * ratio).round() / pixels;
  }
}
