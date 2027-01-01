import 'dart:math' show max;

import 'package:flutter/widgets.dart';

import '../../../../core/widgets/root_shell_layout.dart';

/// 底部迷你播放条（v3.0.7 样式）的几何。
///
/// 竖屏只有这一条 chrome：一条从底边浮起、左右留边的玻璃卡，左边封面 +
/// 曲名/歌词，右边三个控件。播放页收起时的飞行封面、播放键都从这个矩形
/// 起飞，所以壳层和播放页共用同一份数字。
const double kMiniBarHeight = 66;
const double kMiniBarRadius = 20;
const double kMiniBarFloatingRadius = 24;
const double kMiniBarSideMargin = 12;
const double kMiniBarBottomGap = 8;

/// 卡片内部的封面尺寸与内边距，和 `MiniPlayer` 的非浮动布局一致。
const double kMiniBarArtworkSize = 50;
const double kMiniBarPaddingLeft = 8;
const double kMiniBarPaddingRight = 7;
const double kMiniBarControlsWidth = 144;

/// 横屏 / 桌面用的悬浮迷你卡：比竖屏玻璃栏高一档，封面也更大。
///
/// 这三个数字原来散在 `MiniPlayer`、壳层和播放页里各写一遍，播放页漏改过
/// 一次（按 66 算收起目标），结果从迷你卡打开全屏播放器时，飞行封面会比
/// 真实封面小一圈、位置低 12px，头几帧再弹回正确位置——看起来像"闪一下"。
/// 统一到这里，谁再要改尺寸只改一处。
const double kMiniBarFloatingHeight = 78;
const double kMiniBarFloatingArtworkSize = 62;
const double kMiniBarFloatingPaddingLeft = 10;
const double kMiniBarFloatingControlsWidth = 148;
const double kMiniBarFloatingPlaySize = 44;

/// 高缩放矮横屏（视口高度 < 380dp，如 2.0× 车机 360dp / 312dp / 最小短边 300dp）
/// 使用紧凑悬浮档，释放底部纵向视野，同时保持封面/按钮清晰好点。
const double kMiniBarCompactFloatingBelow = 380;
const double kMiniBarCompactFloatingHeight = 64;
const double kMiniBarCompactFloatingArtworkSize = 48;
const double kMiniBarCompactFloatingPaddingLeft = 8;
const double kMiniBarCompactFloatingPlaySize = 38;

bool isCompactFloatingMiniBar(double viewportHeight) =>
    viewportHeight > 0 && viewportHeight < kMiniBarCompactFloatingBelow;

/// 给封面和歌名留出空间。播放页的收起动画也按同一格宽定位播放按钮。
double miniControlExtent(
  double barWidth,
  bool floating,
  int count, {
  bool compactFloating = false,
}) {
  if (count == 0) return 0;
  final fullFloating = floating && !compactFloating;
  final cover = !floating
      ? kMiniBarArtworkSize
      : (compactFloating
            ? kMiniBarCompactFloatingArtworkSize
            : kMiniBarFloatingArtworkSize);
  final left = !floating
      ? kMiniBarPaddingLeft
      : (compactFloating
            ? kMiniBarCompactFloatingPaddingLeft
            : kMiniBarFloatingPaddingLeft);
  final available = barWidth - left - cover - 11 - 48 - kMiniBarPaddingRight;
  final normal =
      (fullFloating ? kMiniBarFloatingControlsWidth : kMiniBarControlsWidth) /
      3;
  return (available / count).clamp(0.0, normal);
}

class KoyzeMiniBarMetrics {
  KoyzeMiniBarMetrics({
    required this.screen,
    required this.bottomInset,
    this.floating = false,
    this.contentRightInset = 0,
    this.sideMargin = kMiniBarSideMargin,
    this.paneLeftOffset = 0,
    this.bottomOverride,
  });

