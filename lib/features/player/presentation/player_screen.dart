import 'dart:math' as math;
import 'dart:ui';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../l10n/app_strings.dart';
import '../../../core/text/artist_names.dart';
import '../../../core/card_expand.dart';
import '../../../core/page_transition_style.dart';
import '../../../core/pagination/page_range.dart';
import '../../../core/player_route_progress.dart';
import '../../../core/windows/windows_caption_bar.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/cover_palette_provider.dart';
import '../../car_mode/presentation/car_mode_provider.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/glass_config.dart';
import '../../../core/theme/system_bars.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/artwork_image.dart';
import '../../../core/widgets/koyze_glass_slider.dart';
import '../../../core/widgets/koyze_icon.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_song_context_menu.dart';
import '../../../core/widgets/empty_widget.dart';
import '../../../core/widgets/favorite_button.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/koyze_song_tile.dart' show formatSongDuration;
import '../../../core/widgets/page_navigation_bar.dart';
import '../../../core/widgets/pressable.dart';
import '../../../core/widgets/play_pulse_button.dart';
import '../../../core/widgets/song_artwork.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../core/network/play_url_result.dart';
import '../domain/music_item.dart';
import '../domain/player_backdrop.dart';
import '../domain/player_service.dart';
import 'player_backdrop_surface.dart';
import 'player_provider.dart';
import '../../song_info/presentation/song_info_sheet.dart';
import 'scrub_session.dart';
import '../../playlist/presentation/playlist_provider.dart';
import '../../sync/presentation/sync_phase1_provider.dart';
import '../../playlist/presentation/playlist_picker.dart';
import '../../playlist/data/playlist_repository.dart';
import '../../download/presentation/download_provider.dart';
import '../../settings/presentation/settings_provider.dart'
    show
        flowingBackdropProvider,
        coverTransitionProvider,
        miniPlayerSettingsProvider,
        MiniControl,
        playerBackdropBlurProvider,
        playerBackdropScrimProvider,
        playbackSpeedProvider,
        kPlaybackSpeedSteps,
        playbackSpeedLabel,
        normalizePlaybackSpeed,
        pitchSemitonesProvider,
        pitchSemitonesLabel,
        pitchFactorForSemitones,
        kPitchFactor432Hz,
        playerSpectrumProvider;
import '../../lyric/presentation/lyric_view.dart';
import '../../lyric/presentation/lyric_provider.dart';
import '../../lyric/presentation/lyric_share_card.dart';
import '../../home/presentation/widgets/mini_bar.dart';
import '../../../core/widgets/koyze_sheet.dart';
import '../../../core/widgets/koyze_swipe_action_tile.dart';
import '../../../core/motion/motion_tokens.dart';
import 'widgets/cover_transition.dart';
import 'widgets/player_cover_frame.dart';
import 'widgets/player_cover_image.dart';
import 'widgets/player_progress_bar.dart';
import 'widgets/player_spectrum_strip.dart';
import 'widgets/player_volume_button.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/logging/ohos_hilog.dart';

/// RenderOpacity 会把透明度量化到 8 位 alpha；低于 1/255 会被当成 0 并
/// 直接跳过绘制，抓图用的 RepaintBoundary 就拿不到 layer。留 1% 保证它
/// 始终在图层树里，肉眼又几乎看不见。
const double _hiddenLiveOpacity = 0.01;

/// 位图接管的进度窗口。
///
/// 抓图前实时正文是全亮的（位图必须拍到终态内容，否则位图里的控件是透明
/// 的），而位图接管的透明度走内容淡入（progress 0.5 之后才浮现）。所以只要
/// 抓图晚于这个窗口完成，屏幕就会先从"内容齐全"跳到"内容消失"，再从 0.5
/// 重新淡入一遍——看起来就是打开动画播了两次。
///
/// 抓图在 frame 末尾发起、`toImage` 还要等 GPU 回读，本来就不可能在同一帧
/// 完成；桌面/移动端通常一两帧就回来，落在窗口内，所以看不出来。鸿蒙的
/// 回读明显更慢，常常已经走过半程，于是暴露出这段回退。
const double _snapshotTakeoverWindow = 0.25;

/// 位图接管的上界：进度再往后，内容淡入已经接近 1，实时正文和位图亮度差不多，
/// 晚到也不必丢弃（1.0 时本来就不用位图，留给关闭时复用）。
const double _snapshotTakeoverCeiling = 0.9;

double _playbackQueueSheetInitialSize(double screenHeight, int itemCount) {
  if (screenHeight <= 0) return 0.58;
  // 标题区用统一的 [KoyzeSheetTitle]，高度比原来的「把手 + 标题行」矮一截；
  // 少掉的那段全部还给列表，面板本身再比之前高一档。
  const headerHeight = 56.0;
  const tileHeight = 56.0;
  const extraHeight = 64.0;
  const maxSheetSize = 0.82;
  final visibleRows = itemCount <= 0 ? 1 : itemCount.clamp(1, 9);
  final targetHeight = headerHeight + visibleRows * tileHeight + extraHeight;
  return (targetHeight / screenHeight).clamp(0.28, maxSheetSize).toDouble();
}

String _formatPlayerDuration(Duration d) {
  final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

class _CurrentLyricLine extends ConsumerStatefulWidget {
  const _CurrentLyricLine({
    required this.compact,
    required this.showPreviewSlot,
    this.spectrum,
  });

  final bool compact;
  final bool showPreviewSlot;
  final Widget? spectrum;

  @override
  ConsumerState<_CurrentLyricLine> createState() => _CurrentLyricLineState();
}

class _CurrentLyricLineState extends ConsumerState<_CurrentLyricLine>
    with SingleTickerProviderStateMixin {
  /// 仅在进入播放器时延迟淡入一次；PageView 页面切换不重播，
  /// 避免歌词预览（黄行）在切换动画中与歌名重叠。
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: kFullPlayerTrackSwitchDuration,
  );
  bool _started = false;

  @override
  void initState() {
    super.initState();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (reduceMotion(context)) {
      _fade.value = 1;
    } else {
      _fade.forward();
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lyrics = ref.watch(currentLyricProvider);
    final currentLineIndex = ref.watch(currentLineIndexProvider);
    final mainHeight =
        MediaQuery.textScalerOf(context).scale(14) * 1.2 +
        MediaQuery.textScalerOf(context).scale(11) * 1.2 +
        2;
    final previewLineHeight = MediaQuery.textScalerOf(context).scale(12) * 1.2;
    final previewCount = widget.compact ? 1 : 2;
    final previewGap = widget.compact ? 0.0 : 8.0;
    final spectrumHeight = widget.compact
        ? _compactSpectrumHeight
        : _portraitSpectrumHeight;
    final slotHeight = math.max(
      spectrumHeight,
      previewLineHeight * previewCount + (previewCount - 1) * 4,
    );

    String text = ' ';
    String? translation;
    var hasLine = false;
    if (lyrics.isNotEmpty &&
        currentLineIndex >= 0 &&
        currentLineIndex < lyrics.lines.length) {
      final line = lyrics.lines[currentLineIndex];
      text = line.text.isEmpty ? ' ' : line.text;
      translation = line.translation;
      hasLine = true;
    }

    Widget previewLine(int offset) {
      final index = currentLineIndex + offset;
      final next = hasLine && index < lyrics.lines.length
          ? lyrics.lines[index].text.trim()
          : '';
      return SizedBox(
        height: previewLineHeight,
        child: next.isEmpty
            ? null
            : Text(
                next,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.mutedText(
                    context,
                  ).withValues(alpha: offset == 1 ? 0.72 : 0.52),
                  fontSize: 12,
                  height: 1.2,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
      );
    }

    final mainLine = SizedBox(
      height: math.max(widget.compact ? 44.0 : 38.0, mainHeight.ceilToDouble()),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: FadeTransition(
          opacity: CurvedAnimation(parent: _fade, curve: Curves.easeOutCubic),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: hasLine
                      ? AppColors.secondaryText(context)
                      : AppColors.mutedText(context).withValues(alpha: 0.01),
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  height: 1.2,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              if (translation?.trim().isNotEmpty == true) ...[
                const SizedBox(height: 2),
                Text(
                  translation!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.mutedText(context),
                    fontSize: 11,
                    height: 1.2,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ],
          ),
        ),
      ),
    );
    if (!widget.showPreviewSlot) return mainLine;
    return Column(
      children: [
        mainLine,
        SizedBox(height: previewGap),
        SizedBox(
          height: slotHeight,
          child: widget.spectrum == null
              ? Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: widget.compact
                        ? 16
                        : _portraitPlayerContentInset,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [previewLine(1)],
                  ),
                )
              : Center(child: widget.spectrum),
        ),
      ],
    );
  }
}

