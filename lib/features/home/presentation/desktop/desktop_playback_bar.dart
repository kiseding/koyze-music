import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/player_route_progress.dart'
    show miniPlayerCoverKey, playerFlightArtworkActive, playerRouteProgress;
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/widgets/cupertino_kit.dart';
import '../../../../core/widgets/favorite_button.dart';
import '../../../../core/widgets/koyze_icon.dart';
import '../../../../core/widgets/liquid_glass.dart';
import '../../../../core/widgets/play_pulse_button.dart';
import '../../../../core/widgets/root_shell_layout.dart';
import '../../../../core/widgets/song_artwork.dart';
import '../../../../core/widgets/tv_focusable.dart';
import '../../../../router/app_router.dart';
import '../../../leaderboard/presentation/leaderboard_provider.dart'
    show platformDisplayNamesProvider;
import '../../../player/domain/music_item.dart';
import '../../../player/presentation/player_provider.dart';
import '../../../settings/presentation/settings_provider.dart';
import 'desktop_shell_state.dart';

/// 桌面端悬浮液态玻璃播控条（与 Koyze 移动端 MiniPlayer 共用同款
/// [LiquidGlassSurface.controlBar] 折射材质与精致细轨道进度/音量滑杆）。
class DesktopPlaybackBar extends ConsumerStatefulWidget {
  const DesktopPlaybackBar({
    super.key,
    required this.drawerOpen,
    required this.drawerTab,
    required this.onToggleDrawerTab,
    this.popoverOverlayKey,
  });

  static const double barHeight = 72;
  static const double bottomMargin = 14;
  static const double horizontalMargin = 20;

  /// 页面底部需要预留的安全滚动距离，确保列表末项不被悬浮玻璃栏挡住。
  static const double floatingObstruction = barHeight + bottomMargin + 16;

  final bool drawerOpen;
  final DesktopRightDrawerTab drawerTab;
  final ValueChanged<DesktopRightDrawerTab> onToggleDrawerTab;

  /// 全窗口无裁剪浮层（高于播控条），用于紧凑宽度下向上弹出音量拖动条。
  final GlobalKey<OverlayState>? popoverOverlayKey;

  @override
  ConsumerState<DesktopPlaybackBar> createState() => _DesktopPlaybackBarState();
}

class _DesktopPlaybackBarState extends ConsumerState<DesktopPlaybackBar> {
  double? _preMuteVolume;

