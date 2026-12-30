import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/motion/motion_tokens.dart';
import '../../../core/player_route_progress.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/origo_chrome.dart';
import '../../../core/theme/app_tokens.dart';
import '../../car_mode/presentation/car_mode_provider.dart';
import '../../../router/app_router.dart';
import '../../../router/app_routes.dart';
import '../../player/presentation/player_provider.dart';
import '../../settings/presentation/settings_provider.dart';
import 'desktop/desktop_playback_bar.dart';
import 'desktop/desktop_right_drawer.dart';
import 'desktop/desktop_shell_state.dart';
import 'desktop/desktop_sidebar.dart';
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
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  String _path = '/';
  bool _playerOpen = false;
  bool _routeMounted = false;
  bool _progressActive = false;
  bool _listening = false;
  bool _isDesktopShellActive = false;
  bool _isTvModeActive = false;
  bool _desktopDrawerOpenActive = false;
  DateTime? _lastTvBackExitPromptAt;
  DateTime? _lastHandledTvBackEventAt;
  final DesktopNavHistory _desktopHistory = DesktopNavHistory();
  final FocusScopeNode _sidebarFocusNode = FocusScopeNode(
    debugLabel: 'tv-desktop-sidebar',
  );
  final GlobalKey<OverlayState> _desktopPopoverOverlayKey =
      GlobalKey<OverlayState>(debugLabel: 'desktop_popover_overlay');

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
    WidgetsBinding.instance.addObserver(this);
    appRouter.routerDelegate.addListener(_onRoute);
    playerRouteMounted.addListener(_onRouteMounted);
    playerRouteProgress.addListener(_onProgress);
    HardwareKeyboard.instance.addHandler(_handleDesktopKeyEvent);
    _listening = true;
    _path = _currentPath();
    _desktopHistory.record(_path);
    _playerOpen = routerHasFullscreenPlayer();
    _routeMounted = playerRouteMounted.value;
    _progressActive = playerRouteProgress.value > 0.001;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _modeController.dispose();
    _desktopHistory.dispose();
    _sidebarFocusNode.dispose();
    HardwareKeyboard.instance.removeHandler(_handleDesktopKeyEvent);
    if (_listening) {
      appRouter.routerDelegate.removeListener(_onRoute);
      playerRouteMounted.removeListener(_onRouteMounted);
      playerRouteProgress.removeListener(_onProgress);
    }
    super.dispose();
  }

  @override
  Future<bool> didPopRoute() async {
    if (!mounted || !_isTvModeActive) return false;
    final lastKeyAt = _lastHandledTvBackEventAt;
    if (lastKeyAt != null &&
        DateTime.now().difference(lastKeyAt) <
            const Duration(milliseconds: 120)) {
      return true;
    }
    return _handleTvBack(fromHardwareKey: false);
  }

  bool _handleTvBack({required bool fromHardwareKey}) {
    if (_isEditingText()) {
      FocusManager.instance.primaryFocus?.unfocus();
      return true;
    }
    if (rootPopupRouteCount.value > 0) {
      final nav = rootNavigatorKey.currentState;
      if (nav != null && nav.canPop()) {
        unawaited(nav.maybePop());
        return true;
      }
    }
    if (_playerOpen || _routeMounted || _progressActive) {
      final nav = rootNavigatorKey.currentState;
      if (nav != null && nav.canPop()) {
        unawaited(nav.maybePop());
        return true;
      }
    }
    final nav = rootNavigatorKey.currentState;
    if (nav != null && nav.canPop()) {
      unawaited(nav.maybePop());
      return true;
    }
    if (_desktopDrawerOpenActive) {
      ref.read(desktopRightDrawerOverrideProvider.notifier).state = false;
      return true;
    }
    if (!_sidebarFocusNode.hasFocus) {
      _sidebarFocusNode.requestFocus();
      return true;
    }
    if (rootHeaderBranchIndex.value != 0) {
      selectRootBranch(0);
      _sidebarFocusNode.requestFocus();
      return true;
    }
    final now = DateTime.now();
    final lastPrompt = _lastTvBackExitPromptAt;
    if (lastPrompt != null &&
        now.difference(lastPrompt) < const Duration(seconds: 2)) {
      _lastTvBackExitPromptAt = null;
      if (fromHardwareKey) {
        unawaited(SystemNavigator.pop());
        return true;
      }
      return false;
    }
    _lastTvBackExitPromptAt = now;
    showAppNotification('再按一次返回键退出 Koyze', type: AppNotificationType.info);
    return true;
  }

  bool _isEditingText() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return false;
    if (focusContext.widget is EditableText) return true;
    return focusContext.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _handleDesktopKeyEvent(KeyEvent event) {
    if (!mounted || !_isDesktopShellActive) return false;
    if (event is! KeyDownEvent) return false;
    final key = event.logicalKey;
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;
    final primaryModifier = isMac
        ? HardwareKeyboard.instance.isMetaPressed
        : HardwareKeyboard.instance.isControlPressed;

    // ⌘K / Ctrl+K：任意时刻直达独立搜索页并聚焦输入框
    if (primaryModifier && key == LogicalKeyboardKey.keyK) {
      if (!routerMatchIs(AppRoutes.search)) {
        _navigateDesktopLocation(AppRoutes.searchUri(fromHome: true));
      }
      ref.read(desktopSearchFocusRequestProvider.notifier).state++;
      return true;
    }

    // 遥控器搜索键：直达独立搜索页并聚焦输入框
    if (key == LogicalKeyboardKey.find ||
        key == LogicalKeyboardKey.browserSearch) {
      if (!routerMatchIs(AppRoutes.search)) {
        _navigateDesktopLocation(AppRoutes.searchUri(fromHome: true));
      }
      ref.read(desktopSearchFocusRequestProvider.notifier).state++;
      return true;
    }

    // 遥控器 / 键盘媒体键：任意页面直接控制播放、切歌、快进快退
    if (key == LogicalKeyboardKey.mediaPlayPause) {
      try {
        unawaited(ref.read(playerServiceProvider).togglePlay());
        return true;
      } catch (_) {
        return false;
      }
    }
    if (key == LogicalKeyboardKey.mediaPlay) {
      try {
        unawaited(ref.read(playerServiceProvider).play());
        return true;
      } catch (_) {
        return false;
      }
    }
    if (key == LogicalKeyboardKey.mediaPause ||
        key == LogicalKeyboardKey.mediaStop) {
      try {
        unawaited(ref.read(playerServiceProvider).pause());
        return true;
      } catch (_) {
        return false;
      }
    }
    if (key == LogicalKeyboardKey.mediaTrackNext) {
      try {
        unawaited(ref.read(playerServiceProvider).next());
        return true;
      } catch (_) {
        return false;
      }
    }
    if (key == LogicalKeyboardKey.mediaTrackPrevious) {
      try {
        unawaited(ref.read(playerServiceProvider).previous());
        return true;
      } catch (_) {
        return false;
      }
    }
    if (key == LogicalKeyboardKey.mediaFastForward ||
        key == LogicalKeyboardKey.mediaRewind) {
      try {
        final pos = ref.read(playerPositionProvider);
        final total = ref.read(durationProvider).value ?? Duration.zero;
        final delta = key == LogicalKeyboardKey.mediaFastForward
            ? const Duration(seconds: 10)
            : const Duration(seconds: -10);
        var nextMs = (pos + delta).inMilliseconds;
        if (nextMs < 0) nextMs = 0;
        if (total > Duration.zero && nextMs > total.inMilliseconds) {
          nextMs = total.inMilliseconds;
        }
        unawaited(
          ref.read(playerServiceProvider).seek(Duration(milliseconds: nextMs)),
        );
        return true;
      } catch (_) {
        return false;
      }
    }

    // Android TV 遥控器返回键：先收起输入法/弹窗/全屏播放器/子页/右侧抽屉，
    // 再将焦点归位到左侧导航栏，最后二次确认退出，防止误按中断播放。
    if (_isTvModeActive &&
        (key == LogicalKeyboardKey.goBack ||
            key == LogicalKeyboardKey.escape ||
            key == LogicalKeyboardKey.browserBack)) {
      final handled = _handleTvBack(fromHardwareKey: true);
      if (handled) {
        _lastHandledTvBackEventAt = DateTime.now();
      }
      return handled;
    }

    // 正在输入文字时不拦截空格与方向键
    if (_isEditingText()) return false;

    if (key == LogicalKeyboardKey.space &&
        !primaryModifier &&
        !HardwareKeyboard.instance.isAltPressed &&
        !HardwareKeyboard.instance.isShiftPressed) {
      try {
        unawaited(ref.read(playerServiceProvider).togglePlay());
        return true;
      } catch (_) {
        return false;
      }
    }

    if (primaryModifier && key == LogicalKeyboardKey.arrowUp) {
      final current = ref.read(playbackVolumeProvider);
      ref.read(playbackVolumeProvider.notifier).setVolume(current + 0.05);
      return true;
    }
    if (primaryModifier && key == LogicalKeyboardKey.arrowDown) {
      final current = ref.read(playbackVolumeProvider);
      ref.read(playbackVolumeProvider.notifier).setVolume(current - 0.05);
      return true;
    }

    final backShortcut =
        (isMac &&
            HardwareKeyboard.instance.isMetaPressed &&
            key == LogicalKeyboardKey.bracketLeft) ||
        (!isMac &&
            HardwareKeyboard.instance.isAltPressed &&
            key == LogicalKeyboardKey.arrowLeft);
    if (backShortcut) {
      if ((_playerOpen || _routeMounted || _progressActive) &&
          (rootNavigatorKey.currentState?.canPop() ?? false)) {
        unawaited(rootNavigatorKey.currentState!.maybePop());
        return true;
      }
      final target = _desktopHistory.stepBack();
      if (target != null) {
        _navigateDesktopLocation(target);
        return true;
      }
    }

    final fwdShortcut =
        (isMac &&
            HardwareKeyboard.instance.isMetaPressed &&
            key == LogicalKeyboardKey.bracketRight) ||
        (!isMac &&
            HardwareKeyboard.instance.isAltPressed &&
            key == LogicalKeyboardKey.arrowRight);
    if (fwdShortcut) {
      final target = _desktopHistory.stepForward();
      if (target != null) {
        _navigateDesktopLocation(target);
        return true;
      }
    }

    return false;
  }

  void _navigateDesktopLocation(String location) {
    final branchIndex = AppRoutes.rootBranchLocations.indexOf(location);
    if (branchIndex >= 0) {
      selectRootBranch(branchIndex);
      return;
    }
    if (rootPopupRouteCount.value > 0) {
      rootNavigatorKey.currentState?.popUntil((route) => route is! PopupRoute);
    }
    if (currentRouterUri().toString() == location) return;
    // 桌面端从侧边栏进入「我喜欢的音乐 / 最近播放 / 自建歌单」等子页时，统一压在当前
    // 桌面根标签之上（已有顶层覆盖页时替换），避免 `appRouter.go('/playlist/detail/...')`
    // 把移动端 `/playlist` 根分支垫进返回栈导致点左上角返回掉入移动端界面。
    // 若底层分支恰好停在移动端 `/playlist`（如通过旧栈或深链进入），先切回首页分支。
    if (rootHeaderBranchIndex.value == 2) {
      selectRootBranch(0);
    }
    if (routerHasImperativeOverlay()) {
      appRouter.pushReplacement(location);
    } else {
      unawaited(appRouter.push(location));
    }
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
    final uri = currentRouterUri();
    final path = uri.path;
    final playerOpen = routerHasFullscreenPlayer();
    _desktopHistory.record(uri.toString());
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
    final isTv = ref.watch(tvModeProvider);
    final side = shouldUseSideNavigation(
      size: media.size,
      orientation: media.orientation,
      platform: defaultTargetPlatform,
      isWeb: kIsWeb,
      forceLandscape: ref.watch(landscapeShellProvider),
      isTv: isTv,
    );
    final desktopShell = shouldUseDesktopShell(
      size: media.size,
      platform: defaultTargetPlatform,
      isWeb: kIsWeb,
      isTv: isTv,
    );
    _isDesktopShellActive = desktopShell;
    _isTvModeActive = isTv;
    final desktopDrawerOverride = desktopShell
        ? ref.watch(desktopRightDrawerOverrideProvider)
        : null;
    // 窗口缩得很窄（< 920dp）时自动收起右侧抽屉，把空间让给中间内容画布，
    // 始终保持桌面主壳而不跌回移动端。
    final desktopDrawerOpen =
        desktopShell &&
        media.size.width >= 920 &&
        isDesktopRightDrawerOpen(
          windowWidth: media.size.width,
          userOverride: desktopDrawerOverride,
        );
    _desktopDrawerOpenActive = desktopDrawerOpen;
    final desktopSidebarCollapsedOverride = desktopShell
        ? ref.watch(desktopSidebarCollapsedOverrideProvider)
        : null;
    final desktopSidebarCollapsed =
        desktopShell &&
        isDesktopSidebarCollapsed(
          windowWidth: media.size.width,
          userOverride: desktopSidebarCollapsedOverride,
        );
    final desktopExpandedSidebarWidth = media.size.width < 920
        ? DesktopSidebar.compactExpandedWidth
        : DesktopSidebar.expandedWidth;
    final desktopSidebarWidth = desktopShell
        ? (desktopSidebarCollapsed
              ? DesktopSidebar.collapsedWidth
              : desktopExpandedSidebarWidth)
        : 0.0;
    final desktopDrawerTab = desktopShell
        ? ref.watch(desktopRightDrawerTabProvider)
        : DesktopRightDrawerTab.lyrics;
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
    final playerEngaged = desktopShell
        ? (_playerOpen || _routeMounted || _progressActive)
        : (followsPlayer && (_playerOpen || _routeMounted || _progressActive));

    final fullRail = desktopShell
        ? desktopSidebarWidth
        : (side
              ? leadingInset +
                    sideRailContentWidth(
                      media.size.width,
                      screenHeight: media.size.height,
                    )
              : 0.0);
    final desktopFullTop = desktopShell ? topInset : 0.0;
    final desktopFullRight = desktopShell && desktopDrawerOpen
        ? DesktopRightDrawer.drawerWidth
        : 0.0;
    final desktopTopExtent = desktopShell && !playerEngaged
        ? desktopFullTop
        : 0.0;
    // 桌面播控条改回 Koyze 标志性的悬浮液态玻璃胶囊，浮在中间内容画布底缘上方；
    // 左右侧栏贯穿到底部，滚动内容从玻璃条后方柔和透出。
    const desktopBottomExtent = 0.0;
    final desktopRightExtent =
        desktopShell && !playerEngaged && desktopDrawerOpen
        ? desktopFullRight
        : 0.0;

    final contentTop = desktopTopExtent;
    final contentRight = desktopRightExtent;
    final contentBottom = desktopBottomExtent;
    final contentHeight = (media.size.height - contentTop - contentBottom)
        .clamp(0.0, media.size.height);
    // 栏在时左侧安全区由外层承接，右侧安全区交由右侧窗格与子页消费。
    final paddingLeft = (side && !playerEngaged) ? 0.0 : media.padding.left;
    final viewPaddingLeft = (side && !playerEngaged)
        ? 0.0
        : media.viewPadding.left;
    final paddingTop = desktopTopExtent > 0 ? 0.0 : media.padding.top;
    final viewPaddingTop = desktopTopExtent > 0 ? 0.0 : media.viewPadding.top;
    final paddingRight = desktopRightExtent > 0 ? 0.0 : media.padding.right;
    final viewPaddingRight = desktopRightExtent > 0
        ? 0.0
        : media.viewPadding.right;
    final paddingBottom = desktopBottomExtent > 0 ? 0.0 : media.padding.bottom;
    final viewPaddingBottom = desktopBottomExtent > 0
        ? 0.0
        : media.viewPadding.bottom;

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

    Widget buildShell(double activeDesktopSidebarWidth) {
      final effectiveFullRail = desktopShell
          ? activeDesktopSidebarWidth
          : fullRail;
      final activeContentLeft = (!side || playerEngaged)
          ? 0.0
          : effectiveFullRail;
      final activeContentWidth =
          (media.size.width - activeContentLeft - contentRight).clamp(
            0.0,
            media.size.width,
          );
      final Widget activeContentPane = DesktopShellScope(
        isDesktopShell: desktopShell,
        isTv: isTv,
        floatingBottomObstruction: desktopShell && !playerEngaged
            ? DesktopPlaybackBar.floatingObstruction
            : 0.0,
        child: SideRailTransitionScope(
          fullRailWidth: effectiveFullRail,
          trailingSafeInset: side && !desktopShell ? trailingInset : 0.0,
          desktopTopInset: desktopFullTop,
          desktopRightInset: desktopFullRight,
          chromeBottomGap: side && !desktopShell ? railBottom : null,
          active: playerEngaged,
          child: UltraWideCockpitScope(
            isUltraWide: !desktopShell && isUltraWideCockpit,
            child: MediaQuery(
              data: media.copyWith(
                size: Size(activeContentWidth, contentHeight),
                padding: media.padding.copyWith(
                  left: paddingLeft,
                  top: paddingTop,
                  right: paddingRight,
                  bottom: paddingBottom,
                ),
                viewPadding: media.viewPadding.copyWith(
                  left: viewPaddingLeft,
                  top: viewPaddingTop,
                  right: viewPaddingRight,
                  bottom: viewPaddingBottom,
                ),
              ),
              child: FocusTraversalGroup(
                policy: ReadingOrderTraversalPolicy(),
                child: widget.child,
              ),
            ),
          ),
        ),
      );

      return ColoredBox(
        color: backdrop,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Positioned(
              key: const ValueKey('side-content'),
              left: activeContentLeft,
              top: contentTop,
              right: contentRight,
              bottom: contentBottom,
              child: AnimatedBuilder(
                animation: _modeController,
                child: activeContentPane,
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
            if (desktopShell) ...[
              // 全屏播放器展开/收拢期间保持桌面壳层挂载，并随 playerRouteProgress
              // 同步平滑动效退让；既避免首帧卸载导致 miniPlayerCoverKey 丢失，
              // 又让封面飞行与底幕缩放全程零跳变、丝滑衔接。
              // 桌面左侧常驻导航与歌单树（直通窗口顶部，支持丝滑展开/缩成图标栏）
              Positioned(
                key: const ValueKey('desktop-sidebar'),
                left: 0,
                top: topInset,
                bottom: desktopBottomExtent,
                width: activeDesktopSidebarWidth,
                child: AnimatedBuilder(
                  animation: playerRouteProgress,
                  child: _RailOverlay(
                    key: ValueKey('desktop-sidebar-$brightness'),
                    child: DesktopShellScope(
                      isDesktopShell: true,
                      isTv: isTv,
                      child: FocusScope(
                        node: _sidebarFocusNode,
                        child: FocusTraversalGroup(
                          policy: ReadingOrderTraversalPolicy(),
                          child: ListenableBuilder(
                            listenable: rootHeaderBranchIndex,
                            builder: (context, _) => DesktopSidebar(
                        selectedBranch: rootHeaderBranchIndex.value,
                        currentPath: _path,
                        collapsed: desktopSidebarCollapsed,
                        expandedLayoutWidth: desktopExpandedSidebarWidth,
                        onToggleCollapse: () {
                          ref
                                  .read(
                                    desktopSidebarCollapsedOverrideProvider
                                        .notifier,
                                  )
                                  .state =
                              !desktopSidebarCollapsed;
                        },
                        onSelectBranch: selectRootBranch,
                        onPushLocation: _navigateDesktopLocation,
                      ),
                    ),
                  ),
                ),
              ),
            ),
                  builder: (context, child) {
                    final p = playerRouteProgress.value.clamp(0.0, 1.0);
                    final opacity = (1 - p * 1.4).clamp(0.0, 1.0);
                    if (opacity <= 0.001) return const SizedBox.shrink();
                    return IgnorePointer(
                      ignoring: p > 0.01,
                      child: Opacity(
                        opacity: opacity,
                        child: Transform.translate(
                          offset: Offset(-activeDesktopSidebarWidth * 0.35 * p, 0),
                          child: child,
                        ),
                      ),
                    );
                  },
                ),
              ),
              // 桌面右侧可折叠歌词/队列抽屉
              if (desktopDrawerOpen)
                Positioned(
                  key: const ValueKey('desktop-right-drawer'),
                  right: 0,
                  top: desktopFullTop,
                  bottom: desktopBottomExtent,
                  width: DesktopRightDrawer.drawerWidth,
                  child: AnimatedBuilder(
                    animation: playerRouteProgress,
                    child: DesktopShellScope(
                      isDesktopShell: true,
                      isTv: isTv,
                      child: FocusTraversalGroup(
                        policy: ReadingOrderTraversalPolicy(),
                        child: DesktopRightDrawer(
                          key: ValueKey('desktop-right-drawer-$brightness'),
                          activeTab: desktopDrawerTab,
                          onSelectTab: (tab) =>
                              ref
                                      .read(
                                        desktopRightDrawerTabProvider.notifier,
                                      )
                                      .state =
                                  tab,
                          onClose: () =>
                              ref
                                      .read(
                                        desktopRightDrawerOverrideProvider
                                            .notifier,
                                      )
                                      .state =
                                  false,
                        ),
                      ),
                    ),
                    builder: (context, child) {
                      final p = playerRouteProgress.value.clamp(0.0, 1.0);
                      final opacity = (1 - p * 1.4).clamp(0.0, 1.0);
                      if (opacity <= 0.001) return const SizedBox.shrink();
                      return IgnorePointer(
                        ignoring: p > 0.01,
                        child: Opacity(
                          opacity: opacity,
                          child: Transform.translate(
                            offset: Offset(
                              DesktopRightDrawer.drawerWidth * 0.35 * p,
                              0,
                            ),
                            child: child,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              // 桌面底部悬浮液态玻璃播控胶囊：保持挂载让全屏播放器首尾帧都能
              // 精确测量 miniPlayerCoverKey 的真实落点，并在飞行期间平滑淡出。
              Positioned(
                key: const ValueKey('desktop-playback-bar'),
                left:
                    activeDesktopSidebarWidth +
                    DesktopPlaybackBar.horizontalMargin,
                right: desktopFullRight + DesktopPlaybackBar.horizontalMargin,
                bottom: DesktopPlaybackBar.bottomMargin,
                height: DesktopPlaybackBar.barHeight,
                child: AnimatedBuilder(
                  animation: playerRouteProgress,
                  child: _RailOverlay(
                    key: ValueKey('desktop-playback-bar-$brightness'),
                    child: DesktopShellScope(
                      isDesktopShell: true,
                      isTv: isTv,
                      child: FocusTraversalGroup(
                        policy: ReadingOrderTraversalPolicy(),
                        child: DesktopPlaybackBar(
                          drawerOpen: desktopDrawerOpen,
                          drawerTab: desktopDrawerTab,
                          popoverOverlayKey: _desktopPopoverOverlayKey,
                          onToggleDrawerTab: (tab) {
                            if (desktopDrawerOpen && desktopDrawerTab == tab) {
                              ref
                                      .read(
                                        desktopRightDrawerOverrideProvider
                                            .notifier,
                                      )
                                      .state =
                                  false;
                            } else {
                              ref
                                      .read(
                                        desktopRightDrawerTabProvider.notifier,
                                      )
                                      .state =
                                  tab;
                              ref
                                      .read(
                                        desktopRightDrawerOverrideProvider
                                            .notifier,
                                      )
                                      .state =
                                  true;
                            }
                          },
                        ),
                      ),
                    ),
                  ),
                  builder: (context, child) {
                    final p = playerRouteProgress.value.clamp(0.0, 1.0);
                    final opacity = (1 - p * 3.6).clamp(0.0, 1.0);
                    return IgnorePointer(
                      ignoring: p > 0.01,
                      child: Opacity(
                        opacity: opacity,
                        child: child,
                      ),
                    );
                  },
                ),
              ),
              // 全窗口悬浮层（高于底栏，零裁剪，供音量悬停气泡等使用；空时完全透传事件）。
              Positioned.fill(
                child: Overlay(key: _desktopPopoverOverlayKey),
              ),
            ],
            if (!desktopShell)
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
            // 模态弹窗（底部弹层 / 对话框）打开时同步压暗侧栏区域；
            // 桌面壳层下同步压暗四周外壳，避免中间窗格与外框之间出现割裂感。
            if (!desktopShell && activeContentLeft > 0)
              Positioned(
                key: const ValueKey('side-rail-modal-scrim'),
                left: 0,
                top: 0,
                bottom: 0,
                width: activeContentLeft,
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
            if (desktopShell && !playerEngaged)
              Positioned.fill(
                child: ValueListenableBuilder<double>(
                  valueListenable: RootModalScrimController.instance.progress,
                  builder: (context, scrimProgress, _) {
                    if (scrimProgress <= 0.001) return const SizedBox.shrink();
                    final scrim = koyzeModalScrimColor(
                      isDark: brightness == Brightness.dark,
                    );
                    final dim = ColoredBox(
                      color: scrim.withValues(alpha: scrim.a * scrimProgress),
                    );
                    return Stack(
                      children: [
                        if (contentTop > 0)
                          Positioned(
                            left: 0,
                            top: 0,
                            right: 0,
                            height: contentTop,
                            child: GestureDetector(
                              onTap: () =>
                                  rootNavigatorKey.currentState?.maybePop(),
                              child: dim,
                            ),
                          ),
                        if (activeContentLeft > 0)
                          Positioned(
                            left: 0,
                            top: contentTop,
                            bottom: contentBottom,
                            width: activeContentLeft,
                            child: GestureDetector(
                              onTap: () =>
                                  rootNavigatorKey.currentState?.maybePop(),
                              child: dim,
                            ),
                          ),
                        if (contentRight > 0)
                          Positioned(
                            right: 0,
                            top: contentTop,
                            bottom: contentBottom,
                            width: contentRight,
                            child: GestureDetector(
                              onTap: () =>
                                  rootNavigatorKey.currentState?.maybePop(),
                              child: dim,
                            ),
                          ),
                        if (contentBottom > 0)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: contentBottom,
                            child: GestureDetector(
                              onTap: () =>
                                  rootNavigatorKey.currentState?.maybePop(),
                              child: dim,
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
          ],
        ),
      );
    }

    if (!desktopShell) {
      return buildShell(desktopSidebarWidth);
    }

    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(end: desktopSidebarWidth),
        duration: motionDuration(context, const Duration(milliseconds: 220)),
        curve: Curves.easeOutCubic,
        builder: (context, animatedWidth, _) => buildShell(animatedWidth),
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
