import 'dart:ui' show lerpDouble;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../motion/motion_tokens.dart';
import '../theme/app_colors.dart';
import '../theme/effect_policy.dart';
import '../theme/glass_config.dart';
import 'liquid_glass_filter.dart';

/// 开关的视觉缩放系数。
const double kSwitchVisualScale = 0.88;

/// 开关未缩放布局尺寸。
const Size kSwitchIntrinsicSize = Size(59, 39);

/// 原生 iOS 26 液态玻璃动效开关。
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

/// 构造缩放后的液态玻璃开关，供 [FxSwitch] 与 [FxSwitchTile] 共用。
Widget buildScaledSwitch({
  required bool value,
  required ValueChanged<bool>? onChanged,
  Color? accent,
}) {
  return Transform.scale(
    scale: kSwitchVisualScale,
    child: LiquidGlassSwitch(
      value: value,
      onChanged: onChanged,
      activeTrackColor: accent,
    ),
  );
}

/// 具备液态玻璃按压拉伸与折射动效的 Cupertino 开关。
///
/// 静止态为标准 iOS 51×31 胶囊轨道 + 白色滑块；按压、拖拽或切换过程中滑块
/// 横向拉伸并转为半透明液态玻璃胶囊（开启液态玻璃时启用 [LiquidGlassBackdrop]
/// 折射轨道色与边缘高光），松手后以弹簧曲线回弹落位。
class LiquidGlassSwitch extends StatefulWidget {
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
  State<LiquidGlassSwitch> createState() => _LiquidGlassSwitchState();
}

