import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/motion/motion_tokens.dart';
import '../../../core/player_route_progress.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/origo_chrome.dart';
import '../../../core/theme/app_tokens.dart';
import '../../car_mode/presentation/car_mode_provider.dart';
import '../../../router/app_router.dart';
import '../../settings/presentation/settings_provider.dart';
import 'main_scaffold.dart';

/// Below this long-side / short-side ratio, the landscape player takes the
/// whole window and the side rail steps aside.
const double fullscreenPlayerSideRailAspectRatio = 2.5;

/// 侧栏卡片相对这一列的左右留白。
///
/// 左边 14 / 右边 20：卡片的投影 blur 22、往下偏 8，两侧都要有地方让它
/// 衰减完。左边原来是 8，卡片贴着窗口左缘，横屏看过去整排 tab 像被挤在
/// 边上；右边 20 是上一次为了不让投影被右侧面板切断才调宽的。
const double _railLeadingInset = 14;
const double _railTrailingInset = 20;

/// Longer side divided by the shorter side. Orientation does not matter.
double screenAspectRatio(Size size) {
  final width = size.width.abs();
  final height = size.height.abs();
  final shortSide = width < height ? width : height;
  if (shortSide == 0) return 1;
  final longSide = width > height ? width : height;
  return longSide / shortSide;
}

/// The fullscreen player covers the rail only on screens narrower than
/// [fullscreenPlayerSideRailAspectRatio]. Wider landscape windows keep it.
bool showIndependentSideRail({
  required bool side,
  required bool playerOpen,
  required double aspectRatio,
}) {
  return sideRailShownFraction(
        side: side,
        aspectRatio: aspectRatio,
        playerProgress: playerOpen &&
                aspectRatio < fullscreenPlayerSideRailAspectRatio
            ? 1
            : 0,
      ) >
      0;
}

/// How much of the side rail stays visible while the fullscreen player moves.
///
/// Narrow landscape follows [playerProgress] (1 = rail gone) so the rail
/// steps aside with the transition instead of popping. Wide windows keep it.
double sideRailShownFraction({
  required bool side,
  required double aspectRatio,
  required double playerProgress,
}) {
  if (!side) return 0;
  if (aspectRatio >= fullscreenPlayerSideRailAspectRatio) return 1;
  final progress = playerProgress.isFinite
      ? playerProgress.clamp(0.0, 1.0)
      : 0.0;
  return 1 - progress;
}

/// Keeps the side rail outside the app navigator.
///
/// Subpages, sheets, dialogs, and their transitions are all painted by that
/// navigator, so they stay in the right pane and cannot cover the rail.
class IndependentSideRail extends ConsumerStatefulWidget {
  const IndependentSideRail({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<IndependentSideRail> createState() =>
      _IndependentSideRailState();
}

class _IndependentSideRailState extends ConsumerState<IndependentSideRail>
    with SingleTickerProviderStateMixin {
  String _path = '/';
  bool _playerOpen = false;
  bool _routeMounted = false;
  bool _progressActive = false;
  bool _listening = false;

  /// 横竖屏模式切换的 GPU 过渡动画：仅在 `side` 发生翻转（非首次挂载）时触发，
  /// 让侧栏平滑滑入/淡入，右侧内容柔和落位，避免单帧硬切突兀感。
  late final AnimationController _modeController = AnimationController(
    vsync: this,
    value: 1.0,
    duration: const Duration(milliseconds: 260),
  );
  bool? _lastSide;

  @override
  void initState() {
    super.initState();
    appRouter.routerDelegate.addListener(_onRoute);
    playerRouteMounted.addListener(_onRouteMounted);
    playerRouteProgress.addListener(_onProgress);
    _listening = true;
    _path = _currentPath();
    _playerOpen = routerHasFullscreenPlayer();
    _routeMounted = playerRouteMounted.value;
    _progressActive = playerRouteProgress.value > 0.001;
  }

  @override
  void dispose() {
    _modeController.dispose();
    if (_listening) {
      appRouter.routerDelegate.removeListener(_onRoute);
      playerRouteMounted.removeListener(_onRouteMounted);
      playerRouteProgress.removeListener(_onProgress);
    }
    super.dispose();
  }

  String _currentPath() {
    return currentRouterUri().path;
  }

  void _syncStateNowOrPostFrame(VoidCallback apply) {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      setState(apply);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(apply);
    });
  }

