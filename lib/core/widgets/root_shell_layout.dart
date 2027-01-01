import 'dart:math';

import 'package:flutter/widgets.dart';

/// Web 端桌面浏览器启用桌面三栏主壳的最小视口宽度（低于该宽度自动回落移动端 UI）。
const double kWebDesktopMinWidth = 720.0;

/// 桌面面板和全屏播放器底页共用的窗口内边距及圆角。
const double kDesktopFrameGap = 8;
const Radius kDesktopPanelCorner = Radius.circular(17);

BorderRadius desktopPaneCorners({
  required bool hasToolbar,
  required bool hasDrawer,
}) => BorderRadius.only(
  topLeft: hasToolbar ? Radius.zero : kDesktopPanelCorner,
  topRight: hasToolbar || hasDrawer ? Radius.zero : kDesktopPanelCorner,
  bottomLeft: kDesktopPanelCorner,
  bottomRight: hasDrawer ? Radius.zero : kDesktopPanelCorner,
);

bool _isDesktopPlatform(TargetPlatform platform) =>
    platform == TargetPlatform.macOS ||
    platform == TargetPlatform.windows ||
    platform == TargetPlatform.linux;

bool shouldUseSideNavigation({
  required Size size,
  required Orientation orientation,
  required TargetPlatform platform,
  required bool isWeb,
  bool forceLandscape = false,
  bool isTv = false,
}) {
  if (forceLandscape || isTv) return true;
  final isDesktop = _isDesktopPlatform(platform);
  if (!isWeb && isDesktop) return true;
  if (isWeb && isDesktop && size.width >= kWebDesktopMinWidth) return true;
  return orientation == Orientation.landscape;
}

/// 是否启用专属桌面端三栏主壳：
/// - 原生桌面端（macOS / Windows / Linux）与 Android TV 始终保持桌面形态；
/// - Web 端根据浏览器 User-Agent（映射为 [platform]）自动分流：桌面浏览器且视口
///   宽度 ≥ [kWebDesktopMinWidth] 启用桌面三栏主壳，移动端浏览器或极窄分屏走移动端 UI。
bool shouldUseDesktopShell({
  required Size size,
  required TargetPlatform platform,
  required bool isWeb,
  bool isTv = false,
}) {
  if (isTv) return true;
  final isDesktop = _isDesktopPlatform(platform);
  if (!isDesktop) return false;
  if (isWeb) return size.width >= kWebDesktopMinWidth;
  return true;
}

/// 向下声明当前是否处于桌面三栏主壳内。
///
/// 供 [MainScaffold]、[HomeScreen] 与 [ShellContentFrame] 判断：
/// - 主壳隐藏手机悬浮迷你条、改由外层通栏桌面播控条接管；
/// - 首页切到桌面发现页；
/// - 复用业务页在中间画布自然舒展。
class DesktopShellScope extends InheritedWidget {
  const DesktopShellScope({
    super.key,
    required this.isDesktopShell,
    this.isTv = false,
    this.floatingBottomObstruction = 0.0,
    required super.child,
  });

  final bool isDesktopShell;

  /// 是否处于 Android TV 遥控器模式（使用桌面布局并增强焦点可见度与 10 英尺可读尺度）。
  final bool isTv;

  /// 桌面端悬浮播控条在内容画布底部占用的遮挡高度（覆盖根分支与所有 push 子页）。
  final double floatingBottomObstruction;

  static bool isDesktopOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<DesktopShellScope>()
            ?.isDesktopShell ??
        false;
  }

  static bool isTvOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<DesktopShellScope>()
            ?.isTv ??
        false;
  }

  static double floatingBottomOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<DesktopShellScope>()
            ?.floatingBottomObstruction ??
        0.0;
  }

  @override
  bool updateShouldNotify(DesktopShellScope oldWidget) =>
      isDesktopShell != oldWidget.isDesktopShell ||
      isTv != oldWidget.isTv ||
      floatingBottomObstruction != oldWidget.floatingBottomObstruction;
}

/// 桌面端复用子页面的紧凑视觉密度缩放系数（约 0.84×）。
///
/// 复用自移动端的独立子页面（歌单详情、榜单、搜索、本地/NAS、下载、音源管理、
/// 平台配置、均衡器、AI 助手等）默认按手指触控尺度设计；在桌面鼠标环境下按
/// 矢量比例统一收紧到 `0.84×`，使字号、图标、行高与卡片圆角自然对齐 macOS /
/// Windows 桌面精致度，同时保留高分屏物理像素清晰度与 100% 原始业务布局。
const double kDesktopSubpageScale = 0.84;

