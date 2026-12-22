import 'package:flutter/cupertino.dart';

import '../theme/app_colors.dart';

/// 开关的视觉缩放系数。
const double kSwitchVisualScale = 0.88;

/// 开关未缩放布局尺寸。
const Size kSwitchIntrinsicSize = Size(59, 39);

/// 原生 iOS Cupertino 开关。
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
    return SizedBox(
      height: height,
      child: Center(
        child: buildScaledSwitch(
          value: value,
          onChanged: onChanged,
          accent: accent ?? AppColors.accentOf(context),
        ),
      ),
    );
  }
}

/// 构造缩放后的原生 [CupertinoSwitch]，供 [FxSwitch] 与 [FxSwitchTile] 共用。
Widget buildScaledSwitch({
  required bool value,
  required ValueChanged<bool>? onChanged,
  Color? accent,
}) {
  return Transform.scale(
    scale: kSwitchVisualScale,
    child: CupertinoSwitch(
      value: value,
      onChanged: onChanged,
      activeTrackColor: accent,
    ),
  );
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
        padding: contentPadding ??
            EdgeInsets.symmetric(
              horizontal: 16,
              vertical: dense ? 6 : 10,
            ),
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
