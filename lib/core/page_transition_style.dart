import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';

/// 页面退出/收拢转场预设。
///
/// 在「设置 → 外观 → 页面转场」中由用户自行选择：
/// * [anchorShrink]：收回源矩形并与源快照交接；没有源矩形时沿用横滑返回。
/// * [proportionalScale]：窗口保持屏幕宽高比
///   缩到 0.56 并淡出，不缩回源矩形。
/// * [sheetDrop]：抽屉下沉——页面向下滑落并等比缩小，如模态抽屉下沉收起。
/// * [fadeThrough]：景深淡出——页面轻微后退缩小并连续淡出，底层页面浮现。
/// * [slidePush]：经典平推——iOS 经典横向滑出，保持全屏尺寸与圆角 0。
enum PageTransitionStyle {
  anchorShrink,
  proportionalScale,
  sheetDrop,
  fadeThrough,
  slidePush;

  static const defaultStyle = PageTransitionStyle.proportionalScale;

  /// 从存储字符串解析；未知或空值回退到默认预设 [PageTransitionStyle.defaultStyle]。
  static PageTransitionStyle fromStorage(String? raw) {
    if (raw == null) return PageTransitionStyle.defaultStyle;
    for (final value in PageTransitionStyle.values) {
      if (value.name == raw) return value;
    }
    return PageTransitionStyle.defaultStyle;
  }
}

/// 当前全局生效的页面转场预设。
///
/// 与 `LowMemory.active` 同一模式：由 `PageTransitionStyleNotifier` 在启动读取
/// 存储与每次修改设置时同步写入，路由过渡与播放器转场在动画帧里直接同步读取，
/// 无需在 `core` 层反向依赖 `features/settings` 的 Riverpod Provider。
PageTransitionStyle activePageTransitionStyle =
    PageTransitionStyle.defaultStyle;

/// 等比缩放退场的目标缩放系数。
const double kProportionalClosingMinScale = 0.56;

/// 右滑手势的收尾比例更小，确保页面随手指走完时已经明显收拢。
const double kProportionalSwipeMinScale = 0.18;

/// 右缘固定，先让触点随手指移动，最后一段平滑减速至最小尺寸。
/// 两段在 remaining == tail 处的值和斜率都相等。
double proportionalSwipeScale(double progress) {
  const tail = 2 * kProportionalSwipeMinScale;
  final remaining = 1.0 - _clamp01(progress);
  if (remaining >= tail) return remaining;
  return kProportionalSwipeMinScale + remaining * remaining / (2 * tail);
}

/// 关闭圆角（与卡片转场约定一致）。
const double kTransitionClosingRadius = 36.0;

/// 一个转场窗口在某一帧的几何与透明度描述。
typedef TransitionWindowFrame = ({Rect rect, double reveal, double radius});

double _clamp01(double value) => value.clamp(0.0, 1.0);

double _clampInRange(double value, double min, double max) {
  if (max <= min) return min;
  return value.clamp(min, max);
}

/// 保持屏幕宽高比的等比缩放窗口（供卡片页与歌词页共用）。
Rect proportionalWindowRect({
  required Rect fullRect,
  required Offset anchorCenter,
  required double dismissT,
}) {
  final t = _clamp01(dismissT);
  final scale = ui.lerpDouble(1.0, kProportionalClosingMinScale, t)!;
  final w = fullRect.width * scale;
  final h = fullRect.height * scale;
  final targetCenter = Offset(
    _clampInRange(
      anchorCenter.dx,
      fullRect.left + w * 0.5,
      fullRect.right - w * 0.5,
    ),
    _clampInRange(
      anchorCenter.dy,
      fullRect.top + h * 0.5,
      fullRect.bottom - h * 0.5,
    ),
  );
  final center = Offset.lerp(fullRect.center, targetCenter, t)!;
  return Rect.fromCenter(center: center, width: w, height: h);
}