/// 在桌面三栏主壳内为复用子页面提供精致鼠标尺度；非桌面端零开销直透。
class DesktopSubpageDensityFrame extends StatelessWidget {
  const DesktopSubpageDensityFrame({
    super.key,
    required this.child,
    this.scale = kDesktopSubpageScale,
    this.reserveFloatingBarBottom = true,
  });

  final Widget child;
  final double scale;
  final bool reserveFloatingBarBottom;

  @override
  Widget build(BuildContext context) {
    if (!DesktopShellScope.isDesktopOf(context) ||
        DesktopShellScope.isTvOf(context) ||
        scale >= 0.999) {
      return child;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) {
          return child;
        }
        final logicalW = w / scale;
        final logicalH = h / scale;
        final media = MediaQuery.of(context);
        final extraBottom = reserveFloatingBarBottom
            ? DesktopShellScope.floatingBottomOf(context)
            : 0.0;
        final scaledBottom = max(media.padding.bottom, extraBottom) / scale;
        final scaledViewBottom =
            max(media.viewPadding.bottom, extraBottom) / scale;
        return FittedBox(
          fit: BoxFit.fill,
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: logicalW,
            height: logicalH,
            child: MediaQuery(
              data: media.copyWith(
                size: Size(logicalW, logicalH),
                padding: media.padding.copyWith(
                  left: media.padding.left / scale,
                  top: media.padding.top / scale,
                  right: media.padding.right / scale,
                  bottom: scaledBottom,
                ),
                viewPadding: media.viewPadding.copyWith(
                  left: media.viewPadding.left / scale,
                  top: media.viewPadding.top / scale,
                  right: media.viewPadding.right / scale,
                  bottom: scaledViewBottom,
                ),
                viewInsets: media.viewInsets / scale,
              ),
              child: child,
            ),
          ),
        );
      },
    );
  }
}

/// Side-rail content width for the current window.
///
/// It grows with the screen instead of staying on one constant, and it keeps
/// enough room for the label and the trailing action button to stay apart.
/// Under high landscape scaling (logical width < 800dp), it trims down smoothly
/// to 148dp so the right content pane keeps room for dual-column layouts.
double sideRailContentWidth(double screenWidth, {double? screenHeight}) {
  // 手机矮横屏（高度 < 500dp）：适当收紧侧栏宽度，消除两字中文导航右侧的
  // 大片留白，同时把多出的 20+dp 宽度还给右侧双列内容区。
  if (screenHeight != null && screenHeight < 500) {
    return (screenWidth * 0.195).clamp(148.0, 174.0);
  }
  if (screenWidth < 800) {
    return (screenWidth * 0.225).clamp(148.0, 180.0);
  }
  return (screenWidth * 0.22).clamp(180.0, 320.0);
}

/// Home-tab content width. Wide windows keep an 18% margin and cap at 900.
/// Other root tabs and the mini player use the same measure.
double shellContentWidth(double availableWidth) {
  if (availableWidth >= 720) {
    return min(availableWidth * 0.82, 900.0);
  }
  return availableWidth;
}

/// 识别超宽带鱼屏 / 车载宽屏（如威朗 Pro 10.25 寸 1920×720，8:3 = 2.67:1）。
///
/// 即使左侧独立导航栏占去约 22% 宽度，右侧主视口在各车机 DPI（1.0 / 1.25 /
/// 1.5 / 1.75）下仍保持 `>= 2.0:1` 的超宽纵横比；手机横屏（如 844×390）与
/// 常规 4:3 / 16:10 桌面窗口不命中此分支。
bool isUltraWideViewport(Size size) {
  if (size.height <= 0) return false;
  final ratio = size.width / size.height;
  return size.width >= 860 && size.height >= 300 && ratio >= 2.0;
}

/// 由 [IndependentSideRail] 根据**完整物理窗口**长宽比（>= 2.35）向下注入，
/// 让高 DPI 车机（如 1920×720 @ 2.0x = 960×360，右侧仅 749×360）内的所有页面
/// 也能准确感知 8:3 超宽座舱形态，并共享无顶栏横屏顶部呼吸留白状态。
class UltraWideCockpitScope extends InheritedWidget {
  const UltraWideCockpitScope({
    super.key,
    required this.isUltraWide,
    required super.child,
  });