  /// 与 `_PlayerTransitionRoute` 的挂载/摘除同帧同步：路由一移除即同步
  /// 清掉 `_playerOpen`，彻底消除关闭收尾时因 go_router 延迟一帧通知导致的
  /// 右侧主壳瞬跳。
  void _onRouteMounted() {
    final mountedNow = playerRouteMounted.value;
    if (mountedNow == _routeMounted && (mountedNow || !_playerOpen)) return;
    _syncStateNowOrPostFrame(() {
      _routeMounted = playerRouteMounted.value;
      if (!_routeMounted) {
        _playerOpen = false;
        _progressActive = playerRouteProgress.value > 0.001;
      }
    });
  }

  /// 仅在播放器过渡「开始/结束」两个边界触发一次状态切换，动画过程全程由
  /// 侧栏自身的 `AnimatedBuilder + Transform.translate` 在 GPU 侧完成，
  /// 不再每帧修改外层 `MediaQuery.size` 导致整棵导航树重建与重排。
  void _onProgress() {
    final active = playerRouteProgress.value > 0.001;
    if (active == _progressActive) return;
    // 若路由仍处于挂载/打开态，`playerEngaged` 结果不会变化，直接更新标志
    // 避免在收尾 90% 处额外触发一次整壳 rebuild 造成末段顿挫。
    if (_routeMounted || _playerOpen) {
      _progressActive = active;
      return;
    }
    _syncStateNowOrPostFrame(() {
      _progressActive = playerRouteProgress.value > 0.001;
    });
  }