  @override
  Widget build(BuildContext context) {
    final currentMusic = ref.watch(currentMusicProvider);
    final isPlaying = ref.watch(isPlayingProvider).value ?? false;
    final playMode = ref.watch(playModeProvider);
    final volume = ref.watch(playbackVolumeProvider);
    final supportsDesktopLyric =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.macOS);
    final desktopLyricEnabled = supportsDesktopLyric
        ? ref.watch(desktopLyricEnabledProvider)
        : false;
    final playerService = ref.watch(playerServiceProvider);
    final platformNames = ref.watch(platformDisplayNamesProvider);
    final accent = AppColors.accentOf(context);
    final platformBadge = currentMusic == null
        ? null
        : (platformNames[currentMusic.platform] ?? currentMusic.platform).trim();

    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 980),
        child: SizedBox(
          height: DesktopPlaybackBar.barHeight,
          child: LiquidGlassSurface.controlBar(
            context,
            borderRadius: BorderRadius.circular(24),
            floating: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final maxWidth = constraints.maxWidth;
                  final compact = maxWidth < 760;
                  final tight = maxWidth < 580;
                  final veryTight = maxWidth < 460;
                  final showBadge = maxWidth >= 840;
                  final sectionGap = tight ? 8.0 : 12.0;
                  final controlGap = veryTight ? 6.0 : (tight ? 8.0 : 14.0);
                  final leftWidth = veryTight
                      ? 104.0
                      : (tight ? 128.0 : (compact ? 168.0 : 226.0));
                  final rightRow = Row(
                    mainAxisSize: tight ? MainAxisSize.min : MainAxisSize.max,
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      if (currentMusic != null) ...[
                        FavoriteButton(
                          song: currentMusic,
                          iconSize: 17.5,
                          buttonExtent: 30,
                        ),
                        SizedBox(width: tight ? 2 : 4),
                      ],
                      _DrawerTogglePill(
                        icon: CupertinoIcons.text_quote,
                        tooltip: '实时歌词',
                        active:
                            widget.drawerOpen &&
                            widget.drawerTab == DesktopRightDrawerTab.lyrics,
                        onTap: () => widget.onToggleDrawerTab(
                          DesktopRightDrawerTab.lyrics,
                        ),
                      ),
                      SizedBox(width: tight ? 2 : 4),
                      _DrawerTogglePill(
                        icon: kPlayQueueIcon,
                        tooltip: '待播队列',
                        active:
                            widget.drawerOpen &&
                            widget.drawerTab == DesktopRightDrawerTab.queue,
                        onTap: () => widget.onToggleDrawerTab(
                          DesktopRightDrawerTab.queue,
                        ),
                      ),
                      SizedBox(width: tight ? 4 : 8),
                      _VolumeHoverControl(
                        volume: volume.clamp(0.0, 1.0),
                        showPopoverOnHover: compact,
                        popoverOverlayKey: widget.popoverOverlayKey,
                        onToggleMute: () {
                          final notifier = ref.read(
                            playbackVolumeProvider.notifier,
                          );
                          if (volume > 0.001) {
                            _preMuteVolume = volume;
                            notifier.setVolume(0);
                          } else {
                            notifier.setVolume(_preMuteVolume ?? 0.75);
                          }
                        },
                        onVolumeChanged: (value) => ref
                            .read(playbackVolumeProvider.notifier)
                            .setVolume(value),
                      ),
                      if (!compact) ...[
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 76,
                          child: _DesktopGlassTrackSlider(
                            value: volume.clamp(0.0, 1.0),
                            enabled: true,
                            onChanged: (value) => ref
                                .read(playbackVolumeProvider.notifier)
                                .setVolume(value),
                          ),
                        ),
                      ],
                    ],
                  );
                  return Row(
                    children: [
                      // 左：封面（带全屏播放器起飞锚点）+ 曲目信息 + 收藏
                      SizedBox(
                        width: leftWidth,
                        child: _NowPlayingSummary(
                          song: currentMusic,
                          onOpenPlayer: () {
                            if (currentMusic == null) return;
                            final navContext =
                                rootNavigatorKey.currentContext ?? context;
                            unawaited(pushPlayerRoute(navContext, hasSong: true));
                          },
                        ),
                      ),
                      SizedBox(width: sectionGap),
                      // 中：克制播控三键 + 细轨道可拖拽液态进度条
                      Expanded(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 440),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    if (!veryTight) ...[
                                      _BarIconButton(
                                        icon: playModeIcon(playMode),
                                        size: 15.5,
                                        color: playMode == PlayMode.sequential
                                            ? AppColors.mutedText(context)
                                            : accent,
                                        onTap: () => applyPlayMode(
                                          playerService,
                                          nextPlayMode(playMode),
                                        ),
                                      ),
                                      SizedBox(width: controlGap),
                                    ],
                                    _BarIconButton(
                                      icon: CupertinoIcons.backward_end_fill,
                                      size: 18,
                                      fontWeight: FontWeight.w100,
                                      color: AppColors.playbackIcon(context),
                                      tooltip: '上一首',
                                      onTap: () =>
                                          unawaited(playerService.previous()),
                                    ),
                                    SizedBox(width: controlGap),
                                    PlayPulseButton(
                                      isPlaying: isPlaying,
                                      enabled: currentMusic != null,
                                      mini: true,
                                      size: 34,
                                      iconSize: 18.5,
                                      semanticLabel: isPlaying ? '暂停' : '播放',
                                      onPressed: () =>
                                          unawaited(playerService.togglePlay()),
                                    ),
                                    SizedBox(width: controlGap),
                                    _BarIconButton(
                                      icon: CupertinoIcons.forward_end_fill,
                                      size: 18,
                                      fontWeight: FontWeight.w100,
                                      color: AppColors.playbackIcon(context),
                                      tooltip: '下一首',
                                      onTap: () =>
                                          unawaited(playerService.next()),
                                    ),
                                    if (!veryTight) ...[
                                      SizedBox(width: controlGap),
                                      if (supportsDesktopLyric)
                                        _DesktopLyricToggleButton(
                                          enabled: desktopLyricEnabled,
                                          onTap: () => ref
                                              .read(
                                                desktopLyricEnabledProvider
                                                    .notifier,
                                              )
                                              .setEnabled(!desktopLyricEnabled),
                                        )
                                      else if (!tight &&
                                          showBadge &&
                                          platformBadge != null &&
                                          platformBadge.isNotEmpty)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppColors.fill(context),
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                          child: Text(
                                            platformBadge,
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.secondaryText(
                                                context,
                                              ),
                                            ),
                                          ),
                                        )
                                      else
                                        const SizedBox(width: 28),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 6),
                                _DesktopSeekRow(song: currentMusic),
                              ],
                            ),
                          ),
                        ),
                      ),
                      SizedBox(width: sectionGap),
                      // 右：收藏 + 歌词/队列抽屉胶囊 + 精致细轨道音量滑杆
                      if (tight)
                        rightRow
                      else
                        SizedBox(
                          width: compact ? 136.0 : 228.0,
                          child: rightRow,
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 窄宽模式下隐藏内联音量滑杆时，鼠标悬停在音量图标上向上弹出液态玻璃纵向音量条。
class _VolumeHoverControl extends StatefulWidget {
  const _VolumeHoverControl({
    required this.volume,
    required this.showPopoverOnHover,
    required this.onToggleMute,
    required this.onVolumeChanged,
    this.popoverOverlayKey,
  });

  final double volume;
  final bool showPopoverOnHover;
  final VoidCallback onToggleMute;
  final ValueChanged<double> onVolumeChanged;
  final GlobalKey<OverlayState>? popoverOverlayKey;

  @override
  State<_VolumeHoverControl> createState() => _VolumeHoverControlState();
}

class _VolumeHoverControlState extends State<_VolumeHoverControl>
    with SingleTickerProviderStateMixin {
  static const double _popoverWidth = 42;
  static const double _popoverHeight = 146;
  // 喇叭图标顶边距播控条顶边约 22px，再往上留 8px 呼吸缝隙，共 30px 透明悬停桥，
  // 既让音量气泡浮在播控条上方不被遮挡，又保证鼠标笔直上移时不断开悬停。
  static const double _bridgeHeight = 30;

  final GlobalKey _anchorKey = GlobalKey();
  late final AnimationController _animController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
    reverseDuration: const Duration(milliseconds: 110),
  );

  OverlayEntry? _entry;
  Timer? _hideTimer;
  bool _hoverAnchor = false;
  bool _hoverPopover = false;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _animController.addStatusListener(_handleAnimStatus);
    playerRouteProgress.addListener(_handlePlayerRouteProgress);
  }

  void _handlePlayerRouteProgress() {
    if (playerRouteProgress.value > 0.01 && _entry != null) {
      _dismissImmediately();
    }
  }

  void _handleAnimStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !_shouldStayOpen) {
      _removeEntry();
    }
  }

  bool get _shouldStayOpen =>
      widget.showPopoverOnHover &&
      playerRouteProgress.value <= 0.01 &&
      (_hoverAnchor || _hoverPopover || _dragging);

  void _removeEntry() {
    _entry?.remove();
    _entry?.dispose();
    _entry = null;
  }

  void _dismissImmediately() {
    _hideTimer?.cancel();
    _hoverAnchor = false;
    _hoverPopover = false;
    _dragging = false;
    _animController.value = 0;
    _removeEntry();
  }

  @override
  void didUpdateWidget(covariant _VolumeHoverControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.showPopoverOnHover && !widget.showPopoverOnHover) {
      _dismissImmediately();
      return;
    }
    if (_entry != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _entry?.markNeedsBuild();
      });
    }
  }

  @override
  void dispose() {
    playerRouteProgress.removeListener(_handlePlayerRouteProgress);
    _hideTimer?.cancel();
    _animController.removeStatusListener(_handleAnimStatus);
    _removeEntry();
    _animController.dispose();
    super.dispose();
  }

  OverlayState? _resolveOverlay() {
    return widget.popoverOverlayKey?.currentState ??
        rootNavigatorKey.currentState?.overlay ??
        Overlay.maybeOf(context);
  }

  void _openPopover() {
    if (!widget.showPopoverOnHover || playerRouteProgress.value > 0.01) return;
    _hideTimer?.cancel();
    if (_entry == null) {
      final overlay = _resolveOverlay();
      if (overlay == null) return;
      final entry = OverlayEntry(builder: _buildOverlayPopover);
      _entry = entry;
      overlay.insert(entry);
    } else {
      _entry?.markNeedsBuild();
    }
    if (_animController.status != AnimationStatus.forward &&
        _animController.status != AnimationStatus.completed) {
      _animController.forward();
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (_shouldStayOpen) return;
    _hideTimer = Timer(const Duration(milliseconds: 180), () {
      if (!mounted || _shouldStayOpen) return;
      _animController.reverse();
    });
  }

  void _handleScroll(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final dy = event.scrollDelta.dy;
    if (dy == 0) return;
    final delta = dy < 0 ? 0.05 : -0.05;
    widget.onVolumeChanged((widget.volume + delta).clamp(0.0, 1.0));
  }

  Widget _buildOverlayPopover(BuildContext overlayContext) {
    final anchorBox =
        _anchorKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay = _resolveOverlay();
    final overlayBox =
        overlay?.context.findRenderObject() as RenderBox?;
    if (anchorBox == null ||
        !anchorBox.attached ||
        overlayBox == null ||
        !overlayBox.attached) {
      return const SizedBox.shrink();
    }

    final anchorTopCenter = overlayBox.globalToLocal(
      anchorBox.localToGlobal(Offset(anchorBox.size.width / 2, 0)),
    );
    final overlaySize = overlayBox.size;
    final left = (anchorTopCenter.dx - _popoverWidth / 2).clamp(
      8.0,
      (overlaySize.width - _popoverWidth - 8.0).clamp(8.0, overlaySize.width),
    );
    final bottom = (overlaySize.height - anchorTopCenter.dy).clamp(
      0.0,
      overlaySize.height,
    );
    final volume = widget.volume;
    final fade = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );

    return Positioned(
      left: left,
      bottom: bottom,
      child: MouseRegion(
        onEnter: (_) {
          _hoverPopover = true;
          _openPopover();
        },
        onExit: (_) {
          _hoverPopover = false;
          _scheduleHide();
        },
        child: Listener(
          onPointerSignal: _handleScroll,
          child: Padding(
            padding: const EdgeInsets.only(bottom: _bridgeHeight),
            child: FadeTransition(
              opacity: fade,
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.92, end: 1.0).animate(fade),
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  width: _popoverWidth,
                  height: _popoverHeight,
                  child: LiquidGlassSurface.controlBar(
                    overlayContext,
                    borderRadius: BorderRadius.circular(18),
                    floating: true,
                    child: SizedBox.expand(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Text(
                              '${(volume * 100).round()}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                fontFeatures: AppText.tabular,
                                color: AppColors.secondaryText(overlayContext),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Expanded(
                              child: _DesktopVerticalGlassTrackSlider(
                                value: volume,
                                onDragStateChanged: (dragging) {
                                  _dragging = dragging;
                                  if (dragging) {
                                    _hideTimer?.cancel();
                                  } else {
                                    _scheduleHide();
                                  }
                                },
                                onChanged: widget.onVolumeChanged,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final volume = widget.volume;
    final icon = volume <= 0.001
        ? CupertinoIcons.volume_off
        : (volume < 0.45
              ? CupertinoIcons.volume_down
              : CupertinoIcons.volume_up);

    return KeyedSubtree(
      key: _anchorKey,
      child: MouseRegion(
        onEnter: (_) {
          _hoverAnchor = true;
          _openPopover();
        },
        onExit: (_) {
          _hoverAnchor = false;
          _scheduleHide();
        },
        child: Listener(
          onPointerSignal: _handleScroll,
          child: _BarIconButton(
            icon: icon,
            size: 16,
            tooltip: widget.showPopoverOnHover
                ? null
                : (volume <= 0.001 ? '取消静音' : '静音'),
            color: AppColors.secondaryText(context),
            onTap: widget.onToggleMute,
          ),
        ),
      ),
    );
  }
}

/// 纵向精致细轨道滑杆（配合悬停弹出音量气泡，自底向上填充）。
class _DesktopVerticalGlassTrackSlider extends StatefulWidget {
  const _DesktopVerticalGlassTrackSlider({
    required this.value,
    required this.onChanged,
    this.onDragStateChanged,
  });

  final double value;
  final ValueChanged<double> onChanged;
  final ValueChanged<bool>? onDragStateChanged;

  @override
  State<_DesktopVerticalGlassTrackSlider> createState() =>
      _DesktopVerticalGlassTrackSliderState();
}

class _DesktopVerticalGlassTrackSliderState
    extends State<_DesktopVerticalGlassTrackSlider> {
  bool _hover = false;
  bool _dragging = false;

  double _ratioForLocalY(double dy, double height) {
    if (height <= 0) return 0;
    return (1.0 - dy / height).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final active = _hover || _dragging;
    final ratio = widget.value.clamp(0.0, 1.0);
    final trackWidth = active ? 5.0 : 4.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (details) {
              widget.onChanged(_ratioForLocalY(details.localPosition.dy, height));
            },
            onVerticalDragStart: (details) {
              setState(() => _dragging = true);
              widget.onDragStateChanged?.call(true);
              widget.onChanged(_ratioForLocalY(details.localPosition.dy, height));
            },
            onVerticalDragUpdate: (details) {
              widget.onChanged(_ratioForLocalY(details.localPosition.dy, height));
            },
            onVerticalDragEnd: (_) {
              setState(() => _dragging = false);
              widget.onDragStateChanged?.call(false);
            },
            onVerticalDragCancel: () {
              setState(() => _dragging = false);
              widget.onDragStateChanged?.call(false);
            },
            child: SizedBox(
              width: double.infinity,
              height: height,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: trackWidth,
                    height: height,
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0x28FFFFFF)
                          : const Color(0x1F000000),
                      borderRadius: BorderRadius.circular(trackWidth / 2),
                    ),
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: AnimatedContainer(
                      duration: _dragging
                          ? Duration.zero
                          : const Duration(milliseconds: 120),
                      width: trackWidth,
                      height: (height * ratio).clamp(0.0, height),
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(trackWidth / 2),
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: (height * ratio - 5.5).clamp(
                      0.0,
                      (height - 11).clamp(0.0, height),
                    ),
                    child: AnimatedScale(
                      scale: active ? 1.0 : 0.85,
                      duration: const Duration(milliseconds: 120),
                      child: Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: CupertinoColors.white,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: accent.withValues(alpha: 0.7),
                            width: 1.4,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.35),
                              blurRadius: 6,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 精致细轨道滑杆（替代笨重的 iOS 大圆钮 CupertinoSlider）：
/// 常态 3.5px 柔和药丸轨道，悬停或拖拽时柔和增粗至 5px 并浮现 11px 光滑圆点。
class _DesktopGlassTrackSlider extends StatefulWidget {
  const _DesktopGlassTrackSlider({
    required this.value,
    required this.enabled,
    this.onChangeStart,
    required this.onChanged,
    this.onChangeEnd,
  });

  final double value;
  final bool enabled;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;

  @override
  State<_DesktopGlassTrackSlider> createState() =>
      _DesktopGlassTrackSliderState();
}

class _DesktopGlassTrackSliderState extends State<_DesktopGlassTrackSlider> {
  bool _hover = false;
  bool _focused = false;
  bool _dragging = false;

  double _ratioForLocalX(double dx, double width) {
    if (width <= 0) return 0;
    return (dx / width).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final active = _hover || _focused || _dragging;
    final ratio = widget.value.clamp(0.0, 1.0);
    final trackHeight = active ? 5.0 : 3.5;

    return Focus(
      canRequestFocus: widget.enabled,
      onFocusChange: (focused) {
        if (_focused != focused && mounted) {
          setState(() => _focused = focused);
        }
      },
      onKeyEvent: (node, event) {
        if (!widget.enabled ||
            (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
          return KeyEventResult.ignored;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          final next = (ratio - 0.05).clamp(0.0, 1.0);
          widget.onChangeStart?.call(next);
          widget.onChanged(next);
          widget.onChangeEnd?.call(next);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
          final next = (ratio + 0.05).clamp(0.0, 1.0);
          widget.onChangeStart?.call(next);
          widget.onChanged(next);
          widget.onChangeEnd?.call(next);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: _focused && shouldShowFocusRing(context)
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: DesktopShellScope.isTvOf(context)
                      ? accent
                      : accent.withValues(alpha: 0.75),
                  width: DesktopShellScope.isTvOf(context) ? 1.8 : 1.2,
                ),
              )
            : const BoxDecoration(),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return MouseRegion(
          cursor: widget.enabled
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: !widget.enabled
                ? null
                : (details) {
                    final next = _ratioForLocalX(
                      details.localPosition.dx,
                      width,
                    );
                    widget.onChangeStart?.call(next);
                    widget.onChanged(next);
                    widget.onChangeEnd?.call(next);
                  },
            onHorizontalDragStart: !widget.enabled
                ? null
                : (details) {
                    final next = _ratioForLocalX(
                      details.localPosition.dx,
                      width,
                    );
                    setState(() => _dragging = true);
                    widget.onChangeStart?.call(next);
                    widget.onChanged(next);
                  },
            onHorizontalDragUpdate: !widget.enabled
                ? null
                : (details) {
                    final next = _ratioForLocalX(
                      details.localPosition.dx,
                      width,
                    );
                    widget.onChanged(next);
                  },
            onHorizontalDragEnd: !widget.enabled
                ? null
                : (_) {
                    setState(() => _dragging = false);
                    widget.onChangeEnd?.call(ratio);
                  },
            onHorizontalDragCancel: !widget.enabled
                ? null
                : () {
                    setState(() => _dragging = false);
                    widget.onChangeEnd?.call(ratio);
                  },
            child: SizedBox(
              height: 18,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.centerLeft,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    height: trackHeight,
                    width: width,
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0x28FFFFFF)
                          : const Color(0x1F000000),
                      borderRadius: BorderRadius.circular(trackHeight / 2),
                    ),
                  ),
                  AnimatedContainer(
                    duration: _dragging
                        ? Duration.zero
                        : const Duration(milliseconds: 120),
                    height: trackHeight,
                    width: (width * ratio).clamp(0.0, width),
                    decoration: BoxDecoration(
                      color: widget.enabled
                          ? accent
                          : accent.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(trackHeight / 2),
                    ),
                  ),
                  if (widget.enabled && active)
                    Positioned(
                      left: (width * ratio - 5.5).clamp(0.0, (width - 11).clamp(0.0, width)),
                      child: Container(
                        width: 11,
                        height: 11,
                        decoration: BoxDecoration(
                          color: CupertinoColors.white,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: accent.withValues(alpha: 0.7),
                            width: 1.4,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.35),
                              blurRadius: 6,
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
            );
          },
        ),
      ),
    );
  }
}

class _NowPlayingSummary extends StatefulWidget {
  const _NowPlayingSummary({
    required this.song,
    required this.onOpenPlayer,
  });

  final MusicItem? song;
  final VoidCallback onOpenPlayer;

  @override
  State<_NowPlayingSummary> createState() => _NowPlayingSummaryState();
}

class _NowPlayingSummaryState extends State<_NowPlayingSummary> {
  bool _hoverCover = false;

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    if (song == null) {
      return Row(
        children: [
          Container(
            key: miniPlayerCoverKey,
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: AppColors.fill(context),
              borderRadius: BorderRadius.circular(14),
            ),
            alignment: Alignment.center,
            child: KoyzeIcon(
              CupertinoIcons.music_note,
              size: 20,
              color: AppColors.mutedText(context),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '暂未播放',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
                color: AppColors.mutedText(context),
              ),
            ),
          ),
        ],
      );
    }

    final subtitle = song.album.trim().isNotEmpty
        ? '${song.singer} · ${song.album}'
        : song.singer;

    return TvFocusable(
      onTap: widget.onOpenPlayer,
      borderRadius: BorderRadius.circular(14),
      semanticLabel: '${song.name}，打开全屏播放器',
      builder: (context, focused, hovered) {
        final active = _hoverCover || focused || hovered;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: Row(
            children: [
              MouseRegion(
                cursor: SystemMouseCursors.click,
                onEnter: (_) => setState(() => _hoverCover = true),
                onExit: (_) => setState(() => _hoverCover = false),
                child: AnimatedScale(
                  scale: active ? 1.04 : 1.0,
                  duration: const Duration(milliseconds: 140),
                  child: SizedBox.square(
                    key: miniPlayerCoverKey,
                    dimension: 48,
                    child: AnimatedBuilder(
                      animation: Listenable.merge([
                        playerRouteProgress,
                        playerFlightArtworkActive,
                      ]),
                      builder: (_, child) => Opacity(
                        opacity:
                            playerRouteProgress.value > 0 &&
                                playerFlightArtworkActive.value
                            ? 0
                            : 1,
                        child: child,
                      ),
                      child: Stack(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: SongArtwork(
                              song,
                              width: 48,
                              height: 48,
                              deferDuringEntrance: false,
                            ),
                          ),
                          if (active)
                            Positioned.fill(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: const Color(0x66000000),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: const Center(
                                  child: KoyzeIcon(
                                    CupertinoIcons.chevron_up,
                                    size: 16,
                                    color: CupertinoColors.white,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.cardTitle(AppColors.onScaffold(context))
                          .copyWith(fontSize: 14, height: 1.2),
                    ),
                    const SizedBox(height: 2.5),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.secondaryText(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DesktopSeekRow extends ConsumerStatefulWidget {
  const _DesktopSeekRow({required this.song});

  final MusicItem? song;

  @override
  ConsumerState<_DesktopSeekRow> createState() => _DesktopSeekRowState();
}

class _DesktopSeekRowState extends ConsumerState<_DesktopSeekRow> {
  double? _dragRatio;
  int? _scrubToken;
  bool _wasPlayingBeforeScrub = false;

  String _fmt(Duration d) {
    final secs = d.inSeconds < 0 ? 0 : d.inSeconds;
    final m = secs ~/ 60;
    final s = secs % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    final total =
        ref.watch(durationProvider).value ?? song?.duration ?? Duration.zero;
    final totalMs = total.inMilliseconds;
    final posSecs = ref.watch(
      playerPositionProvider.select((p) => p.inSeconds),
    );
    final liveRatio = totalMs > 0
        ? ((posSecs * 1000) / totalMs).clamp(0.0, 1.0)
        : 0.0;
    final ratio = _dragRatio ?? liveRatio;
    final shownPosition = _dragRatio != null && totalMs > 0
        ? Duration(milliseconds: (_dragRatio! * totalMs).round())
        : Duration(seconds: posSecs);
    final timeStyle = TextStyle(
      fontSize: 11,
      fontFeatures: AppText.tabular,
      color: AppColors.mutedText(context),
    );
    final canScrub = song != null && totalMs > 0;

    return Row(
      children: [
        SizedBox(
          width: 36,
          child: Text(_fmt(shownPosition), style: timeStyle),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: _DesktopGlassTrackSlider(
            value: ratio,
            enabled: canScrub,
            onChangeStart: (value) async {
              _wasPlayingBeforeScrub =
                  ref.read(isPlayingProvider).value ?? false;
              setState(() => _dragRatio = value);
              _scrubToken = await ref.read(beginScrubProvider)();
            },
            onChanged: (value) => setState(() => _dragRatio = value),
            onChangeEnd: (value) async {
              final target = Duration(
                milliseconds: (value * totalMs).round(),
              );
              final token = _scrubToken;
              final resumeAfter = _wasPlayingBeforeScrub;
              _scrubToken = null;
              setState(() => _dragRatio = null);
              if (token != null) {
                await ref.read(finishScrubProvider)(
                  token,
                  target,
                  resumeAfter: resumeAfter,
                );
              } else {
                await ref.read(seekProvider)(target);
              }
            },
          ),
        ),
        const SizedBox(width: 6),
        SizedBox(
          width: 36,
          child: Text(
            _fmt(total),
            textAlign: TextAlign.right,
            style: timeStyle,
          ),
        ),
      ],
    );
  }
}

class _DesktopLyricToggleButton extends StatelessWidget {
  const _DesktopLyricToggleButton({
    required this.enabled,
    required this.onTap,
  });

  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final tooltip = enabled ? '关闭桌面歌词' : '显示桌面歌词';
    return CupertinoTooltip(
      message: tooltip,
      child: TvFocusable(
        onTap: onTap,
        isCircle: true,
        selected: enabled,
        semanticLabel: tooltip,
        builder: (context, focused, hovered) {
          return AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: enabled
                  ? accent.withValues(alpha: 0.16)
                  : ((focused || hovered)
                        ? AppColors.fill(context)
                        : const Color(0x00000000)),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text(
              '词',
              style: TextStyle(
                fontSize: 13,
                height: 1.05,
                fontWeight: enabled ? FontWeight.w700 : FontWeight.w600,
                color: enabled
                    ? accent
                    : ((focused || hovered)
                          ? AppColors.onScaffold(context)
                          : AppColors.mutedText(context)),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _BarIconButton extends StatefulWidget {
  const _BarIconButton({
    required this.icon,
    required this.size,
    required this.color,
    required this.onTap,
    this.fontWeight,
    this.tooltip,
  });

  final IconData icon;
  final double size;
  final Color color;
  final VoidCallback onTap;
  final FontWeight? fontWeight;
  final String? tooltip;

  @override
  State<_BarIconButton> createState() => _BarIconButtonState();
}

class _BarIconButtonState extends State<_BarIconButton> {
  @override
  Widget build(BuildContext context) {
    final button = TvFocusable(
      onTap: widget.onTap,
      isCircle: true,
      semanticLabel: widget.tooltip,
      builder: (context, focused, hovered) {
        return Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: (focused || hovered)
                ? AppColors.fill(context)
                : const Color(0x00000000),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: KoyzeIcon(
            widget.icon,
            size: widget.size,
            fontWeight: widget.fontWeight,
            color: widget.color,
          ),
        );
      },
    );
    if (widget.tooltip == null) return button;
    return CupertinoTooltip(message: widget.tooltip!, child: button);
  }
}

class _DrawerTogglePill extends StatefulWidget {
  const _DrawerTogglePill({
    required this.icon,
    required this.active,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final bool active;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  State<_DrawerTogglePill> createState() => _DrawerTogglePillState();
}

class _DrawerTogglePillState extends State<_DrawerTogglePill> {
  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final fg = widget.active ? accent : AppColors.secondaryText(context);
    final button = TvFocusable(
      onTap: widget.onTap,
      isCircle: true,
      selected: widget.active,
      semanticLabel: widget.tooltip,
      builder: (context, focused, hovered) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: widget.active
                ? accent.withValues(alpha: 0.16)
                : ((focused || hovered)
                      ? AppColors.fill(context)
                      : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(14),
          ),
          alignment: Alignment.center,
          child: KoyzeIcon(widget.icon, size: 15.5, color: fg),
        );
      },
    );
    if (widget.tooltip == null) return button;
    return CupertinoTooltip(message: widget.tooltip!, child: button);
  }
}