class _LiquidGlassSwitchState extends State<LiquidGlassSwitch>
    with TickerProviderStateMixin {
  static const double _trackWidth = 51;
  static const double _trackHeight = 31;
  static const double _thumbPad = 2;
  static const double _thumbRestSize = 27;
  static const double _thumbStretchedWidth = 35;

  late final AnimationController _positionController;
  late final AnimationController _glassController;

  bool _pressed = false;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _positionController = AnimationController(
      vsync: this,
      value: widget.value ? 1.0 : 0.0,
      duration: MotionDuration.normal,
    );
    _glassController = AnimationController(
      vsync: this,
      value: 0.0,
      duration: const Duration(milliseconds: 160),
      reverseDuration: const Duration(milliseconds: 220),
    );
  }

  @override
  void didUpdateWidget(LiquidGlassSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && !_dragging) {
      final target = widget.value ? 1.0 : 0.0;
      if (reduceMotion(context)) {
        _positionController.value = target;
      } else {
        _positionController.animateTo(
          target,
          duration: MotionDuration.normal,
          curve: MotionCurve.iosSpring,
        );
        // 外部点击整行（FxSwitchTile）触发切换时也播放一次短促液态玻璃形变。
        if (!_pressed) {
          _glassController.forward().then((_) {
            if (mounted && !_pressed && !_dragging) {
              _glassController.reverse();
            }
          });
        }
      }
    }
  }

  @override
  void dispose() {
    _positionController.dispose();
    _glassController.dispose();
    super.dispose();
  }

  bool get _enabled => widget.onChanged != null;

  void _setGlassActive(bool active) {
    if (reduceMotion(context)) {
      _glassController.value = active ? 1.0 : 0.0;
      return;
    }
    if (active) {
      _glassController.forward();
    } else {
      _glassController.reverse();
    }
  }

  void _toggle() {
    if (!_enabled) return;
    HapticFeedback.selectionClick();
    widget.onChanged!(!widget.value);
  }

  void _handleTapDown(TapDownDetails _) {
    if (!_enabled) return;
    _pressed = true;
    _setGlassActive(true);
  }

  void _handleTapUp(TapUpDetails _) {
    if (!_enabled) return;
    _pressed = false;
    _setGlassActive(false);
    _toggle();
  }

  void _handleTapCancel() {
    if (!_pressed) return;
    _pressed = false;
    _setGlassActive(false);
  }

  void _handleDragStart(DragStartDetails _) {
    if (!_enabled) return;
    _dragging = true;
    _pressed = true;
    _setGlassActive(true);
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (!_enabled || !_dragging) return;
    final travel = _trackWidth - _thumbPad * 2 - _thumbRestSize;
    final delta = details.primaryDelta ?? 0;
    _positionController.value =
        (_positionController.value + delta / travel).clamp(0.0, 1.0);
  }

  void _handleDragEnd(DragEndDetails _) {
    if (!_dragging) return;
    _dragging = false;
    _pressed = false;
    _setGlassActive(false);
    final next = _positionController.value >= 0.5;
    if (next != widget.value) {
      HapticFeedback.selectionClick();
      widget.onChanged?.call(next);
    } else {
      _positionController.animateTo(
        widget.value ? 1.0 : 0.0,
        duration: MotionDuration.normal,
        curve: MotionCurve.iosSpring,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final activeColor = widget.activeTrackColor ?? AppColors.accentOf(context);
    final inactiveColor = isDark
        ? const Color(0xFF39393D)
        : const Color(0xFFE9E9EA);

    return Semantics(
      toggled: widget.value,
      enabled: _enabled,
      onTap: _enabled ? _toggle : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: _enabled ? _handleTapDown : null,
        onTapUp: _enabled ? _handleTapUp : null,
        onTapCancel: _enabled ? _handleTapCancel : null,
        onHorizontalDragStart: _enabled ? _handleDragStart : null,
        onHorizontalDragUpdate: _enabled ? _handleDragUpdate : null,
        onHorizontalDragEnd: _enabled ? _handleDragEnd : null,
        child: SizedBox(
          width: kSwitchIntrinsicSize.width,
          height: kSwitchIntrinsicSize.height,
          child: Center(
            child: Opacity(
              opacity: _enabled ? 1.0 : 0.45,
              child: AnimatedBuilder(
                animation: Listenable.merge([
                  _positionController,
                  _glassController,
                  GlassEffectConfig.liquidGlassListenable,
                ]),
                builder: (context, _) {
                  final pos = _positionController.value.clamp(0.0, 1.0);
                  final glass = _glassController.value.clamp(0.0, 1.0);
                  final trackColor = Color.lerp(
                    inactiveColor,
                    activeColor,
                    pos,
                  )!;

                  final thumbW = lerpDouble(
                    _thumbRestSize,
                    _thumbStretchedWidth,
                    glass,
                  )!;
                  final thumbH = lerpDouble(
                    _thumbRestSize,
                    _thumbRestSize - 2.0,
                    glass,
                  )!;
                  final maxLeft = _trackWidth - _thumbPad * 2 - thumbW;
                  final left = _thumbPad + maxLeft * pos;
                  final top = (_trackHeight - thumbH) / 2;
                  final thumbRadius = thumbH / 2;
                  final useLiquid =
                      glass > 0.02 &&
                      !prefersFlatSurfaces(context) &&
                      GlassEffectConfig.liquidGlass;

                  // 静止时纯白实心滑块；按压/滑动时转为高透液态玻璃胶囊，
                  // 让下方轨道色透过滑块折射并带一圈高光边。
                  final fillAlpha = lerpDouble(1.0, 0.32, glass)!;
                  Widget thumbBody = DecoratedBox(
                    decoration: BoxDecoration(
                      color: CupertinoColors.white.withValues(alpha: fillAlpha),
                      borderRadius: BorderRadius.circular(thumbRadius),
                      border: glass > 0.02
                          ? Border.all(
                              color: CupertinoColors.white.withValues(
                                alpha: 0.72 * glass,
                              ),
                              width: 1.0,
                            )
                          : null,
                      gradient: glass > 0.02
                          ? LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                CupertinoColors.white.withValues(
                                  alpha: lerpDouble(1.0, 0.52, glass)!,
                                ),
                                CupertinoColors.white.withValues(
                                  alpha: lerpDouble(1.0, 0.18, glass)!,
                                ),
                              ],
                            )
                          : null,
                    ),
                    child: const SizedBox.expand(),
                  );

                  if (useLiquid) {
                    thumbBody = ClipRRect(
                      borderRadius: BorderRadius.circular(thumbRadius),
                      child: LiquidGlassBackdrop(
                        radius: thumbRadius,
                        frost: 1.2,
                        legible: false,
                        tint: 0.06,
                        opacity: glass,
                        shareBackdrop: false,
                        child: thumbBody,
                      ),
                    );
                  }

                  return SizedBox(
                    width: _trackWidth,
                    height: _trackHeight,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: trackColor,
                              borderRadius: BorderRadius.circular(
                                _trackHeight / 2,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: left,
                          top: top,
                          width: thumbW,
                          height: thumbH,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(thumbRadius),
                              boxShadow: [
                                BoxShadow(
                                  color: CupertinoColors.black.withValues(
                                    alpha: lerpDouble(0.18, 0.26, glass)!,
                                  ),
                                  blurRadius: lerpDouble(4, 10, glass)!,
                                  offset: Offset(0, lerpDouble(2, 4, glass)!),
                                ),
                              ],
                            ),
                            child: thumbBody,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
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
