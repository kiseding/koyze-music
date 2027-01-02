import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/player_route_progress.dart'
    show miniPlayerCoverKey, playerRouteProgress;
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/desktop_type.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/widgets/cupertino_kit.dart';
import '../../../../core/widgets/favorite_button.dart';
import '../../../../core/widgets/koyze_icon.dart';
import '../../../../core/widgets/liquid_glass.dart';
import '../../../../core/widgets/play_pulse_button.dart';
import '../../../../core/widgets/root_shell_layout.dart';
import '../../../../core/widgets/tv_focusable.dart';
import '../../../../l10n/app_strings.dart';
import '../../../../router/app_router.dart';
import '../../../leaderboard/presentation/leaderboard_provider.dart'
    show platformDisplayNamesProvider;
import '../../../player/domain/music_item.dart';
import '../../../player/presentation/player_provider.dart';
import '../../../player/presentation/scrub_session.dart';
import '../../../player/presentation/widgets/mini_player.dart'
    show MiniPlayerCover, miniPlayerSurface;
import '../../../settings/presentation/settings_provider.dart';
import '../widgets/mini_bar.dart';
import 'desktop_shell_state.dart';

/// 桌面浮动播放条，电视保留全宽底栏。
class DesktopPlaybackBar extends ConsumerStatefulWidget {
  const DesktopPlaybackBar({
    super.key,
    required this.drawerOpen,
    required this.drawerTab,
    required this.onToggleDrawerTab,
    this.popoverOverlayKey,
  });