  /// 主壳与播放器用同一份安全区和内容宽度。侧栏在外层，不能再扣一次；
  /// 窄横屏播放器覆盖侧栏期间传入 [paneLeftOffset]（原侧栏宽度），确保飞行封面
  /// 精确起落于右侧主壳迷你栏的真实位置。
  factory KoyzeMiniBarMetrics.of(
    BuildContext context, {
    required bool floating,
    double paneLeftOffset = 0,
    double paneRightOffset = 0,
  }) {
    final media = MediaQuery.of(context);
    final paneW = (media.size.width - paneLeftOffset - paneRightOffset).clamp(
      0.0,
      media.size.width,
    );
    final paneSize = Size(paneW, media.size.height);
    final compactFloat = floating && isCompactFloatingMiniBar(paneSize.height);
    final defaultRight = paneSize.width < 680
        ? 12.0
        : (compactFloat ? 16.0 : 20.0);
    final rightSafe = paneRightOffset > 0
        ? 0.0
        : max(media.padding.right, media.viewPadding.right);
    final right = floating ? max(defaultRight, rightSafe) : 0.0;
    final topInset = media.viewPadding.top;
    final bottomInset = max(media.padding.bottom, media.viewPadding.bottom);
    final railBottomOverride = SideRailTransitionScope.chromeOf(
      context,
    )?.chromeBottomGap;
    return KoyzeMiniBarMetrics(
      screen: paneSize,
      bottomInset: bottomInset,
      floating: floating,
      contentRightInset: right,
      sideMargin: floating
          ? miniPlayerSideInset(
              pageWidth: paneSize.width - right,
              usesSideNavigation: true,
              // 按右侧主壳实际面板尺寸判断超宽，避免全屏播放器在整窗 MediaQuery
              // （如 874×402，比例 >= 2.0）下误命中 ultraWide 导致 sideMargin 与
              // 主壳真实迷你栏产生水平偏差。
              ultraWide:
                  UltraWideCockpitScope.of(context) ||
                  isUltraWideViewport(paneSize),
            )
          : kMiniBarSideMargin,
      paneLeftOffset: paneLeftOffset,
      bottomOverride: floating
          ? (railBottomOverride ??
                landscapeChromeBottomGap(
                  viewportHeight: paneSize.height,
                  systemTopInset: topInset,
                  systemBottomInset: bottomInset,
                ))
          : null,
    );
  }

  final Size screen;
  final double bottomInset;

  final bool floating;
  final double contentRightInset;
  final double sideMargin;
  final double paneLeftOffset;
  final double? bottomOverride;

  bool get compactFloating =>
      floating && isCompactFloatingMiniBar(screen.height);

  double get height => !floating
      ? kMiniBarHeight
      : (compactFloating
            ? kMiniBarCompactFloatingHeight
            : kMiniBarFloatingHeight);

  double get artworkSize => !floating
      ? kMiniBarArtworkSize
      : (compactFloating
            ? kMiniBarCompactFloatingArtworkSize
            : kMiniBarFloatingArtworkSize);

  double get paddingLeft => !floating
      ? kMiniBarPaddingLeft
      : (compactFloating
            ? kMiniBarCompactFloatingPaddingLeft
            : kMiniBarFloatingPaddingLeft);

  double get playSize => !floating
      ? 38.0
      : (compactFloating
            ? kMiniBarCompactFloatingPlaySize
            : kMiniBarFloatingPlaySize);

  double get controlsWidth => !floating || compactFloating
      ? kMiniBarControlsWidth
      : kMiniBarFloatingControlsWidth;

  double get width => (screen.width - contentRightInset - sideMargin * 2).clamp(
    0.0,
    screen.width,
  );

  /// 玻璃卡底边距屏幕底边。
  double get bottom =>
      bottomOverride ??
      (bottomInset + (compactFloating ? 6.0 : kMiniBarBottomGap));

  Rect get barRect => Rect.fromLTWH(
    paneLeftOffset + sideMargin,
    screen.height - bottom - height,
    width,
    height,
  );

  /// 卡片左侧的封面方块。
  Rect get artworkRect {
    final side = artworkSize;
    return Rect.fromLTWH(
      barRect.left + paddingLeft,
      barRect.center.dy - side / 2,
      side,
      side,
    );
  }

  /// 播放键：右侧控件区居中那一格。
  Rect get playRect => Rect.fromCenter(
    center: Offset(
      barRect.right - kMiniBarPaddingRight - controlsWidth / 2,
      barRect.center.dy,
    ),
    width: playSize,
    height: playSize,
  );

  /// 页面内容需要让出的底部高度。
  double get contentObstruction =>
      bottom + height + (floating && !compactFloating ? 8 : 6);
}
