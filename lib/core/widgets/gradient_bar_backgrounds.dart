import 'package:flutter/cupertino.dart';

import '../theme/app_tokens.dart';
import '../theme/glass_config.dart';
import 'origo_chrome.dart';
import 'root_shell_layout.dart';

/// 独立页面标题栏的工具栏高度（不含系统状态栏）。
///
/// 默认与根 Tab 栏的导航行同高。
const double koyzeToolbarHeight = 60;

/// 桌面曲目表上方已有搜索栏。标题、表头和加载占位共用同一高度。
double songListToolbarHeight(BuildContext context) =>
    DesktopShellScope.isDesktopOf(context) && !DesktopShellScope.isTvOf(context)
    ? 40
    : koyzeToolbarHeight;

/// Shared neutral tint for every full-width title bar.
Color koyzeAppBarBackground(BuildContext context) =>
    AppGlass.tintBase(context, style: AppGlassStyle.bar);

/// 顶栏（状态栏 / 窗口顶栏 + 导航栏）占的高度，即「内容起点应该从屏幕往下让多少」。
///
/// 半透明 [KoyzePageAppBar] 的 `shouldFullyObstruct` 为 `false`，
/// [CupertinoPageScaffold] 会让 `child` 从屏幕最顶开始画，并把导航栏高度并入
/// `child` 子树的 `MediaQuery.padding.top`；但大量页面是在自身的 `build(context)`
/// 中（位于 [CupertinoPageScaffold] 之上）直接调用本函数或
/// [koyzeAppBarContentPadding]，此时 `MediaQuery.padding.top` 尚未计入导航栏，
/// 必须补上 [toolbarHeight]，否则顶部内容会钻进标题栏被遮挡。
///
/// 在带 `navigationBar` 的 [CupertinoPageScaffold] 子树内（如 [KoyzeAppBarBody]、
/// `Builder`、`LayoutBuilder`）调用时：
/// - 半透明栏：`MediaQuery.padding.top` 已包含 `navigationBar.preferredSize.height`（含 `bottom`）；
/// - 不透明栏（`shouldFullyObstruct == true`）：`CupertinoPageScaffold` 已将 `child`
///   下移并把 `MediaQuery.padding.top` 清为 0。
/// 两种情况直接返回 `MediaQuery.paddingOf(context).top` 即可，不会重复叠加。
double koyzeAppBarExtent(
  BuildContext context, {
  double toolbarHeight = koyzeToolbarHeight,
}) {
  final topPadding = MediaQuery.paddingOf(context).top;
  final scaffold = context
      .findAncestorWidgetOfExactType<CupertinoPageScaffold>();
  if (scaffold == null || scaffold.navigationBar == null) {
    return topPadding + toolbarHeight;
  }
  return topPadding;
}

/// 顶栏下方内容的默认上内边距。
///
/// [extra] 是各页原本自己的上边距（比如 8 / 20）。
EdgeInsets koyzeAppBarContentPadding(
  BuildContext context, {
  double toolbarHeight = koyzeToolbarHeight,
  double extra = 8,
  double horizontal = 16,
  double bottom = 32,
}) {
  return EdgeInsets.fromLTRB(
    horizontal,
    koyzeAppBarExtent(context, toolbarHeight: toolbarHeight) + extra,
    horizontal,
    bottom,
  );
}

/// 配合 `extendBodyBehindAppBar: true` 的 body 包装。
///
/// 为什么要让 body 从栏下穿过：顶栏是半透明的，背后若是纯色页面底，把
/// 「界面不透明度」调低只会让栏自己变淡，看不到任何内容——那不叫玻璃。
/// 让滚动视口从屏幕最顶开始、只把内容的起点下移一个栏高，滚动时列表才会
/// 从栏底下经过，透明度才有东西可透。
///
/// 只用于 body 是 [Column]、非滚动容器的页面；滚动列表请直接用它自己的
/// `padding: koyzeAppBarContentPadding(context)`，那样滚动视口才是全屏的。
class KoyzeAppBarBody extends StatelessWidget {
  const KoyzeAppBarBody({super.key, required this.child, this.extra = 0});

  final Widget child;
  final double extra;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: koyzeAppBarExtent(context) + extra),
      child: child,
    );
  }
}

/// Top chrome backdrop: frost tapers out toward the list instead of ending on
/// a hard edge. Pair with [GlassSurface] only when an opaque panel is wanted.
/// 注意：`AppBar.flexibleSpace` 收到的约束是 loose 的，无 child 时必须撑满，
/// 否则装饰会被压缩成 0×0 而完全不可见。
class GradientAppBarBackground extends StatelessWidget {
  const GradientAppBarBackground({
    super.key,
    required this.background,
    this.child,
    this.blur,
    this.vivid = true,
    this.keepGlassDuringRouteTransition = true,
    this.liquidBottomEdge = true,
    this.shareBackdrop = false,
    this.solidBehind = false,
  });

  /// 独立页面、根 Tab 栏与迷你控制栏用同一模糊基线。
  /// [GradientFrost] 按当前虚化档位缩放它。
  static const double defaultBlur = GlassEffectConfig.controlBarBlur;
  static const double _secondaryBlur = 16;

  /// The shared base tint used by the root tab bar and page app bars.
  final Color background;

  /// 可选子内容（如自定义标题栏），置于磨砂之上。
  final Widget? child;

  /// 覆盖磨砂半径。列表从栏下穿过时用较小值，避免每帧全强度模糊。
  final double? blur;

  /// 保留参数以兼容现有调用；渐变磨砂本身就是多段淡出。
  final bool vivid;

  /// 标题栏在页面转场中保持同一层材质，避免入场时先露出底色再补磨砂。
  final bool keepGlassDuringRouteTransition;

  /// False for secondary backgrounds that must not create another glass edge.
  final bool liquidBottomEdge;

  /// Title bars sample independently so route transitions do not reuse a
  /// backdrop captured from the outgoing page.
  final bool shareBackdrop;

  /// 背后只有页面底色时保留染色，跳过实时模糊。
  final bool solidBehind;

  @override
  Widget build(BuildContext context) {
    final frost = GradientFrost(
      sigma: blur ?? (liquidBottomEdge ? defaultBlur : _secondaryBlur),
      base: background,
      shareBackdrop: shareBackdrop,
      solidBehind: solidBehind,
      keepGlassDuringRouteTransition: keepGlassDuringRouteTransition,
      liquidBottomEdge: liquidBottomEdge,
      child: child ?? const SizedBox.expand(),
    );
    if (child != null) return frost;
    return SizedBox.expand(child: frost);
  }
}

/// 底栏背景：iOS tab bar 式磨砂，越靠近列表越糊，顶缘淡出。
class GradientBottomBarBackground extends StatelessWidget {
  const GradientBottomBarBackground({
    super.key,
    required this.background,
    required this.child,
    this.minAlpha = 0.0,
  });

  /// 保留参数以兼容现有调用；实际 tint 由 [AppGlassStyle.bar] 决定。
  final Color background;

  /// 保留参数以兼容现有调用。
  final double minAlpha;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      style: AppGlassStyle.bar,
      borderRadius: BorderRadius.zero,
      border: const Border(),
      fade: AppGlassFade.up,
      child: child,
    );
  }
}