  static const double barHeight = kMiniBarHeight;
  static const double tvBarHeight = 78;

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
    final s = S.of(context);
    final currentMusic = ref.watch(currentMusicProvider);
    final isPlaying = ref.watch(isPlayingProvider).value ?? false;
    final playMode = ref.watch(playModeProvider);
    final volume = ref.watch(playbackVolumeProvider);
    final tv = DesktopShellScope.isTvOf(context);
    final supportsDesktopLyric =
        !tv &&
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.macOS);
    final desktopLyricEnabled = supportsDesktopLyric
        ? ref.watch(desktopLyricEnabledProvider)
        : false;
    final desktopLyricLocked =
        desktopLyricEnabled && ref.watch(desktopLyricLockedProvider);
    final playerService = ref.watch(playerServiceProvider);
    final platformNames = ref.watch(platformDisplayNamesProvider);
    final accent = AppColors.accentOf(context);
    final platformBadge = currentMusic == null
        ? null
        : (platformNames[currentMusic.platform] ?? currentMusic.platform)
              .trim();

    final controls = LayoutBuilder(
      builder: (context, constraints) {
        final inset = constraints.maxWidth < 580 ? 8.0 : 16.0;
        // 左侧多出的空间交给标题，保持播放键和右侧控件的原有位置。
        final leftInset = tv ? inset : kMiniBarPaddingLeft;
        final maxWidth = constraints.maxWidth - inset * 2;
        final compact = maxWidth < 816;
        final tight = maxWidth < 580;
        final veryTight = maxWidth < 460;
        final showLabels = maxWidth >= (tv ? 816 : 1000);
        final showBadge =
            !supportsDesktopLyric &&
            maxWidth >= 840 &&
            platformBadge != null &&
            platformBadge.isNotEmpty;
        final showLock = desktopLyricEnabled && maxWidth >= 620;
        // 640dp 电视优先收紧间距，保留音量三键和居中的播放键。
        final compactTv = tv && maxWidth < 654;
        final sectionGap = veryTight ? 4.0 : (tight || compactTv ? 6.0 : 12.0);
        final controlGap = maxWidth < 365
            ? 2.0
            : compactTv
            ? 5.0
            : tight
            ? 7.0
            : 14.0;
        // Reserve both wings symmetrically where possible. Below that
        // threshold keep the controls reachable and give the title the rest.
        final button = tv ? 36.0 : 28.0;
        final drawerWidth = showLabels
            ? (tv ? 116.0 : (s.en ? 152.0 : 136.0))
            : button * 2 + 4;
        final volumeWidth = tv
            ? button * 3
            : compact
            ? button
            : button + 82;
        final lyricWidth = !supportsDesktopLyric || veryTight
            ? 0.0
            : showLock
            ? 66.0
            : 36.0;
        final rightMin =
            drawerWidth + (tight ? 4 : 10) + volumeWidth + lyricWidth;
        final transport =
            (tv ? 41.0 : 36.0) + (veryTight ? 2 : 4) * (button + controlGap);
        final free = maxWidth - sectionGap * 2 - transport;
        final wing = (maxWidth * .285).clamp(rightMin, 352.0);
        final rightWidth = tight
            ? rightMin
            : wing.clamp(rightMin, (free / 2).clamp(rightMin, 352.0));
        final leftWidth = tight || (tv && free < rightWidth * 2)
            ? (maxWidth * .36).clamp(
                0.0,
                (free - rightWidth).clamp(0.0, maxWidth),
              )
            : rightWidth;
        // 窗口突然变窄时，左栏还在收起，封面要给间距和内边距留出空间。
        final coverSize = leftWidth < 148
            ? (leftWidth - (tv ? 12 : 10)).clamp(0.0, 40.0)
            : (tv ? 48.0 : kMiniBarArtworkSize);
        final rightRow = Row(
          mainAxisSize: MainAxisSize.max,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (supportsDesktopLyric && !veryTight) ...[
              _DesktopLyricToggleButton(
                enabled: desktopLyricEnabled,
                onTap: () => ref
                    .read(desktopLyricEnabledProvider.notifier)
                    .setEnabled(!desktopLyricEnabled),
              ),
              if (showLock) ...[
                const SizedBox(width: 2),
                _BarIconButton(
                  icon: desktopLyricLocked
                      ? CupertinoIcons.lock_fill
                      : CupertinoIcons.lock_open,
                  size: 15,
                  color: desktopLyricLocked
                      ? accent
                      : AppColors.mutedText(context),
                  tooltip: desktopLyricLocked ? s.desktopLyricsUnlock : s.desktopLyricsLock,
                  onTap: () => ref
                      .read(desktopLyricLockedProvider.notifier)
                      .setLocked(!desktopLyricLocked),
                ),
              ],
              const SizedBox(width: 8),
            ],
            Container(
              width: drawerWidth,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: AppColors.fill(context),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _DrawerTogglePill(
                      label: showLabels ? s.lyrics : null,
                      icon: CupertinoIcons.text_quote,
                      tooltip: s.miniLyricsTooltip,
                      active:
                          widget.drawerOpen &&
                          widget.drawerTab == DesktopRightDrawerTab.lyrics,
                      onTap: () => widget.onToggleDrawerTab(
                        DesktopRightDrawerTab.lyrics,
                      ),
                    ),
                  ),
                  Expanded(
                    child: _DrawerTogglePill(
                      label: showLabels ? s.queueShort : null,
                      icon: kPlayQueueIcon,
                      tooltip: s.miniQueueTooltip,
                      active:
                          widget.drawerOpen &&
                          widget.drawerTab == DesktopRightDrawerTab.queue,
                      onTap: () => widget.onToggleDrawerTab(
                        DesktopRightDrawerTab.queue,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: tight ? 4 : 10),
            if (tv)
              _BarIconButton(
                icon: CupertinoIcons.minus,
                size: 16,
                tooltip: s.miniVolumeDown,
                color: AppColors.secondaryText(context),
                onTap: () => ref
                    .read(playbackVolumeProvider.notifier)
                    .setVolume((volume - .05).clamp(0.0, 1.0)),
              ),
            _VolumeHoverControl(
              volume: volume.clamp(0.0, 1.0),
              showPopoverOnHover: compact && !tv,
              popoverOverlayKey: widget.popoverOverlayKey,
              onToggleMute: () {
                final notifier = ref.read(playbackVolumeProvider.notifier);
                if (volume > 0.001) {
                  _preMuteVolume = volume;
                  notifier.setVolume(0);
                } else {
                  notifier.setVolume(_preMuteVolume ?? 0.75);
                }
              },
              onVolumeChanged: (value) =>
                  ref.read(playbackVolumeProvider.notifier).setVolume(value),
            ),
            if (tv)
              _BarIconButton(
                icon: CupertinoIcons.plus,
                size: 16,
                tooltip: s.miniVolumeUp,
                color: AppColors.secondaryText(context),
                onTap: () => ref
                    .read(playbackVolumeProvider.notifier)
                    .setVolume((volume + .05).clamp(0.0, 1.0)),
              ),
            if (!compact && !tv) ...[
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
        return Padding(
          padding: EdgeInsets.only(left: leftInset, right: inset),
          child: Row(
            children: [
              // 左：封面（带全屏播放器起飞锚点）+ 曲目信息 + 收藏
              SizedBox(
                width: leftWidth + (inset - leftInset),
                child: Row(
                  children: [
                    Flexible(
                      child: _NowPlayingSummary(
                        song: currentMusic,
                        coverSize: coverSize,
                        onOpenPlayer: () {
                          if (currentMusic == null) return;
                          final navContext =
                              rootNavigatorKey.currentContext ?? context;
                          unawaited(
                            pushPlayerRoute(navContext, hasSong: true),
                          );
                        },
                      ),
                    ),
                    if (showBadge)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 68),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.fill(context),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            platformBadge,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.secondaryText(context),
                            ),
                          ),
                        ),
                      ),
                    if (currentMusic != null &&
                        !veryTight &&
                        leftWidth >= 140) ...[
                      const SizedBox(width: 6),
                      FavoriteButton(
                        song: currentMusic,
                        iconSize: 17.5,
                        buttonExtent: 30,
                      ),
                      SizedBox(width: tight ? 2 : 4),
                    ],
                  ],
                ),
              ),
              SizedBox(width: sectionGap),
              // 中：克制播控三键 + 细轨道可拖拽液态进度条
              Expanded(
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 540),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (!veryTight) ...[
                              _BarIconButton(
                                icon: CupertinoIcons.shuffle,
                                tooltip: playMode == PlayMode.shuffle
                                    ? s.miniShuffleOff
                                    : s.shufflePlay,
                                size: 15.5,
                                color: playMode != PlayMode.shuffle
                                    ? AppColors.mutedText(context)
                                    : accent,
                                onTap: () => applyPlayMode(
                                  playerService,
                                  playMode == PlayMode.shuffle
                                      ? PlayMode.sequential
                                      : PlayMode.shuffle,
                                ),
                              ),
                              SizedBox(width: controlGap),
                            ],
                            _BarIconButton(
                              icon: CupertinoIcons.backward_end_fill,
                              size: 18,
                              fontWeight: FontWeight.w100,
                              color: AppColors.playbackIcon(context),
                              tooltip: s.previous,
                              onTap: () =>
                                  unawaited(playerService.previous()),
                            ),
                            SizedBox(width: controlGap),
                            PlayPulseButton(
                              isPlaying: isPlaying,
                              enabled: currentMusic != null,
                              mini: true,
                              size: tv ? 41 : 36,
                              iconSize: tv ? 22 : 18.5,
                              semanticLabel: isPlaying ? s.pause : s.play,
                              onPressed: () =>
                                  unawaited(playerService.togglePlay()),
                            ),
                            SizedBox(width: controlGap),
                            _BarIconButton(
                              icon: CupertinoIcons.forward_end_fill,
                              size: 18,
                              fontWeight: FontWeight.w100,
                              color: AppColors.playbackIcon(context),
                              tooltip: s.next,
                              onTap: () => unawaited(playerService.next()),
                            ),
                            if (!veryTight) ...[
                              SizedBox(width: controlGap),
                              _BarIconButton(
                                icon: playMode == PlayMode.repeatOne
                                    ? CupertinoIcons.repeat_1
                                    : CupertinoIcons.repeat,
                                tooltip: playMode == PlayMode.repeatOne
                                    ? s.miniRepeatOneOff
                                    : s.repeatOne,
                                size: 16,
                                color: playMode == PlayMode.repeatOne
                                    ? accent
                                    : AppColors.mutedText(context),
                                onTap: () => applyPlayMode(
                                  playerService,
                                  playMode == PlayMode.repeatOne
                                      ? PlayMode.sequential
                                      : PlayMode.repeatOne,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        _DesktopSeekRow(song: currentMusic),
                      ],
                    ),
                  ),
                ),
              ),
              SizedBox(width: sectionGap),
              // 右：桌面歌词、侧栏切换和音量
              SizedBox(width: rightWidth, child: rightRow),
            ],
          ),
        );
      },
    );
    if (!tv) return miniPlayerSurface(context, child: controls);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.card(context),
        border: Border(
          top: BorderSide(color: AppColors.hairline(context), width: .6),
        ),
      ),
      child: controls,
    );
  }
}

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
  static const double _popoverWidth = 48;
  static const double _popoverHeight = 158;
  // 喇叭图标顶边距播控条顶边约 22px，再往上留 8px 呼吸缝隙，共 30px 透明悬停桥，
  // 既让音量气泡浮在播控条上方不被遮挡，又保证鼠标笔直上移时不断开悬停。
  static const double _bridgeHeight = 30;

  final GlobalKey _anchorKey = GlobalKey();
  late final AnimationController _animController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 140),
    reverseDuration: const Duration(milliseconds: 110),
  );
  late final CurvedAnimation _fadeAnimation = CurvedAnimation(
    parent: _animController,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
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
    _fadeAnimation.dispose();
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
    final overlayBox = overlay?.context.findRenderObject() as RenderBox?;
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
    final fade = _fadeAnimation;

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
                  height: (overlaySize.height - bottom - _bridgeHeight - 8)
                      .clamp(72.0, _popoverHeight),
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
                              '${(volume * 100).round()}%',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                fontFeatures: AppText.tabular,
                                color: AppColors.onScaffold(overlayContext),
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
    final s = S.of(context);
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
                : (volume <= 0.001 ? s.unmute : s.mute),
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
              widget.onChanged(
                _ratioForLocalY(details.localPosition.dy, height),
              );
            },
            onVerticalDragStart: (details) {
              setState(() => _dragging = true);
              widget.onDragStateChanged?.call(true);
              widget.onChanged(
                _ratioForLocalY(details.localPosition.dy, height),
              );
            },
            onVerticalDragUpdate: (details) {
              widget.onChanged(
                _ratioForLocalY(details.localPosition.dy, height),
              );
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
    this.onPointSeek,
    this.onChangeStart,
    required this.onChanged,
    this.onChangeEnd,
    this.onChangeCancel,
    this.onRemoteStep,
  });

  final double value;
  final bool enabled;
  final ValueChanged<double>? onPointSeek;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;
  final VoidCallback? onChangeCancel;
  final ValueChanged<int>? onRemoteStep;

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
        if (widget.onRemoteStep != null &&
            DesktopShellScope.isTvOf(context) &&
            (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                event.logicalKey == LogicalKeyboardKey.arrowRight)) {
          widget.onRemoteStep!(
            event.logicalKey == LogicalKeyboardKey.arrowLeft ? -10 : 10,
          );
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          final next = (ratio - 0.05).clamp(0.0, 1.0);
          if (widget.onPointSeek != null) {
            widget.onPointSeek!(next);
          } else {
            widget.onChangeStart?.call(next);
            widget.onChanged(next);
            widget.onChangeEnd?.call(next);
          }
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
          final next = (ratio + 0.05).clamp(0.0, 1.0);
          if (widget.onPointSeek != null) {
            widget.onPointSeek!(next);
          } else {
            widget.onChangeStart?.call(next);
            widget.onChanged(next);
            widget.onChangeEnd?.call(next);
          }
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
                        if (widget.onPointSeek != null) {
                          widget.onPointSeek!(next);
                        } else {
                          widget.onChangeStart?.call(next);
                          widget.onChanged(next);
                          widget.onChangeEnd?.call(next);
                        }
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
                        if (widget.onChangeCancel != null) {
                          widget.onChangeCancel!();
                        } else {
                          widget.onChangeEnd?.call(ratio);
                        }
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
                          left: (width * ratio - 5.5).clamp(
                            0.0,
                            (width - 11).clamp(0.0, width),
                          ),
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
    required this.coverSize,
    required this.onOpenPlayer,
  });
  final double coverSize;

  final MusicItem? song;
  final VoidCallback onOpenPlayer;

  @override
  State<_NowPlayingSummary> createState() => _NowPlayingSummaryState();
}

