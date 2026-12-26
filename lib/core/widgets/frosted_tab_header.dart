import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../motion/motion_tokens.dart';
import '../theme/app_colors.dart';
import '../theme/glass_config.dart';
import 'gradient_bar_backgrounds.dart';
import 'pressable.dart';
import 'root_tab_bar.dart';
import 'origo_chrome.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// 根页面的顶部 chrome。
///
/// 在根壳层里（存在 [RootTabScope]）它只有一行：图标 tab（[RootTabBar]）
/// 占住原来标题的位置，动作按钮留在右侧。选中的那一项展开后本身就是这一页
/// 的名字，不必再写一遍大标题。不在根壳层里（独立预览、推送页）退回原来的
/// 标题栏。
class FrostedTabHeader extends StatelessWidget {
  const FrostedTabHeader({
    super.key,
    required this.title,
    this.titleKey,
    this.leadingIcon,
    this.actions = const [],
    this.bottom,
    this.blur,
    this.vivid = true,
  });

  final String title;
  final Key? titleKey;
  final IconData? leadingIcon;
  final List<Widget> actions;
  final Widget? bottom;
  final double? blur;
  final bool vivid;

  /// 根壳层里的状态栏以下高度：一条导航行。
  static const double barHeight = koyzeToolbarHeight;

  static const double _topPadding = 6;
  static const double _bottomPadding = 8;
  static const double _navRowHeight = barHeight - _topPadding - _bottomPadding;

  static const double bottomPadding = 10;

  static double extent(BuildContext context, {double extra = 0}) {
    return MediaQuery.paddingOf(context).top + barHeight + extra;
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final tabs = RootTabScope.maybeOf(context);
    if (tabs != null) {
      return _buildTabHeader(context, top: top);
    }
    return _buildPlainHeader(context, top: top);
  }

  Widget _buildTabHeader(BuildContext context, {required double top}) {
    final isDark = AppColors.isDark(context);
    return Stack(
      children: [
        // 状态栏和导航行共用一块全宽背板；根 Tab 与子页 AppBar 使用相同的
        // GradientAppBarBackground 材质。图标、胶囊和操作按钮都画在背板上方。
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: top + barHeight,
          child: IgnorePointer(
            child: GradientAppBarBackground(
              background: koyzeAppBarBackground(context),
              blur: blur,
              vivid: vivid,
              shareBackdrop: false,
              keepGlassDuringRouteTransition: true,
              child: const SizedBox.expand(),
            ),
          ),
        ),
        // 液态玻璃着色器自带底缘菲涅尔高光；退回普通毛玻璃时补一条 0.6px 细玻璃边，
        // 让顶栏收口同样干净利落。
        Positioned(
          left: 0,
          right: 0,
          top: top + barHeight - 0.6,
          height: 0.6,
          child: IgnorePointer(
            child: ListenableBuilder(
              listenable: GlassEffectConfig.liquidGlassListenable,
              builder: (context, _) {
                if (GlassEffectConfig.liquidGlass) {
                  return const SizedBox.shrink();
                }
                return ColoredBox(
                  color: isDark
                      ? CupertinoColors.white.withValues(alpha: 0.10)
                      : CupertinoColors.black.withValues(alpha: 0.06),
                );
              },
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            16,
            top + _topPadding,
            16,
            _bottomPadding,
          ),
          child: SizedBox(
            height: _navRowHeight,
            child: KeyedSubtree(
              key: titleKey,
              child: Row(
                children: [
                  // tab 条从左起排。展开项会让整条变宽，窄屏上等比缩一下，
                  // 比让 Row 溢出好看。
                  const Expanded(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: RootTabBar(),
                      ),
                    ),
                  ),
                  if (actions.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    for (var i = 0; i < actions.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      SizedBox(
                        height: kRootTabBarHeight,
                        child: Center(child: _TabAction(child: actions[i])),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPlainHeader(BuildContext context, {required double top}) {
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    return GradientAppBarBackground(
      background: koyzeAppBarBackground(context),
      blur: blur,
      vivid: vivid,
      keepGlassDuringRouteTransition: true,
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, top + _topPadding, 14, _bottomPadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: _navRowHeight,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (leadingIcon != null) ...[
                    OrigoChromeSurface(
                      borderRadius: BorderRadius.circular(19),
                      padding: const EdgeInsets.all(10),
                      accent: accent,
                      emphasized: true,
                      child: KoyzeIcon(leadingIcon, color: accent, size: 21),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Text(
                      title,
                      key: titleKey,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        height: 1.05,
                        letterSpacing: -0.4,
                        color: AppColors.onScaffold(context),
                        shadows: [
                          Shadow(
                            color: AppColors.scaffold(
                              context,
                            ).withValues(alpha: isDark ? 0.62 : 0.42),
                            blurRadius: 10,
                          ),
                        ],
                      ),
                    ),
                  ),
                  for (final action in actions) ...[
                    const SizedBox(width: 8),
                    action,
                  ],
                ],
              ),
            ),
            if (bottom != null) ...[const SizedBox(height: 6), bottom!],
          ],
        ),
      ),
    );
  }
}

/// 只有与 Tab 并排时才使用轻量外观，横屏搜索行也复用了同一种按钮。
class _TabAction extends InheritedWidget {
  const _TabAction({required super.child});

  @override
  bool updateShouldNotify(_TabAction oldWidget) => false;
}

/// 右侧辅助动作保留 40pt 热区，底色比选中 Tab 窄一圈。
/// 不叠第二层 BackdropFilter，避免在顶栏上造成双倍 GPU 背景采样。
class FrostedHeaderButton extends StatelessWidget {
  const FrostedHeaderButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.label,
    this.semanticLabel,
    this.emphasized = false,
    this.dimmed = false,
    this.solid = false,
    this.iconSize = 18,
    this.padding = const EdgeInsets.all(8),
  });

  final IconData icon;
  final VoidCallback onTap;

  /// 右侧胶囊内显示的简短两字标签（如「卡片」「管理」「导入」「搜索」）。
  final String? label;
  final String? semanticLabel;

  /// 动作处于激活/展开态时（例如设置搜索已打开 →「关闭」）用强调色点亮胶囊。
  final bool emphasized;

  /// Unselected side-rail tabs keep the button visible, with a quieter icon.
  final bool dimmed;

  /// Opaque fill for the side rail. Glass there blurs the wrong surface
  /// and does not follow light and dark themes.
  final bool solid;
  final double iconSize;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final trimmedLabel = label?.trim();
    final hasLabel = trimmedLabel != null && trimmedLabel.isNotEmpty;
    if (solid) {
      final color = AppColors.secondaryText(context);
      final iconWidget = KoyzeIcon(
        icon,
        color: dimmed ? color.withValues(alpha: 0.38) : color,
        size: iconSize,
      );
      return Pressable(
        semanticLabel: semanticLabel ?? trimmedLabel,
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.isDark(context)
                ? const Color(0x14FFFFFF)
                : const Color(0x14000000),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(padding: padding, child: iconWidget),
        ),
      );
    }

