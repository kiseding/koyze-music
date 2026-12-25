import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';

/// 普通子页面和卡片入口共用的导航动效。旧选项和未知值均使用经典平推。
enum PageTransitionStyle {
  slidePush,
  anchorShrink,
  cardStack,
  island;

  static const defaultStyle = PageTransitionStyle.slidePush;

  static PageTransitionStyle fromStorage(String? raw) =>
      values.asNameMap()[raw] ?? defaultStyle;
}

PageTransitionStyle activePageTransitionStyle =
    PageTransitionStyle.defaultStyle;

/// 播放器仍按原有歌词动效解析已有设置，独立于导航默认值。
enum LyricTransitionStyle {
  anchorShrink,
  proportionalScale,
  sheetDrop,
  fadeThrough,
  slidePush;

  static LyricTransitionStyle fromStorage(String? raw) =>
      values.asNameMap()[raw] ?? proportionalScale;
}

LyricTransitionStyle activeLyricTransitionStyle =
    LyricTransitionStyle.proportionalScale;

const double kProportionalClosingMinScale = 0.56;

/// 关闭圆角（与卡片转场约定一致）。
const double kTransitionClosingRadius = 45.0;

/// 一个转场窗口在某一帧的几何与透明度描述。
typedef TransitionWindowFrame = ({Rect rect, double reveal, double radius});

double _clamp01(double value) => value.clamp(0.0, 1.0);

double _clampInRange(double value, double min, double max) {
  if (max <= min) return min;
  return value.clamp(min, max);
}

/// 歌词页竖屏收拢时的窗口帧与内容透明度。
///
/// [progress] 为展开进度：1 = 全屏歌词页，0 = 收拢到底部迷你栏。
TransitionWindowFrame lyricCollapseWindowFrame({
  required LyricTransitionStyle style,
  required Rect fullRect,
  required Rect collapseTarget,
  required double progress,
}) {
  final p = _clamp01(progress);
  final closeT = 1 - p;
  switch (style) {
    case LyricTransitionStyle.anchorShrink:
      return (
        rect: Rect.lerp(collapseTarget, fullRect, p)!,
        reveal: (p / 0.22).clamp(0.0, 1.0),
        radius: closeT <= 0.0001 ? 0.0 : kTransitionClosingRadius,
      );
    case LyricTransitionStyle.proportionalScale:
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
    case LyricTransitionStyle.sheetDrop:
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
    case LyricTransitionStyle.fadeThrough:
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
    case LyricTransitionStyle.slidePush:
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