/// 进度条专用的横向拖动识别器：按下即抢占手势竞技场。
///
/// 进度条嵌在播放器的横向 [PageView] 里，两边都是
/// [HorizontalDragGestureRecognizer]。用普通 [GestureDetector] 时，谁先判定
/// 胜利取决于竞技场的仲裁时机，PageView 经常会在拖动中途把后续事件抢走——
/// 表现就是拇指走两步停一下、只能「一段一段」地拖，还得靠点击来跳。
///
/// 这里在 pointer down 时直接 `resolve(accepted)`：进度条一旦被按住就是这条
/// 手势的唯一所有者，IndexedPageView 立刻出局，之后每一帧 update 都送到这里。
/// 代价是在进度条这条 45pt 的窄带上起手左右/上下滑不会再翻页或收起播放器，
/// 对一个滑块来说这是正确取舍。
class _ScrubDragRecognizer extends HorizontalDragGestureRecognizer {
  _ScrubDragRecognizer({super.debugOwner});

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _PlayerProgress extends ConsumerWidget {
  final Duration duration;
  final bool seeking;

  /// 手指按住时的预览比例。用 ValueListenable 而不是普通 double，是为了让
  /// 拖动的每一帧只重建这一行，而不是整页。
  final ValueListenable<double> seekPreview;
  final void Function(double value) onDragStart;
  final void Function(double value) onDragUpdate;
  final Future<void> Function(Duration total) onSeekEnd;
  final VoidCallback onSeekCancel;

  /// 横屏把左右时间贴到行两端，和下面五个控件的外缘对齐。
  final bool pinTimesToEnds;
  /// 把起止时间放到进度条正下方左右两端，让横屏窄中栏的进度条铺满整宽。
  final bool timesBelow;
  final double horizontalInset;

  const _PlayerProgress({
    required this.duration,
    required this.seeking,
    required this.seekPreview,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onSeekEnd,
    required this.onSeekCancel,
    this.pinTimesToEnds = false,
    this.timesBelow = false,
    this.horizontalInset = 16,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final position = ref.watch(playerPositionProvider);
    // 时长未知（接口没给 duration、引擎还没回报）时，不能拿 1ms 兜底：
    // position / 1ms 会被 clamp 成 1.0，进度条就永远满格不动。这里把
    // 「没有时长」当成 0 比例，等时长落地后再恢复正常滚动。
    final hasDuration = duration > Duration.zero;
    final totalMs = hasDuration ? duration.inMilliseconds.toDouble() : 0.0;

    Duration adjusted(Duration position, int deltaSeconds) {
      final milliseconds = (position.inMilliseconds + deltaSeconds * 1000)
          .clamp(0, duration.inMilliseconds);
      return Duration(milliseconds: milliseconds);
    }

    // 10Hz 进度更新只重绘进度条自身，避免波及整页（封面/阴影/遮罩）。
    // 时间保持在粗进度条两侧对齐，中间 16→20px 粗胶囊条 + 44px 触控热区兼顾紧凑布局与手机拇指手感。
    final baseTimeStyle = TextStyle(
      color: AppColors.mutedText(context),
      fontSize: 13,
      height: 1.0,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final activeTimeStyle = baseTimeStyle.copyWith(
      color: AppColors.onScaffold(context),
      fontWeight: FontWeight.w600,
    );

    return RepaintBoundary(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          horizontalInset,
          0,
          horizontalInset,
          timesBelow ? 0 : 6,
        ),
        child: ValueListenableBuilder<double>(
          valueListenable: seekPreview,
          builder: (context, preview, _) {
            final effectivePos = seeking && hasDuration
                ? Duration(milliseconds: (preview * totalMs).round())
                : position;
            final ratio = hasDuration
                ? (effectivePos.inMilliseconds / totalMs).clamp(0.0, 1.0)
                : 0.0;
            Widget buildTrack({required double height}) => LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                // 轻点与拖动共用一条路径：按下即开始 scrub、抬起即提交。
                //
                // 这里必须用「按下就抢赢竞技场」的识别器。进度条嵌在
                // 播放器的横向 PageView 里，两边都是
                // HorizontalDragGestureRecognizer；用普通 GestureDetector
                // 时谁先判定胜利不确定，PageView 常在中途把后续事件抢
                // 走，拇指就变成走两下停一下、只能「一段一段」地拖。
                double ratioAt(Offset local) =>
                    width <= 0 ? 0.0 : (local.dx / width).clamp(0.0, 1.0);
                final interactiveTrack = RawGestureDetector(
                  behavior: HitTestBehavior.opaque,
                  gestures: <Type, GestureRecognizerFactory>{
                    _ScrubDragRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                          _ScrubDragRecognizer
                        >(
                          () => _ScrubDragRecognizer(debugOwner: this),
                          (recognizer) => recognizer
                            // 起点取按下那一帧：拇指一落下就落到指尖
                            // 下面，而不是等滑过 slop 才跳过去。
                            ..dragStartBehavior = DragStartBehavior.down
                            ..onStart = ((d) {
                              if (!hasDuration) return;
                              HapticFeedback.selectionClick();
                              onDragStart(ratioAt(d.localPosition));
                            })
                            ..onUpdate = ((d) {
                              if (!hasDuration) return;
                              onDragUpdate(ratioAt(d.localPosition));
                            })
                            ..onEnd = ((_) {
                              // 时长未知时没有可跳的目标，直接取消这次
                              // scrub（如果已经冻结了进度），别让 0ms
                              // 的 seek 把播放器打到开头。
                              if (!hasDuration) {
                                if (seeking) onSeekCancel();
                                return;
                              }
                              onSeekEnd(
                                Duration(milliseconds: totalMs.round()),
                              );
                            })
                            ..onCancel = onSeekCancel,
                        ),
                  },
                  child: SizedBox(
                    height: height,
                    child: Center(
                      child: PlayerProgressBar(
                        ratio: ratio,
                        accentColor: AppColors.accentOf(context),
                        trackColor: AppColors.onScaffold(context).withValues(
                          alpha: AppColors.isDark(context) ? 0.18 : 0.14,
                        ),
                        seeking: seeking,
                        animationDuration: motionDuration(
                          context,
                          MotionDuration.micro,
                        ),
                      ),
                    ),
                  ),
                );
                return Semantics(
                  label: S.of(context).playbackProgress,
                  slider: true,
                  enabled: duration > Duration.zero,
                  value:
                      '${_formatPlayerDuration(effectivePos)} / ${_formatPlayerDuration(duration)}',
                  increasedValue: _formatPlayerDuration(
                    adjusted(effectivePos, 10),
                  ),
                  decreasedValue: _formatPlayerDuration(
                    adjusted(effectivePos, -10),
                  ),
                  onIncrease: duration > Duration.zero
                      ? () => ref.read(seekProvider)(
                          adjusted(effectivePos, 10),
                        )
                      : null,
                  onDecrease: duration > Duration.zero
                      ? () => ref.read(seekProvider)(
                          adjusted(effectivePos, -10),
                        )
                      : null,
                  child: ExcludeSemantics(
                    child: DesktopShellScope.isTvOf(context) && hasDuration
                        ? _TvSteppedSeekTrack(
                            basePosition: effectivePos,
                            duration: duration,
                            onSeek: (target) => ref.read(seekProvider)(target),
                            child: interactiveTrack,
                          )
                        : interactiveTrack,
                  ),
                );
              },
            );

            if (timesBelow) {
              final belowTimeStyle = baseTimeStyle.copyWith(fontSize: 12.5);
              final belowActiveTimeStyle = activeTimeStyle.copyWith(
                fontSize: 12.5,
              );
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  buildTrack(height: 28),
                  const SizedBox(height: 4),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _formatPlayerDuration(effectivePos),
                          textAlign: TextAlign.left,
                          style: seeking
                              ? belowActiveTimeStyle
                              : belowTimeStyle,
                        ),
                        Text(
                          _formatPlayerDuration(duration),
                          textAlign: TextAlign.right,
                          style: belowTimeStyle,
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }

            return LayoutBuilder(
              builder: (context, rowBox) {
                final narrowRow =
                    rowBox.maxWidth.isFinite && rowBox.maxWidth < 260;
                final timeMinWidth = narrowRow ? 34.0 : 42.0;
                final timeGap = narrowRow ? 6.0 : 10.0;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(minWidth: timeMinWidth),
                      child: Text(
                        _formatPlayerDuration(effectivePos),
                        textAlign: TextAlign.right,
                        style: seeking ? activeTimeStyle : baseTimeStyle,
                      ),
                    ),
                    SizedBox(width: timeGap),
                    Expanded(child: buildTrack(height: 44)),
                    SizedBox(width: timeGap),
                    ConstrainedBox(
                      constraints: BoxConstraints(minWidth: timeMinWidth),
                      child: Text(
                        _formatPlayerDuration(duration),
                        textAlign: TextAlign.left,
                        style: baseTimeStyle,
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

/// 正文和飞行层读取同一对图片、同一个切歌进度。切歌途中下拉或回弹时，
/// 不会跳过正在播放的动画，也不会提前显示一张尚未解码的新图。
class _PlayerArtworkScope extends InheritedWidget {
  const _PlayerArtworkScope({required this.image, required super.child});

  final Widget image;

  @override
  bool updateShouldNotify(_PlayerArtworkScope oldWidget) =>
      image != oldWidget.image;
}

class _PlayerArtwork extends StatelessWidget {
  const _PlayerArtwork();

  @override
  Widget build(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PlayerArtworkScope>()!.image;
}

class _FullPlayerArtworkSwitcher extends ConsumerStatefulWidget {
  const _FullPlayerArtworkSwitcher({
    required this.artwork,
    required this.backwards,
    required this.child,
  });

  final String? artwork;
  final bool backwards;
  final Widget child;

  @override
  ConsumerState<_FullPlayerArtworkSwitcher> createState() =>
      _FullPlayerArtworkSwitcherState();
}

class _FullPlayerArtworkSwitcherState
    extends ConsumerState<_FullPlayerArtworkSwitcher>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    value: 1,
  );
  String? _current;
  String? _previous;
  bool _backwards = false;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _current = widget.artwork;
  }

  @override
  void didUpdateWidget(covariant _FullPlayerArtworkSwitcher oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.artwork == oldWidget.artwork) return;
    // A → B → A 时即使 A 仍在显示，也要取消尚在解码的 B。
    final request = ++_request;
    if (widget.artwork != _current) _prepareAndSwitch(request, widget.artwork);
  }

  Future<void> _prepareAndSwitch(int request, String? artwork) async {
    if (artwork != null && artwork.isNotEmpty) {
      // 必须预热「按 1080 解码」那一档：直接预热原始 provider 命中的是
      // 另一个缓存条目，切歌时封面仍会空白一两帧再淡入。
      final provider = ResizeImage.resizeIfNeeded(
        kPlayerArtworkDecodeWidth,
        null,
        ArtworkNetworkImage(artwork),
      );
      await precacheImage(
        provider,
        context,
        onError: (_, __) => artwork = null,
      );
    }
    if (!mounted || _request != request || _current == artwork) return;
    final effect = ref.read(coverTransitionProvider);
    final duration = motionDuration(
      context,
      CoverTransitionView.duration(effect),
    );
    setState(() {
      // 连切时从占画面更多的那张衔接，最多保留两张图。
      if (!_controller.isAnimating || _controller.value >= 0.5) {
        _previous = _current;
      }
      _current = artwork;
      _backwards = widget.backwards;
      if (duration == Duration.zero || _previous == _current) {
        _controller.value = 1;
        _previous = null;
      } else {
        _controller.duration = duration;
        _controller.forward(from: 0).whenComplete(() {
          if (mounted) setState(() => _previous = null);
        });
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effect = ref.watch(coverTransitionProvider);
    final current = PlayerCoverImage(_current);
    return _PlayerArtworkScope(
      image: _controller.isAnimating
          ? CoverTransitionView(
              animation: _controller,
              effect: effect,
              backwards: _backwards,
              previous: PlayerCoverImage(_previous),
              current: current,
            )
          : current,
      child: widget.child,
    );
  }
}

const _portraitPlayerContentInset = 32.0;
// The favorite button's touch target extends past the visible heart.
const _portraitFavoriteTrailingSpace = 12.0;
const _portraitLyricTopGap = 11.0;
const _portraitSpectrumHeight = 34.0;
const _compactSpectrumHeight = 30.0;
// 封面上下留一点边，别顶死在可用区上下缘。
const _portraitArtworkVerticalPadding = 8.0;
// 详情区纵向疏密的两个参考屏高：矮屏收紧、高屏舒展。
const _portraitTightScreenHeight = 640.0;
const _portraitComfortScreenHeight = 900.0;

/// 竖屏封面边长。封面必须是正方形：宽预算（内容区去掉左右留白）与
/// 高预算（可用高度去掉上下留白）取小，宽高都取这个边长。
///
/// 以前是「宽取满、高按预算截断」，矮屏上会把封面压成 375×116 的扁长方形。
double _portraitArtworkSide(
  double availableWidth,
  double availableHeight, {
  double horizontalInset = _portraitPlayerContentInset,
}) {
  final widthBudget = (availableWidth - 2 * horizontalInset).clamp(
    0.0,
    double.infinity,
  );
  final heightBudget = (availableHeight - _portraitArtworkVerticalPadding)
      .clamp(0.0, double.infinity);
  return math.min(widthBudget, heightBudget);
}

/// 竖屏详情区的纵向疏密系数：0 = 最紧（矮屏），1 = 最松（高屏）。
double _portraitDensityFor(double screenHeight) {
  return ((screenHeight - _portraitTightScreenHeight) /
          (_portraitComfortScreenHeight - _portraitTightScreenHeight))
      .clamp(0.0, 1.0);
}

double _densityLerp(double tight, double loose, double density) =>
    tight + (loose - tight) * density;

const kFullPlayerArtworkSwitchDuration = Duration(milliseconds: 380);
const kFullPlayerTrackSwitchDuration = Duration(milliseconds: 400);
const kFullPlayerTrackSwitchReverseDuration = Duration(milliseconds: 280);

bool _isCockpitLandscape(
  BuildContext context, {
  required bool landscape,
  required double screenW,
  required double screenH,
}) {
  if (!landscape || screenH < 300) return false;
  if (isUltraWideCockpitOf(context) ||
      (screenW >= 860 && screenW / screenH >= 2.0)) {
    return true;
  }
  if (DesktopShellScope.isTvOf(context)) return true;
  if (!DesktopShellScope.isDesktopOf(context)) return false;
  if (screenW - MediaQuery.paddingOf(context).horizontal >= 1200) return true;
  // 比较当前窗口与所在屏幕的物理尺寸，避免把桌面布局缩放当成全屏。
  final view = View.of(context);
  final display = view.display.size;
  final window = view.physicalSize;
  return !display.isEmpty &&
      (display.width - window.width).abs() <= 1 &&
      (display.height - window.height).abs() <= 1;
}

const double _kCockpitAppBarHeight = 46.0;

({
  bool narrowCockpit,
  bool largeCockpit,
  double hPad,
  double topPad,
  double bottomPad,
  double innerW,
  double innerH,
  double artSide,
  double metaGap,
  double metaHeight,
})
_cockpitLayoutMetrics(double maxWidth, double maxHeight) {
  final narrowCockpit = maxWidth < 840;
  final largeCockpit = maxWidth >= 1200 && maxHeight >= 540;
  final hPad = largeCockpit ? 28.0 : 20.0;
  final topPad = largeCockpit ? 10.0 : 8.0;
  final bottomPad = largeCockpit ? 18.0 : 12.0;
  final innerW = (maxWidth - hPad * 2).clamp(0.0, maxWidth);
  final innerH = (maxHeight - topPad - bottomPad).clamp(0.0, maxHeight);
  final metaGap = largeCockpit ? 14.0 : (innerH < 270 ? 6.0 : 10.0);
  final metaHeight = largeCockpit ? 62.0 : (innerH < 270 ? 44.0 : 50.0);
  final coverHeightBudget = (innerH - metaGap - metaHeight).clamp(0.0, innerH);
  final widthCap = innerW * (largeCockpit ? 0.33 : 0.31);
  final heightCap =
      coverHeightBudget * (narrowCockpit ? 0.96 : (largeCockpit ? 0.92 : 0.96));
  final artMin = narrowCockpit
      ? (coverHeightBudget < 190 ? 112.0 : 144.0)
      : (largeCockpit ? 260.0 : 164.0);
  final artSide = (heightCap < widthCap ? heightCap : widthCap).clamp(
    artMin,
    largeCockpit ? 440.0 : 340.0,
  );
  return (
    narrowCockpit: narrowCockpit,
    largeCockpit: largeCockpit,
    hPad: hPad,
    topPad: topPad,
    bottomPad: bottomPad,
    innerW: innerW,
    innerH: innerH,
    artSide: artSide,
    metaGap: metaGap,
    metaHeight: metaHeight,
  );
}

@visibleForTesting
Rect fullArtworkRectForTesting(
  BuildContext context, {
  required double screenW,
  required double screenH,
}) => _fullArtworkRect(context, screenW: screenW, screenH: screenH);

double _playerLandscapeTopInset(BuildContext context) {
  if (DesktopShellScope.isDesktopOf(context)) {
    // 全屏播放器占用整个内容区，给原生窗口控制按钮留出空间。
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS ? 30.0 : 8.0;
  }
  return landscapeFramelessTopInset(context);
}

Rect _fullArtworkRect(
  BuildContext context, {
  required double screenW,
  required double screenH,
}) {
  final media = MediaQuery.of(context);
  final landscapeFrame = screenW > screenH;
  final safeTop = landscapeFrame
      ? math.max(media.padding.top, _playerLandscapeTopInset(context))
      : media.padding.top;
  final safeBottom = landscapeFrame
      ? math.max(media.padding.bottom, screenH >= 540 ? 16.0 : 4.0)
      : media.padding.bottom;
  const appBarHeight = 52.0;
  const topGap = 12.0;
  const infoHeight = 128.0;
  const controlsHeight = 170.0;
  // 桌面全屏、宽窗口、TV 及超宽车机走「左封面 + 中播控 + 右歌词」三分区座舱；
  // 其余平板/桌面横屏（>=780×460）走 Studio 左播控+右歌词双栏；
  // 手机矮横屏走左封面 6 : 右播控 5。
  if (screenW > screenH) {
    final safeLeft = media.padding.left;
    final usableW = (screenW - media.padding.horizontal).clamp(0.0, screenW);
    if (_isCockpitLandscape(
      context,
      landscape: true,
      screenW: screenW,
      screenH: screenH,
    )) {
      final outerH = (screenH - safeTop - safeBottom - _kCockpitAppBarHeight)
          .clamp(0.0, screenH);
      final m = _cockpitLayoutMetrics(usableW, outerH);
      final totalLeftH = m.artSide + m.metaGap + m.metaHeight;
      return Rect.fromLTWH(
        safeLeft + m.hPad,
        safeTop +
            _kCockpitAppBarHeight +
            m.topPad +
            (m.innerH - totalLeftH) / 2,
        m.artSide,
        m.artSide,
      );
    }
    final bodyH = (screenH - safeTop - safeBottom - 54.0).clamp(0.0, screenH);
    if (screenW >= 780 && screenH >= 460) {
      final studioPad = screenW < 960 ? 18.0 : 28.0;
      final innerW = (usableW - studioPad * 3).clamp(0.0, usableW);
      final leftColW = innerW * 5 / 11;
      final deckW = leftColW > 450.0 ? 450.0 : leftColW;
      final side = (deckW * 0.72 < bodyH * 0.44 ? deckW * 0.72 : bodyH * 0.44)
          .clamp(176.0, 320.0);
      final colOriginX = safeLeft + studioPad + (leftColW - side) / 2;
      final approxDeckH = side + 216.0;
      final topOffset = ((bodyH - approxDeckH) / 2).clamp(8.0, bodyH);
      return Rect.fromLTWH(colOriginX, safeTop + 54.0 + topOffset, side, side);
    }
    final narrowCompact = screenW < 640;
    final columnW = usableW * (narrowCompact ? 5 / 11 : 6 / 11);
    final widthBudget = columnW - 20;
    final heightBudget = bodyH - 20;
    final budget = widthBudget < heightBudget ? widthBudget : heightBudget;
    final box = budget > 0 ? budget * 0.9 : 0.0;
    return Rect.fromLTWH(
      safeLeft + (columnW - box) / 2,
      safeTop + 54.0 + (bodyH - box) / 2,
      box,
      box,
    );
  }
  final available =
      screenH -
      safeTop -
      safeBottom -
      appBarHeight -
      topGap -
      infoHeight -
      controlsHeight;
  final contentWidth = screenW - media.padding.horizontal;
  // 封面是正方形：宽高都取「宽预算 / 高预算」里的小者，和真实布局
  // [_buildArtwork] 用的是同一个函数，morph 覆盖层才不会和正文错位。
  final side = _portraitArtworkSide(contentWidth, available);
  final left = media.padding.left + (contentWidth - side) / 2;
  final top = safeTop + appBarHeight + topGap + ((available - side) / 2);
  return Rect.fromLTWH(
    left,
    top.clamp(safeTop + appBarHeight, screenH),
    side,
    side,
  );
}

Rect _miniPlayButtonRect(
  KoyzeMiniBarMetrics miniBar,
  List<MiniControl> buttons,
) {
  final miniRect = miniBar.barRect;
  final extent = miniControlExtent(
    miniRect.width,
    miniBar.floating,
    buttons.length,
    compactFloating: miniBar.compactFloating,
  );
  final size = math.min(extent, miniBar.playSize);
  final fromRight =
      buttons.length - buttons.indexOf(MiniControl.playPause) - 0.5;
  return Rect.fromCenter(
    center: Offset(
      miniRect.right - kMiniBarPaddingRight - extent * fromRight,
      miniRect.center.dy,
    ),
    width: size,
    height: size,
  );
}

/// 迷你栏"歌词行"区域：歌词页退出动效整页对称收成这个长条落位。
/// 起点在封面右侧，到右侧控件区之前，纵向落在标题/歌词那一行的下半部。
Rect _miniLyricRowRect(KoyzeMiniBarMetrics miniBar, int count) {
  final miniRect = miniBar.barRect;
  final cover = miniBar.artworkSize;
  const gap = 12.0;
  final left = miniBar.paddingLeft + cover + gap;
  final controls =
      miniControlExtent(
        miniRect.width,
        miniBar.floating,
        count,
        compactFloating: miniBar.compactFloating,
      ) *
      count;
  final width = miniRect.width - left - kMiniBarPaddingRight - controls - 8;
  return Rect.fromLTWH(
    miniRect.left + left,
    miniRect.center.dy + 2,
    width.clamp(0.0, miniRect.width),
    14,
  );
}

Rect _fullControlsPlayButtonRect(
  BuildContext context, {
  required double screenW,
  required double screenH,
}) {
  final media = MediaQuery.of(context);
  final landscapeFrame = screenW > screenH;
  final safeTop = landscapeFrame
      ? math.max(media.padding.top, _playerLandscapeTopInset(context))
      : media.padding.top;
  final safeBottom = landscapeFrame
      ? math.max(media.padding.bottom, screenH >= 540 ? 16.0 : 4.0)
      : media.padding.bottom;
  const infoHeight = 128.0;
  const controlsTopPadding = 16.0;
  const controlsButton = 64.0;
  const controlsBottomContent = 30.0;
  final artwork = _fullArtworkRect(context, screenW: screenW, screenH: screenH);
  final centerY =
      artwork.bottom + infoHeight + controlsTopPadding + controlsButton / 2;
  return Rect.fromCenter(
    center: Offset(screenW / 2, centerY.clamp(safeTop, screenH - safeBottom)),
    width: controlsButton,
    height: controlsButton,
  ).translate(0, -controlsBottomContent / 2);
}

Rect _fullLyricPlayButtonRect(
  BuildContext context, {
  required double screenW,
  required double screenH,
}) {
  final safeBottom = MediaQuery.of(context).padding.bottom;
  const button = 64.0;
  const horizontalPaddingRight = 20.0;
  // 与封面页控件行 bottom padding 16、音质行 14+18+4、底 spacer 12 对齐。
  const playRowBottomPadding = 16.0;
  const dismissSlotHeight = 48.0;
  final right = screenW - horizontalPaddingRight;
  final bottom =
      screenH - safeBottom - dismissSlotHeight - playRowBottomPadding;
  return Rect.fromLTWH(right - button, bottom - button, button, button);
}

/// 快照准备期间，实时画面也要遵守同一条窗口轮廓。
class _PlayerWindowClipper extends CustomClipper<RRect> {
  const _PlayerWindowClipper(this.frame);

  final RRect frame;

  @override
  RRect getClip(Size size) => frame;

  @override
  bool shouldReclip(_PlayerWindowClipper oldClipper) =>
      frame != oldClipper.frame;
}

class _RouteArtworkMorphOverlay extends StatelessWidget {
  const _RouteArtworkMorphOverlay({
    super.key,
    required this.rect,
    required this.progress,
    required this.floatingMini,
  });

  final Rect rect;
  final double progress;
  final bool floatingMini;

  @override
  Widget build(BuildContext context) {
    // 打开完成（progress 满 1）让位正文封面；任何未满状态全程可见
    // （封面跟随进度完整归位），切歌词页时正文封面已在位、无快照。
    if (progress <= 0 || progress >= 1.0) {
      return const SizedBox.shrink();
    }
    return Positioned.fromRect(
      rect: rect,
      child: IgnorePointer(
        child: PlayerCoverFrame(
          progress: progress,
          floatingMini: floatingMini,
          child: const _PlayerArtwork(),
        ),
      ),
    );
  }
}

class _RoutePlayButtonMorphOverlay extends StatelessWidget {
  const _RoutePlayButtonMorphOverlay({
    required this.rect,
    required this.progress,
    required this.closing,
    required this.isPlaying,
  });

  final Rect rect;
  final double progress;
  final bool closing;
  final bool isPlaying;

  @override
  Widget build(BuildContext context) {
    // 打开完成（progress 满 1）让位正文按钮；未满全程可见：
    // 歌词页关闭时按钮必须先不动、等动效快结束才飞回迷你栏
    // （延迟由 btnMorphT 控制）。
    if (progress <= 0 || progress >= 1.0) {
      return const SizedBox.shrink();
    }
    final morphT = MotionCurve.iosSpring.transform(progress);
    final iconSize = lerpDouble(22, 34, morphT)!;
    final shadowT = ((progress - 0.18) / 0.82).clamp(0.0, 1.0);
    return Positioned.fromRect(
      rect: rect,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: AppColors.accentOf(
                  context,
                ).withAlpha((72 * shadowT).round()),
                blurRadius: 22 * shadowT,
                spreadRadius: 2 * shadowT,
              ),
            ],
          ),
          child: PlayPulseButton(
            isPlaying: isPlaying,
            // 必须按"启用"视觉渲染（绿色），否则歌词页关闭时按钮
            // 会从绿色变成灰色再变回绿色；IgnorePointer 已拦截交互。
            onPressed: () {},
            enabled: true,
            size: rect.width,
            iconSize: iconSize,
            mini: rect.width <= 42,
          ),
        ),
      ),
    );
  }
}

class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen({super.key, this.openLyrics = false});

  final bool openLyrics;

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen>
    with TickerProviderStateMixin {
  late final _flightPortal = OverlayPortalController()..show();
  late PageController _pageController;
  int _currentPage = 0;
  Object? _previousRequest;
  bool _coverBackwards = false;
  late bool _seeking;

  /// 手指按住期间的预览比例（0..1）。
  ///
  /// 以前这里是 State 字段 + setState：拖动每一帧都重建整个播放页（封面、
  /// 虚化背景、歌词树、频谱），一帧排不下就掉到十几帧，拇指看起来是「一跳
  /// 一跳」地走在手指后面。改成 ValueNotifier，只有进度条那一行跟着重建。
  final ValueNotifier<double> _seekPreview = ValueNotifier<double>(0);
  bool _wasPlayingBeforeSeek = false;
  late final ScrubSession _scrubSession;
  ScrubOperation? _dragOperation;
  double _dragOffset = 0;
  bool _draggingDown = false;
  // 收拢动画进行中：内容保持隐藏态，回弹时恢复。
  bool _collapsing = false;

  // morph 覆盖层必须与真实布局几何一致，否则展开/收起终点位置会跳变。
  final GlobalKey _artworkKey = GlobalKey();
  final GlobalKey _controlsPlayKey = GlobalKey();
  final GlobalKey _lyricPlayKey = GlobalKey();
  final GlobalKey _morphStackKey = GlobalKey();
  Rect? _artworkRect;
  Rect? _miniArtworkRestRect;
  Size? _miniArtworkRestScreenSize;
  Rect? _controlsPlayRect;
  Rect? _lyricPlayRect;

  // 转场快照：整页在 RepaintBoundary 里只画一次，进出场期间缩放的是
  // 位图而不是逐帧重建 PageView / 虚化背景 / 歌词树。正文节点保持挂载，
  // 这样拖拽手势、PageView 页码和播放状态都不会因换层而丢失。
  final GlobalKey _routeSnapshotKey = GlobalKey();
  ui.Image? _routeSnapshot;
  Size? _routeSnapshotSize;
  bool _snapshotReady = false;
  bool _snapshotCaptureFailed = false;
  bool _capturingSnapshot = false;
  int _captureAttempts = 0;
  final ValueNotifier<double> _staggerProgress = ValueNotifier<double>(1);
  Widget? _cachedBody;
  Object? _cachedBodySignature;

  // 拖拽关闭：手指阶段直接写 playerRouteProgress，松手后用确定性的
  // 单个 controller 从当前位置继续。避免物理弹簧 overshoot / cancel 后
  // 视觉被 clamp 住，看起来像松手后没有动效甚至卡死。
  late final AnimationController _settleController = AnimationController(
    vsync: this,
  )..addListener(_publishSettledProgress);
  double _settleFrom = 1;
  double _settleTo = 1;
  Curve _settleCurve = MotionCurve.easeOut;
  VoidCallback? _settleComplete;

  /// 横竖屏布局模式切换时的柔和落位动画（单挂载，避免 PageView 共享 controller 冲突）。
  late final AnimationController _layoutModeController = AnimationController(
    vsync: this,
    value: 1.0,
    duration: const Duration(milliseconds: 220),
  );
  String? _lastStageKey;

  double _dragDistance = 0;

  /// 平板/桌面横屏 Studio 双栏的右侧舞台页签：0 = 实时歌词，1 = 待播队列。
  int _studioRightTab = 0;

  @override
  void initState() {
    super.initState();
    _currentPage = widget.openLyrics ? 1 : 0;
    setPlayerFlightArtworkActive(_currentPage == 0);
    _pageController = PageController(initialPage: _currentPage);
    _scrubSession = ScrubSession(
      begin: ref.read(beginScrubProvider),
      finish: ref.read(finishScrubProvider),
      cancel: ref.read(cancelScrubProvider),
    );
    _seeking = false;
    playerRouteProgress.addListener(_syncStaggerProgress);
    // 已展开时才挂载（例如从迷你栏二次进入）也直接给终态。
    _syncStaggerProgress();
    // 首帧（很可能是 Hero 测量的 offstage 帧）拿不到 layer，下面会重试到
    // 真正绘出来为止；抓不到就退回实时正文，不会把页面留白。
    WidgetsBinding.instance.addPostFrameCallback((_) => _requestSnapshot());
  }

  @override
  void reassemble() {
    super.reassemble();
    _cachedBody = null;
    _cachedBodySignature = null;
  }

  /// 交错淡入的进度：打开阶段固定终态，只有关闭时跟着收拢进度走。
  ///
  /// 以前抓到快照后无条件跟随路由进度。抓图总要晚一两帧，那时正文已经
  /// 全亮铺开了，把 [_staggerProgress] 从 1 改成 0.1 会让标题、歌名、控件
  /// 瞬间消失再重新淡入一次——叠加位图接管，观感就是「打开动画播了两遍」。
  void _syncStaggerProgress() {
    if (!mounted) return;
    final progress = playerRouteProgress.value.clamp(0.0, 1.0);
    final closing =
        progress < 1 &&
        (playerRouteDismissLocked ||
            _draggingDown ||
            _collapsing ||
            _settleController.isAnimating ||
            edgeDragActive);
    _staggerProgress.value = closing ? progress : 1.0;
  }

  void _requestSnapshot() {
    if (!mounted || _capturingSnapshot || _snapshotReady) return;
    if (_captureAttempts >= 20) {
      if (!_snapshotCaptureFailed) {
        setState(() => _snapshotCaptureFailed = true);
      }
      return;
    }
    _captureAttempts++;
    WidgetsBinding.instance.addPostFrameCallback((_) => _captureSnapshot());
    // addPostFrameCallback 不会自己请求帧；没有动画在跑时必须补一刀，
    // 否则重试会一直挂在队列里（页面静止时尤其明显）。
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _captureSnapshot() async {
    if (!mounted || _capturingSnapshot || _snapshotReady) return;
    // 路由已完全展开后抓到的整页快照含有正文大封面，随后收起时会和
    // 独立飞行封面叠在一起。只从封面已隐藏的转场阶段抓取快照。
    if (playerRouteProgress.value >= 1) {
      setState(() => _snapshotCaptureFailed = true);
      return;
    }
    final boundary =
        _routeSnapshotKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    // toImage 要求这一帧已经把 boundary 画完。首帧常是 Hero 测量的
    // offstage 帧，或正文里还有淡入动画在跑，等下一帧干净了再抓。
    if (boundary == null || !boundary.attached || boundary.size.isEmpty) {
      _requestSnapshot();
      return;
    }
    _capturingSnapshot = true;
    try {
      // 这张位图只在 220ms 的 morph 里被缩放显示，最终宽度也就是卡片的
      // 尺寸，不值得按屏幕分辨率去抓：1.5x 封顶，像素数比 2x 少掉将近一半，
      // 回读时间也随之缩短。鸿蒙上的回读本来就更慢，正好把接管点推回转场
      // 前半段（见 [_snapshotTakeoverWindow]）。
      final pixelRatio = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 1.5);
      final image = await boundary.toImage(pixelRatio: pixelRatio);
      if (!mounted) {
        image.dispose();
        return;
      }
      // 回读期间动画一直在跑。如果已经到达全屏才回来，就丢弃这张图：
      // 回读期间正文封面可能已经显现，不能让它混进收起时使用的快照。
      // 关闭改走实时正文与飞行封面交接。
      // 落在接管窗口之外也不切换位图，避免把内容压暗回起点再演一遍。
      final progress = playerRouteProgress.value;
      if (progress >= 1) {
        image.dispose();
        if (!_snapshotCaptureFailed) {
          setState(() => _snapshotCaptureFailed = true);
        }
        return;
      }
      if (progress > _snapshotTakeoverWindow &&
          progress < _snapshotTakeoverCeiling &&
          !_snapshotReady) {
        image.dispose();
        setState(() => _snapshotCaptureFailed = true);
        return;
      }
      setState(() {
        _routeSnapshot = image;
        _routeSnapshotSize = boundary.size;
        _snapshotReady = true;
      });
      _syncStaggerProgress();
    } catch (_) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _requestSnapshot());
      WidgetsBinding.instance.scheduleFrame();
    } finally {
      _capturingSnapshot = false;
    }
  }

  void _publishSettledProgress() {
    final t = _settleCurve.transform(_settleController.value);
    playerRouteProgress.value = (_settleFrom + (_settleTo - _settleFrom) * t)
        .clamp(0.0, 1.0);
  }

  void _settleRouteProgress({
    required double target,
    required Duration duration,
    required Curve curve,
    VoidCallback? onComplete,
  }) {
    _settleController.stop();
    _settleFrom = playerRouteProgress.value.clamp(0.0, 1.0);
    _settleTo = target.clamp(0.0, 1.0);
    _settleCurve = curve;
    _settleComplete = onComplete;
    if ((_settleFrom - _settleTo).abs() < 0.001) {
      playerRouteProgress.value = _settleTo;
      _settleComplete?.call();
      _settleComplete = null;
      return;
    }
    _settleController.duration = motionDuration(context, duration);
    _settleController
        .forward(from: 0)
        .orCancel
        .then((_) {
          playerRouteProgress.value = _settleTo;
          final complete = _settleComplete;
          _settleComplete = null;
          complete?.call();
        })
        .catchError((_) {
          _settleComplete = null;
        });
  }

  void _recordMorphTargets() {
    // 收拢/拖拽/回弹进行中冻结 morph 目标几何：此时 sheet 收缩会把
    // body 底部内容（歌词页按钮/控件）推出屏幕下缘，实测坐标随之下移，
    // overlay 若跟随就会"先跑到屏幕外、回弹再回来"。冻结在稳定态
    // （全屏展开）记录的位置，overlay 始终指向按钮的真实原位。
    final unstable =
        _draggingDown ||
        _collapsing ||
        _settleController.isAnimating ||
        edgeDragActive;
    if (unstable) return;
    // 封面矩形只在「封面页当前可见」时记录。
    //
    // 封面挂在 PageView 的第一页上：切到歌词页之后，这一页被 PageView
    // 平移到屏幕左侧（x ≈ -屏宽），它的 global 坐标跟着变负。若此刻记账，
    // 关闭时飞行封面就以那个负 left 为终点——松手一拖，封面直接飞到屏幕
    // 左边之外。首次下滑最容易撞上：打开时如果是歌词入口，或中途滑过页，
    // 记录往往就发生在封面页已经偏出的那一帧。
    if (_currentPage == 0) {
      final rect = _rectOf(_artworkKey);
      if (_isSaneArtworkRect(rect)) _artworkRect = rect;
    }
    _controlsPlayRect = _rectOf(_controlsPlayKey);
    _lyricPlayRect = _rectOf(_lyricPlayKey);
  }

  /// 记录到的封面矩形是否可信：必须在屏内、且是正方形。
  ///
  /// PageView 的过渡帧、分屏 resize 中途都可能给出偏移过的坐标。宁可退回
  /// [_fullArtworkRect] 的估算值（它和真实布局用同一个 [_portraitArtworkSide]），
  /// 也不能拿一个屏幕外的矩形当转场终点。
  bool _isSaneArtworkRect(Rect? rect) {
    if (rect == null || rect.isEmpty) return false;
    if ((rect.width - rect.height).abs() > 1.0) return false;
    final size = MediaQuery.sizeOf(context);
    if (rect.left < -1 || rect.top < -1) return false;
    if (rect.right > size.width + 1 || rect.bottom > size.height + 1) {
      return false;
    }
    return true;
  }

  Rect? _rectOf(GlobalKey key) {
    final context = key.currentContext;
    if (context == null || !context.mounted) return null;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return null;
    final stackContext = _morphStackKey.currentContext;
    final stackBox = stackContext?.findRenderObject() as RenderBox?;
    if (stackBox == null || !stackBox.hasSize || !stackBox.attached) {
      return null;
    }
    final globalOrigin = box.localToGlobal(Offset.zero);
    return stackBox.globalToLocal(globalOrigin) & box.size;
  }

  static Rect _scaleRectAround(
    Rect rect, {
    required Offset center,
    required double scale,
  }) {
    if ((scale - 1.0).abs() < 0.0001) return rect;
    return Rect.fromLTRB(
      center.dx + (rect.left - center.dx) * scale,
      center.dy + (rect.top - center.dy) * scale,
      center.dx + (rect.right - center.dx) * scale,
      center.dy + (rect.bottom - center.dy) * scale,
    );
  }

  /// 读取真实迷你栏小封面在未缩放静息态（scale = 1.0）下的精确坐标，
  /// 并换算到底层当前缩放倍率下的实时槽位，确保大封面收尾落点与迷你栏小封面
  /// 逐像素严丝合缝，不因公式误差或底层 0.94→1.00 缩放产生末段错位顿挫。
  Rect _resolveMiniArtworkRect(
    Rect fallback, {
    required double screenW,
    required double screenH,
  }) {
    final currentScreenSize = Size(screenW, screenH);
    if (_miniArtworkRestScreenSize != currentScreenSize) {
      _miniArtworkRestRect = null;
      _miniArtworkRestScreenSize = currentScreenSize;
    }
    final center = Offset(screenW / 2, screenH / 2);
    final keyContext = miniPlayerCoverKey.currentContext;
    final stackContext = _morphStackKey.currentContext;
    if (keyContext != null &&
        keyContext.mounted &&
        (!kDebugMode || (keyContext as Element).debugIsActive) &&
        stackContext != null &&
        stackContext.mounted) {
      final box = keyContext.findRenderObject() as RenderBox?;
      final stackBox = stackContext.findRenderObject() as RenderBox?;
      if (box != null &&
          box.hasSize &&
          box.attached &&
          box.size.width > 0 &&
          stackBox != null &&
          stackBox.hasSize &&
          stackBox.attached) {
        final topLeft = stackBox.globalToLocal(box.localToGlobal(Offset.zero));
        final bottomRight = stackBox.globalToLocal(
          box.localToGlobal(box.size.bottomRight(Offset.zero)),
        );
        final measured = Rect.fromPoints(topLeft, bottomRight);
        final appliedScale = measured.width / box.size.width;
        if (appliedScale >= 0.85 && appliedScale <= 1.15) {
          final unscaled = (appliedScale - 1.0).abs() > 0.0005
              ? _scaleRectAround(
                  measured,
                  center: center,
                  scale: 1.0 / appliedScale,
                )
              : measured;
          if (_isSaneArtworkRect(unscaled) &&
              unscaled.width >= 32 &&
              unscaled.width <= 120) {
            _miniArtworkRestRect = unscaled;
          }
        }
      }
    }
    return _miniArtworkRestRect != null &&
            _isSaneArtworkRect(_miniArtworkRestRect)
        ? _miniArtworkRestRect!
        : fallback;
  }

  void _completeDragDismiss() {
    // onVerticalDragCancel 会先清掉 _draggingDown，再启动关闭 settle；
    // 完成回调仍然必须弹出透明播放器路由，否则 barrier 会继续挡住主壳。
    if (!mounted || playerRouteDismissLocked) return;
    _finishDismiss();
  }

  void _finishDismiss() {
    if (!mounted) return;
    _draggingDown = false;
    _collapsing = false;
    playerRouteDismissLocked = true;
    Navigator.of(context).maybePop();
  }

  /// 点击收起：与下滑松手完全相同的 settle 路径（220ms easeOutCubic +
  /// 锁定后瞬时 pop），保证按钮退出与手势退出观感一致。
  void _dismissPlayer() {
    if (playerRouteDismissLocked || !mounted) return;
    _settleController.stop();
    setState(() {
      _draggingDown = false;
      _collapsing = true;
    });
    _settleRouteProgress(
      target: 0,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      onComplete: _finishDismiss,
    );
  }

  void _cancelActiveScrub() {
    _seekGestureActive = false;
    final operation = _dragOperation;
    _dragOperation = null;
    final cancelledCurrent = operation != null
        ? _scrubSession.cancel(operation)
        : false;
    if (cancelledCurrent) _seeking = false;
  }

  @override
  void dispose() {
    _dragOperation = null;
    playerRouteProgress.removeListener(_syncStaggerProgress);
    setPlayerFlightArtworkActive(true);
    _staggerProgress.dispose();
    _seekPreview.dispose();
    _routeSnapshot?.dispose();
    _scrubSession.dispose();
    _pageController.dispose();
    _layoutModeController.dispose();
    _settleController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 收尾已锁定且进度归零（飞行封面已交棒给迷你栏、路由正等下一帧摘除）：
    // 立即短路返回空节点，避免侧栏恢复宽度时触发整页正文重建与 GPU 抓图回读造成末帧顿挫。
    if (playerRouteDismissLocked && playerRouteProgress.value <= 0.0001) {
      return const SizedBox.shrink();
    }
    final playerService = ref.watch(playerServiceProvider);

    // 切歌时强制退出 seek 状态。一次 seek 事务属于某一首歌，跨曲目没有
    // 意义；而位置冻结一旦因为异常路径没解开，新曲目的进度就完全不刷新
    // （表现是「切歌也不好使」）。这里做最后一道兜底。
    ref.listen(currentMusicProvider, (previous, next) {
      if (previous?.identityKey == next?.identityKey) return;
      _coverBackwards = _previousRequest != null;
      _previousRequest = null;
      if (_seeking || _dragOperation != null) {
        _cancelActiveScrub();
        if (mounted) setState(() => _seeking = false);
      }
      // 封面/歌名都变了，旧快照必须重抓；抓到之前继续用实时正文。
      // 这里不 setState：切歌本身就会触发一次 build，抓完再统一刷新。
      _routeSnapshot?.dispose();
      _routeSnapshot = null;
      _routeSnapshotSize = null;
      _snapshotReady = false;
      _snapshotCaptureFailed = false;
      _captureAttempts = 0;
      _requestSnapshot();
    });

    final currentMusic = ref.watch(currentMusicProvider);
    // 窄 watch：只订阅 playing 变化，避免 playbackState 其它字段
    // （position/buffered 等高频更新）触发整页重建。
    final isPlaying = ref.watch(
      playbackStateProvider.select((s) => s.value?.playing ?? false),
    );
    final playMode = ref.watch(playModeProvider);
    final miniButtons = ref.watch(miniPlayerSettingsProvider).controls;

    if (currentMusic == null) {
      return CupertinoPageScaffold(
        backgroundColor: AppColors.scaffold(context),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              KoyzeIcon(
                CupertinoIcons.music_note,
                size: 64,
                color: AppColors.mutedText(context),
              ),
              const SizedBox(height: 16),
              Text(
                S.of(context).nothingPlaying,
                style: TextStyle(color: AppColors.mutedText(context)),
              ),
            ],
          ),
        ),
      );
    }

    final artwork = ref.watch(playerArtworkUrlProvider);
    final duration = ref.watch(durationProvider).value ?? currentMusic.duration;
    // 这几项在正文构建时被直接读取；缓存正文必须把它们计入签名，
    // 否则频谱开关/音质变化不会刷新正文。
    final mediaForQuality = ref.watch(
      currentMediaItemProvider.select((state) {
        final item = state.value;
        final extras = item?.extras;
        if (extras == null) return item?.id;
        final meta = extras['meta'];
        return (
          item?.id,
          extras['resolvedPlatform']?.toString(),
          extras['platform']?.toString(),
          extras['local'] == true,
          extras['source']?.toString(),
          extras['requestedQuality']?.toString(),
          extras['actualQuality']?.toString(),
          extras['localActualQuality']?.toString(),
          meta is Map ? meta['localActualQuality']?.toString() : null,
          extras['remoteUrl']?.toString(),
          extras['url']?.toString(),
        );
      }),
    );
    final spectrumForBody = ref.watch(playerSpectrumProvider);
    final spectrumSupported = ref.watch(playerSpectrumSupportedProvider);
    final resolvingPlayback = ref.watch(
      playbackStateProvider.select((state) {
        final processing = state.value?.processingState;
        return processing == AudioProcessingState.loading ||
            processing == AudioProcessingState.buffering;
      }),
    );

    final screenSize = MediaQuery.sizeOf(context);
    final screenH = screenSize.height;
    final screenW = screenSize.width;
    // 旋屏/分屏后旧快照尺寸对不上，先退回实时正文再重抓；关闭收拢期间不再重建或回读快照。
    final closingNow =
        playerRouteDismissLocked ||
        _collapsing ||
        _draggingDown ||
        _settleController.isAnimating;
    if (!closingNow &&
        _snapshotReady &&
        _routeSnapshotSize != Size(screenW, screenH) &&
        !_capturingSnapshot) {
      _routeSnapshot?.dispose();
      _routeSnapshot = null;
      _routeSnapshotSize = null;
      _snapshotReady = false;
      _snapshotCaptureFailed = false;
      _captureAttempts = 0;
      _requestSnapshot();
    }
    final forceLandscape = ref.watch(landscapeShellProvider);
    final landscape = forceLandscape || screenW > screenH;
    final usesSideNavigation = shouldUseSideNavigation(
      size: Size(screenW, screenH),
      orientation: MediaQuery.orientationOf(context),
      platform: defaultTargetPlatform,
      isWeb: kIsWeb,
      forceLandscape: forceLandscape,
    );
    final railScope = SideRailTransitionScope.maybeOf(context);
    final miniPaneOffset =
        (railScope != null && railScope.active && railScope.fullRailWidth > 0)
        ? railScope.fullRailWidth
        : 0.0;
    final desktopWindow = DesktopShellScope.isDesktopOf(context) &&
        !DesktopShellScope.isTvOf(context);
    // 桌面浮窗跨过右侧歌词抽屉，左右留白相对面板计算。
    final miniBar = desktopWindow
        ? KoyzeMiniBarMetrics(
            screen: Size(screenW - miniPaneOffset - kDesktopFrameGap, screenH),
            paneLeftOffset: miniPaneOffset,
            bottomInset: kDesktopFrameGap,
          )
        : KoyzeMiniBarMetrics.of(
            context,
            floating: usesSideNavigation,
            paneLeftOffset: miniPaneOffset,
          );
    final miniRect = miniBar.barRect;
    final miniArtworkRect = miniBar.artworkRect;
    final dismissThreshold = screenH * 0.4; // 超过 2/5 关闭
    _dragDistance = screenH * 0.42; // 拖动跟手 morph 的满程距离

    // 状态栏图标跟随播放器当前明暗主题：深色背景配浅色图标，浅色背景配深色图标，
    // 修正浅色模式下白底白字状态栏不可读的问题。
    final playerContent = ValueListenableBuilder<double>(
      valueListenable: playerRouteProgress,
      builder: (context, progress, _) {
        // 读取真实布局几何（上一帧已布局），morph 覆盖层终点与页面内容
        // 严格一致，展开/收起全程无跳变；未布局（首帧）时回退估算值。
        _recordMorphTargets();
        final fullRect = Offset.zero & Size(screenW, screenH);
        final portraitLyrics = _currentPage == 1 && !landscape;
        final lyricCollapsing =
            portraitLyrics &&
            (progress < 1 ||
                playerRouteDismissLocked ||
                _draggingDown ||
                _collapsing ||
                _settleController.isAnimating ||
                edgeDragActive);
        final closeT = 1 - progress;
        // 歌词页退出转场：锚定到底部迷你播放条（miniRect），整页歌词卡片从全屏
        // 明显缩放并收进迷你栏胶囊中；横屏侧栏模式收向迷你栏歌词行。
        final lyricCollapseRect = usesSideNavigation
            ? _miniLyricRowRect(miniBar, miniButtons.length)
            : miniRect;
        final collapseTarget = lyricCollapsing ? lyricCollapseRect : miniRect;
        // 歌词关闭专用锚点缩回：始终沿全屏矩形收进 mini player，独立于
        // 普通页面的导航预设和历史歌词动画选项。
        final lyricWindow = lyricCollapsing
            ? lyricCollapseWindowFrame(
                style: LyricTransitionStyle.anchorShrink,
                fullRect: fullRect,
                collapseTarget: collapseTarget,
                progress: progress,
              )
            : null;
        final currentRect =
            lyricWindow?.rect ?? Rect.lerp(collapseTarget, fullRect, progress)!;
        // 记录值再校验一次：旋屏/分屏之后旧的屏幕坐标就失效了，此时退回
        // 按当前尺寸估算的矩形，避免封面从屏幕外起飞或落到屏幕外。
        final measuredArtwork = _artworkRect;
        final fullArtworkRect =
            measuredArtwork != null && _isSaneArtworkRect(measuredArtwork)
            ? measuredArtwork
            : _fullArtworkRect(context, screenW: screenW, screenH: screenH);
        final resolvedMiniArtworkRect = _resolveMiniArtworkRect(
          miniArtworkRect,
          screenW: screenW,
          screenH: screenH,
        );
        final artworkMorphRect = Rect.lerp(
          resolvedMiniArtworkRect,
          fullArtworkRect,
          progress,
        )!;
        final miniPlayButtonRect = _miniPlayButtonRect(miniBar, miniButtons);
        final lyricTargetRect =
            _lyricPlayRect ??
            _fullLyricPlayButtonRect(
              context,
              screenW: screenW,
              screenH: screenH,
            );
        final controlsTargetRect =
            _controlsPlayRect ??
            _fullControlsPlayButtonRect(
              context,
              screenW: screenW,
              screenH: screenH,
            );
        // 播放键 morph：打开时从迷你栏按钮起飞到当前页按钮位（控件栏/歌词页），
        // 关闭/拖动时反向**跟手归位**回迷你栏按钮——按钮随滑动进度实时
        // 缩小并移向迷你栏，松手后从当前位置继续，直到被迷你栏接管。
        final playButtonTarget = portraitLyrics
            ? lyricTargetRect
            : controlsTargetRect;
        // 播放按钮不跟随整体进度隐没：保持原位置不动，直到动效进入
        // 最后 35%（progress < 0.35）才开始飞回迷你栏归位，确保肉眼
        // 可见的归位过程。
        final btnMorphT = (progress / 0.35).clamp(0.0, 1.0);
        final playButtonMorphRect = Rect.lerp(
          playButtonTarget,
          miniPlayButtonRect,
          1 - btnMorphT,
        )!;
        // 下滑/收拢/回弹期间（拖动中或 settle 动画进行中）除"飞行封面"外
        // 其它元素随进度线性渐隐：位移 0~10%（progress 1→0.9）内切到
        // 全透明，回弹时同样线性恢复——松手瞬间不会因公式切换而"卡一下"。
        final animating =
            _draggingDown ||
            _collapsing ||
            _settleController.isAnimating ||
            edgeDragActive;
        // overlay（飞行封面/播放按钮）只在"打开已完成"时让位正文；
        // 一旦进入关闭/手势驱动则全程可见（封面/按钮随进度完整归位）。
        // 系统返回直接反转路由，不经过下滑或收起按钮的动画控制器。
        final closing = animating ||
            playerRouteDismissLocked ||
            (desktopWindow &&
                ModalRoute.of(context)?.animation?.status == AnimationStatus.reverse);
        // 仅关闭时：chrome（标题栏、歌名、歌词、进度、按钮、磨砂背景）
        // 从 progress 1 起就快速淡出，到封面还没明显缩小之前已经全透明，
        // 只剩飞行封面继续收进迷你栏。
        //
        // 以前只有最后 5%（1.00→0.95）才淡，封面已经缩成小方块时其它
        // 元素还全亮着，看起来就是「封面在动、其它元素没跟着变透明」。
        // 歌词页收拢另有「整页 shrink 到歌词行」的动效，保留原来的
        // 「最后一刻再砍层」，让歌词内容在收拢过程中一直可见。
        final dismissing = closing && progress < 1;
        // 封面页关闭时 chrome 在前 15% 快速淡出，只留飞行封面；
        // 歌词页关闭时保持整页歌词卡片在收拢前 78% 完全可见，只在最后 22%
        // 落入迷你栏胶囊时柔和淡出，让缩放收起过程清晰明显。
        final chromeFade = dismissing
            ? (lyricCollapsing
                  ? (lyricWindow?.reveal ??
                        (progress / 0.22).clamp(0.0, 1.0))
                  : ((progress - 0.85) / 0.15).clamp(0.0, 1.0))
            : 1.0;
        // 关闭时控件/磨砂/背景走 chromeFade；打开按进度淡入正文。
        //
        // 正文是按**宽度比**缩放的（见下方 Transform.scale），而迷你栏本来
        // 就有约 95% 屏宽，所以第一帧正文就已经是最终尺寸的 94%，到六成
        // 进度已是 98%。卡片只往上长高，正文于是变成「早就落位、只被一张
        // 黑幕从下往上揭开」：最先露出来的是最底下的进度条和时间，还被卡片
        // 下缘切掉半截，观感像界面没搭好。打开时改成随进度淡入，卡片先长成
        // 形，内容再浮现；关闭保持不透明，否则收拢开头会先灰一层。
        final contentOpacity = closing
            ? 1.0
            : Curves.easeOut.transform(
                ((progress - 0.50) / 0.42).clamp(0.0, 1.0),
              );
        // 独立飞行封面在路由未完成时全程可见，大封面必须同步隐藏；否则
        // 冷启动/快照回读慢时会同时看到全屏封面和缩放中的第二张封面。
        // progress=1 时交棒给正文封面。
        // 歌词页关闭：最后 1% 砍掉整层，由真实迷你栏接管。
        final hideLayer = lyricCollapsing && closeT >= 0.99;
        // 正文常驻全屏 RepaintBoundary：只有它和它的子层会被抓成位图，
        // 转场期间逐帧变化的只是外层那张 RawImage 的矩形/透明度。
        // 正文节点不换父级，PageView 页码、拖拽手势和播放状态都留得住。
        //
        // 签名不含 progress：进度 tick 不再重建整页，但 provider 变化
        // （频谱开关、音质、切歌…）仍会照常刷新正文。
        final cockpitLandscape = _isCockpitLandscape(
          context,
          landscape: landscape,
          screenW: screenW,
          screenH: screenH,
        );
        final studioLandscape =
            !cockpitLandscape && landscape && screenW >= 780 && screenH >= 460;
        final dualPaneStage = studioLandscape || cockpitLandscape;
        setPlayerFlightArtworkActive(_currentPage == 0 || dualPaneStage);
        final bodySignature = (
          currentMusic,
          artwork,
          playerService,
          isPlaying,
          playMode,
          duration,
          screenH,
          screenW,
          landscape,
          cockpitLandscape,
          studioLandscape,
          _studioRightTab,
          dismissThreshold,
          _snapshotReady,
          _snapshotCaptureFailed,
          mediaForQuality,
          spectrumForBody,
          spectrumSupported,
          resolvingPlayback,
          // 页码决定标题（正在播放/歌词）和返回箭头方向。漏了它，
          // 缓存正文在切到歌词页后仍是封面页那一份，标题和箭头不动。
          _currentPage,
          // seek 态必须进签名：进度条要拿 `seeking` 才能进入预览模式。
          // 漏了它，拖动时正文一直是缓存里那份 `seeking: false`，进度条
          // 继续跟着真实播放位置走——手指在拖、条子自己往前爬，看起来
          // 就是「拖不动，只能一段一段地拖或点」。
          _seeking,
        );
        final body = bodySignature == _cachedBodySignature
            ? _cachedBody!
            : _cachedBody = _buildPlayerBody(
                context,
                currentMusic,
                artwork,
                playerService,
                isPlaying,
                playMode,
                duration,
                screenH,
                screenW,
                landscape,
                dismissThreshold,
                // chrome 淡出统一在外层做，正文不再随进度重建。
                1.0,
              );
        _cachedBodySignature = bodySignature;
        final useSnapshot =
            _routeSnapshot != null &&
            progress < 1 &&
            !hideLayer &&
            (progress > 0 || closing);
        // 抓图那一帧必须让 layer 真的画出来（opacity 为 0 会跳过绘制）；
        // chrome 已淡到 0 的收拢尾段例外，那时按全透明放行点击。
        final double liveOpacity;
        if (_snapshotCaptureFailed) {
          // 没有位图：打开时正文随进度淡入（contentOpacity），不再首帧
          // 全亮——否则顶栏「正在播放」、歌名、控件会在 morph 成形前就整体
          // 落位，就是用户看到的「正在播放先落位」。关闭时和其它路径一样
          // 随 chromeFade 淡出——否则封面缩小时标题/歌词/按钮/背景一直亮着，
          // 就是「封面在动、其它元素没跟着变透明」。
          //
          // 下限留 1%（[_hiddenLiveOpacity]）：RenderOpacity 在 alpha=0 时
          // 整棵子树跳过绘制，抓图边界拿不到 layer；1% 肉眼不可见，又能让
          // toImage 始终拍到全 alpha 的终态内容（外层 Opacity 不进入
          // OffsetLayer.toImage 的场景，见 framework layer.dart）。
          liveOpacity = closing
              ? chromeFade
              : math.max(contentOpacity, _hiddenLiveOpacity);
        } else if (chromeFade <= 0) {
          liveOpacity = 0.0;
        } else if (!_snapshotReady) {
          // 抓图进行中：打开时同样随进度淡入，位图若早到（≤接管窗口）就
          // 由窗口内容顶替，正文保持 1% 不抢戏；关闭时正文是唯一画面，
          // 保持全亮等位图或 chromeFade 接管。
          liveOpacity = closing
              ? 1.0
              : math.max(contentOpacity, _hiddenLiveOpacity);
        } else if (useSnapshot) {
          liveOpacity = chromeFade * _hiddenLiveOpacity;
        } else if (progress >= 1) {
          liveOpacity = chromeFade;
        } else {
          liveOpacity = chromeFade * contentOpacity;
        }
        // 位图透明度。
        //
        // 打开时必须是 1：位图接管的那一刻，实时正文正被压到 1%（见
        // [_hiddenLiveOpacity]），位图若还跟着 contentOpacity（0.5 之后才
        // 浮现）就是 0，整页——包括封面虚化背景——瞬间消失，只剩飞行封面
        // 在放大，到半程正文再淡回来。实测观感就是「打开动画走了两遍」。
        // 位图里本来就是终态内容，直接顶替即可；大封面因为抓图时是隐藏
        // 状态，由外层飞行封面盖住，两者几何一致。
        //
        // 关闭时位图跟 chromeFade 一起淡，和其它路径保持同一套收尾。
        final snapshotOpacity = closing ? chromeFade : 1.0;
        // Windows 外缘由原生窗口裁剪，播放器铺满后再裁一次会露出底页。
        final double morphRadius;
        if (desktopWindow) {
          final t = ((progress - .65) / .35).clamp(0.0, 1.0);
          morphRadius = ui.lerpDouble(
            kMiniBarRadius,
            !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
                ? 0.0
                : kDesktopPanelCorner.x,
            t * t * (3 - 2 * t),
          )!;
        } else if (lyricCollapsing) {
          morphRadius = lyricWindow?.radius ??
              (closeT <= 0.0001 ? 0.0 : kClosingCornerRadius);
        } else {
          final miniRadius = miniBar.floating && !miniBar.compactFloating
              ? kMiniBarFloatingRadius
              : kMiniBarRadius;
          morphRadius = closeT <= 0.0001
              ? 0.0
              : ui.lerpDouble(miniRadius, kClosingCornerRadius, progress)!;
        }
        // 歌词页退出且尚未拿到位图快照时，直接把实时正文放进缩放矩形里收拢，
        // 避免发布包或首帧抓图未完成时整页停在原地看不出缩放转场。
        final liveLyricMorph =
            lyricCollapsing && !useSnapshot && !hideLayer && progress < 1;
        final Widget liveBodyBoundary = RepaintBoundary(
          key: _routeSnapshotKey,
          child: body,
        );
        // 实时背景与快照使用同一轮廓。裁剪放在抓图边界外，保留整页快照，
        // 飞行封面和按钮仍可独立移动。移动端完全展开后不再裁剪。
        final liveWindow = ClipRRect(
          key: desktopWindow
              ? const ValueKey('desktop-player-window')
              : const ValueKey('mobile-player-window'),
          clipBehavior: desktopWindow || progress < 1 ? Clip.antiAlias : Clip.none,
          clipper: _PlayerWindowClipper(
            RRect.fromRectAndRadius(currentRect, Radius.circular(morphRadius)),
          ),
          child: liveBodyBoundary,
        );
        final Widget flight;
        if (_currentPage == 0 || dualPaneStage) {
          flight = _RouteArtworkMorphOverlay(
            key: const ValueKey('full-player-flight-artwork'),
            rect: artworkMorphRect,
            progress: progress,
            floatingMini: !DesktopShellScope.isDesktopOf(context) &&
                miniBar.floating && !miniBar.compactFloating,
          );
        } else if (!lyricCollapsing &&
            miniButtons.contains(MiniControl.playPause)) {
          flight = _RoutePlayButtonMorphOverlay(
            rect: playButtonMorphRect,
            progress: progress,
            closing: closing,
            isPlaying: isPlaying,
          );
        } else {
          flight = const SizedBox.shrink();
        }
        return Stack(
          key: _morphStackKey,
          fit: StackFit.expand,
          children: [
            if (!liveLyricMorph)
              Positioned.fill(
                child: Opacity(
                  opacity: liveOpacity,
                  // 转场期间冻结流动背景的 ticker，别为一张即将被位图
                  // 顶替的画面继续跑整屏虚化变换。
                  child: TickerMode(
                    // 抓图前停掉 ticker：歌词淡入等动画会让边界一直处于
                    // needsPaint，toImage 会直接断言失败。
                    // 没有快照时正文就是唯一画面源，不能因为等待 GPU
                    // 回读而关闭 ticker；发布构建下回读可能一直失败。
                    enabled: !useSnapshot,
                    child: liveWindow,
                  ),
                ),
              ),
            // 全屏时不再叠 morph 层：正文已经铺满，再盖一层 DecoratedBox
            // 会吞掉拖拽手势；快照层只在真正转场期间出现。
            if (!hideLayer && progress < 1 && (progress > 0 || closing))
              Positioned.fromRect(
                rect: currentRect,
                // 收拢锁定后 sheet 缩在目标位置且不可见，必须放行点击，
                // 否则迷你栏要等路由移除后才能交互。
                child: IgnorePointer(
                  ignoring: progress <= 0 && !animating,
                  // 歌词页收拢时随进度浮现卡片阴影（与迷你栏同款）；
                  // 封面页路径无阴影。
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(morphRadius),
                      boxShadow: lyricCollapsing
                          ? [
                              BoxShadow(
                                color: CupertinoColors.black.withValues(
                                  alpha:
                                      (AppColors.isDark(context)
                                          ? 0.42
                                          : 0.14) *
                                      closeT *
                                      snapshotOpacity,
                                ),
                                blurRadius: 20,
                                offset: const Offset(0, 6),
                              ),
                            ]
                          : const <BoxShadow>[],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(morphRadius),
                      child: OverflowBox(
                        alignment: lyricCollapsing
                            ? Alignment.topCenter
                            : Alignment.center,
                        minWidth: screenW,
                        maxWidth: screenW,
                        minHeight: screenH,
                        maxHeight: screenH,
                        child: Transform.scale(
                          alignment: lyricCollapsing
                              ? Alignment.topCenter
                              : Alignment.center,
                          scale: currentRect.width / screenW,
                          child: useSnapshot
                              ? Opacity(
                                  opacity: snapshotOpacity,
                                  child: SizedBox(
                                    width: screenW,
                                    height: screenH,
                                    child: RawImage(
                                      image: _routeSnapshot,
                                      width: screenW,
                                      height: screenH,
                                      fit: BoxFit.fill,
                                    ),
                                  ),
                                )
                              : liveLyricMorph
                              ? Opacity(
                                  opacity: snapshotOpacity,
                                  child: SizedBox(
                                    width: screenW,
                                    height: screenH,
                                    child: liveBodyBoundary,
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (DesktopShellScope.isDesktopOf(context))
              OverlayPortal(
                controller: _flightPortal,
                overlayLocation: OverlayChildLocation.rootOverlay,
                overlayChildBuilder: (_) => flight,
              )
            else
              flight,
          ],
        );
      },
    );
    return _FullPlayerArtworkSwitcher(
      artwork: artwork,
      backwards: _coverBackwards,
      child: CupertinoTheme.brightnessOf(context) == Brightness.dark
          ? DarkSystemBars(child: playerContent)
          : playerContent,
    );
  }

  /// 播放器主体（含拖拽收起手势）。
  Widget _buildPlayerBody(
    BuildContext context,
    dynamic currentMusic,
    String? artwork,
    dynamic playerService,
    bool isPlaying,
    dynamic playMode,
    Duration duration,
    double screenH,
    double screenW,
    bool landscape,
    double dismissThreshold,
    double chromeFade,
  ) {
    return CupertinoPageScaffold(
      backgroundColor: kTransparent,
      child: Stack(
        fit: StackFit.expand,
        children: [
            IgnorePointer(child: _PlayerCoverBackdrop(artwork: artwork)),
            SafeArea(
              minimum: landscape
                  ? EdgeInsets.only(
                      top: _playerLandscapeTopInset(context),
                      bottom: screenH >= 540 ? 16.0 : 4.0,
                    )
                  : EdgeInsets.zero,
              child: GestureDetector(
                onVerticalDragStart: (_) {
                  // 已开始关闭（pop 进行中）后不再响应新手势，防止
                  // 动画结束前后乱抢事件导致卡死。
                  if (playerRouteDismissLocked) return;
                  _settleController.stop();
                  setState(() {
                    _draggingDown = true;
                    _dragOffset = 0;
                  });
                },
                onVerticalDragUpdate: (d) {
                  // pop 后手势仍在（全程按住）时直接忽略，避免访问已销毁
                  // 的 controller 导致卡死。
                  if (!_draggingDown) return;
                  if (d.delta.dy > 0 || _dragOffset > 0) {
                    // 只更新进度：ValueListenableBuilder 已负责重建，避免
                    // setState + 进度监听双重建把 UI 线程拖死。
                    _dragOffset = (_dragOffset + d.delta.dy).clamp(
                      0.0,
                      screenH,
                    );
                    // 跟手 morph：所有元素（封面大小、按钮、透明度）随拖动
                    // 从全屏向迷你栏收拢，主壳迷你栏同步扩张接管。
                    final v = (1 - _dragOffset / _dragDistance).clamp(0.0, 1.0);
                    playerRouteProgress.value = v;
                  }
                },
                onVerticalDragEnd: (d) {
                  final velocity = d.primaryVelocity ?? 0;
                  final shouldClose =
                      _dragOffset > dismissThreshold || velocity > 900;
                  Duration settleFor(double target) {
                    final remaining = (target - playerRouteProgress.value)
                        .abs()
                        .clamp(0.18, 1.0);
                    final baseMs = target == 0 ? 220 : 240;
                    final speedBoost = velocity.abs() > 900
                        ? (900 / velocity.abs()).clamp(0.55, 1.0)
                        : 1.0;
                    return Duration(
                      milliseconds: (baseMs * remaining * speedBoost)
                          .round()
                          .clamp(110, baseMs),
                    );
                  }

                  if (shouldClose) {
                    // 从当前位置继续收拢到底（按剩余距离与甩动速度自适应时长），到位后再 pop。
                    _draggingDown = true;
                    _collapsing = true;
                    _settleRouteProgress(
                      target: 0,
                      duration: settleFor(0),
                      curve: MotionCurve.easeOutQuart,
                      onComplete: _completeDragDismiss,
                    );
                  } else {
                    // 回弹全屏：确定性从当前位置恢复，不会出现松手后停住。
                    _draggingDown = false;
                    _collapsing = false;
                    _settleRouteProgress(
                      target: 1,
                      duration: settleFor(1),
                      curve: Curves.easeOutCubic,
                      onComplete: () {
                        if (mounted && !_draggingDown) {
                          setState(() => _dragOffset = 0);
                        }
                      },
                    );
                  }
                },
                onVerticalDragCancel: () {
                  // 手势被其它手势（左缘返回 / PageView 横向）抢占而失去时，
                  // 绝不把界面留在半收拢状态：动画已在进行则继续，否则按
                  // 当前位置自动收敛——过半继续收拢关闭，否则回弹全屏。
                  if (_settleController.isAnimating) return;
                  // 左缘返回手势在场：本次 cancel 是被它抢走，全权由其收敛。
                  if (edgeDragActive) return;
                  _draggingDown = false;
                  if (playerRouteProgress.value <= 0.5) {
                    final remaining = playerRouteProgress.value.clamp(
                      0.18,
                      1.0,
                    );
                    _collapsing = true;
                    _settleRouteProgress(
                      target: 0,
                      duration: Duration(
                        milliseconds: (220 * remaining).round().clamp(110, 220),
                      ),
                      curve: MotionCurve.easeOutQuart,
                      onComplete: _completeDragDismiss,
                    );
                  } else {
                    final remaining = (1 - playerRouteProgress.value).clamp(
                      0.2,
                      1.0,
                    );
                    _collapsing = false;
                    _settleRouteProgress(
                      target: 1,
                      duration: Duration(
                        milliseconds: (240 * remaining).round().clamp(130, 240),
                      ),
                      curve: Curves.easeOutCubic,
                      onComplete: () {
                        if (mounted && !_draggingDown) {
                          setState(() => _dragOffset = 0);
                        }
                      },
                    );
                  }
                },
                child: Column(
                  children: [
                    Opacity(
                      opacity: chromeFade,
                      child: _StaggeredFade(
                        delay: 0.55,
                        progress: _staggerProgress,
                        child: WindowsCaptionDragArea(
                          child: Padding(
                            padding: EdgeInsets.only(
                              left: WindowsCaptionFrame.enabled
                                  ? WindowsCaptionFrame.controlsWidth - 12
                                  : 0,
                            ),
                            child: _buildAppBar(
                              context,
                              currentMusic,
                              studioLandscape:
                                  _isCockpitLandscape(
                                    context,
                                    landscape: landscape,
                                    screenW: screenW,
                                    screenH: screenH,
                                  ) ||
                                  (landscape && screenW >= 780 && screenH >= 460),
                              compactStudioBar: _isCockpitLandscape(
                                context,
                                landscape: landscape,
                                screenW: screenW,
                                screenH: screenH,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Builder(
                        builder: (context) {
                          final isCockpit = _isCockpitLandscape(
                            context,
                            landscape: landscape,
                            screenW: screenW,
                            screenH: screenH,
                          );
                          final isStudio =
                              !isCockpit &&
                              landscape &&
                              screenW >= 780 &&
                              screenH >= 460;
                          final stageKey = isCockpit
                              ? 'cockpit'
                              : isStudio
                              ? 'studio'
                              : landscape
                              ? 'compact-landscape'
                              : 'portrait';
                          final Widget stage = isCockpit
                              ? _buildCockpitUltraWideBody(
                                  context,
                                  currentMusic: currentMusic,
                                  playerService: playerService,
                                  isPlaying: isPlaying,
                                  playMode: playMode,
                                  duration: duration,
                                  chromeFade: chromeFade,
                                )
                              : isStudio
                              ? _buildStudioLandscapeBody(
                                  context,
                                  currentMusic: currentMusic,
                                  playerService: playerService,
                                  isPlaying: isPlaying,
                                  playMode: playMode,
                                  duration: duration,
                                  chromeFade: chromeFade,
                                )
                              : landscape
                              ? Row(
                                  children: [
                                    Expanded(
                                      flex: screenW < 640 ? 5 : 6,
                                      child: PageView(
                                        controller: _pageController,
                                        onPageChanged: (index) {
                                          setState(() => _currentPage = index);
                                          setPlayerFlightArtworkActive(
                                            index == 0,
                                          );
                                        },
                                        allowImplicitScrolling: false,
                                        children: [
                                          _buildArtwork(fill: true),
                                          const Padding(
                                            padding: EdgeInsets.fromLTRB(
                                              8,
                                              4,
                                              12,
                                              8,
                                            ),
                                            child: LyricView(
                                              isFullScreen: true,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Expanded(
                                      flex: screenW < 640 ? 6 : 5,
                                      child: _buildNowPlayingDetails(
                                        currentMusic: currentMusic,
                                        playerService: playerService,
                                        isPlaying: isPlaying,
                                        playMode: playMode,
                                        duration: duration,
                                        chromeFade: chromeFade,
                                        compact: true,
                                        horizontalVolume: true,
                                      ),
                                    ),
                                  ],
                                )
                              : PageView(
                                  controller: _pageController,
                                  onPageChanged: (index) {
                                    setState(() => _currentPage = index);
                                    setPlayerFlightArtworkActive(index == 0);
                                  },
                                  // 不缓存相邻页：封面/歌词互斥，页面切换无动画干扰。
                                  allowImplicitScrolling: false,
                                  children: [
                                    Column(
                                      children: [
                                        const SizedBox(height: 12),
                                        Expanded(child: _buildArtwork()),
                                        _buildNowPlayingDetails(
                                          currentMusic: currentMusic,
                                          playerService: playerService,
                                          isPlaying: isPlaying,
                                          playMode: playMode,
                                          duration: duration,
                                          chromeFade: chromeFade,
                                          density: _portraitDensityFor(screenH),
                                        ),
                                        const SizedBox(height: 12),
                                      ],
                                    ),
                                    Column(
                                      children: [
                                        const Expanded(
                                          child: LyricView(isFullScreen: true),
                                        ),
                                        Opacity(
                                          opacity: chromeFade,
                                          child: _StaggeredFade(
                                            delay: 0.55,
                                            progress: _staggerProgress,
                                            child: _buildLyricMiniBar(
                                              currentMusic,
                                              playerService,
                                              isPlaying,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                );
                          if (_lastStageKey != null &&
                              _lastStageKey != stageKey) {
                            final duration = motionDuration(
                              context,
                              const Duration(milliseconds: 220),
                            );
                            _layoutModeController.duration = duration;
                            if (duration == Duration.zero) {
                              _layoutModeController.value = 1.0;
                            } else {
                              _layoutModeController.forward(from: 0.0);
                            }
                          }
                          _lastStageKey = stageKey;
                          return AnimatedBuilder(
                            animation: _layoutModeController,
                            child: KeyedSubtree(
                              key: ValueKey<String>(stageKey),
                              child: stage,
                            ),
                            builder: (context, child) {
                              final raw = _layoutModeController.value;
                              if (raw >= 0.999) return child!;
                              final t = Curves.easeOutCubic.transform(
                                raw.clamp(0.0, 1.0),
                              );
                              return Opacity(
                                opacity: 0.35 + 0.65 * t,
                                child: Transform.scale(
                                  scale: 0.985 + 0.015 * t,
                                  child: child,
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
    );
  }

  Widget _buildSourceQualityBar(MusicItem music) {
    final media = ref.read(currentMediaItemProvider).value;
    final extras = media?.extras ?? music.toJson();
    final platform =
        (extras['resolvedPlatform'] ?? extras['platform'] ?? music.platform)
            .toString();
    final isLocal =
        extras['local'] == true ||
        extras['source']?.toString() == 'local' ||
        platform == 'local';
    final requested = extras['requestedQuality']?.toString() ?? '320k';
    // 只展示实际播放音质，不用 requestedQuality 冒充
    final actualRaw = extras['actualQuality']?.toString();
    final meta = extras['meta'];
    final localActualRaw =
        extras['localActualQuality']?.toString() ??
        (meta is Map ? meta['localActualQuality']?.toString() : null);
    final remote = extras['remoteUrl']?.toString();
    // 本地音乐无 actualQuality/remoteUrl，但可从 file:// 扩展名推断音质
    // （.flac → 无损、.mp3 → 320k 等），避免一直显示“解析中…”。
    //
    // 最后一档退回 MusicItem 自身的 url：队列项 extras 是入队时拍的快照，
    // 平台配置变更后可能缺 url，而歌曲对象上还有地址，能据此推断音质。
    final extraUrl = extras['url']?.toString();
    final urlForQuality = (actualRaw != null && actualRaw.isNotEmpty)
        ? null
        : (remote != null && remote.isNotEmpty
              ? remote
              : (extraUrl != null && extraUrl.isNotEmpty
                    ? extraUrl
                    : music.url));
    final actual = (actualRaw != null && actualRaw.isNotEmpty)
        ? actualRaw
        : (localActualRaw != null && localActualRaw.isNotEmpty)
        ? localActualRaw
        : (urlForQuality != null && urlForQuality.isNotEmpty
              ? isLocal
                    ? _localFallbackQualityFromUrl(urlForQuality)
                    : correctQualityFromUrl(urlForQuality, requested)
              : null);
    final resolving =
        !isLocal &&
        ref.watch(
          playbackStateProvider.select((state) {
            final processing = state.value?.processingState;
            return processing == AudioProcessingState.loading ||
                processing == AudioProcessingState.buffering;
          }),
        );
    final qualityText = actual != null
        ? S.of(context).qualityText(actual)
        : (resolving
              ? S.of(context).resolvingQuality
              : S.of(context).unknownQuality);
    // 内边距放进 Pressable 内部，扩大收起播放器的触控热区。
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Pressable(
        semanticLabel: S.of(context).collapsePlayer,
        scale: 0.94,
        borderRadius: BorderRadius.circular(999),
        onTap: () => _dismissPlayer(),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text(
            '${S.of(context).platformText(platform)} · $qualityText',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.mutedText(context),
              fontSize: 13,
              letterSpacing: 0.5,
              height: 1.4,
              fontFeatures: AppText.tabular,
            ),
          ),
        ),
      ),
    );
  }

  String? _localFallbackQualityFromUrl(String url) {
    final lower = url.toLowerCase();
    if (lower.endsWith('.flac') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.ape') ||
        lower.endsWith('.alac') ||
        lower.endsWith('.aiff')) {
      return 'flac';
    }
    return null;
  }

  Widget _buildAppBar(
    BuildContext context,
    MusicItem music, {
    bool studioLandscape = false,
    bool compactStudioBar = false,
  }) {
    final isDark = AppColors.isDark(context);
    final pillColor = isDark
        ? CupertinoColors.white.withValues(alpha: 0.10)
        : CupertinoColors.black.withValues(alpha: 0.06);
    final pillBorder = isDark
        ? CupertinoColors.white.withValues(alpha: 0.14)
        : CupertinoColors.black.withValues(alpha: 0.08);
    final iconColor = AppColors.onScaffold(context).withValues(alpha: 0.86);
    final accent = AppColors.accentOf(context);
    final accentText = AppColors.accentTextOf(context);

    Widget circularChromeButton({required Widget child}) => DecoratedBox(
      decoration: BoxDecoration(
        color: pillColor,
        shape: BoxShape.circle,
        border: Border.all(color: pillBorder, width: 0.8),
      ),
      child: SizedBox(width: 38, height: 38, child: Center(child: child)),
    );

    if (studioLandscape) {
      var queueCount = 0;
      try {
        final service = ref.read(playerServiceProvider);
        queueCount = service.currentLazyPlaylistSongCount > 0
            ? service.currentLazyPlaylistSongCount
            : service.queue.length;
      } catch (_) {
        queueCount = 0;
      }
      Widget segmentPill(
        int index,
        IconData icon,
        String label, {
        String? badge,
      }) {
        final active = _studioRightTab == index;
        return Pressable(
          semanticLabel: label,
          selected: active,
          scale: 0.95,
          borderRadius: BorderRadius.circular(999),
          onTap: () {
            if (_studioRightTab == index) return;
            HapticFeedback.selectionClick();
            setState(() => _studioRightTab = index);
          },
          child: AnimatedContainer(
            duration: motionDuration(context, MotionDuration.micro),
            curve: MotionCurve.easeOut,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: active
                  ? accent.withValues(alpha: isDark ? 0.24 : 0.16)
                  : const Color(0x00000000),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                KoyzeIcon(icon, size: 15, color: active ? accentText : iconColor),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    color: active ? accentText : iconColor,
                    fontSize: 12.5,
                    height: 1,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
                if (badge != null) ...[
                  const SizedBox(width: 5),
                  Text(
                    badge,
                    style: TextStyle(
                      color: (active ? accentText : iconColor).withValues(
                        alpha: 0.72,
                      ),
                      fontSize: 11.5,
                      height: 1,
                      fontWeight: FontWeight.w600,
                      fontFeatures: AppText.tabular,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      }

      final size = MediaQuery.sizeOf(context);
      final largeCompactBar =
          compactStudioBar && size.width >= 1200 && size.height >= 540;
      final desktopShell = DesktopShellScope.isDesktopOf(context);
      return Padding(
        padding: EdgeInsets.symmetric(
          horizontal: compactStudioBar ? (largeCompactBar ? 28 : 20) : 28,
          vertical: (compactStudioBar || desktopShell) ? 4 : 8,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Pressable(
              tooltip: S.of(context).collapsePlayer,
              scale: 0.9,
              onTap: _dismissPlayer,
              child: circularChromeButton(
                child: KoyzeIcon(
                  CupertinoIcons.chevron_down,
                  color: iconColor,
                  size: 17,
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: pillColor,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: pillBorder, width: 0.8),
              ),
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    segmentPill(0, CupertinoIcons.text_quote, S.of(context).lyrics),
                    segmentPill(
                      1,
                      kPlayQueueIcon,
                      S.of(context).queueShort,
                      badge: queueCount > 0 ? '$queueCount' : null,
                    ),
                  ],
                ),
              ),
            ),
            Pressable(
              tooltip: S.of(context).more,
              scale: 0.9,
              onTap: () => _showMoreMenu(context, music),
              child: circularChromeButton(
                child: KoyzeIcon(
                  CupertinoIcons.ellipsis,
                  color: iconColor,
                  size: 20,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Pressable(
            tooltip: _currentPage == 0
                ? S.of(context).collapsePlayer
                : S.of(context).backToArtwork,
            scale: 0.9,
            onTap: () {
              if (_currentPage == 1) {
                // 从歌词页返回封面页。
                if (reduceMotion(context)) {
                  _pageController.jumpToPage(0);
                } else {
                  _pageController.animateToPage(
                    0,
                    duration: const Duration(milliseconds: 360),
                    curve: MotionCurve.iosSpring,
                  );
                }
              } else {
                _dismissPlayer();
              }
            },
            child: circularChromeButton(
              child: AnimatedRotation(
                // 封面页朝下（收起）；歌词页顺时针旋转 90° 朝左（返回封面）。
                turns: _currentPage == 1 ? 0.25 : 0,
                duration: motionDuration(
                  context,
                  const Duration(milliseconds: 320),
                ),
                curve: MotionCurve.iosSpring,
                child: KoyzeIcon(
                  CupertinoIcons.chevron_down,
                  color: iconColor,
                  size: 17,
                ),
              ),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _currentPage == 0
                    ? S.of(context).nowPlaying
                    : S.of(context).lyrics,
                style: TextStyle(
                  color: AppColors.onScaffold(context).withValues(alpha: 0.86),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 6),
              _buildPageIndicator(),
            ],
          ),
          Pressable(
            tooltip: S.of(context).more,
            scale: 0.9,
            onTap: () => _showMoreMenu(context, music),
            child: circularChromeButton(
              child: KoyzeIcon(CupertinoIcons.ellipsis, color: iconColor, size: 20),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPageIndicator() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(2, (index) {
        return AnimatedContainer(
          duration: motionDuration(context, const Duration(milliseconds: 300)),
          margin: const EdgeInsets.symmetric(horizontal: 4),
          width: _currentPage == index ? 12 : 6,
          height: 4,
          decoration: BoxDecoration(
            color: _currentPage == index
                ? AppColors.accentOf(context)
                : AppColors.mutedText(context).withAlpha(100),
            borderRadius: BorderRadius.circular(2),
          ),
        );
      }),
    );
  }

  /// 8:3 超宽车载座舱全屏播放器（如威朗 Pro 10.25 寸 1920×720）。
  ///
  /// 横向三分区：左大尺寸方形封面 + 中驾驶友好播控台（粗进度条/两侧时间/大触控键）
  /// + 右玻璃歌词/队列舞台。封面不再叠在播控上方，360–480dp 矮车机屏也能保持
  /// 大封面、清晰歌词与零溢出。
  Widget _buildCockpitUltraWideBody(
    BuildContext context, {
    required MusicItem currentMusic,
    required PlayerService playerService,
    required bool isPlaying,
    required PlayMode playMode,
    required Duration duration,
    required double chromeFade,
  }) {
    final isDark = AppColors.isDark(context);
    final spectrum = ref.watch(playerSpectrumProvider);
    // 横屏三栏座舱有独立右侧歌词区，进度条上方默认常显可视频谱，避免等起播再出现导致跳动。
    final spectrumSupported = ref.watch(playerSpectrumSupportedProvider);

    return Opacity(
      key: const ValueKey('cockpit-player-body'),
      opacity: chromeFade,
      child: LayoutBuilder(
        builder: (context, outer) {
          final m = _cockpitLayoutMetrics(outer.maxWidth, outer.maxHeight);
          final narrowCockpit = m.narrowCockpit;
          final largeCockpit = m.largeCockpit;
          final hPad = m.hPad;
          final innerW = m.innerW;
          final innerH = m.innerH;
          final artSide = m.artSide;
          final gap = largeCockpit
              ? 30.0
              : (innerW >= 1100 ? 24.0 : (narrowCockpit ? 18.0 : 20.0));
          final deckInset = largeCockpit ? 12.0 : 8.0;
          final showSpectrum = spectrumSupported && innerH >= 220;
          final spectrumHeight = largeCockpit
              ? 64.0
              : (innerH >= 300 ? 52.0 : (innerH >= 270 ? 40.0 : 32.0));
          final ultraTightHeight = innerH < 270;
          final tightHeight = innerH < 300;
          final compactControls = innerH < 430;
          return Padding(
            padding: EdgeInsets.fromLTRB(hPad, m.topPad, hPad, m.bottomPad),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: SizedBox(
                    width: artSide,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _coverFrame(artSide),
                        SizedBox(height: m.metaGap),
                        SizedBox(
                          width: artSide,
                          height: m.metaHeight,
                          child: Align(
                            alignment: Alignment.topCenter,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.topCenter,
                              child: SizedBox(
                                width: artSide,
                                child: _buildSongMeta(
                                  currentMusic,
                                  centered: true,
                                  compact: !largeCockpit,
                                  subtitleGap: largeCockpit
                                      ? 8
                                      : (ultraTightHeight ? 4 : 6),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(width: gap),
                Expanded(
                  flex: largeCockpit ? 5 : 6,
                  child: Center(
                    child: SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: largeCockpit ? 520 : 440,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (showSpectrum) ...[
                              PlayerSpectrumStrip(
                                style: spectrum.style,
                                height: spectrumHeight,
                                horizontalInset: deckInset,
                                keepIdleVisible: true,
                              ),
                              SizedBox(
                                height: largeCockpit
                                    ? 12
                                    : (ultraTightHeight ? 6 : 8),
                              ),
                            ],
                            _PlayerProgress(
                              duration: duration,
                              seeking: _seeking,
                              seekPreview: _seekPreview,
                              onDragStart: _beginSeek,
                              onDragUpdate: _updateSeek,
                              onSeekEnd: (total) => _finishSeek(
                                Duration(
                                  milliseconds:
                                      (_seekPreview.value *
                                              total.inMilliseconds)
                                          .round(),
                                ),
                              ),
                              onSeekCancel: _cancelSeek,
                              pinTimesToEnds: true,
                              timesBelow: true,
                              horizontalInset: deckInset,
                            ),
                            SizedBox(
                              height: largeCockpit
                                  ? 24
                                  : (ultraTightHeight ? 10 : 16),
                            ),
                            LayoutBuilder(
                              builder: (context, ctrlBox) {
                                final controls = _buildControls(
                                  playerService,
                                  isPlaying,
                                  playMode,
                                  compact: compactControls,
                                  tightCompact: tightHeight,
                                  spacious: largeCockpit,
                                  horizontalPadding: deckInset,
                                  showSideActions: false,
                                );
                                return FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: controls,
                                );
                              },
                            ),
                            SizedBox(
                              height: largeCockpit
                                  ? 22
                                  : (ultraTightHeight ? 8 : 16),
                            ),
                            Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: deckInset,
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    _buildPlayModeButton(
                                      playerService,
                                      playMode,
                                      iconSize: 20,
                                      slotSize: 40,
                                      color: AppColors.secondaryText(context),
                                    ),
                                    SizedBox(
                                      width: largeCockpit
                                          ? 32
                                          : (narrowCockpit ? 20 : 26),
                                    ),
                                    ..._buildSongActionButtons(
                                      currentMusic,
                                      horizontalVolume: true,
                                      gap: largeCockpit
                                          ? 32
                                          : (narrowCockpit ? 20 : 26),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (!ultraTightHeight)
                              SizedBox(height: largeCockpit ? 10 : 4),
                            _buildSourceQualityBar(currentMusic),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(width: gap),
                Expanded(
                  flex: narrowCockpit ? 5 : 6,
                  child: _buildLandscapeRightStage(
                    context,
                    isDark: isDark,
                    playerService: playerService,
                    currentMusic: currentMusic,
                    // 左右两列与中间进度条的视觉间距保持严格对称（均为 gap + deckInset）：
                    // 去掉歌词外层与内层多余水平留白，避免右侧歌词比左侧封面离进度条更远、
                    // 同时给歌词多留出可用宽度减少截断。
                    lyricsPadding: EdgeInsets.symmetric(
                      vertical: largeCockpit ? 8 : 4,
                    ),
                    lyricHorizontalPadding: 0,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// 横屏右侧舞台：歌词与队列统一采用无框通透承载，直接浮于流动封面虚化
  /// 背景之上，切换时无外框闪现，始终保持「左大封面 + 中播控 + 右通透内容」的平衡重心。
  Widget _buildLandscapeRightStage(
    BuildContext context, {
    required bool isDark,
    required PlayerService playerService,
    required MusicItem currentMusic,
    required EdgeInsets lyricsPadding,
    double? lyricHorizontalPadding,
  }) {
    return ClipRect(
      key: const ValueKey('studio-player-right-stage'),
      child: AnimatedSwitcher(
        duration: motionDuration(context, MotionDuration.normal),
        switchInCurve: MotionCurve.easeOut,
        switchOutCurve: MotionCurve.easeIn,
        child: _studioRightTab == 0
            ? Padding(
                key: const ValueKey('studio-stage-lyrics'),
                padding: lyricsPadding,
                child: LyricView(
                  isFullScreen: true,
                  horizontalPadding: lyricHorizontalPadding,
                ),
              )
            : _StudioInlineQueue(
                key: const ValueKey('studio-stage-queue'),
                playerService: playerService,
                currentMusic: currentMusic,
              ),
      ),
    );
  }

  /// 平板 / 桌面横屏的 Studio 双栏舞台：
  /// 左侧封面 + 歌名/控制 + 粗进度条（两侧时间）+ 播控组；
  /// 右侧常驻全高实时互动歌词或内嵌待播队列，不再需要反复翻页。
  Widget _buildStudioLandscapeBody(
    BuildContext context, {
    required MusicItem currentMusic,
    required PlayerService playerService,
    required bool isPlaying,
    required PlayMode playMode,
    required Duration duration,
    required double chromeFade,
  }) {
    final isDark = AppColors.isDark(context);
    final spectrum = ref.watch(playerSpectrumProvider);
    final spectrumSupported = ref.watch(playerSpectrumSupportedProvider);

    final screenW = MediaQuery.sizeOf(context).width;
    final studioPad = screenW < 960 ? 18.0 : 28.0;

    return Opacity(
      opacity: chromeFade,
      child: Padding(
        padding: EdgeInsets.fromLTRB(studioPad, 4, studioPad, 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              flex: 5,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final deckW = constraints.maxWidth.clamp(0.0, 450.0);
                  final side =
                      (deckW * 0.72 < constraints.maxHeight * 0.44
                              ? deckW * 0.72
                              : constraints.maxHeight * 0.44)
                          .clamp(176.0, 320.0);
                  final showSpectrum =
                      spectrumSupported && constraints.maxHeight >= 460;
                  return Center(
                    child: SingleChildScrollView(
                      physics: const ClampingScrollPhysics(),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 450),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _coverFrame(side),
                            const SizedBox(height: 16),
                            _buildSongInfo(
                              currentMusic,
                              compact: true,
                              horizontalVolume: true,
                              topPadding: 0,
                            ),
                            if (showSpectrum) ...[
                              const SizedBox(height: 6),
                              PlayerSpectrumStrip(
                                style: spectrum.style,
                                height: 44,
                                horizontalInset: 16,
                                keepIdleVisible: true,
                              ),
                            ],
                            const SizedBox(height: 6),
                            _PlayerProgress(
                              duration: duration,
                              seeking: _seeking,
                              seekPreview: _seekPreview,
                              onDragStart: _beginSeek,
                              onDragUpdate: _updateSeek,
                              onSeekEnd: (total) => _finishSeek(
                                Duration(
                                  milliseconds:
                                      (_seekPreview.value *
                                              total.inMilliseconds)
                                          .round(),
                                ),
                              ),
                              onSeekCancel: _cancelSeek,
                              pinTimesToEnds: true,
                              horizontalInset: 16,
                            ),
                            const SizedBox(height: 8),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: SizedBox(
                                width: deckW.clamp(300.0, 356.0),
                                child: _buildControls(
                                  playerService,
                                  isPlaying,
                                  playMode,
                                  compact: true,
                                  tightCompact: false,
                                  horizontalPadding: 8,
                                  addToPlaylistSong:
                                      DesktopShellScope.isDesktopOf(context)
                                          ? currentMusic
                                          : null,
                                ),
                              ),
                            ),
                            _buildSourceQualityBar(currentMusic),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            SizedBox(width: studioPad),
            Expanded(
              flex: 6,
              child: _buildLandscapeRightStage(
                context,
                isDark: isDark,
                playerService: playerService,
                currentMusic: currentMusic,
                lyricsPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNowPlayingDetails({
    required MusicItem currentMusic,
    required PlayerService playerService,
    required bool isPlaying,
    required PlayMode playMode,
    required Duration duration,
    required double chromeFade,
    bool compact = false,
    bool horizontalVolume = false,
    double density = 1,
  }) {
    final spectrum = ref.watch(playerSpectrumProvider);
    final spectrumEnabled =
        spectrum.enabled && ref.watch(playerSpectrumSupportedProvider);
    return Opacity(
      opacity: chromeFade,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 竖屏这条 Column 在 PageView 的页面里按内容撑开，高度无界；横屏
          // 它被夹在 `Expanded(flex: 5)` 里，高度有界。横屏空间紧，频谱条
          // 是锦上添花——剩余高度不够时整条摘掉，宁可看不到，也不能把封面
          // 和控制区挤到溢出。
          final spectrumFits =
              !compact ||
              !constraints.maxHeight.isFinite ||
              constraints.maxHeight >= 280;
          final tightCompact =
              compact &&
              constraints.maxHeight.isFinite &&
              constraints.maxHeight < 340;
          // 矮屏把歌名行上留白、歌词下间距一起收紧，高屏舒展。
          final infoTopPad = tightCompact
              ? 4.0
              : compact
              ? 8.0
              : _densityLerp(14, 24, density);
          final detailsColumn = Column(
            mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
            mainAxisAlignment: compact
                ? MainAxisAlignment.center
                : MainAxisAlignment.start,
            children: [
              _StaggeredFade(
                progress: _staggerProgress,
                delay: 0.2,
                child: _buildSongInfo(
                  currentMusic,
                  compact: compact,
                  horizontalVolume: horizontalVolume,
                  topPadding: infoTopPad,
                ),
              ),
              // 未播歌词和频谱共用一块空间，不移动当前歌词或控件。
              _StaggeredFade(
                progress: _staggerProgress,
                delay: 0.3,
                child: _CurrentLyricLine(
                  compact: compact,
                  showPreviewSlot: spectrumFits,
                  spectrum: spectrumFits && spectrumEnabled
                      ? PlayerSpectrumStrip(
                          style: spectrum.style,
                          height: compact
                              ? _compactSpectrumHeight
                              : _portraitSpectrumHeight,
                          horizontalInset: compact
                              ? 16
                              : _portraitPlayerContentInset,
                          keepIdleVisible: compact,
                        )
                      : null,
                ),
              ),
              if (!compact) SizedBox(height: _densityLerp(2, 5, density)),
              _StaggeredFade(
                progress: _staggerProgress,
                delay: 0.45,
                child: _PlayerProgress(
                  duration: duration,
                  seeking: _seeking,
                  seekPreview: _seekPreview,
                  onDragStart: _beginSeek,
                  onDragUpdate: _updateSeek,
                  onSeekEnd: (total) => _finishSeek(
                    Duration(
                      milliseconds: (_seekPreview.value * total.inMilliseconds)
                          .round(),
                    ),
                  ),
                  onSeekCancel: _cancelSeek,
                  pinTimesToEnds: true,
                  horizontalInset: compact
                      ? (constraints.maxWidth < 300 ? 10 : 16)
                      : _portraitPlayerContentInset,
                ),
              ),
              _StaggeredFade(
                progress: _staggerProgress,
                delay: 0.5,
                child: compact
                    ? FittedBox(
                        fit: BoxFit.scaleDown,
                        child: _buildControls(
                          playerService,
                          isPlaying,
                          playMode,
                          compact: compact,
                          tightCompact: tightCompact,
                          density: density,
                        ),
                      )
                    : _buildControls(
                        playerService,
                        isPlaying,
                        playMode,
                        compact: compact,
                        tightCompact: tightCompact,
                        density: density,
                      ),
              ),
              _buildSourceQualityBar(currentMusic),
            ],
          );
          if (compact && constraints.maxHeight.isFinite) {
            return Center(
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: detailsColumn,
              ),
            );
          }
          return detailsColumn;
        },
      ),
    );
  }

  // 所有布局都在抵达终点后才显示正文封面，避免快照里再出现一张静止的封面。
  Widget _coverFrame(double side) => ValueListenableBuilder<double>(
    valueListenable: playerRouteProgress,
    builder: (_, progress, child) => Opacity(
      key: const ValueKey('full-player-artwork-reveal'),
      opacity: progress >= 1 ? 1 : 0,
      child: child,
    ),
    child: SizedBox.square(
      dimension: side,
      child: PlayerCoverFrame(key: _artworkKey, child: const _PlayerArtwork()),
    ),
  );

  Widget _buildArtwork({bool fill = false}) {
    // 竖屏与歌名行同宽；横屏留出边距，封面约为可铺区域的 90%。
    return LayoutBuilder(
      builder: (context, constraints) {
        final double side;
        if (fill) {
          // 横屏封面列：在可铺区域里取正方形，约 90%。
          final widthBudget = constraints.maxWidth - 20;
          final heightBudget = constraints.maxHeight - 20;
          final fitted =
              (widthBudget < heightBudget ? widthBudget : heightBudget).clamp(
                0.0,
                double.infinity,
              );
          side = fitted * 0.9;
        } else {
          // 竖屏封面必须是正方形：宽预算和高预算取小，宽高相等。
          // 以前「宽取满、高按剩余高度截断」，矮屏上会被压成扁长方形。
          side = _portraitArtworkSide(
            constraints.maxWidth,
            constraints.maxHeight,
          );
        }
        return Center(
          child: Pressable(
            semanticLabel: S.of(context).openLyrics,
            onTap: _openLyricsPage,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: fill ? 8 : _portraitPlayerContentInset,
              ),
              child: _coverFrame(side),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSongMeta(
    MusicItem music, {
    bool centered = false,
    bool compact = false,
    double? subtitleGap,
  }) {
    final hasSinger = music.singer.trim().isNotEmpty;
    final titleSize = compact ? 18.0 : 22.0;
    final singerSize = compact ? 14.0 : 15.0;
    final titleStrut = StrutStyle(
      fontSize: titleSize,
      height: 1.25,
      forceStrutHeight: true,
    );
    final singerStrut = StrutStyle(
      fontSize: singerSize,
      height: 1.25,
      forceStrutHeight: true,
    );
    return AnimatedSwitcher(
      duration: motionDuration(context, kFullPlayerTrackSwitchDuration),
      reverseDuration: motionDuration(
        context,
        kFullPlayerTrackSwitchReverseDuration,
      ),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) {
        return Stack(
          alignment: centered ? Alignment.center : Alignment.centerLeft,
          children: <Widget>[
            ...previousChildren,
            if (currentChild != null) currentChild,
          ],
        );
      },
      transitionBuilder: (child, animation) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: MotionCurve.iosSpring,
          reverseCurve: Curves.easeInCubic,
        );
        final offset = Tween<Offset>(
          begin: const Offset(0, 0.16),
          end: Offset.zero,
        ).animate(curved);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(position: offset, child: child),
        );
      },
      child: SizedBox(
        key: ValueKey<String>(music.identityKey),
        width: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: centered
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            Text(
              music.name,
              textAlign: centered ? TextAlign.center : TextAlign.start,
              style: TextStyle(
                color: AppColors.onScaffold(context),
                fontSize: titleSize,
                height: 1.25,
                fontWeight: FontWeight.bold,
              ),
              strutStyle: titleStrut,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            SizedBox(height: subtitleGap ?? (compact ? 3 : 6)),
            // 有歌手时可点进歌手页；无歌手时用锁定 strut 行高与最小高度占位，
            // 避免中英文/有无歌手/右箭头行高差异把封面撑大或压小导致切歌抖动。
            if (hasSinger)
              TvFocusable(
                onTap: () => _openArtist(music),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 2,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 19),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            music.singer,
                            textAlign: centered
                                ? TextAlign.center
                                : TextAlign.start,
                            style: TextStyle(
                              color: AppColors.accentOf(context),
                              fontSize: singerSize,
                              height: 1.25,
                              fontWeight: FontWeight.w500,
                            ),
                            strutStyle: singerStrut,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 2),
                        KoyzeIcon(
                          CupertinoIcons.chevron_right,
                          size: compact ? 14 : 15,
                          color: AppColors.accentOf(
                            context,
                          ).withValues(alpha: 0.78),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 19),
                  child: ExcludeSemantics(
                    child: Text(
                      ' ',
                      style: TextStyle(fontSize: singerSize, height: 1.25),
                      strutStyle: singerStrut,
                      maxLines: 1,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildSongActionButtons(
    MusicItem music, {
    required bool horizontalVolume,
    double gap = 2,
  }) => [
    PlayerVolumeButton(horizontal: horizontalVolume),
    SizedBox(width: gap),
    Pressable(
      tooltip: S.of(context).download,
      semanticLabel: S.of(context).download,
      scale: 0.9,
      onTap: () async {
        try {
          await ref.read(downloadSongProvider)(music);
          if (!mounted) return;
          showAppNotification(
            S.of(context).addedToDownloads,
            type: AppNotificationType.success,
          );
        } catch (_) {
          if (!mounted) return;
          showAppNotification(
            S.of(context).downloadFailed,
            type: AppNotificationType.error,
          );
        }
      },
      child: SizedBox.square(
        dimension: 40,
        child: KoyzeIcon(
          CupertinoIcons.arrow_down_to_line,
          color: AppColors.secondaryText(context),
          size: 20,
        ),
      ),
    ),
    SizedBox(width: gap),
    FavoriteButton(
      key: ValueKey<String>('player-fav-${music.identityKey}'),
      song: music,
      iconSize: 21,
      buttonExtent: 40,
      activeColor: AppColors.error,
      inactiveColor: AppColors.secondaryText(context),
    ),
  ];

  Widget _buildSongInfo(
    MusicItem music, {
    bool compact = false,
    bool horizontalVolume = false,
    double? topPadding,
  }) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        compact ? 16 : _portraitPlayerContentInset,
        topPadding ?? (compact ? 8 : 24),
        compact
            ? 16
            : _portraitPlayerContentInset - _portraitFavoriteTrailingSpace,
        compact ? 8 : _portraitLyricTopGap,
      ),
      child: Row(
        children: [
          Expanded(child: _buildSongMeta(music)),
          ..._buildSongActionButtons(
            music,
            horizontalVolume: horizontalVolume,
          ),
        ],
      ),
    );
  }

  /// 从当前歌曲进入歌手详情页。多歌手时取第一位，与搜索结果入口一致。
  void _openArtist(MusicItem music) {
    final artists = splitArtistNames(music.singer);
    if (artists.isEmpty || !mounted) return;
    context.push(
      Uri(
        path: '/artist',
        queryParameters: {
          'name': artists.first,
          'platform': music.platform,
          'source': music.source,
        },
      ).toString(),
    );
  }

  /// 点击封面切换到全屏歌词页。
  void _openLyricsPage() {
    if (reduceMotion(context)) {
      _pageController.jumpToPage(1);
    } else {
      _pageController.animateToPage(
        1,
        duration: const Duration(milliseconds: 360),
        curve: MotionCurve.iosSpring,
      );
    }
  }

  /// 全屏歌词页底部简约栏：歌名/歌手 | 播放键，下一行关闭箭头。
  /// 与封面页同一条底栏对齐——播放键对控件行，箭头对「平台 · 音质」。
  /// 外层 body 已有 SafeArea，这里不再套一层，否则整栏会被顶高一截。
  Widget _buildLyricMiniBar(
    MusicItem music,
    PlayerService playerService,
    bool isPlaying,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          // 左右对称：原来是 24 / 20，翻到歌词页时整行相对封面页会横向
          // 错 4pt，来回切页能看出轻微跳变。右侧那 4pt 当初是给歌名右侧
          // 留的呼吸量，这里一并交给行内 padding，外观不变但栅格对齐了。
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 歌词页关闭动效只保留播放按钮飞行，歌名不参与。
                    Text(
                      music.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.onScaffold(context),
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    if (music.singer.trim().isNotEmpty)
                      TvFocusable(
                        onTap: () => _openArtist(music),
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 2,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(
                                  music.singer,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppColors.accentOf(context),
                                    fontSize: 15,
                                    height: 1.2,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              KoyzeIcon(
                                CupertinoIcons.chevron_right,
                                size: 14,
                                color: AppColors.accentOf(
                                  context,
                                ).withValues(alpha: 0.78),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      Text(
                        music.singer,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.secondaryText(context),
                          fontSize: 15,
                          height: 1.2,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 20),
              PlayPulseButton(
                key: _lyricPlayKey,
                isPlaying: isPlaying,
                onPressed: playerService.togglePlay,
                size: 64,
                iconSize: 34,
              ),
            ],
          ),
        ),
        // 与封面页「平台 · 音质」+ 底 spacer 同一条 48px 带，改为轻量抓手胶囊，
        // 避免底部大号箭头与顶部「<」返回键在视觉上重复抢戏。
        Pressable(
          semanticLabel: S.of(context).collapsePlayer,
          scale: 0.92,
          onTap: () => _dismissPlayer(),
          child: SizedBox(
            width: 72,
            height: 48,
            child: Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.mutedText(context).withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 进度条的唯一入口。
  ///
  /// 点击与拖动走同一条路：开始一次 scrub 事务并冻结位置，移动只改 UI
  /// 比例，抬起时提交 seek 并解冻。以前点击走 `_tapSeek`、拖动走
  /// `_beginSeek`，两套各自调 `begin()`：快速连点会在第一个事务还挂在
  /// `pauseForScrub` 上时又开第二个，`_generation` 一路递增，前一个
  /// `finish` 直接返回，于是「seek 没生效」「进度条停在中间不动」
  /// 「时间不再走」都会零星出现。
  ///
  /// [_seekGestureActive] 是这套模型的闸门：一次手势只允许一次 begin，
  /// 抬起时无论有没有拖出距离都只有一次 finish。
  bool _seekGestureActive = false;

  void _beginSeek(double value) {
    if (_seekGestureActive) {
      // 已经在一次手势里：只更新比例，不重开事务。
      _seekPreview.value = value;
      return;
    }
    final playing = ref.read(playbackStateProvider).value?.playing ?? false;
    _seekGestureActive = true;
    _seekPreview.value = value;
    setState(() {
      _seeking = true;
      _wasPlayingBeforeSeek = playing;
    });
    _dragOperation = _scrubSession.begin();
  }

  /// 拖动的每一帧只写预览值，不 setState。
  void _updateSeek(double value) {
    _seekPreview.value = value;
  }

  Future<void> _finishSeek(Duration target) async {
    final operation = _dragOperation;
    ohosLog(
      'KoyzeSeek',
      'scrub release targetMs=${target.inMilliseconds} '
          'hasOperation=${operation != null}',
    );
    _seekGestureActive = false;
    if (operation == null) {
      // 手势结束但没拿到操作句柄（上一次已被取消）：进度条必须回到跟随
      // 播放位置的状态，否则会永远停在被拖的地方。
      if (mounted && _seeking) setState(() => _seeking = false);
      return;
    }
    try {
      final finished = await _scrubSession.finish(
        operation,
        target,
        resumeAfter: _wasPlayingBeforeSeek,
      );
      ohosLog('KoyzeSeek', 'scrub session finished=$finished');
    } catch (error, stack) {
      ohosLog('KoyzeSeek', 'scrub session failed: $error');
      for (final frame in stack.toString().split('\n').take(6)) {
        ohosLog('KoyzeSeek', frame);
      }
      rethrow;
    } finally {
      // 无论 seek 成功、被更新的一次操作取代，还是抛了异常，都要收尾。
      // 这里曾经只在 `mayClear == true` 时复位，一旦 Session 判定「已被
      // 接管」就再也不复位，进度条和时间一起冻住。
      if (mounted && identical(_dragOperation, operation)) {
        _dragOperation = null;
        setState(() => _seeking = false);
      }
    }
  }

  /// 手势被打断（系统手势、父级滚动抢走、控件被移除）。
  ///
  /// 必须同时做三件事：取消 scrub 事务、放开手势闸门、把 `_seeking` 复位。
  /// 少做最后一步的表现就是「进度条卡在手拖的位置，时间也不走了」。
  void _cancelSeek() {
    _cancelActiveScrub();
    if (mounted) {
      if (_seeking) {
        setState(() => _seeking = false);
      } else {
        setState(() {});
      }
    }
  }

  Widget _buildPlayModeButton(
    PlayerService playerService,
    PlayMode playMode, {
    required double iconSize,
    required double slotSize,
    required Color color,
    EdgeInsets padding = EdgeInsets.zero,
    Alignment alignment = Alignment.center,
  }) {
    return Pressable(
      tooltip: S.of(context).playMode,
      scale: 0.9,
      onTap: () {
        HapticFeedback.selectionClick();
        final nextMode = nextPlayMode(playMode);
        applyPlayMode(playerService, nextMode);
      },
      child: Padding(
        padding: padding,
        child: SizedBox.square(
          dimension: slotSize,
          child: Align(
            alignment: alignment,
            child: AnimatedSwitcher(
              duration: motionDuration(
                context,
                const Duration(milliseconds: 300),
              ),
              switchInCurve: Curves.easeOutCubic,
              transitionBuilder: (child, animation) => ScaleTransition(
                scale: Tween<double>(begin: 0.82, end: 1).animate(animation),
                child: FadeTransition(opacity: animation, child: child),
              ),
              child: KoyzeIcon(
                playModeIcon(playMode),
                key: ValueKey(playMode),
                color: color,
                size: iconSize,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildControls(
    PlayerService playerService,
    bool isPlaying,
    PlayMode playMode, {
    bool compact = false,
    bool tightCompact = false,
    bool spacious = false,
    double density = 1,
    double? horizontalPadding,
    bool alignEnds = false,
    bool showSideActions = true,
    MusicItem? addToPlaylistSong,
  }) {
    final modeColor = AppColors.mutedText(context);
    final sideIconSize = spacious ? 21.0 : 19.0;
    final sideSlotSize = spacious ? 36.0 : 32.0;
    final sidePadV = spacious ? 7.0 : 6.0;
    final sidePadding = alignEnds
        ? EdgeInsets.symmetric(vertical: sidePadV)
        : EdgeInsets.all(sidePadV);
    final transportGap = spacious ? 44.0 : (tightCompact ? 24.0 : 32.0);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: horizontalPadding ?? (compact ? 8 : 28),
        vertical: tightCompact
            ? 2
            : compact
            ? 4
            : _densityLerp(6, 16, density),
      ),
      child: Row(
        mainAxisAlignment: showSideActions
            ? MainAxisAlignment.spaceBetween
            : MainAxisAlignment.center,
        mainAxisSize: showSideActions ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (showSideActions)
            _buildPlayModeButton(
              playerService,
              playMode,
              iconSize: sideIconSize,
              slotSize: sideSlotSize,
              color: modeColor,
              padding: sidePadding,
              alignment: alignEnds ? Alignment.centerLeft : Alignment.center,
            ),
          Pressable(
            semanticLabel: S.of(context).previous,
            onTap: () async {
              final request = _previousRequest = Object();
              try {
                await playerService.previous();
              } finally {
                // 歌曲变更可能到下一帧才通知。等播放器读完这一帧，再清掉
                // 队首没有上一首时未消费的方向，避免影响下次自动切歌。
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (_previousRequest == request) _previousRequest = null;
                });
                WidgetsBinding.instance.scheduleFrame();
              }
            },
            child: Padding(
              padding: EdgeInsets.all(spacious ? 12 : 8),
              child: KoyzeIcon(
                CupertinoIcons.backward_end_fill,
                color: AppColors.playbackIcon(context),
                size: spacious ? 30 : (tightCompact ? 24 : 27),
                fontWeight: FontWeight.w100,
              ),
            ),
          ),
          if (!showSideActions) SizedBox(width: transportGap),
          PlayPulseButton(
            key: _controlsPlayKey,
            autofocus: DesktopShellScope.isTvOf(context),
            isPlaying: isPlaying,
            onPressed: playerService.togglePlay,
            size: spacious ? 72 : (tightCompact ? 54 : 64),
            iconSize: spacious ? 38 : (tightCompact ? 30 : 34),
          ),
          if (!showSideActions) SizedBox(width: transportGap),
          Pressable(
            semanticLabel: S.of(context).next,
            onTap: () async {
              _previousRequest = null;
              await playerService.next();
            },
            child: Padding(
              padding: EdgeInsets.all(spacious ? 12 : 8),
              child: KoyzeIcon(
                CupertinoIcons.forward_end_fill,
                color: AppColors.playbackIcon(context),
                size: spacious ? 30 : (tightCompact ? 24 : 27),
                fontWeight: FontWeight.w100,
              ),
            ),
          ),
          if (showSideActions)
            addToPlaylistSong != null
                ? Pressable(
                    tooltip: S.of(context).addToPlaylist,
                    semanticLabel: S.of(context).addToPlaylist,
                    scale: 0.9,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      showPlaylistPicker(
                        context: context,
                        ref: ref,
                        song: addToPlaylistSong,
                      );
                    },
                    child: Padding(
                      padding: sidePadding,
                      child: SizedBox.square(
                        dimension: sideSlotSize,
                        child: Align(
                          alignment: alignEnds
                              ? Alignment.centerRight
                              : Alignment.center,
                          child: KoyzeIcon(
                            CupertinoIcons.text_badge_plus,
                            color: AppColors.mutedText(context),
                            size: sideIconSize,
                          ),
                        ),
                      ),
                    ),
                  )
                : Pressable(
                    tooltip: S.of(context).queue,
                    scale: 0.9,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      showPlaybackQueue(context, playerService);
                    },
                    child: Padding(
                      padding: sidePadding,
                      child: SizedBox.square(
                        dimension: sideSlotSize,
                        child: Align(
                          alignment: alignEnds
                              ? Alignment.centerRight
                              : Alignment.center,
                          child: KoyzeIcon(
                            kPlayQueueIcon,
                            color: AppColors.mutedText(context),
                            size: sideIconSize,
                          ),
                        ),
                      ),
                    ),
                  ),
        ],
      ),
    );
  }

  void _showMoreMenu(BuildContext context, MusicItem music) {
    final pageContext = context;
    showKoyzeSheet(
      context: context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
            KoyzeSheetHeader(
              title: music.name,
              subtitle: music.singer,
              artwork: music.artwork,
              onClose: () => Navigator.pop(context),
            ),
            koyzeSheetActionGap,
            KoyzeSheetAction(
              icon: CupertinoIcons.info_circle,
              label: S.of(context).songInfo,
              onTap: () {
                Navigator.pop(context);
                showSongInfoSheet(pageContext, music);
              },
            ),
            KoyzeSheetAction(
              icon: CupertinoIcons.heart,
              label: S.of(context).favorite,
              onTap: () async {
                // pop 之后 sheet 的 context 即失效，先在同步段取出文案。
                final strings = S.of(context);
                Navigator.pop(context);
                try {
                  await ref.read(toggleFavoriteProvider)(music);
                } catch (error) {
                  if (!mounted) return;
                  showAppNotification(
                    '${strings.favoriteFailed}: $error',
                    type: AppNotificationType.error,
                  );
                }
              },
            ),
            KoyzeSheetAction(
              icon: CupertinoIcons.hand_thumbsdown,
              label: S.of(context).dislikeAndSkip,
              onTap: () async {
                // pop 之后 sheet 的 context 即失效，先在同步段取出文案。
                final strings = S.of(context);
                Navigator.pop(context);
                try {
                  await ref
                      .read(ratingServiceProvider)
                      .set(music.identityKey, PlayerService.dislikedRating);
                  await ref.read(playerServiceProvider).next();
                  if (!mounted) return;
                  showAppNotification(
                    strings.dislikedNote,
                    type: AppNotificationType.success,
                  );
                } catch (error) {
                  if (!mounted) return;
                  showAppNotification(
                    '${strings.dislikeFailed}: $error',
                    type: AppNotificationType.error,
                  );
                }
              },
            ),
            KoyzeSheetAction(
              icon: CupertinoIcons.text_badge_plus,
              label: S.of(context).addToPlaylist,
              onTap: () {
                Navigator.pop(context);
                showPlaylistPicker(context: pageContext, ref: ref, song: music);
              },
            ),
            KoyzeSheetAction(
              icon: CupertinoIcons.arrow_down_to_line,
              label: S.of(context).download,
              onTap: () async {
                // pop 之后 sheet 的 context 即失效，先在同步段取出文案。
                final strings = S.of(context);
                Navigator.pop(context);
                try {
                  await ref.read(downloadSongProvider)(music);
                  if (!mounted) return;
                  showAppNotification(
                    strings.addedToDownloads,
                    type: AppNotificationType.success,
                  );
                } catch (_) {
                  if (!mounted) return;
                  showAppNotification(
                    strings.downloadFailed,
                    type: AppNotificationType.error,
                  );
                }
              },
            ),
            KoyzeSheetAction(
              icon: CupertinoIcons.share,
              label: S.of(context).lyricShare,
              onTap: () {
                Navigator.pop(context);
                showLyricShareSheet(context, ref);
              },
            ),
            KoyzeSheetAction(
              icon: CupertinoIcons.speedometer,
              label:
                  '${S.of(context).playbackSpeed} · '
                  '${playbackSpeedLabel(ref.watch(playbackSpeedProvider))}',
              onTap: () {
                Navigator.pop(context);
                _showSpeedSheet(context);
              },
            ),
            KoyzeSheetAction(
              icon: CupertinoIcons.music_note,
              label:
                  '${S.of(context).pitch} · '
                  '${pitchSemitonesLabel(ref.watch(pitchSemitonesProvider))}',
              onTap: () {
                Navigator.pop(context);
                _showPitchSheet(context);
              },
            ),
            const SizedBox(height: 12),
        ],
      ),
    );
  }

  /// 倍速选择面板。只列固定档位，不做滑块：用户要的是「调到 1.5」，
  /// 不是「大概是 1.47」。
  void _showSpeedSheet(BuildContext context) {
    showKoyzeSheet(
      context: context,
      builder: (context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
              child: Row(
                children: [
                  KoyzeIcon(
                    CupertinoIcons.speedometer,
                    color: AppColors.accentOf(context),
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    S.of(context).playbackSpeed,
                    style: TextStyle(
                      color: AppColors.onScaffold(context),
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            for (final step in kPlaybackSpeedSteps)
              _SpeedTile(
                speed: step,
                selected:
                    normalizePlaybackSpeed(ref.watch(playbackSpeedProvider)) ==
                    step,
                onTap: () {
                  ref.read(playbackSpeedProvider.notifier).setSpeed(step);
                  Navigator.pop(context);
                },
              ),
            const SizedBox(height: 12),
        ],
      ),
    );
  }

  /// 音调面板：滑块给细调，下面三个快捷项给最常用的位置。
  ///
  /// 用滑块而不是档位，是因为「降两个半音跟唱」这种需求本身是连续的；
  /// 432Hz 单独做成预设，因为没人会自己去算 -0.32 半音。
  void _showPitchSheet(BuildContext context) {
    showKoyzeSheet(
      context: context,
      builder: (sheetContext) => Consumer(
        builder: (context, ref, _) {
          final semitones = ref.watch(pitchSemitonesProvider);
          void set(double value) =>
              ref.read(pitchSemitonesProvider.notifier).setSemitones(value);
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
                  child: Row(
                    children: [
                      KoyzeIcon(
                        CupertinoIcons.music_note,
                        color: AppColors.accentOf(context),
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        S.of(context).pitch,
                        style: TextStyle(
                          color: AppColors.onScaffold(context),
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${pitchSemitonesLabel(semitones)} '
                        '${S.of(context).pitchSemitonesUnit}',
                        style: TextStyle(
                          color: AppColors.accentOf(context),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: SizedBox(
                    width: double.infinity,
                    child: KoyzeGlassSlider(
                      value: semitones.clamp(-12.0, 12.0).toDouble(),
                      min: -12,
                      max: 12,
                      divisions: 48,
                      activeColor: AppColors.accentOf(context),
                      onChanged: set,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Wrap(
                    spacing: 8,
                    children: [
                      _PitchPresetChip(
                        label: S.of(context).pitchReset,
                        selected: semitones == 0,
                        onTap: () => set(0),
                      ),
                      _PitchPresetChip(
                        label: '432 Hz',
                        selected:
                            (pitchFactorForSemitones(semitones) -
                                    kPitchFactor432Hz)
                                .abs() <
                            0.002,
                        onTap: () =>
                            set(12 * (math.log(kPitchFactor432Hz) / math.ln2)),
                      ),
                      _PitchPresetChip(
                        label: '-1',
                        selected: semitones == -1,
                        onTap: () => set(-1),
                      ),
                      _PitchPresetChip(
                        label: '+1',
                        selected: semitones == 1,
                        onTap: () => set(1),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
                  child: Text(
                    S.of(context).pitchHint,
                    style: TextStyle(
                      color: AppColors.mutedText(context),
                      fontSize: 12,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// 音调面板的预设项。
class _PitchPresetChip extends StatelessWidget {
  const _PitchPresetChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CupertinoPillChip(
      label: Text(label),
      selected: selected,
      onTap: onTap,
    );
  }
}

/// 倍速面板的一行。选中的档位用强调色 + 勾，不靠颜色单独区分。
class _SpeedTile extends StatelessWidget {
  const _SpeedTile({
    required this.speed,
    required this.selected,
    required this.onTap,
  });

  final double speed;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CupertinoListTile(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      title: Text(
        playbackSpeedLabel(speed),
        style: TextStyle(
          color: selected
              ? AppColors.accentOf(context)
              : AppColors.onScaffold(context),
          fontSize: 15,
          fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
      trailing: selected
          ? KoyzeIcon(CupertinoIcons.checkmark, color: AppColors.accentOf(context))
          : null,
    );
  }
}

void showPlaybackQueue(BuildContext context, PlayerService playerService) {
  final queue = playerService.queue;
  final currentIndex = playerService.currentIndex;
  showKoyzeSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: const Color(0x00000000),
    builder: (context) {
      final itemCount = playerService.currentLazyPlaylistSongCount > 0
          ? playerService.currentLazyPlaylistSongCount
          : queue.length;
      final desktop = DesktopShellScope.isDesktopOf(context);
      Widget queuePanel(double height) {
        final sheetSize = _playbackQueueSheetInitialSize(height, itemCount);
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: sheetSize,
          minChildSize: desktop ? sheetSize : 0.18,
          maxChildSize: sheetSize,
          snap: !desktop,
          builder: (context, scrollController) => GlassSurface(
            style: AppGlassStyle.sheet,
            readingTint: desktop,
            borderRadius: BorderRadius.circular(
              desktop ? AppSpace.cardRadius : koyzeSheetRadius,
            ),
            blurBehind: true,
            emphasized: true,
            // 弹层是独立路由，不能复用下层播放器的采样键。
            shareBackdrop: false,
            boxShadow: desktop
                ? AppGlass.desktopModalShadow
                : const <BoxShadow>[],
            child: _PlaybackQueueSheet(
              queue: queue,
              currentIndex: currentIndex,
              playerService: playerService,
              lazyPlaylistId: playerService.currentLazyPlaylistId,
              dragScrollController: scrollController,
            ),
          ),
        );
      }

      if (!desktop) return queuePanel(MediaQuery.sizeOf(context).height);
      // The desktop panel is height-capped independently of the window.
      return LayoutBuilder(builder: (_, box) => queuePanel(box.maxHeight));
    },
  );
}

class _PlaybackQueueSheet extends ConsumerStatefulWidget {
  const _PlaybackQueueSheet({
    required this.queue,
    required this.currentIndex,
    required this.playerService,
    required this.dragScrollController,
    this.lazyPlaylistId,
  });

  final List<MediaItem> queue;
  final int currentIndex;
  final PlayerService playerService;
  final ScrollController dragScrollController;

  /// 惰性分页歌单 ID；非空时展示完整歌单的分页列表。
  final String? lazyPlaylistId;

  @override
  ConsumerState<_PlaybackQueueSheet> createState() =>
      _PlaybackQueueSheetState();
}

class _PlaybackQueueSheetState extends ConsumerState<_PlaybackQueueSheet> {
  final _swipes = KoyzeSwipeController();

  /// 点击标题栏的编辑按钮或长按歌曲，原地切换到可拖拽的列表。
  bool _editing = false;
  List<MediaItem> _editItems = const [];
  int _editCurrentIndex = -1;

  static const double _queueTileHeight = 56.0;

  late int _pageIndex;
  final _pageFocus = PageTurnFocus();
  ScrollController get _queueScrollController => widget.dragScrollController;
  int? _focusedPageForScroll;
  PlaylistSongPage? _displayedPage;
  int? _displayedPageIndex;

  /// 队列以播放器里的实时列表为准：编辑模式里刚拖过、刚删过的顺序，
  /// 退出编辑后要立刻反映到列表上，不能还用打开面板那一刻的快照。
  List<MediaItem> get _currentQueue {
    final live = widget.playerService.queue;
    return live.isEmpty ? widget.queue : live;
  }

  @override
  void initState() {
    super.initState();
    _pageIndex = widget.lazyPlaylistId != null
        ? PageRange.pageForItem(index: _lazyCurrentIndex())
        : PageRange.pageForItem(
            index: widget.currentIndex >= 0 ? widget.currentIndex : 0,
          );
  }

  @override
  void dispose() {
    _swipes.dispose();
    super.dispose();
  }

  Widget _wrapQueueScrollable(Widget child) =>
      NotificationListener<ScrollStartNotification>(
        onNotification: (_) {
          _swipes.close();
          return false;
        },
        child: child,
      );

  Widget _swipeNext({
    required Object itemKey,
    required bool enabled,
    required Future<void> Function() schedule,
    required Widget child,
  }) => KoyzeSwipeActionTile(
    controller: _swipes,
    itemKey: itemKey,
    enabled: enabled,
    actionExtent: 68,
    actionBuilder: _buildNextButton,
    actionLabel: S.of(context).playNext,
    onAction: () async {
      await schedule();
      if (mounted) setState(() {});
    },
    child: child,
  );

  Widget _buildNextButton(BuildContext context, VoidCallback onPressed) {
    final accent = AppColors.accentTextOf(context);
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Center(
        child: CupertinoTooltip(
          message: S.of(context).playNext,
          child: TvFocusable(
            onTap: onPressed,
            isCircle: true,
            focusScale: 1.06,
            child: SizedBox.square(
              dimension: 48,
              child: Center(
                child: SizedBox.square(
                  dimension: 40,
                  child: GlassSurface(
                    style: AppGlassStyle.chrome,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.fromBorderSide(
                      AppGlass.hairline(context, emphasized: true),
                    ),
                    color: accent,
                    alphaScale: 0.55,
                    shareBackdrop: false,
                    child: KoyzeIcon(
                      CupertinoIcons.forward_end_fill,
                      size: 26,
                      color: accent,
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

  /// 长按任意一行进入编辑模式。编辑的是播放器里已载入的队列，
  /// 与原来那张独立的「编辑播放队列」面板是同一份数据，只是不再叠一层。
  void _startEditing() {
    final service = widget.playerService;
    final items = _currentQueue;
    if (items.isEmpty) return;
    setState(() {
      _editing = true;
      _editItems = List<MediaItem>.of(items);
      _editCurrentIndex = service.currentIndex;
    });
  }

  void _finishEditing() {
    if (!_editing) return;
    setState(() {
      _editing = false;
      // 顺序变过，回到列表态时重新居中到正在播放的那一首。
      _focusedPageForScroll = null;
    });
  }

  Future<void> _moveEditItem(int oldIndex, int newIndex) async {
    // `onReorderItem` 已经替我们扣掉了「先摘出再插入」造成的下标偏移。
    if (newIndex == oldIndex) return;
    final service = widget.playerService;
    setState(() {
      final item = _editItems.removeAt(oldIndex);
      _editItems.insert(newIndex, item);
      if (_editCurrentIndex == oldIndex) {
        _editCurrentIndex = newIndex;
      } else if (oldIndex < _editCurrentIndex &&
          newIndex >= _editCurrentIndex) {
        _editCurrentIndex -= 1;
      } else if (oldIndex > _editCurrentIndex &&
          newIndex <= _editCurrentIndex) {
        _editCurrentIndex += 1;
      }
    });
    await service.moveInQueue(oldIndex, newIndex);
  }

  Future<void> _removeEditItem(int index) async {
    if (index < 0 || index >= _editItems.length) return;
    // 正在播放的那首不能删：那是「跳过」，和用户点的「删除」不是一件事。
    if (index == _editCurrentIndex) return;
    final service = widget.playerService;
    setState(() {
      _editItems.removeAt(index);
      if (index < _editCurrentIndex) _editCurrentIndex -= 1;
    });
    await service.removeFromQueue(index);
  }

  Future<void> _playNextFromEdit(int index) async {
    if (index < 0 || index >= _editItems.length) return;
    await widget.playerService.queueNextAt(index, _editItems[index]);
    if (!mounted) return;
    setState(() {
      _editItems = List<MediaItem>.of(widget.playerService.queue);
      _editCurrentIndex = widget.playerService.currentIndex;
    });
  }

  int _lazyCurrentIndex() {
    final current = widget.playerService.mediaItem?.extras;
    final lazyIndex = current?['_lazyPlaylistIndex'];
    if (lazyIndex is int) return lazyIndex;
    return widget.currentIndex >= 0 ? widget.currentIndex : 0;
  }

  void _scrollToCurrentIfNeeded(
    int pageIndex,
    int currentIndex,
    int pageStart,
  ) {
    if (currentIndex < pageStart || _focusedPageForScroll == pageIndex) return;
    final offsetInPage = currentIndex - pageStart;
    _focusedPageForScroll = pageIndex;
    // 打开播放列表或翻页后直接无动画定位到当前歌曲，避免展开时看到列表
    // 从顶部猛滚一下影响观感。
    void jumpToCurrent() {
      if (!mounted || !_queueScrollController.hasClients) return;
      final position = _queueScrollController.position;
      final target =
          (offsetInPage * _queueTileHeight -
                  (position.viewportDimension - _queueTileHeight) / 2)
              .clamp(0.0, position.maxScrollExtent);
      _queueScrollController.jumpTo(target);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_queueScrollController.hasClients) {
        _focusedPageForScroll = null;
        WidgetsBinding.instance.addPostFrameCallback((_) => jumpToCurrent());
        return;
      }
      jumpToCurrent();
    });
  }

  Future<void> _playAt(int globalIndex) async {
    final playlistId = widget.lazyPlaylistId;
    if (playlistId == null) {
      final items = _currentQueue;
      await widget.playerService.setQueue(
        items.map((e) => MusicItem.fromJson(e.extras ?? {})).toList(),
        startIndex: globalIndex,
        manualPlayName: globalIndex >= 0 && globalIndex < items.length
            ? items[globalIndex].title
            : null,
      );
      return;
    }
    final library = ref.read(playlistServiceProvider);
    await widget.playerService.playPagedPlaylist(
      songCount: widget.playerService.currentLazyPlaylistSongCount > 0
          ? widget.playerService.currentLazyPlaylistSongCount
          : widget.queue.length,
      startIndex: globalIndex,
      playlistId: playlistId,
      manual: true,
      loadPage: (offset, limit) async {
        final page = await library.getSongsPage(
          playlistId,
          offset: offset,
          limit: limit,
        );
        return page.songs;
      },
    );
  }

  Widget _inlineQueuePager(PageRange range, {bool enabled = true}) {
    return PageNavigationBar(
      inline: true,
      enabled: enabled,
      pageIndex: range.pageIndex,
      pageCount: range.pageCount,
      onPageChanged: (page) {
        _pageFocus.prepare(context);
        _focusedPageForScroll = page;
        if (_queueScrollController.hasClients) _queueScrollController.jumpTo(0);
        setState(() => _pageIndex = page);
      },
    );
  }

  Widget _buildLazyPage(
    BuildContext context, {
    required PlaylistSongPage page,
    required int pageStart,
    required PageRange range,
    required int currentIndex,
    required bool loading,
  }) {
    final queueItems = page.songs;
    final desktop = DesktopShellScope.isDesktopOf(context);
    final inline = desktop && range.pageCount > 1;
    // 页面级一次性读取收藏集合，避免滚动时每行创建异步查询。
    final favoriteSongs =
        ref.watch(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];
    if (!desktop || !loading) {
      _scrollToCurrentIfNeeded(
        _displayedPageIndex ?? range.pageIndex,
        currentIndex,
        pageStart,
      );
    }
    return Expanded(
      child: Stack(
        children: [
          Positioned.fill(
            child: _wrapQueueScrollable(
              ListView.builder(
                controller: _queueScrollController,
                itemCount: queueItems.length + (inline ? 1 : 0),
                itemExtent: _queueTileHeight,
                padding: EdgeInsets.only(
                  bottom: !desktop && range.pageCount > 1
                      ? PageNavigationBar.listBottomPadding
                      : MediaQuery.paddingOf(context).bottom + 12,
                ),
                itemBuilder: (context, index) {
                  if (index == queueItems.length) {
                    return _inlineQueuePager(range, enabled: !loading);
                  }
                  final item = queueItems[index];
                  final globalIndex = pageStart + index;
                  final isPlaying = globalIndex == currentIndex;
                  final isDark = AppColors.isDark(context);
                  final accentText = AppColors.accentTextOf(context);
                  final row = _swipeNext(
                    itemKey: (globalIndex, item.identityKey),
                    enabled: !isPlaying && !loading,
                    schedule: () => widget.playerService.queueNextFromPage(
                      widget.lazyPlaylistId!,
                      globalIndex,
                      item,
                    ),
                    child: TvFocusable(
                      borderRadius: BorderRadius.circular(12),
                      onContextMenu: (_) => _startEditing(),
                      onTap: loading
                          ? null
                          : () async {
                              await _playAt(globalIndex);
                              if (context.mounted) Navigator.pop(context);
                            },
                      child: Container(
                        margin: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 1,
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        constraints: const BoxConstraints(
                          minHeight: _queueTileHeight - 2,
                        ),
                        decoration: BoxDecoration(
                          color: isPlaying
                              ? AppColors.accentOf(
                                  context,
                                ).withValues(alpha: isDark ? 0.14 : 0.09)
                              : null,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 28,
                              child: Center(
                                child: isPlaying
                                    ? KoyzeIcon(
                                        CupertinoIcons.play_fill,
                                        color: accentText,
                                        size: 20,
                                      )
                                    : Text(
                                        '${globalIndex + 1}',
                                        style: TextStyle(
                                          color: AppColors.mutedText(context),
                                          fontSize: 13,
                                          fontFeatures: AppText.tabular,
                                        ),
                                      ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.name,
                                    style: TextStyle(
                                      color: isPlaying
                                          ? accentText
                                          : AppColors.onScaffold(context),
                                      fontSize: 14,
                                      fontWeight: isPlaying
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item.singer,
                                    style: TextStyle(
                                      color: AppColors.mutedText(context),
                                      fontSize: 12,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            FavoriteButton(
                              song: item,
                              isFavorite: isFavoriteMusic(item, favoriteSongs),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                  return desktop && !loading && index == 0
                      ? _pageFocus.firstRow(row)
                      : row;
                },
              ),
            ),
          ),
          if (loading)
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: CupertinoLinearProgress(minHeight: 2),
            ),
          if (!desktop) Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: PageNavigationBar(
              pageIndex: range.pageIndex,
              pageCount: range.pageCount,
              enabled: !loading,
              onPageChanged: (pageIndex) {
                _focusedPageForScroll = null;
                setState(() => _pageIndex = pageIndex);
              },
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 编辑模式整块换成「已载入队列」的可拖拽列表：分页歌单的每一页只是
    // 歌单顺序的切片，真正能调顺序的只有播放器里的那一份队列。
    if (_editing) return _buildEditMode(context);

    final playlistId = widget.lazyPlaylistId;
    ref.watch(currentMediaItemProvider);
    final currentIndex = playlistId != null
        ? _lazyCurrentIndex()
        : widget.playerService.currentIndex;

    if (playlistId != null) {
      final lazySongCount = widget.playerService.currentLazyPlaylistSongCount;
      final itemCount = lazySongCount > 0
          ? lazySongCount
          : _currentQueue.length;
      final range = PageRange(itemCount: itemCount, pageIndex: _pageIndex);
      final songsPage = ref.watch(
        playlistSongsPageProvider(
          PlaylistSongsPageRequest(
            playlistId: playlistId,
            pageIndex: range.pageIndex,
            pageSize: range.pageSize,
          ),
        ),
      );

      return SafeArea(
        bottom: false,
        child: Column(
          children: [
            _buildQueueHeader(context, range.itemCount),
            songsPage.when(
              skipLoadingOnRefresh: true,
              loading: () {
                final page = _displayedPage;
                if (page == null) {
                  return const Expanded(
                    child: Center(child: AppLoadingIndicator()),
                  );
                }
                final displayedIndex = _displayedPageIndex ?? range.pageIndex;
                return _buildLazyPage(
                  context,
                  page: page,
                  pageStart: displayedIndex * range.pageSize,
                  range: range,
                  currentIndex: currentIndex,
                  loading: true,
                );
              },
              error: (error, stackTrace) => Expanded(
                child: Center(
                  child: Text(
                    S.of(context).queueLoadFailed,
                    style: TextStyle(color: AppColors.mutedText(context)),
                  ),
                ),
              ),
              data: (page) {
                if (page.songs.isEmpty) {
                  return Expanded(
                    child: Center(
                      child: Text(
                        S.of(context).queueEmpty,
                        style: TextStyle(color: AppColors.mutedText(context)),
                      ),
                    ),
                  );
                }
                _displayedPage = page;
                _displayedPageIndex = range.pageIndex;
                return _buildLazyPage(
                  context,
                  page: page,
                  pageStart: range.start,
                  range: range,
                  currentIndex: currentIndex,
                  loading: false,
                );
              },
            ),
          ],
        ),
      );
    }

    return _buildShortQueue(context, currentIndex);
  }

  Widget _buildQueueHeader(BuildContext context, int count) {
    final s = S.of(context);
    return KoyzeSheetTitle(
      title: s.queueTitle(count),
      action: count > 0
          ? FxIconButton(
              tooltip: s.queueEditTitle,
              onPressed: _startEditing,
              icon: KoyzeIcon(
                CupertinoIcons.pencil,
                size: 20,
                fontWeight: FontWeight.w700,
                color: AppColors.secondaryText(context),
              ),
            )
          : null,
      onClose: () => Navigator.pop(context),
      closeTooltip: s.close,
    );
  }

  Widget _buildEditHeader(BuildContext context) {
    final s = S.of(context);
    return KoyzeSheetTitle(
      title: s.queueEditTitle,
      action: CupertinoButton(
        onPressed: _finishEditing,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        borderRadius: BorderRadius.circular(999),
        color: AppColors.accentOf(
          context,
        ).withValues(alpha: AppColors.isDark(context) ? 0.16 : 0.11),
        child: Text(
          s.editDone,
          style: TextStyle(
            color: AppColors.accentTextOf(context),
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      onClose: () => Navigator.pop(context),
      closeTooltip: s.close,
    );
  }

  Widget _buildEditMode(BuildContext context) {
    final s = S.of(context);
    final muted = AppColors.mutedText(context);
    final accentText = AppColors.accentTextOf(context);
    final bottomPad = MediaQuery.paddingOf(context).bottom + 12;
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _buildEditHeader(context),
          if (_editItems.isEmpty)
            Expanded(
              child: EmptyWidget(
                icon: kPlayQueueIcon,
                message: s.queueEmpty,
              ),
            )
          else
            Expanded(
              child: ReorderableList(
                controller: _queueScrollController,
                padding: EdgeInsets.only(bottom: bottomPad),
                itemCount: _editItems.length,
                onReorderItem: _moveEditItem,
                itemBuilder: (context, index) {
                  final item = _editItems[index];
                  final isPlaying = index == _editCurrentIndex;
                  return Container(
                    key: ObjectKey(item),
                    constraints: const BoxConstraints(
                      minHeight: _queueTileHeight,
                    ),
                    padding: const EdgeInsets.only(left: 6, right: 10),
                    child: Row(
                      children: [
                        ReorderableDragStartListener(
                          index: index,
                          child: SizedBox(
                            width: 44,
                            height: 48,
                            child: Center(
                              child: KoyzeIcon(
                                CupertinoIcons.line_horizontal_3,
                                color: muted,
                                size: 22,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                style: TextStyle(
                                  color: isPlaying
                                      ? accentText
                                      : AppColors.onScaffold(context),
                                  fontSize: 14,
                                  fontWeight: isPlaying
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                item.artist ?? '',
                                style: TextStyle(color: muted, fontSize: 12),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FxIconButton(
                              tooltip: s.playNext,
                              onPressed: () {
                                HapticFeedback.selectionClick();
                                _playNextFromEdit(index);
                              },
                              icon: KoyzeIcon(
                                CupertinoIcons.forward_end_fill,
                                color: muted,
                                size: 22,
                              ),
                            ),
                            if (!isPlaying)
                              FxIconButton(
                                tooltip: s.removeFromQueue,
                                onPressed: () {
                                  HapticFeedback.selectionClick();
                                  _removeEditItem(index);
                                },
                                icon: KoyzeIcon(
                                  CupertinoIcons.minus_circle,
                                  color: AppColors.error.withValues(alpha: 0.85),
                                  size: 20,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildShortQueue(
    BuildContext context,
    int currentIndex, {
    String? fallbackReason,
  }) {
    final items = _currentQueue;
    final isDesktop = DesktopShellScope.isDesktopOf(context);
    final range = PageRange(itemCount: items.length, pageIndex: _pageIndex);
    final queue = pageSlice(items, range);
    _scrollToCurrentIfNeeded(range.pageIndex, currentIndex, range.start);
    final hasMultiplePages = range.pageCount > 1;
    // 页面级读取一次收藏集合，避免每个可见行各建一个异步查询。
    final favoriteSongs =
        ref.watch(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _buildQueueHeader(context, items.length),
          if (items.isEmpty)
            Expanded(
              child: EmptyWidget(
                icon: fallbackReason == null
                    ? kPlayQueueIcon
                    : CupertinoIcons.exclamationmark_circle,
                iconColor: fallbackReason == null ? null : AppColors.error,
                message: fallbackReason == null
                    ? S.of(context).queueEmpty
                    : S.of(context).queueLoadFailed,
              ),
            )
          else
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _wrapQueueScrollable(
                      ListView.builder(
                        controller: _queueScrollController,
                        itemCount: queue.length + (isDesktop && hasMultiplePages ? 1 : 0),
                        itemExtent: _queueTileHeight,
                        padding: EdgeInsets.only(
                          bottom: !isDesktop && range.pageCount > 1
                              ? PageNavigationBar.listBottomPadding
                              : MediaQuery.paddingOf(context).bottom + 12,
                        ),
                        itemBuilder: (context, index) {
                          if (index == queue.length) return _inlineQueuePager(range);
                          final item = queue[index];
                          final queueIndex = range.start + index;
                          final isPlaying = queueIndex == currentIndex;
                          final isDark = AppColors.isDark(context);
                          final accentText = AppColors.accentTextOf(context);
                          final song = MusicItem.fromJson(
                            item.extras ?? const {},
                          );
                          final row = _swipeNext(
                            itemKey: (queueIndex, item.id),
                            enabled: !isPlaying,
                            schedule: () => widget.playerService.queueNextAt(
                              queueIndex,
                              item,
                            ),
                            child: TvFocusable(
                              borderRadius: BorderRadius.circular(12),
                              onContextMenu: (_) => _startEditing(),
                              onTap: () async {
                                await _playAt(queueIndex);
                                if (context.mounted) Navigator.pop(context);
                              },
                              child: Container(
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 1,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                constraints: const BoxConstraints(
                                  minHeight: _queueTileHeight - 2,
                                ),
                                decoration: BoxDecoration(
                                  color: isPlaying
                                      ? AppColors.accentOf(
                                          context,
                                        ).withValues(
                                          alpha: isDark ? 0.14 : 0.09,
                                        )
                                      : null,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 28,
                                      child: Center(
                                        child: isPlaying
                                            ? KoyzeIcon(
                                                CupertinoIcons.play_fill,
                                                color: accentText,
                                                size: 20,
                                              )
                                            : Text(
                                                '${queueIndex + 1}',
                                                style: TextStyle(
                                                  color: AppColors.mutedText(
                                                    context,
                                                  ),
                                                  fontSize: 13,
                                                  fontFeatures: AppText.tabular,
                                                ),
                                              ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.title,
                                            style: TextStyle(
                                              color: isPlaying
                                                  ? accentText
                                                  : AppColors.onScaffold(
                                                      context,
                                                    ),
                                              fontSize: 14,
                                              fontWeight: isPlaying
                                                  ? FontWeight.w600
                                                  : FontWeight.w500,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            item.artist ?? '',
                                            style: TextStyle(
                                              color: AppColors.mutedText(
                                                context,
                                              ),
                                              fontSize: 12,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ],
                                      ),
                                    ),
                                    FavoriteButton(
                                      song: song,
                                      isFavorite: isFavoriteMusic(
                                        song,
                                        favoriteSongs,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                          return isDesktop && index == 0
                              ? _pageFocus.firstRow(row)
                              : row;
                        },
                      ),
                    ),
                  ),
                  if (!isDesktop && hasMultiplePages)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: PageNavigationBar(
                        pageIndex: range.pageIndex,
                        pageCount: range.pageCount,
                        onPageChanged: (pageIndex) {
                          _focusedPageForScroll = null;
                          setState(() => _pageIndex = pageIndex);
                        },
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PlayerCoverBackdrop extends ConsumerStatefulWidget {
  const _PlayerCoverBackdrop({required this.artwork});

  final String? artwork;

  @override
  ConsumerState<_PlayerCoverBackdrop> createState() =>
      _PlayerCoverBackdropState();
}

class _PlayerCoverBackdropState extends ConsumerState<_PlayerCoverBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: kFullPlayerArtworkSwitchDuration,
    value: 1,
  );

  /// 存的是封面地址而不是已经建好的 Widget：模糊档位可能在下一次构建前
  /// 就被拖动改变，缓存 Widget 会把旧的 sigma 一起锁在里面。
  String? _currentArtwork;
  String? _previousArtwork;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _currentArtwork = widget.artwork;
  }

  @override
  void didUpdateWidget(covariant _PlayerCoverBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.artwork == widget.artwork) return;
    final request = ++_request;
    if (widget.artwork != _currentArtwork) _switchTo(request, widget.artwork);
  }

  Future<void> _switchTo(int request, String? artwork) async {
    if (artwork != null && artwork.isNotEmpty) {
      // 与 PlayerBackdropArtwork 的 160px 解码档位保持一致，避免整图双解码。
      await precacheImage(
        ResizeImage.resizeIfNeeded(160, null, ArtworkNetworkImage(artwork)),
        context,
        onError: (_, __) => artwork = null,
      );
    }
    if (!mounted || _request != request || _currentArtwork == artwork) return;
    setState(() {
      _previousArtwork = _currentArtwork;
      _currentArtwork = artwork;
      _controller.value = 0;
    });
    await _controller.forward();
    if (!mounted) return;
    setState(() => _previousArtwork = null);
  }

  late final CurvedAnimation _curved = CurvedAnimation(
    parent: _controller,
    curve: MotionCurve.iosSpring,
  );

  @override
  void dispose() {
    _curved.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 背景罩层负责把封面极端亮/暗区域压回可读范围；前景文字和图标
    // 保持各自的主题色，不需要逐个对比度补丁。两档都由设置页暴露，
    // 因为封面的明暗分布差别太大，一档参数没法同时照顾所有专辑。
    final blur = PlayerBackdrop.effectiveBlur(
      ref.watch(playerBackdropBlurProvider),
    );
    final dim = GlassEffectConfig.playerBackdropScrimFor(
      CupertinoTheme.brightnessOf(context),
      opacity: PlayerBackdrop.clampScrim(
        ref.watch(playerBackdropScrimProvider),
      ),
    );
    final reduced = reduceMotion(context);
    // 只在播放时漂移：暂停时背景还在动会让人以为播放没停，而且一直跑动画
    // 等于让引擎永不休眠（pumpAndSettle 这类等待也就永远等不到静止）。
    final flowing =
        ref.watch(flowingBackdropProvider) &&
        (ref.watch(isPlayingProvider).valueOrNull ?? false);
    final current = PlayerBackdropArtwork(
      artwork: _currentArtwork,
      blur: blur,
      flowing: flowing,
    );
    final palette = ref.watch(coverPaletteProvider).valueOrNull;
    final scaffoldColor = AppColors.scaffold(context);
    final isDark = CupertinoTheme.brightnessOf(context) == Brightness.dark;
    // 无渐变暗角：仅用封面提取基底色与主题底色柔和混匀作为纯色背景基底。
    final baseColor = palette == null
        ? scaffoldColor
        : Color.lerp(scaffoldColor, palette.background, isDark ? 0.45 : 0.08)!;
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: baseColor),
          if (!reduced && _previousArtwork != null)
            FadeTransition(
              opacity: ReverseAnimation(_curved),
              child: PlayerBackdropArtwork(
                artwork: _previousArtwork,
                blur: blur,
                // 交叉淡入的那张不漂移：两张各按自己的相位动，接缝会跳。
                flowing: false,
              ),
            ),
          if (reduced)
            current
          else
            FadeTransition(opacity: _curved, child: current),
          ColoredBox(color: dim),
        ],
      ),
    );
  }
}

class _StaggeredFade extends StatelessWidget {
  const _StaggeredFade({
    required this.delay,
    required this.child,
    this.progress,
  });

  /// 淡入开始的进度阈值（0~1）。
  final double delay;
  final Widget child;

  /// 抓图时由播放器状态给一个固定在终态的进度，避免快照里控件是透明的。
  final ValueListenable<double>? progress;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: progress ?? playerRouteProgress,
      builder: (context, progress, _) {
        final t = delay >= 1
            ? 1.0
            : ((progress - delay) / (1 - delay)).clamp(0.0, 1.0);
        return Opacity(
          opacity: Curves.easeOutCubic.transform(t),
          child: Transform.translate(
            offset: Offset(0, 14 * (1 - Curves.easeOutCubic.transform(t))),
            child: child,
          ),
        );
      },
    );
  }
}

/// 平板/桌面/横屏右侧舞台的内嵌待播队列。
///
/// 大歌单（如数百首收藏）采用按需分页的无感连续滚动：界面上不放翻页栏，
/// 列表直接呈现完整 1–N 首，底层按 100 首/页懒加载并自动预取前后相邻页
///（LRU 最多常驻 5 页），兼顾低内存占用与丝滑跨页滚动；滚离当前歌曲后
/// 右下角自动浮现极简定位小圆键一键回到正在播放曲目。
class _StudioInlineQueue extends ConsumerStatefulWidget {
  const _StudioInlineQueue({
    super.key,
    required this.playerService,
    required this.currentMusic,
  });

  final PlayerService playerService;
  final MusicItem currentMusic;

  @override
  ConsumerState<_StudioInlineQueue> createState() => _StudioInlineQueueState();
}

class _StudioInlineQueueState extends ConsumerState<_StudioInlineQueue> {
  static const double _tileExtent = 52.0;
  static const double _desktopTileExtent = 58.0;
  static const int _pageSize = PageRange.defaultPageSize;
  static const int _maxCachedPages = 5;

  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<bool> _showLocateCurrent = ValueNotifier<bool>(false);
  final Map<int, List<MusicItem>> _pageCache = <int, List<MusicItem>>{};
  final List<int> _pageLru = <int>[];
  final Set<int> _loadingPages = <int>{};

  String? _trackedPlaylistId;
  int _trackedTotalCount = 0;
  int _activeCurrentIndex = -1;
  int? _desktopPage;
  final _pageFocus = PageTurnFocus();
  int _pageStart = 0;
  int _pageEnd = 0;
  int _columns = 1;
  double _activeTileExtent = _tileExtent;
  int _loadGeneration = 0;
  bool _hasAutoCentered = false;

  static int _columnsForWidth(double width) {
    if (width >= 680) return 3;
    if (width >= 440) return 2;
    return 1;
  }

  int _lazyCurrentIndex() {
    try {
      final lazyIndex =
          widget.playerService.mediaItem?.extras?['_lazyPlaylistIndex'];
      if (lazyIndex is int) return lazyIndex;
      final idx = widget.playerService.currentIndex;
      return idx >= 0 ? idx : 0;
    } catch (_) {
      return 0;
    }
  }

  String? _readLazyPlaylistId() {
    try {
      return widget.playerService.currentLazyPlaylistId;
    } catch (_) {
      return null;
    }
  }

  int _readLazySongCount() {
    try {
      return widget.playerService.currentLazyPlaylistSongCount;
    } catch (_) {
      return 0;
    }
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_updateLocateVisibility);
    _trackedPlaylistId = _readLazyPlaylistId();
    _trackedTotalCount = _readLazySongCount();
    if (_trackedPlaylistId != null && _trackedTotalCount > 0) {
      _warmAround(_trackedPlaylistId!, _lazyCurrentIndex(), _trackedTotalCount);
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_updateLocateVisibility);
    _scrollController.dispose();
    _showLocateCurrent.dispose();
    super.dispose();
  }

  void _syncPlaylistIfChanged(String? playlistId, int totalCount) {
    if (_trackedPlaylistId == playlistId && _trackedTotalCount == totalCount) {
      return;
    }
    final playlistChanged = _trackedPlaylistId != playlistId;
    _trackedPlaylistId = playlistId;
    _trackedTotalCount = totalCount;
    if (playlistChanged) {
      _loadGeneration++;
      _desktopPage = null;
      _pageCache.clear();
      _pageLru.clear();
      _loadingPages.clear();
      _hasAutoCentered = false;
      _showLocateCurrent.value = false;
    }
    if (playlistId != null && totalCount > 0) {
      _warmAround(playlistId, _lazyCurrentIndex(), totalCount);
    }
  }

  void _touchPage(int pageIndex) {
    _pageLru.remove(pageIndex);
    _pageLru.add(pageIndex);
    while (_pageLru.length > _maxCachedPages) {
      final evicted = _pageLru.removeAt(0);
      _pageCache.remove(evicted);
    }
  }

  void _warmAround(String playlistId, int itemIndex, int totalCount) {
    if (totalCount <= 0) return;
    final clamped = itemIndex.clamp(0, totalCount - 1);
    final page = clamped ~/ _pageSize;
    final pageCount = (totalCount + _pageSize - 1) ~/ _pageSize;
    _ensurePageLoaded(playlistId, page, totalCount);
    if (page > 0) _ensurePageLoaded(playlistId, page - 1, totalCount);
    if (page + 1 < pageCount) {
      _ensurePageLoaded(playlistId, page + 1, totalCount);
    }
  }

  void _ensurePageLoaded(String playlistId, int pageIndex, int totalCount) {
    if (pageIndex < 0 || pageIndex * _pageSize >= totalCount) return;
    if (_pageCache.containsKey(pageIndex)) {
      _touchPage(pageIndex);
      return;
    }
    if (!_loadingPages.add(pageIndex)) return;
    final generation = _loadGeneration;
    Future<void>(() async {
      try {
        final page = await ref
            .read(playlistServiceProvider)
            .getSongsPage(
              playlistId,
              offset: pageIndex * _pageSize,
              limit: _pageSize,
            );
        if (!mounted || generation != _loadGeneration) return;
        setState(() {
          _pageCache[pageIndex] = page.songs;
          _touchPage(pageIndex);
        });
      } catch (_) {
        // 忽略偶发读取失败，下次滚入时会自动重试。
      } finally {
        _loadingPages.remove(pageIndex);
      }
    });
  }

  double _targetOffsetFor(int index) {
    final position = _scrollController.position;
    final row = index ~/ _columns;
    final extent = _activeTileExtent;
    return (row * extent - (position.viewportDimension - extent) / 2)
        .clamp(0.0, position.maxScrollExtent);
  }

  void _updateLocateVisibility() {
    if (!_scrollController.hasClients || _activeCurrentIndex < 0) {
      if (_showLocateCurrent.value) _showLocateCurrent.value = false;
      return;
    }
    final position = _scrollController.position;
    final row = (_activeCurrentIndex - _pageStart) ~/ _columns;
    final extent = _activeTileExtent;
    final itemTop = row * extent;
    final itemBottom = itemTop + extent;
    final viewTop = position.pixels;
    final viewBottom = viewTop + position.viewportDimension;
    final margin = position.viewportDimension * 0.35;
    final offscreen =
        _activeCurrentIndex < _pageStart || _activeCurrentIndex >= _pageEnd ||
        itemBottom < viewTop - margin || itemTop > viewBottom + margin;
    if (_showLocateCurrent.value != offscreen) {
      _showLocateCurrent.value = offscreen;
    }
  }

  void _autoCenterIfNeeded(int currentIndex) {
    if (_hasAutoCentered || currentIndex < 0) return;
    _hasAutoCentered = true;
    void jumpToCurrent() {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(_targetOffsetFor(currentIndex));
      _updateLocateVisibility();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_scrollController.hasClients) {
        _hasAutoCentered = false;
        WidgetsBinding.instance.addPostFrameCallback((_) => jumpToCurrent());
        return;
      }
      jumpToCurrent();
    });
  }

  void _scrollToCurrentAnimated() {
    if (!_scrollController.hasClients || _activeCurrentIndex < 0) return;
    HapticFeedback.selectionClick();
    if (_trackedPlaylistId != null && _trackedTotalCount > 0) {
      _warmAround(
        _trackedPlaylistId!,
        _activeCurrentIndex,
        _trackedTotalCount,
      );
    }
    if (_activeCurrentIndex < _pageStart || _activeCurrentIndex >= _pageEnd) {
      setState(() {
        _desktopPage = _activeCurrentIndex ~/ _pageSize;
        _hasAutoCentered = false;
      });
      return;
    }
    _scrollController.animateTo(
      _targetOffsetFor(_activeCurrentIndex - _pageStart),
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _playLazyAt(
    String playlistId,
    int songCount,
    int globalIndex,
  ) async {
    final library = ref.read(playlistServiceProvider);
    await widget.playerService.playPagedPlaylist(
      songCount: songCount,
      startIndex: globalIndex,
      playlistId: playlistId,
      manual: true,
      loadPage: (offset, limit) async {
        final page = await library.getSongsPage(
          playlistId,
          offset: offset,
          limit: limit,
        );
        return page.songs;
      },
    );
  }

  Widget _buildPlaceholderRow(BuildContext context, int displayNumber) {
    final muted = AppColors.mutedText(context);
    final bar = AppColors.onScaffold(
      context,
    ).withValues(alpha: AppColors.isDark(context) ? 0.08 : 0.07);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          SizedBox(
            width: 28,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '$displayNumber',
                  style: TextStyle(
                    color: muted.withValues(alpha: 0.55),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    fontFeatures: AppText.tabular,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 112,
                  height: 11,
                  decoration: BoxDecoration(
                    color: bar,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  width: 68,
                  height: 9,
                  decoration: BoxDecoration(
                    color: bar,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(
    BuildContext context, {
    required int displayNumber,
    required String title,
    required String subtitle,
    required bool isCurrent,
    required VoidCallback? onTap,
  }) {
    final isDark = AppColors.isDark(context);
    final accent = AppColors.accentOf(context);
    final accentText = AppColors.accentTextOf(context);
    final on = AppColors.onScaffold(context);
    final muted = AppColors.mutedText(context);
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: isCurrent
            ? BoxDecoration(
                color: accent.withValues(alpha: isDark ? 0.16 : 0.12),
                borderRadius: BorderRadius.circular(12),
              )
            : null,
        child: Row(
          children: [
            SizedBox(
              width: 28,
              child: Center(
                child: isCurrent
                    ? KoyzeIcon(
                        CupertinoIcons.waveform,
                        size: 16,
                        color: accentText,
                      )
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '$displayNumber',
                          style: TextStyle(
                            color: muted,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            fontFeatures: AppText.tabular,
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isCurrent ? accentText : on,
                      fontSize: 13.5,
                      fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: muted, fontSize: 11.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _wrapWithLocateButton(
    BuildContext context,
    Widget list, {
    required double footerHeight,
  }) {
    final isDark = AppColors.isDark(context);
    final accentText = AppColors.accentTextOf(context);
    final surface = (isDark ? const Color(0xFF1E222A) : CupertinoColors.white)
        .withValues(alpha: isDark ? 0.86 : 0.90);
    return Stack(
      children: [
        Positioned.fill(child: list),
        Positioned(
          right: 8,
          bottom: 10 + footerHeight,
          child: ValueListenableBuilder<bool>(
            valueListenable: _showLocateCurrent,
            builder: (context, visible, child) {
              return IgnorePointer(
                ignoring: !visible,
                child: AnimatedOpacity(
                  opacity: visible ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  child: AnimatedScale(
                    scale: visible ? 1.0 : 0.86,
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOut,
                    child: child,
                  ),
                ),
              );
            },
            child: Pressable(
              semanticLabel: S.of(context).en ? 'Locate playing' : '定位当前歌曲',
              scale: 0.94,
              borderRadius: BorderRadius.circular(999),
              onTap: _scrollToCurrentAnimated,
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: surface,
                  shape: BoxShape.circle,
                  border: Border.fromBorderSide(
                    AppGlass.hairline(context, emphasized: true),
                  ),
                  boxShadow: AppGlass.shadowFor(
                    context,
                    style: AppGlassStyle.chrome,
                  ),
                ),
                child: Center(
                  child: KoyzeIcon(
                    CupertinoIcons.scope,
                    size: 16,
                    color: accentText,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDesktopTableHeader(
    BuildContext context, {
    required bool showAlbum,
  }) {
    final isDark = AppColors.isDark(context);
    final muted = AppColors.mutedText(context);
    final headerStyle = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
      color: muted,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
          child: Row(
            children: [
              SizedBox(
                width: 34,
                child: Center(child: Text('#', style: headerStyle)),
              ),
              const SizedBox(width: 10),
              Expanded(flex: 5, child: Text('歌曲', style: headerStyle)),
              const SizedBox(width: 12),
              Expanded(flex: 3, child: Text('歌手', style: headerStyle)),
              if (showAlbum) ...[
                const SizedBox(width: 12),
                Expanded(flex: 3, child: Text('专辑', style: headerStyle)),
              ],
              const SizedBox(width: 10),
              SizedBox(
                width: 82,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text('时长', style: headerStyle),
                ),
              ),
            ],
          ),
        ),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 6),
          height: 0.5,
          color: AppColors.onScaffold(
            context,
          ).withValues(alpha: isDark ? 0.10 : 0.08),
        ),
      ],
    );
  }

  Widget _buildDesktopPlaceholderRow(
    BuildContext context,
    int displayNumber, {
    required bool showAlbum,
  }) {
    final muted = AppColors.mutedText(context);
    final bar = AppColors.onScaffold(
      context,
    ).withValues(alpha: AppColors.isDark(context) ? 0.08 : 0.07);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Center(
              child: Text(
                '$displayNumber',
                style: TextStyle(
                  color: muted.withValues(alpha: 0.55),
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  fontFeatures: AppText.tabular,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 5,
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: bar,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: 128,
                      height: 12,
                      decoration: BoxDecoration(
                        color: bar,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 3,
            child: Align(
              alignment: Alignment.centerLeft,
              child: Container(
                width: 72,
                height: 11,
                decoration: BoxDecoration(
                  color: bar,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
          if (showAlbum) ...[
            const SizedBox(width: 12),
            Expanded(
              flex: 3,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  width: 84,
                  height: 11,
                  decoration: BoxDecoration(
                    color: bar,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(width: 10),
          SizedBox(
            width: 82,
            child: Align(
              alignment: Alignment.centerRight,
              child: Container(
                width: 34,
                height: 11,
                decoration: BoxDecoration(
                  color: bar,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResponsiveList({
    required BuildContext context,
    required int totalCount,
    required int currentIndex,
    required Widget Function(
      BuildContext context,
      int globalIndex,
      bool isDesktop,
      bool showAlbum,
    )
    itemBuilder,
  }) {
    final isDesktop = DesktopShellScope.isDesktopOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = isDesktop ? 1 : _columnsForWidth(constraints.maxWidth);
        final tileExtent = isDesktop ? _desktopTileExtent : _tileExtent;
        final showAlbum = isDesktop && constraints.maxWidth >= 520;
        if (_columns != columns || _activeTileExtent != tileExtent) {
          _columns = columns;
          _activeTileExtent = tileExtent;
          _hasAutoCentered = false;
        }
        _activeCurrentIndex = currentIndex;
        final range = PageRange(
          itemCount: totalCount,
          pageIndex: isDesktop ? (_desktopPage ??= currentIndex < 0 ? 0 : currentIndex ~/ _pageSize) : 0,
          pageSize: isDesktop ? _pageSize : totalCount,
        );
        _pageStart = range.start;
        _pageEnd = range.end;
        if (currentIndex >= range.start && currentIndex < range.end) {
          _autoCenterIfNeeded(currentIndex - range.start);
        }
        final rowCount = (range.length + columns - 1) ~/ columns;
        final listView = ListView.builder(
          controller: _scrollController,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          itemExtent: tileExtent,
          itemCount: rowCount + (range.pageCount > 1 ? 1 : 0),
          itemBuilder: (context, rowIndex) {
            if (rowIndex == rowCount) {
              return PageNavigationBar(
                inline: true, pageIndex: range.pageIndex, pageCount: range.pageCount,
                onPageChanged: (page) {
                  _pageFocus.prepare(context);
                  _scrollController.jumpTo(0);
                  setState(() => _desktopPage = page);
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) _updateLocateVisibility();
                  });
                },
              );
            }
            if (columns == 1) {
              final row = itemBuilder(context, range.start + rowIndex, isDesktop, showAlbum);
              return rowIndex == 0 && row is _DesktopStudioQueueRow
                  ? _pageFocus.firstRow(row)
                  : row;
            }
            final start = rowIndex * columns;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var c = 0; c < columns; c++) ...[
                  if (c > 0) const SizedBox(width: 8),
                  Expanded(
                    child: start + c < totalCount
                        ? itemBuilder(context, start + c, isDesktop, showAlbum)
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            );
          },
        );
        final list = ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: listView,
        );
        final wrapped = _wrapWithLocateButton(
          context,
          list,
          footerHeight: range.pageCount > 1 ? tileExtent : 0,
        );
        if (!isDesktop) return wrapped;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildDesktopTableHeader(context, showAlbum: showAlbum),
            Expanded(child: wrapped),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(currentMediaItemProvider);
    final isDesktop = DesktopShellScope.isDesktopOf(context);
    final favoriteSongs = isDesktop
        ? (ref.watch(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[])
        : const <MusicItem>[];
    final muted = AppColors.mutedText(context);
    final lazyPlaylistId = _readLazyPlaylistId();

    var queue = const <MediaItem>[];
    var currentIndex = -1;
    try {
      queue = widget.playerService.queue;
      currentIndex = widget.playerService.currentIndex;
    } catch (_) {
      queue = const <MediaItem>[];
      currentIndex = -1;
    }

    if (lazyPlaylistId != null) {
      final lazySongCount = _readLazySongCount();
      final totalCount = lazySongCount > 0 ? lazySongCount : queue.length;
      _syncPlaylistIfChanged(lazyPlaylistId, totalCount);
      if (totalCount <= 0) {
        return Center(
          child: Text(
            S.of(context).queueEmpty,
            style: TextStyle(color: muted, fontSize: 14),
          ),
        );
      }

      final lazyCurrent = _lazyCurrentIndex().clamp(0, totalCount - 1);
      return _buildResponsiveList(
        context: context,
        totalCount: totalCount,
        currentIndex: lazyCurrent,
        itemBuilder: (context, globalIndex, desktopMode, showAlbum) {
          final pageIndex = globalIndex ~/ _pageSize;
          final offsetInPage = globalIndex % _pageSize;
          final cachedPage = _pageCache[pageIndex];
          if (cachedPage == null) {
            _ensurePageLoaded(lazyPlaylistId, pageIndex, totalCount);
            return desktopMode
                ? _buildDesktopPlaceholderRow(
                    context,
                    globalIndex + 1,
                    showAlbum: showAlbum,
                  )
                : _buildPlaceholderRow(context, globalIndex + 1);
          }
          // 临近页首/页尾时静默预取相邻页，跨页滚动零卡顿。
          if (offsetInPage < 24 && pageIndex > 0) {
            _ensurePageLoaded(lazyPlaylistId, pageIndex - 1, totalCount);
          } else if (offsetInPage > _pageSize - 24 &&
              (pageIndex + 1) * _pageSize < totalCount) {
            _ensurePageLoaded(lazyPlaylistId, pageIndex + 1, totalCount);
          }
          if (offsetInPage >= cachedPage.length) {
            return desktopMode
                ? _buildDesktopPlaceholderRow(
                    context,
                    globalIndex + 1,
                    showAlbum: showAlbum,
                  )
                : _buildPlaceholderRow(context, globalIndex + 1);
          }
          final song = cachedPage[offsetInPage];
          final isCurrent = globalIndex == lazyCurrent;
          void onTap() {
            HapticFeedback.selectionClick();
            _playLazyAt(lazyPlaylistId, totalCount, globalIndex);
          }

          if (desktopMode) {
            return _DesktopStudioQueueRow(
              displayNumber: globalIndex + 1,
              song: song,
              isCurrent: isCurrent,
              isFavorite: isFavoriteMusic(song, favoriteSongs),
              showAlbum: showAlbum,
              onTap: onTap,
              onContextMenu: (pos) => showDesktopSongContextMenu(
                context: context,
                ref: ref,
                globalPosition: pos,
                song: song,
                onPlay: onTap,
              ),
            );
          }
          return _buildRow(
            context,
            displayNumber: globalIndex + 1,
            title: song.name,
            subtitle: song.singer,
            isCurrent: isCurrent,
            onTap: onTap,
          );
        },
      );
    }

    _syncPlaylistIfChanged(null, queue.length);
    if (queue.isEmpty) {
      return Center(
        child: Text(
          S.of(context).queueEmpty,
          style: TextStyle(color: muted, fontSize: 14),
        ),
      );
    }

    return _buildResponsiveList(
      context: context,
      totalCount: queue.length,
      currentIndex: currentIndex,
      itemBuilder: (context, index, desktopMode, showAlbum) {
        final mediaItem = queue[index];
        final isCurrent = index == currentIndex;
        void onTap() {
          HapticFeedback.selectionClick();
          widget.playerService.setQueue(
            queue.map((e) => MusicItem.fromJson(e.extras ?? {})).toList(),
            startIndex: index,
            manualPlayName: mediaItem.title,
          );
        }

        if (desktopMode) {
          final extras = mediaItem.extras;
          final song = extras != null && extras.isNotEmpty
              ? MusicItem.fromJson(Map<String, dynamic>.from(extras))
              : MusicItem(
                  id: mediaItem.id,
                  name: mediaItem.title,
                  singer: mediaItem.artist ?? '',
                  album: mediaItem.album ?? '',
                  duration: mediaItem.duration ?? Duration.zero,
                  source: 'unknown',
                  artwork: mediaItem.artUri?.toString(),
                );
          return _DesktopStudioQueueRow(
            displayNumber: index + 1,
            song: song,
            isCurrent: isCurrent,
            isFavorite: isFavoriteMusic(song, favoriteSongs),
            showAlbum: showAlbum,
            onTap: onTap,
            onContextMenu: (pos) => showDesktopSongContextMenu(
              context: context,
              ref: ref,
              globalPosition: pos,
              song: song,
              onPlay: onTap,
            ),
          );
        }
        return _buildRow(
          context,
          displayNumber: index + 1,
          title: mediaItem.title,
          subtitle: mediaItem.artist ?? '',
          isCurrent: isCurrent,
          onTap: onTap,
        );
      },
    );
  }
}

class _DesktopStudioQueueRow extends StatefulWidget {
  const _DesktopStudioQueueRow({
    required this.displayNumber,
    required this.song,
    required this.isCurrent,
    required this.isFavorite,
    required this.showAlbum,
    required this.onTap,
    required this.onContextMenu,
  });

  final int displayNumber;
  final MusicItem song;
  final bool isCurrent;
  final bool isFavorite;
  final bool showAlbum;
  final VoidCallback onTap;
  final ValueChanged<Offset> onContextMenu;

  @override
  State<_DesktopStudioQueueRow> createState() => _DesktopStudioQueueRowState();
}

class _DesktopStudioQueueRowState extends State<_DesktopStudioQueueRow> {
  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final accent = AppColors.accentOf(context);
    final accentText = AppColors.accentTextOf(context);
    final on = AppColors.onScaffold(context);
    final secondary = AppColors.secondaryText(context);
    final muted = AppColors.mutedText(context);
    final durationText = formatSongDuration(widget.song.effectiveDuration);
    final albumText = widget.song.album.trim();

    return TvFocusable(
      onTap: widget.onTap,
      onContextMenu: widget.onContextMenu,
      borderRadius: BorderRadius.circular(10),
      builder: (context, focused, hovered) {
        final active = hovered || focused;
        Color? bg;
        if (widget.isCurrent) {
          bg = accent.withValues(alpha: isDark ? 0.16 : 0.11);
        } else if (active) {
          bg = on.withValues(alpha: isDark ? 0.065 : 0.045);
        }

        return Container(
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 34,
                child: Center(
                  child: widget.isCurrent
                      ? KoyzeIcon(
                          CupertinoIcons.waveform,
                          size: 16,
                          color: accentText,
                        )
                      : active
                      ? KoyzeIcon(
                          CupertinoIcons.play_fill,
                          size: 14,
                          color: accentText,
                        )
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            '${widget.displayNumber}',
                            style: TextStyle(
                              color: muted,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              fontFeatures: AppText.tabular,
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 5,
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SongArtwork(
                        widget.song,
                        width: 40,
                        height: 40,
                        cacheWidth: 112,
                        deferDuringEntrance: false,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.song.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: widget.isCurrent ? accentText : on,
                          fontSize: 14.5,
                          fontWeight: widget.isCurrent
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 3,
                child: Text(
                  widget.song.singer,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: secondary, fontSize: 13.5),
                ),
              ),
              if (widget.showAlbum) ...[
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Text(
                    albumText.isNotEmpty ? albumText : '—',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: muted, fontSize: 13),
                  ),
                ),
              ],
              const SizedBox(width: 10),
              SizedBox(
                width: 82,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    AnimatedOpacity(
                      opacity: (active || widget.isFavorite) ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 120),
                      child: IgnorePointer(
                        ignoring: !active && !widget.isFavorite,
                        child: FavoriteButton(
                          song: widget.song,
                          isFavorite: widget.isFavorite,
                          iconSize: 16.5,
                          buttonExtent: 28,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    SizedBox(
                      width: 48,
                      child: Text(
                        durationText.isNotEmpty ? durationText : '—',
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          color: muted,
                          fontSize: 13,
                          fontFeatures: AppText.tabular,
                        ),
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

/// TV 遥控器长按左右方向键快速步进时，在 `seekConfirmed` 返回前累加目标位置，
/// 避免每次按键都从同一冻结位置重复计算导致卡步。
class _TvSteppedSeekTrack extends StatefulWidget {
  const _TvSteppedSeekTrack({
    required this.basePosition,
    required this.duration,
    required this.onSeek,
    required this.child,
  });

  final Duration basePosition;
  final Duration duration;
  final ValueChanged<Duration> onSeek;
  final Widget child;

  @override
  State<_TvSteppedSeekTrack> createState() => _TvSteppedSeekTrackState();
}

class _TvSteppedSeekTrackState extends State<_TvSteppedSeekTrack> {
  Duration? _pendingTarget;
  DateTime? _lastStepAt;

  void _handleStep(int step) {
    final now = DateTime.now();
    final base =
        (_pendingTarget != null &&
            _lastStepAt != null &&
            now.difference(_lastStepAt!) < const Duration(milliseconds: 900))
        ? _pendingTarget!
        : widget.basePosition;
    final nextMs = (base.inMilliseconds + step * 10 * 1000).clamp(
      0,
      widget.duration.inMilliseconds,
    );
    final next = Duration(milliseconds: nextMs);
    _pendingTarget = next;
    _lastStepAt = now;
    widget.onSeek(next);
  }

  @override
  Widget build(BuildContext context) {
    return TvAdjustableTrack(onStep: _handleStep, child: widget.child);
  }
}