    final isDark = AppColors.isDark(context);
    final accent = AppColors.accentOf(context);
    final accentText = AppColors.accentTextOf(context);
    final compact =
        context.dependOnInheritedWidgetOfExactType<_TabAction>() != null;
    final inset = compact ? 3.0 : 0.0;
    final radius = BorderRadius.circular(kRootTabBarHeight / 2 - inset);

    return ListenableBuilder(
      listenable: Listenable.merge([
        GlassEffectConfig.surfaceOpacityListenable,
        GlassEffectConfig.liquidGlassListenable,
      ]),
      builder: (context, _) {
        final surfaceAlpha = GlassEffectConfig.surfaceAlpha;

        final surface = isDark ? AppColors.cardAlt(context) : CupertinoColors.white;
        final base = emphasized
            ? Color.alphaBlend(
                accent.withValues(alpha: isDark ? 0.22 : 0.14),
                surface,
              )
            : Color.lerp(surface, CupertinoColors.white, 0.06)!;
        final minAlpha = emphasized
            ? (isDark ? 0.68 : 0.82)
            : (isDark ? 0.46 : 0.70);
        final strength = compact ? (emphasized ? 0.9 : 0.68) : 1.0;
        final baseFill = base.withValues(
          alpha: (minAlpha + (1 - minAlpha) * surfaceAlpha) * strength,
        );
        final foreground = compact
            ? AppColors.secondaryText(context)
            : AppColors.onScaffold(
                context,
              ).withValues(alpha: isDark ? 0.90 : 0.86);
        final fgColor = emphasized
            ? accentText
            : dimmed
            ? foreground.withValues(alpha: 0.38)
            : foreground;

        final Widget content;
        if (hasLabel) {
          content = Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 10.5 : 12),
            child: AnimatedSwitcher(
              duration: motionDuration(context, MotionDuration.micro),
              switchInCurve: MotionCurve.easeOut,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: ScaleTransition(
                  scale: animation.drive(Tween(begin: 0.92, end: 1.0)),
                  child: child,
                ),
              ),
              child: Row(
                key: ValueKey<(IconData, String, bool)>((
                  icon,
                  trimmedLabel,
                  emphasized,
                )),
                mainAxisSize: MainAxisSize.min,
                children: [
                  KoyzeIcon(icon, size: compact ? 16 : 17, color: fgColor),
                  const SizedBox(width: 5),
                  Text(
                    trimmedLabel,
                    maxLines: 1,
                    softWrap: false,
                    textHeightBehavior: const TextHeightBehavior(
                      leadingDistribution: TextLeadingDistribution.even,
                    ),
                    style: TextStyle(
                      color: fgColor,
                      fontSize: compact ? 12 : 12.5,
                      height: 1.2,
                      leadingDistribution: TextLeadingDistribution.even,
                      letterSpacing: 0.15,
                      fontWeight: compact && !emphasized
                          ? FontWeight.w500
                          : FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          );
        } else {
          content = SizedBox(
            width: kRootTabBarHeight - 2 * inset,
            height: kRootTabBarHeight - 2 * inset,
            child: Center(
              child: KoyzeIcon(icon, color: fgColor, size: iconSize),
            ),
          );
        }

        return Pressable(
          semanticLabel: semanticLabel ?? trimmedLabel,
          scale: 0.94,
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          borderRadius: radius,
          child: SizedBox(
            height: kRootTabBarHeight,
            child: Padding(
              padding: EdgeInsets.symmetric(
                vertical: inset,
                horizontal: hasLabel ? inset / 2 : inset,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: baseFill,
                  borderRadius: radius,
                ),
                child: content,
              ),
            ),
          ),
        );
      },
    );
  }
}
