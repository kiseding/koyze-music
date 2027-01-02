import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter_sficon/flutter_sficon.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/app_colors.dart';
import '../theme/desktop_type.dart';
import '../windows/windows_caption_bar.dart';
import '../theme/app_tokens.dart';
import 'cupertino_kit.dart';
import 'gradient_bar_backgrounds.dart';
import 'koyze_icon.dart';
import 'origo_chrome.dart';
import 'root_shell_layout.dart';
import 'tv_focusable.dart';

/// 独立子页面的原生 iOS Cupertino 导航栏，带与根 Tab 栏一致的液态玻璃/磨砂背板。
///
/// 实现 [ObstructingPreferredSizeWidget]，可直接用于 [CupertinoPageScaffold.navigationBar]。
class KoyzePageAppBar extends StatelessWidget
    implements ObstructingPreferredSizeWidget {
  const KoyzePageAppBar({
    super.key,
    required this.title,
    this.subtitle,
    this.actions,
    this.bottom,
    this.leading,
    this.showGlassBackground = true,
    this.automaticallyImplyLeading = true,
    this.customTitle,
    this.centerTitle = true,
    this.toolbarHeight = koyzeToolbarHeight,
    this.desktopTitleSize = 20,
    this.showDesktopDivider = true,
  });

  final String title;
  final Widget? customTitle;
  final Widget? subtitle;
  final List<Widget>? actions;
  final PreferredSizeWidget? bottom;
  final Widget? leading;
  final bool showGlassBackground;
  final bool automaticallyImplyLeading;
  final bool centerTitle;
  final double toolbarHeight;
  final double desktopTitleSize;
  final bool showDesktopDivider;

  static const double titleSize = 17;
  static const FontWeight titleWeight = FontWeight.w600;
  static const double horizontalPadding = 16;
  static const double chromeButtonExtent = 36;
  static const double chromeIconSize = 17;
  static const double backIconSize = 15;
  static const FontWeight chromeIconWeight = FontWeight.w600;

  @override
  Size get preferredSize =>
      Size.fromHeight(toolbarHeight + (bottom?.preferredSize.height ?? 0));

  @override
  bool shouldFullyObstruct(BuildContext context) => !showGlassBackground;

  @override
  Widget build(BuildContext context) {
    final color = AppColors.onScaffold(context);
    if (DesktopShellScope.isDesktopOf(context)) {
      return _buildDesktopHeader(context, color);
    }
    final baseStyle = TextStyle(
      fontSize: titleSize,
      fontWeight: titleWeight,
      color: color,
    );

    final Widget titleWidget =
        customTitle ??
        (subtitle == null
            ? Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: baseStyle,
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: centerTitle
                    ? CrossAxisAlignment.center
                    : CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: centerTitle ? TextAlign.center : TextAlign.start,
                    style: baseStyle,
                  ),
                  const SizedBox(height: 1),
                  subtitle!,
                ],
              ));

    final Widget? trailing = actions == null || actions!.isEmpty
        ? null
        : showGlassBackground
        ? GlassContainer(
            height: chromeButtonExtent,
            shape: const LiquidRoundedSuperellipse(borderRadius: 18),
            useOwnLayer: true,
            padding: EdgeInsets.symmetric(
              horizontal: actions!.length > 1 ? 2 : 0,
            ),
            child: KoyzeAppBarActionScope(
              iconSize: chromeIconSize,
              fontWeight: chromeIconWeight,
              buttonExtent: chromeButtonExtent,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: actions!,
              ),
            ),
          )
        : KoyzeAppBarActionScope(
            iconSize: chromeIconSize,
            fontWeight: chromeIconWeight,
            buttonExtent: chromeButtonExtent,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: actions!,
            ),
          );

    final canPop = ModalRoute.of(context)?.impliesAppBarDismissal ?? false;
    final useGlassBackButton =
        leading == null &&
        automaticallyImplyLeading &&
        canPop &&
        showGlassBackground;
    final GlassButton? floatingLeading = useGlassBackButton
        ? GlassButton(
            icon: KoyzeIcon(
              SFIcons.sf_chevron_left,
              size: backIconSize,
              fontWeight: chromeIconWeight,
              color: color,
            ),
            label: CupertinoLocalizations.of(context).backButtonLabel,
            width: chromeButtonExtent,
            height: chromeButtonExtent,
            iconSize: backIconSize,
            iconColor: color,
            useOwnLayer: true,
            stretch: 0.15,
            onTap: () => Navigator.of(context).maybePop(),
          )
        : showGlassBackground && leading is GlassButton
        ? leading as GlassButton
        : null;

    final railScope = SideRailTransitionScope.maybeOf(context);
    final inSideRailPane =
        showGlassBackground &&
        (railScope?.fullRailWidth ?? 0) > 0 &&
        !(railScope?.active ?? false);
    const floatingBarOuterH = horizontalPadding;
    const floatingBarInnerH = 6.0;
    const floatingBarTopGap = 6.0;
    const floatingBarBottomGap = 6.0;
    final floatingRowHeight =
        toolbarHeight - floatingBarTopGap - floatingBarBottomGap;

    final navBar = CupertinoNavigationBar(
      // 玻璃左键浮在 CupertinoNavigationBar 外层的无裁剪 Stack 中，避免其内部
      // 44pt ClipRect 在按压放大时裁掉按钮边缘；这里保留同尺寸占位以维持标题布局。
      leading: floatingLeading != null
          ? SizedBox(
              width: floatingLeading.width ?? 36,
              height: floatingLeading.height ?? 36,
            )
          : leading,
      automaticallyImplyLeading: automaticallyImplyLeading,
      middle: centerTitle
          ? titleWidget
          : Align(alignment: AlignmentDirectional.centerStart, child: titleWidget),
      trailing: trailing,
      // 关闭 CupertinoNavigationBar 自带的纯色/普通模糊，把背板统一交给
      // GradientAppBarBackground 绘制，使所有子页标题栏都具备与根 Tab 栏
      // 完全一致的液态玻璃与虚化材质。
      backgroundColor: showGlassBackground
          ? kTransparent
          : AppColors.scaffold(context),
      automaticBackgroundVisibility: false,
      enableBackgroundFilterBlur: false,
      border: showGlassBackground
          ? null
          : Border(
              bottom: BorderSide(
                color: AppColors.hairline(context),
                width: 0.5,
              ),
            ),
      padding: EdgeInsetsDirectional.symmetric(
        horizontal: inSideRailPane ? floatingBarInnerH : horizontalPadding,
      ),
    );

    final topPadding = MediaQuery.paddingOf(context).top;
    final bottomHeight = bottom?.preferredSize.height ?? 0;
    final totalHeight = topPadding + toolbarHeight + bottomHeight;

    if (inSideRailPane) {
      final radius = bottom == null ? floatingRowHeight / 2 : 20.0;
      final scaffoldBg = AppColors.scaffold(context);
      final Widget floatingNavRow = SizedBox(
        height: floatingRowHeight,
        child: Center(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: navBar,
          ),
        ),
      );
      final Widget floatingPill = OrigoChromeSurface(
        borderRadius: BorderRadius.circular(radius),
        style: AppGlassStyle.bar,
        emphasized: true,
        child: bottom == null
            ? floatingNavRow
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [floatingNavRow, bottom!],
              ),
      );
      final Widget floatingBar = SizedBox(
        height: totalHeight,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxW = constraints.maxWidth;
            final fullBarWidth = (maxW - floatingBarOuterH * 2).clamp(
              0.0,
              maxW,
            );
            // 横屏悬浮标题栏对称收起 2/5（保留 3/5 居中宽度），窄缩放窗保底 280dp。
            final minWidth = fullBarWidth < 280.0 ? fullBarWidth : 280.0;
            final barWidth = (fullBarWidth * 0.6).clamp(minWidth, fullBarWidth);
            final sideInset = (maxW - barWidth) / 2;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: topPadding + floatingBarTopGap + 28,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            scaffoldBg.withValues(alpha: 0.94),
                            scaffoldBg.withValues(alpha: 0.0),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    sideInset,
                    topPadding + floatingBarTopGap,
                    sideInset,
                    floatingBarBottomGap,
                  ),
                  child: floatingPill,
                ),
                if (floatingLeading != null)
                  PositionedDirectional(
                    start: sideInset + floatingBarInnerH,
                    top:
                        topPadding +
                        floatingBarTopGap +
                        (floatingRowHeight - (floatingLeading.height ?? 36)) /
                            2,
                    child: floatingLeading,
                  ),
              ],
            );
          },
        ),
      );
      return floatingBar;
    }

    // 与根 Tab 栏（FrostedTabHeader: barHeight=60, top=6, bottom=8）保持一致的
    // 顶部高度与垂直对齐：移除 CupertinoNavigationBar 内部对状态栏的重复占位，
    // 由外层统一承接状态栏 + 60pt 工具栏高度。
    final alignedNavBar = Padding(
      padding: EdgeInsets.only(top: topPadding + 6, bottom: 10),
      child: MediaQuery.removePadding(
        context: context,
        removeTop: true,
        child: navBar,
      ),
    );

    final Widget barContent = SizedBox(
      height: totalHeight,
      child: bottom == null
          ? alignedNavBar
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                alignedNavBar,
                bottom!,
              ],
            ),
    );

    final Widget surface = showGlassBackground
        ? GradientAppBarBackground(
            background: koyzeAppBarBackground(context),
            child: barContent,
          )
        : barContent;

    if (floatingLeading == null) return surface;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        surface,
        PositionedDirectional(
          start: horizontalPadding + MediaQuery.paddingOf(context).left,
          top:
              topPadding +
              6 +
              (kMinInteractiveDimensionCupertino -
                      (floatingLeading.height ?? 36)) /
                  2,
          child: floatingLeading,
        ),
      ],
    );
  }

  /// 桌面端独立子页顶栏：去掉移动端悬浮胶囊，改为左对齐大号标题 + 轻量原生
  /// 返回键（可弹出时自动显示，防止从全屏播放器或深层子页进入后无路可退）+
  /// 右侧操作按钮的桌面页头风格。
  Widget _buildDesktopHeader(BuildContext context, Color color) {
    final scaffoldBg = AppColors.scaffold(context);
    final topPadding = MediaQuery.paddingOf(context).top;
    final bottomHeight = bottom?.preferredSize.height ?? 0;
    final totalHeight = topPadding + toolbarHeight + bottomHeight;
    // 保留非移动端玻璃胶囊的自定义 leading（例如多选态下的「取消」按钮）。
    final hasCustomLeading = leading != null && leading is! GlassButton;
    final canPop = Navigator.maybeOf(context)?.canPop() ?? false;
    final showBackButton = !hasCustomLeading && automaticallyImplyLeading && canPop;
    final Widget titleContent =
        customTitle ??
        (subtitle == null
            ? Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DesktopType.pageTitle(
                  context,
                  TextStyle(
                    fontSize: desktopTitleSize,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.35,
                    color: color,
                  ),
                ),
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DesktopType.pageTitle(
                        context,
                        TextStyle(
                          fontSize: desktopTitleSize,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.35,
                          color: color,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  subtitle!,
                ],
              ));

    // 播放器上方的详情页占满窗口。底层页面仍在右侧窗格，转场时保持原位。
    // 不能拿 MediaQuery.sizeOf(context).width 与物理窗宽对比：DesktopSubpageDensityFrame
    // 会把子页逻辑宽度放大 1 / 0.84 ≈ 1.19×，导致右侧窗格误判为全窗并多出红绿灯留白；
    // 无 SideRailTransitionScope 的独立页面仍按视口宽度判断。
    final sideScope = SideRailTransitionScope.maybeOf(context);
    final fullWindow = !kIsWeb &&
        !DesktopShellScope.isTvOf(context) &&
        (sideScope != null
            ? sideScope.active
            : MediaQuery.sizeOf(context).width >=
                  View.of(context).physicalSize.width /
                          MediaQuery.devicePixelRatioOf(context) -
                      0.5);
    final leadingInset = fullWindow && WindowsCaptionFrame.enabled
        ? WindowsCaptionFrame.controlsWidth + 8
        : fullWindow && defaultTargetPlatform == TargetPlatform.macOS
        ? 84.0
        : 28.0;
    final Widget headerRow = SizedBox(
      height: toolbarHeight,
      child: Padding(
        padding: EdgeInsets.only(left: leadingInset, right: 28),
        child: Row(
          children: [
            if (hasCustomLeading) ...[
              leading!,
              const SizedBox(width: 12),
            ] else if (showBackButton) ...[
              _DesktopHeaderBackButton(
                onTap: () => Navigator.maybePop(context),
              ),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: titleContent,
              ),
            ),
            if (actions != null && actions!.isNotEmpty) ...[
              const SizedBox(width: 12),
              KoyzeAppBarActionScope(
                iconSize: 17,
                fontWeight: FontWeight.w500,
                buttonExtent: 34,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: actions!,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    return SizedBox(
      height: totalHeight,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scaffoldBg.withValues(alpha: 0.94),
          border: showDesktopDivider
              ? Border(
                  bottom: BorderSide(
                    color: AppColors.hairline(context).withValues(alpha: 0.6),
                    width: 0.5,
                  ),
                )
              : null,
        ),
        child: Padding(
          padding: EdgeInsets.only(top: topPadding),
          child: bottom == null
              ? (fullWindow ? WindowsCaptionDragArea(child: headerRow) : headerRow)
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    fullWindow
                        ? WindowsCaptionDragArea(child: headerRow)
                        : headerRow,
                    bottom!,
                  ],
                ),
        ),
      ),
    );
  }
}

class _DesktopHeaderBackButton extends StatelessWidget {
  const _DesktopHeaderBackButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CupertinoTooltip(
      message: '返回',
      child: TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        semanticLabel: '返回',
        builder: (context, focused, hovered) {
          final highlighted = focused || hovered;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: highlighted
                  ? AppColors.fill(context)
                  : const Color(0x00000000),
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: KoyzeIcon(
              CupertinoIcons.chevron_left,
              size: 16,
              fontWeight: FontWeight.w600,
              color: highlighted
                  ? AppColors.onScaffold(context)
                  : AppColors.secondaryText(context),
            ),
          );
        },
      ),
    );
  }
}