  final bool isUltraWide;

  static bool of(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<UltraWideCockpitScope>()
            ?.isUltraWide ??
        false;
  }

  @override
  bool updateShouldNotify(UltraWideCockpitScope oldWidget) =>
      isUltraWide != oldWidget.isUltraWide;
}

/// 当前页面是否处于 8:3 超宽座舱视口。
bool isUltraWideCockpitOf(BuildContext context) {
  return UltraWideCockpitScope.of(context) ||
      isUltraWideViewport(MediaQuery.sizeOf(context));
}

enum SideRailScopeAspect { chrome, transition }

/// 窄横屏（纵横比 < 2.5）下全屏播放器接管整窗时的侧栏几何作用域。
///
/// 展开/收起全屏播放器期间，侧栏改为纯 GPU 平移滑出，不再每帧修改外层
/// `MediaQuery.size`：播放器从首帧起直接按整窗宽度布局，底层主壳由
/// `_PlayerTransitionRoute._buildUnderlay` 按 [fullRailWidth] 钉在右侧，
/// 彻底消除横屏转场期间每帧触发的整树重建、布局跳变与重复快照回读。
class SideRailTransitionScope extends InheritedModel<SideRailScopeAspect> {
  const SideRailTransitionScope({
    super.key,
    required this.fullRailWidth,
    this.trailingSafeInset = 0,
    this.desktopTopInset = 0,
    this.desktopRightInset = 0,
    this.desktopBottomInset = 0,
    this.chromeBottomGap,
    required this.active,
    required super.child,
  });

  final double fullRailWidth;
  final double trailingSafeInset;
  final double desktopTopInset;
  final double desktopRightInset;
  final double desktopBottomInset;

  /// 左侧独立 Tab 栏卡片实际使用的底边距。供悬浮迷你播放条与页码胶囊直接读取，
  /// 避免 `CupertinoPageScaffold` 将导航栏高度叠加到 `MediaQuery.padding.top`
  /// 后导致下层重新计算出的底边距漂移。
  final double? chromeBottomGap;

  final bool active;

  static SideRailTransitionScope? maybeOf(BuildContext context) =>
      InheritedModel.inheritFrom<SideRailTransitionScope>(context);

  /// 仅订阅静态侧栏几何（宽/安全区/底边距），播放器关闭收尾切换 [active] 时
  /// 不会误触发 `MainScaffold` / `MiniPlayer` / `PageNavigationBar` 重建。
  static SideRailTransitionScope? chromeOf(BuildContext context) =>
      InheritedModel.inheritFrom<SideRailTransitionScope>(
        context,
        aspect: SideRailScopeAspect.chrome,
      );

  @override
  bool updateShouldNotify(SideRailTransitionScope oldWidget) =>
      fullRailWidth != oldWidget.fullRailWidth ||
      trailingSafeInset != oldWidget.trailingSafeInset ||
      desktopTopInset != oldWidget.desktopTopInset ||
      desktopRightInset != oldWidget.desktopRightInset ||
      desktopBottomInset != oldWidget.desktopBottomInset ||
      chromeBottomGap != oldWidget.chromeBottomGap ||
      active != oldWidget.active;

  @override
  bool updateShouldNotifyDependent(
    SideRailTransitionScope oldWidget,
    Set<SideRailScopeAspect> dependencies,
  ) {
    if (dependencies.contains(SideRailScopeAspect.chrome) &&
        (fullRailWidth != oldWidget.fullRailWidth ||
            trailingSafeInset != oldWidget.trailingSafeInset ||
            desktopTopInset != oldWidget.desktopTopInset ||
            desktopRightInset != oldWidget.desktopRightInset ||
            desktopBottomInset != oldWidget.desktopBottomInset ||
            chromeBottomGap != oldWidget.chromeBottomGap)) {
      return true;
    }
    if (dependencies.contains(SideRailScopeAspect.transition) &&
        active != oldWidget.active) {
      return true;
    }
    return false;
  }
}