  /// The router notifies while it is still building. Refreshing the rail in
  /// that moment marks an ancestor dirty and takes down the page.
  void _onRoute() {
    final path = _currentPath();
    final playerOpen = routerHasFullscreenPlayer();
    if (_path == path && _playerOpen == playerOpen) return;
    _syncStateNowOrPostFrame(() {
      _path = _currentPath();
      _playerOpen = routerHasFullscreenPlayer();
    });
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final brightness = CupertinoTheme.brightnessOf(context);
    ref.watch(themeModeProvider);
    final side = shouldUseSideNavigation(
      size: media.size,
      orientation: media.orientation,
      platform: defaultTargetPlatform,
      isWeb: kIsWeb,
      forceLandscape: ref.watch(landscapeShellProvider),
    );
    if (_lastSide != null && _lastSide != side) {
      final duration = motionDuration(
        context,
        const Duration(milliseconds: 260),
      );
      _modeController.duration = duration;
      if (duration == Duration.zero) {
        _modeController.value = 1.0;
      } else {
        _modeController.forward(from: 0.0);
      }
    }
    _lastSide = side;
    final leadingInset = media.padding.left > media.viewPadding.left
        ? media.padding.left
        : media.viewPadding.left;
    final trailingInset = media.padding.right > media.viewPadding.right
        ? media.padding.right
        : media.viewPadding.right;
    final topInset = media.padding.top > media.viewPadding.top
        ? media.padding.top
        : media.viewPadding.top;
    final bottomInset = media.padding.bottom > media.viewPadding.bottom
        ? media.padding.bottom
        : media.viewPadding.bottom;
    final aspect = screenAspectRatio(media.size);
    final isUltraWideCockpit =
        side &&
        media.size.width > media.size.height &&
        aspect >= 2.35 &&
        media.size.height >= 300;
    final followsPlayer =
        side && aspect < fullscreenPlayerSideRailAspectRatio;
    final playerEngaged =
        followsPlayer && (_playerOpen || _routeMounted || _progressActive);

    final fullRail = side
        ? leadingInset +
              sideRailContentWidth(
                media.size.width,
                screenHeight: media.size.height,
              )
        : 0.0;
    final contentLeft = (!side || playerEngaged) ? 0.0 : fullRail;
    // 右侧窗格延伸到屏幕物理右缘（contentRight = 0）：让弹窗遮罩和页面转场底幕
    // 完整铺满右侧灵动岛区域，消除浅色模式下右缘 62dp 永不被压暗的白带割裂感；
    // 根壳层由 MainScaffold 通过 MediaQuery.padding.right 避让，推送子页由
    // ExpandablePage 内层消费 trailingSafeInset，保证卡片仍不被灵动岛裁切。
    const contentRight = 0.0;
    final contentWidth = (media.size.width - contentLeft).clamp(
      0.0,
      media.size.width,
    );
    // 栏在时左侧安全区由外层承接，右侧安全区交由右侧窗格与子页消费。
    final paddingLeft = (side && !playerEngaged) ? 0.0 : media.padding.left;
    final viewPaddingLeft = (side && !playerEngaged)
        ? 0.0
        : media.viewPadding.left;
    final paddingRight = media.padding.right;
    final viewPaddingRight = media.viewPadding.right;

    // 栏这一列在页面导航器之外，底下没有任何东西——不铺色就是窗口默认的
    // 黑，浅色主题下白卡片会被套一圈黑框，连状态栏那一段也是黑的。
    // 铺页面底色，栏才像是浮在同一张纸上。
    final backdrop = CupertinoTheme.of(context).scaffoldBackgroundColor;

    final narrowRail = media.size.width < 780;
    final phoneLandscapeRail = media.size.height < 500;
    final railLeading =
        leadingInset +
        (media.size.width >= 1500
            ? 22.0
            : ((narrowRail || phoneLandscapeRail) ? 10.0 : _railLeadingInset));
    final railTrailing = media.size.width >= 1500
        ? 22.0
        : (narrowRail
              ? 12.0
              : (phoneLandscapeRail ? 16.0 : _railTrailingInset));
    final railTop = landscapeTopBreathingGap(
      viewportHeight: media.size.height,
      systemTopInset: topInset,
    );
    // 与悬浮迷你播放条共用同一底边距函数，保证侧栏底缘与迷你栏底缘严格齐平。
    final railBottom = landscapeChromeBottomGap(
      viewportHeight: media.size.height,
      systemTopInset: topInset,
      systemBottomInset: bottomInset,
    );

    final Widget railCard = side
        ? ColoredBox(
            color: backdrop,
            child: _RailOverlay(
              key: ValueKey(brightness),
              child: Padding(
                // Floating card, not a docked panel. An inset on
                // every side keeps the rail reading as one object
                // above the page — in landscape and on desktop.
                //
                // 右侧留得比左侧宽：卡片投影 blur 22、下偏 8，往右
                // 铺出去二十来点，而这一列到此为止——右边紧挨着的
                // 内容面板会盖掉溢出的部分，投影就在一条竖线上被
                // 齐齐切断。右侧留 20 让投影自然衰减完，切点落在
                // 几乎透明的地方，接缝就看不见了。
                //
                // 左侧原来只有 8，卡片贴着窗口左缘，选中的那颗 tab
                // 药丸看着像被挤在边上；挪到 14，卡片往右一点点，
                // 左边也有地方放投影（原来 8 点连 blur 22 的一半都
                // 不到）。
                padding: EdgeInsets.fromLTRB(
                  railLeading,
                  railTop,
                  railTrailing,
                  railBottom,
                ),
                child: OrigoChromeSurface(
                  borderRadius: BorderRadius.circular(narrowRail ? 20 : 24),
                  style: AppGlassStyle.bar,
                  emphasized: true,
                  // 这里不能用玻璃，必须实色。
                  //
                  // BackdropFilter 采样的是"自己下面压着的东西"。
                  // 侧栏是 Row 的左列，页面在右列——侧栏底下什么
                  // 都没有，于是采样结果是一层黑：浅色下白 76%
                  // 叠黑 = 中灰 (193,193,193)，深色下几乎纯黑。
                  // 表现就是"背景像一块死板的灰片，跟页面无关"。
                  //
                  // blur 0 走实色分支：浅色白、深色比页面亮一档，
                  // 配合 0.8px 亮边和投影，浮起关系才是对的。
                  blur: 0,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: ListenableBuilder(
                      // 和竖屏顶栏用同一个「视觉当前页」：页面一
                      // 滑进来，侧栏的高亮与该页的动作就跟着到位，
                      // 不用等路由补完。
                      listenable: rootHeaderBranchIndex,
                      builder: (context, _) {
                        return RootSideNav(
                          selectedIndex: rootHeaderBranchIndex.value,
                          headers: rootHeaderController,
                          currentPath: _path,
                          onTap: selectRootBranch,
                          onOpenSync: () {
                            if (!routerMatchIs('/sync')) {
                              unawaited(appRouter.push('/sync'));
                            }
                          },
                          onPushLocation: (location) {
                            if (!routerMatchIs(location)) {
                              unawaited(appRouter.push(location));
                            }
                          },
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          )
        : const SizedBox.shrink();

    // 始终使用同一层 Stack 结构，确保 widget.child（整个 Navigator）在横竖屏
    // 与播放器切换时绝不被卸载重建；窄横屏播放器转场时仅靠 GPU Transform 平移
    // 侧栏，主壳由路由底层钉在右侧原位，实现 0 重排、0 布局跳变的 120fps 转场。
    final Widget contentPane = SideRailTransitionScope(
      fullRailWidth: fullRail,
      trailingSafeInset: side ? trailingInset : 0.0,
      chromeBottomGap: side ? railBottom : null,
      active: playerEngaged,
      child: UltraWideCockpitScope(
        isUltraWide: isUltraWideCockpit,
        child: MediaQuery(
          data: media.copyWith(
            size: Size(contentWidth, media.size.height),
            padding: media.padding.copyWith(
              left: paddingLeft,
              right: paddingRight,
            ),
            viewPadding: media.viewPadding.copyWith(
              left: viewPaddingLeft,
              right: viewPaddingRight,
            ),
          ),
          child: widget.child,
        ),
      ),
    );

    final Widget animatedRailCard = AnimatedBuilder(
      animation: _modeController,
      child: railCard,
      builder: (context, child) {
        final raw = _modeController.value;
        if (raw >= 0.999) return child!;
        final t = Curves.easeOutCubic.transform(raw.clamp(0.0, 1.0));
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(-22.0 * (1 - t), 0),
            child: child,
          ),
        );
      },
    );

    return ColoredBox(
      color: backdrop,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            key: const ValueKey('side-content'),
            left: contentLeft,
            top: 0,
            right: contentRight,
            bottom: 0,
            child: AnimatedBuilder(
              animation: _modeController,
              child: contentPane,
              builder: (context, child) {
                final raw = _modeController.value;
                if (raw >= 0.999) return child!;
                final t = Curves.easeOutCubic.transform(raw.clamp(0.0, 1.0));
                final dx = (side ? -16.0 : 16.0) * (1 - t);
                return Opacity(
                  opacity: 0.88 + 0.12 * t,
                  child: Transform.translate(
                    offset: Offset(dx, 0),
                    child: child,
                  ),
                );
              },
            ),
          ),
          Positioned(
            key: const ValueKey('side-rail'),
            left: 0,
            top: 0,
            bottom: 0,
            width: fullRail,
            child: !side
                ? const SizedBox.shrink()
                : followsPlayer
                ? AnimatedBuilder(
                    animation: playerRouteProgress,
                    child: animatedRailCard,
                    builder: (context, child) {
                      final fraction = sideRailShownFraction(
                        side: true,
                        aspectRatio: aspect,
                        playerProgress: playerRouteProgress.value,
                      );
                      if (fraction <= 0.001) return const SizedBox.shrink();
                      final dx = -fullRail * (1 - fraction);
                      return IgnorePointer(
                        ignoring: fraction < 0.999,
                        child: ClipRect(
                          child: Transform.translate(
                            offset: Offset(dx, 0),
                            child: child,
                          ),
                        ),
                      );
                    },
                  )
                : animatedRailCard,
          ),
          // 模态弹窗（底部弹层 / 对话框）打开时，仅在右侧内容窗格未覆盖左侧区域
          // （contentLeft > 0，即侧栏处于停靠态而非全屏播放器接管全屏）时，
          // 以完全相同的颜色和动画进度同步压暗左侧独立侧栏；全屏播放器展开时
          // Navigator 自身已铺满 [0, width]，绝不可再叠加一层左侧遮罩，否则会在
          // 弹窗左半边叠出明显的垂直阴阳色分界线并截获左侧点击。
          if (contentLeft > 0)
            Positioned(
              key: const ValueKey('side-rail-modal-scrim'),
              left: 0,
              top: 0,
              bottom: 0,
              width: contentLeft,
              child: ValueListenableBuilder<double>(
                valueListenable: RootModalScrimController.instance.progress,
                builder: (context, scrimProgress, _) {
                  if (scrimProgress <= 0.001) return const SizedBox.shrink();
                  final scrim = koyzeModalScrimColor(
                    isDark: brightness == Brightness.dark,
                  );
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => rootNavigatorKey.currentState?.maybePop(),
                    child: ColoredBox(
                      color: scrim.withValues(alpha: scrim.a * scrimProgress),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// Gives the rail its own overlay so tooltips work without joining the
/// page navigator.
class _RailOverlay extends StatefulWidget {
  const _RailOverlay({super.key, required this.child});

  final Widget child;

  @override
  State<_RailOverlay> createState() => _RailOverlayState();
}

class _RailOverlayState extends State<_RailOverlay> {
  late final OverlayEntry _entry = OverlayEntry(
    builder: (context) => widget.child,
  );

  @override
  void didUpdateWidget(covariant _RailOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _entry.markNeedsBuild();
  }

  @override
  void dispose() {
    _entry.remove();
    _entry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}
