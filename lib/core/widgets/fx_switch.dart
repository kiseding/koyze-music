import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/app_colors.dart';
import 'root_shell_layout.dart';

/// 开关的视觉缩放系数（保持 iOS 26 宽胶囊比例，视觉约 59×26）。
const double kSwitchVisualScale = 0.94;

/// 开关未缩放布局尺寸（63×28 轨道 + 四周 4pt 触控余量）。
const Size kSwitchIntrinsicSize = Size(71, 36);

/// 原生 iOS 26 液态玻璃动效开关（由 `liquid_glass_widgets` 的 [GlassSwitch] 驱动）。
class FxSwitch extends StatelessWidget {
  const FxSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.accent,
    this.height = 48,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final double height;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final isDesktop = DesktopShellScope.isDesktopOf(context);
    final effectiveHeight = isDesktop && height == 48 ? 30.0 : height;
    return SizedBox(
      height: effectiveHeight,
      child: Center(
        child: buildScaledSwitch(
          value: value,
          onChanged: onChanged,
          accent: accent ?? AppColors.accentOf(context),
          scale: isDesktop ? 0.74 : kSwitchVisualScale,
        ),
      ),
    );
  }
}

/// 构造缩放后的液态玻璃开关，供 [FxSwitch] 与 [FxSwitchTile] 共用。
Widget buildScaledSwitch({
  required bool value,
  required ValueChanged<bool>? onChanged,
  Color? accent,
  double scale = kSwitchVisualScale,
}) {
  return Transform.scale(
    scale: scale,
    child: LiquidGlassSwitch(
      value: value,
      onChanged: onChanged,
      activeTrackColor: accent,
    ),
  );
}

/// 基于 `liquid_glass_widgets` [GlassSwitch] 的 iOS 26 液态玻璃开关。
///
/// 保持 [kSwitchIntrinsicSize]（71×36）外框命中区域，外圈边缘点按同样触发切换，
/// 语义沿用 [GlassSwitch] 的原生开关角色（`toggled` 且 `isButton: false`）。
class LiquidGlassSwitch extends StatelessWidget {
  const LiquidGlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeTrackColor,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeTrackColor;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    final activeColor = activeTrackColor ?? AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final onLabelColor = activeColor.computeLuminance() > 0.5
        ? AppColors.playbackDarkInk
        : CupertinoColors.white;
    final offLabelColor = isDark
        ? const Color(0xB3EBEBF5)
        : const Color(0x993C3C43);
    return GestureDetector(
      excludeFromSemantics: true,
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? () => onChanged!(!value) : null,
      child: SizedBox(
        width: kSwitchIntrinsicSize.width,
        height: kSwitchIntrinsicSize.height,
        child: Center(
          child: MediaQuery(
            // 常驻开启开关轨道内的 I / O 标签，不依赖系统辅助功能设置。
            data: MediaQuery.of(context).copyWith(onOffSwitchLabels: true),
            child: GlassSwitch(
              value: value,
              onChanged: onChanged,
              activeColor: activeColor,
              onLabelColor: onLabelColor,
              offLabelColor: offLabelColor,
              width: 63,
              height: 28,
              useOwnLayer: true,
            ),
          ),
        ),
      ),
    );
  }
}

/// 带开关的原生 Cupertino 列表行。
class FxSwitchTile extends StatelessWidget {
  const FxSwitchTile({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    this.subtitle,
    this.accent,
    this.dense = false,
    this.contentPadding,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget title;
  final Widget? subtitle;
  final Color? accent;
  final bool dense;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final enabled = onChanged != null;
    void toggle() => onChanged!(!value);

    return MergeSemantics(
      child: CupertinoListTile(
        onTap: enabled ? toggle : null,
        padding:
            contentPadding ??
            EdgeInsets.symmetric(horizontal: 16, vertical: dense ? 6 : 10),
        title: title,
        subtitle: subtitle,
        trailing: IgnorePointer(
          child: ExcludeFocus(
            child: buildScaledSwitch(
              value: value,
              onChanged: onChanged,
              accent: accent ?? AppColors.accentOf(context),
            ),
          ),
        ),
      ),
    );
  }
}