/// 横屏无顶栏（系统顶部安全区 <= 4）时的统一顶部呼吸留白基准。
///
/// - 1.0× 原生大屏/座舱（高度 >= 540）：`34dp`，左侧栏与右侧根页顶缘严格齐平；
/// - 1.5× 中等横屏（高度 >= 430）：`22dp`；
/// - 2.0× / 矮横屏（高度 < 430）：`14dp`；
/// - 若存在真实系统状态栏/车机顶栏（`systemTopInset > 4`）：只补轻微呼吸间距。
double landscapeTopBreathingGap({
  required double viewportHeight,
  required double systemTopInset,
}) {
  if (systemTopInset > 4) {
    return systemTopInset +
        (viewportHeight >= 540 ? 14.0 : (viewportHeight >= 360 ? 10.0 : 6.0));
  }
  if (viewportHeight >= 540) return 34.0;
  if (viewportHeight >= 430) return 22.0;
  if (viewportHeight >= 360) return 14.0;
  return 10.0;
}

/// 横屏侧栏卡片与悬浮迷你播放条共用的底边距，确保二者底缘严格齐平。
///
/// 横屏手机（< 540dp）底部手势条只位于屏幕正中且高度约 5–8dp，与 `railTop`
/// 保持对称（14dp / 10dp）既避开手势条又避免底边距虚高、同时让迷你栏与
/// 侧栏底缘落在同一水平线上。
double landscapeChromeBottomGap({
  required double viewportHeight,
  required double systemTopInset,
  required double systemBottomInset,
}) {
  if (viewportHeight >= 540) {
    return systemBottomInset + 20.0;
  }
  if (systemTopInset <= 4) {
    return landscapeTopBreathingGap(
      viewportHeight: viewportHeight,
      systemTopInset: systemTopInset,
    );
  }
  return systemBottomInset + 8.0;
}

/// 当前横屏页面顶部距窗口上缘的统一呼吸留白（避免与 [MainScaffold] 壳层已消化
/// 的顶距重复叠加）。
double landscapeFramelessTopInset(BuildContext context) {
  if (RootShellLayout.topInsetConsumedOf(context)) return 0.0;
  final media = MediaQuery.of(context);
  final systemTop = max(media.padding.top, media.viewPadding.top);
  return landscapeTopBreathingGap(
    viewportHeight: media.size.height,
    systemTopInset: systemTop,
  );
}

/// 横屏底缘呼吸留白（1.0× 大座舱 20dp，较矮横屏 10dp）。
double landscapeFramelessBottomGap(BuildContext context) {
  return MediaQuery.sizeOf(context).height >= 540 ? 20.0 : 10.0;
}

/// Horizontal inset that lines the mini player up with [shellContentWidth].
/// Narrow windows keep the existing floating margin.
double miniPlayerSideInset({
  required double pageWidth,
  required bool usesSideNavigation,
  bool ultraWide = false,
}) {
  if (ultraWide && usesSideNavigation) {
    final target = min(pageWidth - 28.0, 1360.0);
    if (target > 0) {
      return max(14.0, (pageWidth - target) / 2);
    }
  }
  final centered = (pageWidth - shellContentWidth(pageWidth)) / 2;
  if (centered > 0.5) return centered;
  return usesSideNavigation ? 16 : 3;
}

/// Centers [child] in the shared content width.
///
/// 默认沿用 [shellContentWidth]（与悬浮迷你播放条对齐）；双栏分屏详情页、
/// 搜索页与数据看板可显式传 [maxWidth]（例如 `1180`），充分利用平板与桌面
/// 横屏宽度而不被收窄到 802–900pt。在 8:3 超宽车机屏上自动舒展至最高 `1520pt`。
class ShellContentFrame extends StatelessWidget {
  const ShellContentFrame({super.key, required this.child, this.maxWidth});

  final Widget child;

  /// 宽屏自定义最大宽度。为 null 时使用默认 [shellContentWidth]。
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final ultraWide = isUltraWideCockpitOf(context);
    final isDesktopShell = DesktopShellScope.isDesktopOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final limit = maxWidth;
        final effectiveLimit = limit == null
            ? (isDesktopShell ? 1160.0 : null)
            : (ultraWide ? max(limit, 1520.0) : limit);
        final width = effectiveLimit == null
            ? shellContentWidth(constraints.maxWidth)
            : (ultraWide
                  ? min(constraints.maxWidth * 0.97, effectiveLimit)
                  : (constraints.maxWidth >= 960
                        ? min(constraints.maxWidth * 0.94, effectiveLimit)
                        : min(constraints.maxWidth, effectiveLimit)));
        final height = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : null;
        return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(width: width, height: height, child: child),
        );
      },
    );
  }
}