/// 卡片退出帧。锚点分支描述无快照的基础几何，快照交接与跟手由路由处理。
TransitionWindowFrame cardWindowCloseFrame({
  required PageTransitionStyle style,
  required Rect fullRect,
  required Rect sourceRect,
  required double dismissT,
}) {
  final t = _clamp01(dismissT);
  switch (style) {
    case PageTransitionStyle.anchorShrink:
      return (
        rect: Rect.lerp(sourceRect, fullRect, 1 - t)!,
        reveal: ((1 - t) / 0.35).clamp(0.0, 1.0),
        radius: kTransitionClosingRadius,
      );
    case PageTransitionStyle.proportionalScale:
      return (
        rect: proportionalWindowRect(
          fullRect: fullRect,
          anchorCenter: sourceRect.center,
          dismissT: t,
        ),
        reveal: ((1 - t) / 0.50).clamp(0.0, 1.0),
        radius: kTransitionClosingRadius,
      );
    case PageTransitionStyle.sheetDrop:
      final eased = Curves.easeInCubic.transform(t);
      final scale = ui.lerpDouble(1.0, 0.88, t)!;
      final w = fullRect.width * scale;
      final h = fullRect.height * scale;
      final left = fullRect.left + (fullRect.width - w) * 0.5;
      final top =
          fullRect.top +
          (fullRect.height - h) * 0.5 +
          fullRect.height * 0.55 * eased;
      return (
        rect: Rect.fromLTWH(left, top, w, h),
        reveal: ((1 - t) / 0.45).clamp(0.0, 1.0),
        radius: kTransitionClosingRadius,
      );
    case PageTransitionStyle.fadeThrough:
      final scale = ui.lerpDouble(1.0, 0.90, Curves.easeOut.transform(t))!;
      final w = fullRect.width * scale;
      final h = fullRect.height * scale;
      final center = Offset.lerp(fullRect.center, sourceRect.center, 0.12 * t)!;
      return (
        rect: Rect.fromCenter(center: center, width: w, height: h),
        reveal: ((1 - t) / 0.85).clamp(0.0, 1.0),
        radius: ui.lerpDouble(0.0, 28.0, t)!,
      );
    case PageTransitionStyle.slidePush:
      final dx = fullRect.width * Curves.easeOutCubic.transform(t);
      return (
        rect: Rect.fromLTWH(
          fullRect.left + dx,
          fullRect.top,
          fullRect.width,
          fullRect.height,
        ),
        reveal: 1.0,
        radius: 0.0,
      );
  }
}

/// 歌词页竖屏收拢时的窗口帧与内容透明度。
///
/// [progress] 为展开进度：1 = 全屏歌词页，0 = 收拢到底部迷你栏。
TransitionWindowFrame lyricCollapseWindowFrame({
  required PageTransitionStyle style,
  required Rect fullRect,
  required Rect collapseTarget,
  required double progress,
}) {
  final p = _clamp01(progress);
  final closeT = 1 - p;
  switch (style) {
    case PageTransitionStyle.anchorShrink:
      return (
        rect: Rect.lerp(collapseTarget, fullRect, p)!,
        reveal: (p / 0.22).clamp(0.0, 1.0),
        radius: closeT <= 0.0001 ? 0.0 : kTransitionClosingRadius,
      );
    case PageTransitionStyle.proportionalScale:
      final scale = ui.lerpDouble(kProportionalClosingMinScale, 1.0, p)!;
      final w = fullRect.width * scale;
      final h = fullRect.height * scale;
      final targetCenterX = _clampInRange(
        collapseTarget.center.dx,
        fullRect.left + w * 0.5,
        math.max(fullRect.left + w * 0.5, fullRect.right - w * 0.5),
      );
      final targetTop = _clampInRange(
        collapseTarget.bottom - h,
        fullRect.top,
        math.max(fullRect.top, fullRect.bottom - h),
      );
      final centerX = ui.lerpDouble(
        targetCenterX,
        fullRect.left + fullRect.width * 0.5,
        p,
      )!;
      final top = ui.lerpDouble(targetTop, fullRect.top, p)!;
      return (
        rect: Rect.fromLTWH(centerX - w * 0.5, top, w, h),
        reveal: (p / 0.22).clamp(0.0, 1.0),
        radius: closeT <= 0.0001 ? 0.0 : kTransitionClosingRadius,
      );
    case PageTransitionStyle.sheetDrop:
      final scale = ui.lerpDouble(1.0, 0.90, closeT)!;
      final w = fullRect.width * scale;
      final h = fullRect.height * scale;
      final left = fullRect.left + (fullRect.width - w) * 0.5;
      final top =
          fullRect.top +
          (fullRect.height - h) * 0.5 +
          fullRect.height * 0.55 * Curves.easeInCubic.transform(closeT);
      return (
        rect: Rect.fromLTWH(left, top, w, h),
        reveal: (p / 0.40).clamp(0.0, 1.0),
        radius: closeT <= 0.0001 ? 0.0 : kTransitionClosingRadius,
      );
    case PageTransitionStyle.fadeThrough:
      final scale = ui.lerpDouble(1.0, 0.90, Curves.easeOut.transform(closeT))!;
      final w = fullRect.width * scale;
      final h = fullRect.height * scale;
      return (
        rect: Rect.fromLTWH(
          fullRect.left + (fullRect.width - w) * 0.5,
          fullRect.top + (fullRect.height - h) * 0.5,
          w,
          h,
        ),
        reveal: (p / 0.85).clamp(0.0, 1.0),
        radius: closeT <= 0.0001 ? 0.0 : 24.0,
      );
    case PageTransitionStyle.slidePush:
      final dx = fullRect.width * Curves.easeOutCubic.transform(closeT);
      return (
        rect: Rect.fromLTWH(
          fullRect.left + dx,
          fullRect.top,
          fullRect.width,
          fullRect.height,
        ),
        reveal: 1.0,
        radius: 0.0,
      );
  }
}
