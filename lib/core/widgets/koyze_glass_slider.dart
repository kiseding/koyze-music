import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/app_colors.dart';
import 'root_shell_layout.dart';
import 'tv_focusable.dart';

/// iOS 26 液态玻璃滑块（基于 `liquid_glass_widgets` 的 [GlassSlider]）。
///
/// 在保留原生果冻滑块拖拽与折射的基础上，额外支持点击轨道任意位置直接定位
/// （桌面端与触屏均可用，兼容单点测试）。
class KoyzeGlassSlider extends StatelessWidget {
  const KoyzeGlassSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.activeColor,
    this.trackHeight = 6.0,
    this.thumbRadius = 13.0,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;
  final int? divisions;
  final Color? activeColor;
  final double trackHeight;
  final double thumbRadius;

  double _valueForLocalX(double dx, double width) {
    final trackWidth = width - thumbRadius * 2;
    if (trackWidth <= 0) return value.clamp(min, max).toDouble();
    final raw = ((dx - thumbRadius) / trackWidth).clamp(0.0, 1.0);
    final div = divisions;
    final normalized = (div != null && div > 0)
        ? (raw * div).round() / div
        : raw;
    return (min + normalized * (max - min)).clamp(min, max).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final clamped = value.clamp(min, max).toDouble();
    final resolvedActive = activeColor ?? AppColors.accentOf(context);
    final enabled = onChanged != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final slider = GlassSlider(
          value: clamped,
          min: min,
          max: max,
          divisions: divisions,
          activeColor: resolvedActive,
          trackHeight: trackHeight,
          thumbRadius: thumbRadius,
          useOwnLayer: true,
          onChanged: onChanged,
          onChangeStart: onChangeStart,
          onChangeEnd: onChangeEnd,
        );
        if (!enabled) return slider;
        final track = GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTapUp: (details) {
            final next = _valueForLocalX(
              details.localPosition.dx,
              constraints.maxWidth,
            );
            onChangeStart?.call(clamped);
            onChanged!(next);
            onChangeEnd?.call(next);
          },
          child: slider,
        );
        if (!DesktopShellScope.isTvOf(context)) return track;
        return TvAdjustableTrack(
          onStep: (direction) {
            final steps = divisions != null && divisions! > 0 ? divisions! : 20;
            final next = (clamped + direction * (max - min) / steps).clamp(
              min,
              max,
            );
            if (next == clamped) return;
            onChangeStart?.call(clamped);
            onChanged!(next);
            onChangeEnd?.call(next);
          },
          child: track,
        );
      },
    );
  }
}