/// Layout mode supplied by the root navigation shell.
///
/// Root pages use this only to remove their duplicated compact title bar when
/// the shell already provides persistent navigation chrome on the left.
class RootShellLayout extends InheritedWidget {
  const RootShellLayout({
    super.key,
    required this.usesSideNavigation,
    this.obscuredBottom = 0,
    this.topInsetConsumed = false,
    required super.child,
  });

  final bool usesSideNavigation;

  /// Space covered by the floating mini player. Scrollables add this so the
  /// last item can clear the bar, while the page background continues behind it.
  final double obscuredBottom;

  /// Whether the outer shell ([MainScaffold]) has already applied the landscape
  /// top breathing margin above the root tab content.
  final bool topInsetConsumed;

  static bool usesSideNavigationOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<RootShellLayout>()
            ?.usesSideNavigation ??
        false;
  }

  static double obscuredBottomOf(BuildContext context) {
    final shellBottom =
        context
            .dependOnInheritedWidgetOfExactType<RootShellLayout>()
            ?.obscuredBottom ??
        0.0;
    final desktopBottom = DesktopShellScope.floatingBottomOf(context);
    return shellBottom > desktopBottom ? shellBottom : desktopBottom;
  }

  static bool topInsetConsumedOf(BuildContext context) {
    return context
            .dependOnInheritedWidgetOfExactType<RootShellLayout>()
            ?.topInsetConsumed ??
        false;
  }

  @override
  bool updateShouldNotify(RootShellLayout oldWidget) {
    return usesSideNavigation != oldWidget.usesSideNavigation ||
        obscuredBottom != oldWidget.obscuredBottom ||
        topInsetConsumed != oldWidget.topInsetConsumed;
  }
}

class RootHeader {
  const RootHeader({
    required this.title,
    this.titleKey,
    this.actions = const [],
  });

  final String title;
  final Key? titleKey;
  final List<Widget> actions;
}

/// Page titles and portrait header actions, shown in the side rail.
class RootHeaderController extends ChangeNotifier {
  final _headers = List<RootHeader?>.filled(4, null);
  bool _disposed = false;

  RootHeader? headerFor(int index) {
    if (index < 0 || index >= _headers.length) return null;
    return _headers[index];
  }

  void publish(int index, RootHeader header) {
    if (_disposed || index < 0 || index >= _headers.length) return;
    _headers[index] = header;
    notifyListeners();
  }

  void clear(int index) {
    if (_disposed ||
        index < 0 ||
        index >= _headers.length ||
        _headers[index] == null) {
      return;
    }
    _headers[index] = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class RootHeaderScope extends InheritedWidget {
  const RootHeaderScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final RootHeaderController controller;

  static RootHeaderController? maybeOf(BuildContext context) {
    return context.getInheritedWidgetOfExactType<RootHeaderScope>()?.controller;
  }

  @override
  bool updateShouldNotify(RootHeaderScope oldWidget) {
    return controller != oldWidget.controller;
  }
}

/// Publishes the portrait title-bar title and actions into the side rail.
class RootHeaderPublisher extends StatefulWidget {
  const RootHeaderPublisher({
    super.key,
    required this.index,
    required this.title,
    this.titleKey,
    this.actions = const [],
  });

  final int index;
  final String title;
  final Key? titleKey;
  final List<Widget> actions;

  @override
  State<RootHeaderPublisher> createState() => _RootHeaderPublisherState();
}

class _RootHeaderPublisherState extends State<RootHeaderPublisher> {
  RootHeaderController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _schedulePublish();
  }

  @override
  void didUpdateWidget(covariant RootHeaderPublisher oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedulePublish();
  }

  @override
  void dispose() {
    final controller = _controller;
    final index = widget.index;
    if (controller != null) {
      // 卸载经常发生在整块子树一起重建的时候（横竖屏切换、路由替换），
      // 此刻树是锁着的，直接 clear 会让还在树上的侧栏标脏并触发断言。
      // 延到帧末再清：侧栏这一帧仍显示旧标题，下一帧就被新页面覆盖。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        controller.clear(index);
      });
    }
    super.dispose();
  }

  void _schedulePublish() {
    final controller = RootHeaderScope.maybeOf(context);
    _controller = controller;
    if (controller == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _controller != controller) return;
      controller.publish(
        widget.index,
        RootHeader(
          title: widget.title,
          titleKey: widget.titleKey,
          actions: widget.actions,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
