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
import '../../../core/widgets/tv_focusable.dart';
import '../../../core/widgets/origo_chrome.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/app_colors.dart';
import '../../car_mode/presentation/car_mode_provider.dart';
import '../../../router/app_router.dart';
import '../../../router/app_routes.dart';
import '../../player/presentation/player_provider.dart';
import '../../settings/presentation/settings_provider.dart';
import 'desktop/desktop_playback_bar.dart';
import 'widgets/mini_bar.dart';
import 'desktop/desktop_right_drawer.dart';
import 'desktop/desktop_shell_state.dart';
import 'desktop/desktop_sidebar.dart';
import 'desktop/desktop_toolbar.dart';
import 'desktop/tv_remote_navigation.dart';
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
        playerProgress:
            playerOpen && aspectRatio < fullscreenPlayerSideRailAspectRatio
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
  double? _leftWidth, _rightWidth;
  final DesktopNavHistory _desktopHistory = DesktopNavHistory();
  final _remote = TvRemoteNavigation();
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
  bool? _lastDesktopSidebarCollapsed;
  bool _animateSidebarWidth = false;
  bool _draggingLeft = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    appRouter.routerDelegate.addListener(_onRoute);
    playerRouteMounted.addListener(_onRouteMounted);
    playerRouteProgress.addListener(_onProgress);
    FocusManager.instance.addListener(_onTvFocusChanged);
    FocusManager.instance.addEarlyKeyEventHandler(_onTvBackKey);
    HardwareKeyboard.instance.addHandler(_handleDesktopKeyEvent);
    _listening = true;
    _path = _navigationPath(currentRouterUri());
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
    FocusManager.instance.removeEarlyKeyEventHandler(_onTvBackKey);
    FocusManager.instance.removeListener(_onTvFocusChanged);
    _remote.dispose();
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

  // Handle Back before Flutter's Escape shortcut can dismiss the same route.
  KeyEventResult _onTvBackKey(KeyEvent event) {
    if (!_isTvModeActive) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (event is KeyRepeatEvent && isTvConfirm(key) && !_isEditingText()) {
      return KeyEventResult.handled;
    }
    if (key != LogicalKeyboardKey.goBack &&
        key != LogicalKeyboardKey.escape &&
        key != LogicalKeyboardKey.browserBack) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent && _handleTvBack(fromHardwareKey: true)) {
      _lastHandledTvBackEventAt = DateTime.now();
    }
    return KeyEventResult.handled;
  }

  bool _handleTvBack({required bool fromHardwareKey}) {
    if (_isEditingText()) {
      if (!TvTextEntry.finishEditing()) {
        FocusManager.instance.primaryFocus?.unfocus();
      }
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
    if (_desktopDrawerOpenActive && _remote.drawer.hasFocus) {
      _closeDrawer();
      return true;
    }
    if (_remote.bar.hasFocus) {
      _remote.returnFromBar();
      return true;
    }
    final nav = rootNavigatorKey.currentState;
    if (nav != null && nav.canPop()) {
      unawaited(nav.maybePop());
      return true;
    }
    if (!_remote.sidebar.hasFocus) {
      _remote.focusSidebar();
      return true;
    }
    if (rootHeaderBranchIndex.value != 0) {
      selectRootBranch(0);
      _remote.focusSidebar(home: true);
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

  // A pushed route or removal of the selected row can leave only the
  // navigator scope focused. Give the route's own autofocus first refusal.
  void _onTvFocusChanged() {
    if (!_isTvModeActive || _routeMounted || rootPopupRouteCount.value > 0) {
      return;
    }
    if (FocusManager.instance.primaryFocus is! FocusScopeNode) {
      _remote.rememberFocus();
      _lastTvBackExitPromptAt = null;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_isTvModeActive ||
          _routeMounted ||
          _playerOpen ||
          rootPopupRouteCount.value > 0 ||
          FocusManager.instance.primaryFocus is! FocusScopeNode) {
        return;
      }
      if (rootNavigatorKey.currentState?.canPop() ?? false) {
        _remote.focusContent(first: true);
      } else {
        _remote.focusSidebar();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _closeDrawer({bool preferContent = false}) {
    if (_isTvModeActive) _remote.leaveDrawer(preferContent: preferContent);
    ref.read(desktopRightDrawerOverrideProvider.notifier).state = false;
  }

  void _selectBranch(int index) {
    selectRootBranch(index);
    if (!_isTvModeActive) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _remote.sidebar.hasFocus) {
        _remote.focusContent(first: true);
      }
    });
  }

  KeyEventResult _onTvKey(KeyEvent event, bool overlayDrawer) {
    if (rootPopupRouteCount.value > 0 ||
        _routeMounted ||
        _playerOpen ||
        _progressActive ||
        _isEditingText()) {
      return KeyEventResult.ignored;
    }
    return _remote.handleKey(
      event,
      exitDrawer: overlayDrawer
          ? () => _closeDrawer(preferContent: true)
          : () => _remote.leaveDrawer(preferContent: true),
    );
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

    // 正在输入文字时不拦截空格与方向键
    if (_isEditingText()) return false;

    if (key == LogicalKeyboardKey.keyQ &&
        !_isTvModeActive &&
        !_playerOpen &&
        rootPopupRouteCount.value == 0 &&
        !HardwareKeyboard.instance.isMetaPressed &&
        !HardwareKeyboard.instance.isControlPressed &&
        !HardwareKeyboard.instance.isAltPressed &&
        !HardwareKeyboard.instance.isShiftPressed) {
      if (_desktopDrawerOpenActive) {
        final tab = ref.read(desktopRightDrawerTabProvider.notifier);
        tab.state =
            ref.read(desktopRightDrawerTabProvider) ==
                DesktopRightDrawerTab.lyrics
            ? DesktopRightDrawerTab.queue
            : DesktopRightDrawerTab.lyrics;
      } else {
        ref.read(desktopRightDrawerOverrideProvider.notifier).state = true;
      }
      return true;
    }

    if (!_isTvModeActive &&
        rootPopupRouteCount.value == 0 &&
        key == LogicalKeyboardKey.space &&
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

  // 桌面全屏播放器覆盖在当前页上，保留原来的导航选中态。
  String _navigationPath(Uri uri) {
    return _isDesktopShellActive && uri.path == AppRoutes.player
        ? _path
        : uri.path;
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
    if (_isTvModeActive && mountedNow != _routeMounted) {
      if (mountedNow) {
        _remote.rememberPlayerOrigin();
      } else {
        _remote.restorePlayerOrigin();
      }
    }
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
    final path = _navigationPath(uri);
    final playerOpen = routerHasFullscreenPlayer();
    _desktopHistory.record(uri.toString());
    if (_path == path && _playerOpen == playerOpen) return;
    _syncStateNowOrPostFrame(() {
      _path = _navigationPath(currentRouterUri());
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
    if (isTv && !_isTvModeActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _isTvModeActive &&
            !_playerOpen &&
            rootPopupRouteCount.value == 0) {
          _remote.focusSidebar();
        }
      });
    }
    _isTvModeActive = isTv;
    final desktopDrawerOverride = desktopShell
        ? ref.watch(desktopRightDrawerOverrideProvider)
        : null;
    // 窄窗手动展开抽屉时覆盖内容，保留中间画布宽度。
    final desktopDrawerOpen =
        desktopShell &&
        media.size.width >= 420 &&
        isDesktopRightDrawerOpen(
          windowWidth: media.size.width,
          userOverride: desktopDrawerOverride ?? (isTv ? false : null),
        );
    _desktopDrawerOpenActive = desktopDrawerOpen;
    final desktopSidebarCollapsedOverride = desktopShell
        ? ref.watch(desktopSidebarCollapsedOverrideProvider)
        : null;
    final desktopSidebarCollapsed =
        desktopShell &&
        isDesktopSidebarCollapsed(
          windowWidth: media.size.width,
          userOverride:
              desktopSidebarCollapsedOverride ??
              (isTv ? media.size.width < 700 : null),
        );
    final width = media.size.width;
    final autoLeft = isTv
        ? (width >= 1180 ? 218.0 : 184.0)
        : width < 1180
        ? 168.0
        : width < 1400
        ? 222.0
        : DesktopSidebar.expandedWidth;
    final autoRight = width < 1180
        ? 242.0
        : width < 1400
        ? 280.0
        : 314.0;
    final desktopExpandedSidebarWidth = (_leftWidth ?? autoLeft).clamp(
      166.0,
      290.0,
    );
    final drawerWidth = (_rightWidth ?? autoRight).clamp(240.0, 420.0);
    final desktopSidebarWidth = desktopShell
        ? (desktopSidebarCollapsed
              ? DesktopSidebar.railWidth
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
    final followsPlayer = side && aspect < fullscreenPlayerSideRailAspectRatio;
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
    final framed = desktopShell && !isTv;
    final gap = framed ? kDesktopFrameGap : 0.0;
    final panelTop = topInset + gap;
    final corner = framed ? kDesktopPanelCorner : Radius.zero;
    // 矮窗也要保留右上角的设置入口。
    final toolbarHeight = framed
        ? DesktopToolbar.heightFor(media.size.height)
        : 0.0;
    final desktopFullTop = desktopShell ? panelTop + toolbarHeight : 0.0;
    final overlayDrawer =
        desktopDrawerOpen &&
        width - desktopSidebarWidth - drawerWidth - gap < 520;
    final desktopFullRight =
        gap + (desktopDrawerOpen && !overlayDrawer ? drawerWidth : 0.0);
    final desktopTopExtent = desktopShell && !playerEngaged
        ? desktopFullTop
        : 0.0;
    // 全屏时导航器扩展到窗口边缘，返回时恢复整个面板的内缩。
    final playbackHeight = isTv
        ? DesktopPlaybackBar.tvBarHeight
        : DesktopPlaybackBar.barHeight;
    final barInsets = framed
        ? const EdgeInsets.symmetric(
            horizontal: kMiniBarSideMargin,
            vertical: kMiniBarBottomGap,
          )
        : EdgeInsets.zero;
    final barHeight = desktopShell
        ? playbackHeight + gap + barInsets.vertical
        : 0.0;
    final desktopRightExtent = playerEngaged ? 0.0 : desktopFullRight;

    final contentTop = desktopTopExtent;
    final contentRight = desktopRightExtent;
    // 桌面内容一直铺到面板下沿，只有滚动内容末尾避让浮窗。
    final paneBottom = framed ? gap : barHeight;
    final contentBottom = playerEngaged ? 0.0 : paneBottom;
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
    final paddingBottom = contentBottom > 0 ? 0.0 : media.padding.bottom;
    final viewPaddingBottom = contentBottom > 0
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
        floatingBottomObstruction: framed ? barHeight - gap : 0,
        child: SideRailTransitionScope(
          fullRailWidth: effectiveFullRail,
          trailingSafeInset: side && !desktopShell ? trailingInset : 0.0,
          desktopTopInset: desktopFullTop,
          desktopRightInset: desktopFullRight,
          desktopBottomInset: paneBottom,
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
              child: Focus(
                focusNode: _remote.content,
                canRequestFocus: false,
                child: FocusTraversalGroup(
                  policy: ReadingOrderTraversalPolicy(),
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
      );

      return ColoredBox(
        color: framed
            ? desktopFrameColor(brightness == Brightness.dark)
            : backdrop,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (framed)
              Positioned(
                left: activeDesktopSidebarWidth,
                top: panelTop,
                bottom: gap,
                right: gap,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: AppColors.desktopPanel(context),
                    borderRadius: BorderRadius.all(corner),
                    boxShadow: const [
                      BoxShadow(color: Color(0x10000000), spreadRadius: 1),
                      BoxShadow(
                        color: Color(0x07000000),
                        blurRadius: 6,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
            Positioned(
              key: const ValueKey('side-content'),
              left: activeContentLeft,
              top: contentTop,
              right: contentRight,
              bottom: contentBottom,
              child: ClipRRect(
                borderRadius: desktopPaneCorners(
                  hasToolbar: toolbarHeight > 0,
                  hasDrawer: desktopFullRight > gap,
                ),
                clipBehavior: framed && !playerEngaged
                    ? Clip.antiAlias
                    : Clip.none,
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
            ),
            if (desktopShell)
              // 外层桌面壳已持有 _RailOverlay，直接用 Padding 留出玻璃阴影边距，避免多层叠加延迟。
              Positioned(
                key: const ValueKey('desktop-playback-bar'),
                left: framed ? activeDesktopSidebarWidth : 0,
                right: gap,
                bottom: gap,
                height: playbackHeight + barInsets.vertical,
                child: AnimatedBuilder(
                  animation: Listenable.merge([
                    playerRouteProgress,
                    RootModalScrimController.instance.progress,
                  ]),
                  child: Padding(
                    key: ValueKey('desktop-playback-bar-$brightness'),
                    padding: barInsets,
                    child: DesktopShellScope(
                      isDesktopShell: true,
                      isTv: isTv,
                      child: Focus(
                        focusNode: _remote.bar,
                        canRequestFocus: false,
                        child: FocusTraversalGroup(
                          policy: ReadingOrderTraversalPolicy(),
                          child: DesktopPlaybackBar(
                            drawerOpen: desktopDrawerOpen,
                            drawerTab: desktopDrawerTab,
                            popoverOverlayKey: _desktopPopoverOverlayKey,
                            onToggleDrawerTab: (tab) {
                              if (desktopDrawerOpen &&
                                  desktopDrawerTab == tab) {
                                ref
                                        .read(
                                          desktopRightDrawerOverrideProvider
                                              .notifier,
                                        )
                                        .state =
                                    false;
                              } else {
                                if (isTv) _remote.openDrawer();
                                ref
                                        .read(
                                          desktopRightDrawerTabProvider
                                              .notifier,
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
                  ),
                  builder: (context, child) {
                    final p = playerRouteProgress.value.clamp(0.0, 1.0);
                    // 封面落位前结束玻璃层的透明度合成，避免最后一帧切换底色。
                    final fade = isTv ? p * 3.6 : (p - .06) / .22;
                    final modal = framed
                        ? RootModalScrimController.instance.progress.value
                        : 0.0;
                    final opacity = (1 - fade).clamp(0.0, 1.0) * (1 - modal);
                    return IgnorePointer(
                      ignoring: p > 0.01 || modal > 0,
                      child: ExcludeFocus(
                        excluding: modal > 0 || (isTv && p > 0),
                        child: ClipRRect(
                          borderRadius: BorderRadius.vertical(bottom: corner),
                          child: Opacity(opacity: opacity, child: child),
                        ),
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
                bottom: framed ? 0 : barHeight,
                width: activeDesktopSidebarWidth,
                child: _DesktopPanelTransition(
                  slide: -0.35,
                  child: KeyedSubtree(
                    key: ValueKey('desktop-sidebar-$brightness'),
                    child: DesktopShellScope(
                      isDesktopShell: true,
                      isTv: isTv,
                      child: FocusScope(
                        node: _remote.sidebar,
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
                              onSelectBranch: _selectBranch,
                              onFocusPlayback: isTv ? _remote.focusBar : null,
                              onPushLocation: _navigateDesktopLocation,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (toolbarHeight > 0)
                Positioned(
                  left: activeDesktopSidebarWidth,
                  top: panelTop,
                  right: desktopFullRight,
                  height: toolbarHeight,
                  child: _DesktopPanelTransition(
                    child: DesktopToolbar(
                      open: desktopDrawerOpen,
                      settingsActive: _path == AppRoutes.settings,
                      onSettings: () =>
                          _navigateDesktopLocation(AppRoutes.settings),
                      onTogglePanel: () =>
                          ref
                                  .read(
                                    desktopRightDrawerOverrideProvider.notifier,
                                  )
                                  .state =
                              !desktopDrawerOpen,
                      onSearch: () {
                        if (!routerMatchIs(AppRoutes.search)) {
                          _navigateDesktopLocation(
                            AppRoutes.searchUri(fromHome: true),
                          );
                        }
                        ref
                            .read(desktopSearchFocusRequestProvider.notifier)
                            .state++;
                      },
                    ),
                  ),
                ),
              if (!playerEngaged && !desktopSidebarCollapsed && !isTv)
                Positioned(
                  left: activeDesktopSidebarWidth - 3,
                  top: topInset,
                  bottom: gap,
                  width: 6,
                  child: _PanelGrip(
                    onDragStart: () => _draggingLeft = true,
                    onDragEnd: () => _draggingLeft = false,
                    onDrag: (dx) => setState(
                      () => _leftWidth = (desktopExpandedSidebarWidth + dx)
                          .clamp(166.0, 290.0),
                    ),
                    reset: () => setState(() => _leftWidth = null),
                  ),
                ),
              if (overlayDrawer)
                Positioned.fill(
                  bottom: barHeight,
                  child: ValueListenableBuilder<double>(
                    valueListenable: RootModalScrimController.instance.progress,
                    builder: (context, modalProgress, child) => IgnorePointer(
                      ignoring: modalProgress > 0.001,
                      child: ExcludeFocus(
                        excluding: modalProgress > 0.001,
                        child: Opacity(
                          opacity: (1 - modalProgress).clamp(0.0, 1.0),
                          child: child,
                        ),
                      ),
                    ),
                    child: _DesktopPanelTransition(
                      child: GestureDetector(
                        onTap: () =>
                            ref
                                    .read(
                                      desktopRightDrawerOverrideProvider
                                          .notifier,
                                    )
                                    .state =
                                false,
                        // 窄桌面只拦截抽屉外的点击，避免遮罩在播放栏上方截断。
                        behavior: HitTestBehavior.opaque,
                        child: isTv
                            ? const ColoredBox(color: Color(0x26000000))
                            : const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              // 桌面右侧可折叠歌词/队列抽屉
              if (desktopDrawerOpen)
                Positioned(
                  key: const ValueKey('desktop-right-drawer'),
                  right: gap,
                  top: panelTop,
                  bottom: barHeight,
                  width: drawerWidth,
                  child: ValueListenableBuilder<double>(
                    valueListenable: RootModalScrimController.instance.progress,
                    builder: (context, modalProgress, child) {
                      final hideForModal = overlayDrawer && modalProgress > 0.001;
                      return IgnorePointer(
                        ignoring: hideForModal,
                        child: ExcludeFocus(
                          excluding: hideForModal,
                          child: Opacity(
                            opacity: overlayDrawer
                                ? (1 - modalProgress).clamp(0.0, 1.0)
                                : 1.0,
                            child: child,
                          ),
                        ),
                      );
                    },
                    child: _DesktopPanelTransition(
                      slide: 0.35,
                      topRight: corner,
                      child: DesktopShellScope(
                        isDesktopShell: true,
                        isTv: isTv,
                        child: Focus(
                          focusNode: _remote.drawer,
                          canRequestFocus: false,
                          child: FocusTraversalGroup(
                            policy: ReadingOrderTraversalPolicy(),
                            child: DesktopRightDrawer(
                              key: ValueKey('desktop-right-drawer-$brightness'),
                              activeTab: desktopDrawerTab,
                              onSelectTab: (tab) =>
                                  ref
                                          .read(
                                            desktopRightDrawerTabProvider
                                                .notifier,
                                          )
                                          .state =
                                      tab,
                              onClose: _closeDrawer,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (!playerEngaged && desktopDrawerOpen && !isTv)
                Positioned(
                  right: drawerWidth + gap - 3,
                  top: panelTop,
                  bottom: barHeight,
                  width: 6,
                  child: _PanelGrip(
                    onDrag: (dx) => setState(
                      () =>
                          _rightWidth = (drawerWidth - dx).clamp(240.0, 420.0),
                    ),
                    reset: () => setState(() => _rightWidth = null),
                  ),
                ),
              // 全窗口悬浮层（高于底栏，零裁剪，供音量悬停气泡等使用；空时完全透传事件）。
              Positioned.fill(child: Overlay(key: _desktopPopoverOverlayKey)),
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

    final collapseChanged =
        _lastDesktopSidebarCollapsed != null &&
        _lastDesktopSidebarCollapsed != desktopSidebarCollapsed;
    if (collapseChanged) {
      _animateSidebarWidth = true;
    } else if (_draggingLeft) {
      _animateSidebarWidth = false;
    }
    _lastDesktopSidebarCollapsed = desktopSidebarCollapsed;

    return Focus(
      canRequestFocus: false,
      onKeyEvent: isTv ? (_, event) => _onTvKey(event, overlayDrawer) : null,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        // 飞行封面通过根 Overlay 绘制，始终高于玻璃浮窗。
        child: _RailOverlay(
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(end: desktopSidebarWidth),
            duration: _animateSidebarWidth
                ? motionDuration(context, const Duration(milliseconds: 220))
                : Duration.zero,
            curve: Curves.easeOutCubic,
            onEnd: () => _animateSidebarWidth = false,
            builder: (context, animatedWidth, _) => buildShell(animatedWidth),
          ),
        ),
      ),
    );
  }
}

/// 转场只改变绘制位置和透明度，保留面板布局、滚动位置和焦点树。
class _DesktopPanelTransition extends StatelessWidget {
  const _DesktopPanelTransition({
    required this.child,
    this.slide = 0,
    this.topRight = Radius.zero,
  });
  final Radius topRight;

  final Widget child;
  final double slide;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: playerRouteProgress,
      child: child,
      builder: (context, progress, child) {
        final p = progress.clamp(0.0, 1.0);
        final opacity = (1 - p * 1.4).clamp(0.0, 1.0);
        return IgnorePointer(
          ignoring: p > 0,
          child: ExcludeFocus(
            excluding: p > 0,
            child: TickerMode(
              enabled: opacity > 0,
              child: Opacity(
                opacity: opacity,
                child: FractionalTranslation(
                  translation: Offset(slide * p, 0),
                  child: topRight == Radius.zero
                      ? child
                      : ClipRRect(
                          borderRadius: BorderRadius.only(topRight: topRight),
                          child: child,
                        ),
                ),
              ),
            ),
          ),
        );
      },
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

class _PanelGrip extends StatelessWidget {
  const _PanelGrip({
    required this.onDrag,
    required this.reset,
    this.onDragStart,
    this.onDragEnd,
  });
  final ValueChanged<double> onDrag;
  final VoidCallback reset;
  final VoidCallback? onDragStart;
  final VoidCallback? onDragEnd;
  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.resizeColumn,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: reset,
      onHorizontalDragStart: onDragStart == null ? null : (_) => onDragStart!(),
      onHorizontalDragUpdate: (event) => onDrag(event.delta.dx),
      onHorizontalDragEnd: onDragEnd == null ? null : (_) => onDragEnd!(),
      onHorizontalDragCancel: onDragEnd,
    ),
  );
}