class _NowPlayingSummaryState extends State<_NowPlayingSummary> {
  bool _hoverCover = false;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final song = widget.song;
    final desktopType = DesktopType.enabled(context);
    final tv = DesktopShellScope.isTvOf(context);
    final size = widget.coverSize;
    final gap = size < 48 ? 8.0 : 12.0;
    final corners = BorderRadius.circular(size < 48 ? 10 : 13);
    if (song == null) {
      return Row(
        children: [
          Container(
            key: miniPlayerCoverKey,
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: AppColors.fill(context),
              borderRadius: corners,
            ),
            alignment: Alignment.center,
            child: KoyzeIcon(
              CupertinoIcons.music_note,
              size: 20,
              color: AppColors.mutedText(context),
            ),
          ),
          SizedBox(width: gap),
          Expanded(
            child: Text(
              s.notPlaying,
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

    return TvFocusable(
      onTap: widget.onOpenPlayer,
      borderRadius: corners,
      semanticLabel: '${song.name}${s.en ? ', ' : '，'}${s.miniExpandPlayer}',
      builder: (context, focused, hovered) {
        final active = _hoverCover || focused || hovered;
        return Padding(
          padding: EdgeInsets.fromLTRB(tv ? 2 : 0, 2, 2, 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              MouseRegion(
                cursor: SystemMouseCursors.click,
                onEnter: (_) => setState(() => _hoverCover = true),
                onExit: (_) => setState(() => _hoverCover = false),
                // 保持落位锚点和封面亮度不变，悬停只提示展开操作。
                child: MiniPlayerCover(
                  floating: false,
                  sizeOverride: size,
                  registerFlightAnchor: true,
                  overlay: active
                      ? const Center(
                          child: KoyzeIcon(
                            CupertinoIcons.chevron_up,
                            size: 16,
                            color: CupertinoColors.white,
                            shadows: [
                              Shadow(color: Color(0xCC000000), blurRadius: 4),
                            ],
                          ),
                        )
                      : null,
                ),
              ),
              SizedBox(width: gap),
              Flexible(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.cardTitle(
                        AppColors.onScaffold(context),
                      ).copyWith(
                        fontSize: tv ? 16 : 14.5,
                        fontWeight: desktopType ? const FontWeight(550) : null,
                        height: desktopType
                            ? DesktopType.height(context, 14.5, 1.25)
                            : 1.22,
                      ),
                    ),
                    if (song.singer.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        song.singer,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: tv ? 14 : 12.5,
                          fontWeight: desktopType ? FontWeight.w400 : null,
                          height: desktopType
                              ? DesktopType.height(context, 12.5, 1.28)
                              : null,
                          color: AppColors.secondaryText(context),
                        ),
                      ),
                    ],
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
  ScrubOperation? _activeScrub;
  bool _wasPlayingBeforeScrub = false;
  late final ScrubSession _scrubSession = ScrubSession(
    begin: () => ref.read(beginScrubProvider)(),
    finish: (generation, position, {required bool resumeAfter}) => ref.read(
      finishScrubProvider,
    )(generation, position, resumeAfter: resumeAfter),
    cancel: (generation) => ref.read(cancelScrubProvider)(generation),
  );

  @override
  void dispose() {
    _activeScrub = null;
    _scrubSession.dispose();
    super.dispose();
  }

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
    final tv = DesktopShellScope.isTvOf(context);
    final timeStyle = TextStyle(
      fontSize: tv ? 12 : 11.5,
      fontFeatures: AppText.tabular,
      color: AppColors.secondaryText(context),
    );
    final canScrub = song != null && totalMs > 0;

    return LayoutBuilder(
      builder: (context, box) {
        final longTime = total.inMinutes >= 100;
        final timeWidth = longTime ? 52.0 : 38.0;
        final showTimes = box.maxWidth >= timeWidth * 2 + 82;
        Widget timestamp(Duration value, Alignment alignment) => SizedBox(
          width: timeWidth,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: alignment,
            child: Text(_fmt(value), maxLines: 1, style: timeStyle),
          ),
        );
        return Row(
          children: [
            if (showTimes) ...[
              timestamp(shownPosition, Alignment.centerRight),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: _DesktopGlassTrackSlider(
                value: ratio,
                enabled: canScrub,
                onRemoteStep: (seconds) {
                  final ms = ((posSecs + seconds) * 1000).clamp(0, totalMs);
                  unawaited(ref.read(seekProvider)(Duration(milliseconds: ms)));
                },
                onPointSeek: (value) {
                  final target = Duration(
                    milliseconds: (value * totalMs).round(),
                  );
                  unawaited(ref.read(seekProvider)(target));
                },
                onChangeStart: (value) {
                  _wasPlayingBeforeScrub =
                      ref.read(isPlayingProvider).value ?? false;
                  setState(() => _dragRatio = value);
                  _activeScrub = _scrubSession.begin();
                },
                onChanged: (value) => setState(() => _dragRatio = value),
                onChangeEnd: (value) async {
                  final target = Duration(
                    milliseconds: (value * totalMs).round(),
                  );
                  final operation = _activeScrub;
                  final resumeAfter = _wasPlayingBeforeScrub;
                  _activeScrub = null;
                  setState(() => _dragRatio = null);
                  if (operation != null) {
                    await _scrubSession.finish(
                      operation,
                      target,
                      resumeAfter: resumeAfter,
                    );
                  } else {
                    await ref.read(seekProvider)(target);
                  }
                },
                onChangeCancel: () {
                  final operation = _activeScrub;
                  _activeScrub = null;
                  setState(() => _dragRatio = null);
                  if (operation != null) {
                    _scrubSession.cancel(operation);
                  }
                },
              ),
            ),
            if (showTimes) ...[
              const SizedBox(width: 8),
              timestamp(total, Alignment.centerLeft),
            ],
          ],
        );
      },
    );
  }
}

class _DesktopLyricToggleButton extends StatelessWidget {
  const _DesktopLyricToggleButton({required this.enabled, required this.onTap});

  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final s = S.of(context);
    final tooltip = enabled ? s.desktopLyricsClose : s.showDesktopLyrics;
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
            child: CustomPaint(
              size: const Size.square(14),
              painter: _DesktopLyricsIconPainter(
                enabled
                    ? accent
                    : ((focused || hovered)
                          ? AppColors.onScaffold(context)
                          : AppColors.mutedText(context)),
                enabled,
                english: s.en,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// “词”的笔画在 14×14 画布上左右、上下等距，不依赖系统字体基线。
class _DesktopLyricsIconPainter extends CustomPainter {
  const _DesktopLyricsIconPainter(this.color, this.enabled, {required this.english});

  final bool english;

  final Color color;
  final bool enabled;

  static final _englishPath = Path()
    ..moveTo(3.5, 1.5)
    ..lineTo(3.5, 12.5)
    ..lineTo(10.5, 12.5);

  static final _lyricPath = Path()
    ..moveTo(2.1, 1.5)
    ..lineTo(3.6, 3.3)
    ..moveTo(1.5, 5.5)
    ..lineTo(3, 5.5)
    ..lineTo(3, 12)
    ..lineTo(4.4, 10.8)
    ..moveTo(5.5, 2)
    ..lineTo(12.5, 2)
    ..lineTo(12.5, 11.6)
    ..quadraticBezierTo(12.5, 12.5, 11.6, 12.5)
    ..lineTo(10.3, 12.5)
    ..moveTo(5.5, 4.8)
    ..lineTo(10.2, 4.8)
    ..addRect(const Rect.fromLTRB(6.25, 7, 9.8, 10.5));

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(
      english ? _englishPath : _lyricPath,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = enabled ? 1.5 : 1.35
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_DesktopLyricsIconPainter oldDelegate) =>
      color != oldDelegate.color ||
      enabled != oldDelegate.enabled ||
      english != oldDelegate.english;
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
          width: DesktopShellScope.isTvOf(context) ? 36 : 28,
          height: DesktopShellScope.isTvOf(context) ? 36 : 28,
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
    required this.tooltip,
    required this.label,
  });

  final IconData icon;
  final bool active;
  final VoidCallback onTap;
  final String tooltip;
  final String? label;

  @override
  State<_DrawerTogglePill> createState() => _DrawerTogglePillState();
}

class _DrawerTogglePillState extends State<_DrawerTogglePill> {
  @override
  Widget build(BuildContext context) {
    final icon = widget.icon;
    final label = widget.label;
    final tooltip = widget.tooltip;
    final active = widget.active;
    final onTap = widget.onTap;
    final tv = DesktopShellScope.isTvOf(context);
    final radius = BorderRadius.circular(10);
    final ink = active
        ? AppColors.accentTextOf(context)
        : AppColors.secondaryText(context);
    return CupertinoTooltip(
      message: tooltip,
      child: TvFocusable(
        onTap: onTap,
        borderRadius: radius,
        selected: active,
        semanticLabel: tooltip,
        builder: (context, focused, hovered) => AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          height: tv ? 36 : 28,
          decoration: BoxDecoration(
            color: active
                ? AppColors.cardSurface(context)
                : focused || hovered
                ? AppColors.fill(context)
                : const Color(0x00000000),
            borderRadius: radius,
            boxShadow: active
                ? const [
                    BoxShadow(
                      color: Color(0x16000000),
                      blurRadius: 4,
                      offset: Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (!tv || label == null)
                KoyzeIcon(icon, size: tv ? 18 : 15, color: ink),
              if (label != null) ...[
                if (!tv) const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: ink,
                      fontSize: tv ? 15 : 12.5,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
