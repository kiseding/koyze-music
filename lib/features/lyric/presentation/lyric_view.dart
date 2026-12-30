import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:koyze/l10n/app_strings.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/physics.dart' show FrictionSimulation, ScrollSpringSimulation;
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/koyze_icon.dart';
import '../domain/lyric.dart';
import '../presentation/lyric_provider.dart';
import 'interlude_dots.dart';
import 'lyric_effects.dart';
import 'lyric_font_provider.dart';
import 'lyric_text_align.dart';
import 'word_motion.dart';
import '../../player/presentation/player_provider.dart';
import '../../settings/presentation/settings_provider.dart';
import '../../player/domain/music_item.dart';
import '../../../core/motion/motion_tokens.dart';
import '../../../core/widgets/loading_widget.dart';

String _formatLyricTime(Duration duration) {
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}

class LyricView extends ConsumerStatefulWidget {
  final bool isFullScreen;
  final double? horizontalPadding;

  const LyricView({
    super.key,
    this.isFullScreen = false,
    this.horizontalPadding,
  });

  @override
  ConsumerState<LyricView> createState() => _LyricViewState();
}

class _LyricViewState extends ConsumerState<LyricView>
    with SingleTickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
  int _lastScrolledIndex = -1;
  int _wheelFocusedIndex = -1;
  double _lastStageWidth = 0.0;
  double _lastItemExtent = 0.0;
  bool _hasTranslation = false;
  String _lyricsIdentity = '';
  bool _isUserScrolling = false;
  bool _programmaticScroll = false;

  /// 1.0 = 正常跟唱（景深虚化 + 远行渐隐）；0.0 = 用户手动滚词浏览（全行清晰）。
  late final AnimationController _focusBlurController = AnimationController(
    vsync: this,
    value: 1.0,
  );

  /// 是否已经完整显示过一次歌词。首屏那次不播入场动画（页面转场已经够了），
  /// 之后每次从加载态回到歌词都算换歌，值得播。
  bool _entrancePlayedOnce = false;

  Timer? _resumeFollowTimer;

  bool get _shortFullScreen {
    if (!widget.isFullScreen || !mounted) return false;
    return MediaQuery.sizeOf(context).height < 520;
  }

  double get _baseItemExtent =>
      widget.isFullScreen ? (_shortFullScreen ? 48.0 : 64.0) : 44.0;
  double get _verticalPadding =>
      widget.isFullScreen ? (_shortFullScreen ? 68.0 : 150.0) : 80.0;

  double _stageScaleForWidth(double width) {
    if (!widget.isFullScreen || !width.isFinite) return 1.0;
    if (width >= 600) return 1.24;
    if (width >= 440) return 1.14;
    return 1.0;
  }

  /// 行高随内容与字号变化。
  ///
  /// `ListView.builder` 用了 [itemExtent]，滚动定位才能靠 `index * extent` 直接
  /// 算出来（未构建的行拿不到 `RenderObject`）。代价是每行高度必须一致：多出
  /// 音译/翻译一行以及当前行两行折行时要把整个行高一起抬高，避免被裁掉。
  double _itemExtent(Lyrics lyrics, double scale, {double? stageWidth}) {
    final textScale = mounted
        ? MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 2.0)
        : 1.0;
    final stageScale = _stageScaleForWidth(stageWidth ?? _lastStageWidth);
    return (_baseItemExtent * scale * stageScale +
            (_hasTranslation ? 18.0 * scale * stageScale : 0.0)) *
        textScale;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToCurrent(force: true),
    );
  }

  void _setUserScrolling(bool active) {
    if (_isUserScrolling == active) return;
    _isUserScrolling = active;
    final target = active ? 0.0 : 1.0;
    if (!mounted || reduceMotion(context)) {
      _focusBlurController.value = target;
      return;
    }
    _focusBlurController.animateTo(
      target,
      duration: active
          ? const Duration(milliseconds: 160)
          : const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _enterManualScroll() {
    _resumeFollowTimer?.cancel();
    if (!_isUserScrolling) {
      _wheelFocusedIndex = _nearestWheelIndex();
    }
    _setUserScrolling(true);
  }

  int _nearestWheelIndex({Lyrics? lyrics, double? itemExtent}) {
    final resolvedLyrics = lyrics ?? ref.read(displayLyricsProvider);
    if (resolvedLyrics == null ||
        resolvedLyrics.isEmpty ||
        !_scrollController.hasClients) {
      return -1;
    }
    final resolvedExtent =
        itemExtent ??
        (_lastItemExtent > 0
            ? _lastItemExtent
            : _itemExtent(resolvedLyrics, ref.read(lyricScaleProvider)));
    if (resolvedExtent <= 0) return -1;
    final rawIndex = (_scrollController.position.pixels / resolvedExtent)
        .round();
    return rawIndex.clamp(0, resolvedLyrics.lines.length - 1);
  }

  void _updateWheelHaptic() {
    if (!_isUserScrolling || _programmaticScroll) return;
    final focused = _nearestWheelIndex();
    if (focused < 0 || focused == _wheelFocusedIndex) return;
    _wheelFocusedIndex = focused;
    unawaited(HapticFeedback.selectionClick());
  }

  void _scheduleResumeFollow() {
    _resumeFollowTimer?.cancel();
    _resumeFollowTimer = Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      _wheelFocusedIndex = -1;
      _setUserScrolling(false);
      _lastScrolledIndex = -1;
      _scrollToCurrent(force: true);
    });
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification is UserScrollNotification) {
      if (notification.direction != ScrollDirection.idle) {
        _programmaticScroll = false;
        _enterManualScroll();
      }
    } else if (notification is ScrollStartNotification) {
      if (notification.dragDetails != null || !_programmaticScroll) {
        _programmaticScroll = false;
        _enterManualScroll();
      }
    } else if (notification is ScrollUpdateNotification) {
      _updateWheelHaptic();
    } else if (notification is ScrollEndNotification) {
      if (_isUserScrolling && !_programmaticScroll) {
        _scheduleResumeFollow();
      }
    }
    return false;
  }

  @override
  void dispose() {
    _resumeFollowTimer?.cancel();
    _focusBlurController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToCurrent({bool force = false}) {
    if (!mounted) return;
    final idx = ref.read(currentLineIndexProvider);
    final lyrics = ref.read(currentLyricProvider);
    if (lyrics.isEmpty || idx < 0) return;
    if (!force && (_isUserScrolling || idx == _lastScrolledIndex)) return;
    _lastScrolledIndex = idx;
    _scrollToLine(idx);
  }

  void _scrollToLine(int index, {double? extent, double? align}) {
    if (!_scrollController.hasClients) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToLine(index, extent: extent, align: align);
      });
      return;
    }
    final position = _scrollController.position;
    final itemExtent =
        extent ??
        _itemExtent(
          ref.read(currentLyricProvider),
          ref.read(lyricScaleProvider),
        );
    // 顶部留白与 anchor 对齐，因此第 index 行恰好落在滚轮中心时的滚动位移就是 index * itemExtent。
    final target = (index * itemExtent).clamp(0.0, position.maxScrollExtent);

    _programmaticScroll = true;
    if (reduceMotion(context)) {
      _scrollController.jumpTo(target);
      _programmaticScroll = false;
      return;
    }
    _scrollController
        .animateTo(
          target,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          _programmaticScroll = false;
        });
  }

  @override
  Widget build(BuildContext context) {
    final loadState = ref.watch(currentLyricLoadProvider);
    final lyrics = ref.watch(displayLyricsProvider);
    final showWords = ref.watch(lyricWordModeProvider) != LyricWordMode.off;
    final currentLineIndex = ref.watch(currentLineIndexProvider);
    // 高亮和间奏点按歌词时间戳推进，列表可以提前滚到下一句。
    final timedLineIndex = ref.watch(timedLineIndexProvider);
    final currentMusic = ref.watch(currentMusicProvider);

    final primary = AppColors.onScaffold(context);
    final secondary = AppColors.secondaryText(context);
    final muted = AppColors.mutedText(context);
    final accent = AppColors.accentOf(context);

    // 换歌/重载歌词时强制滚到当前行，同时缓存是否有译文避免每帧 O(N) 扫描。
    final identity = '${currentMusic?.id ?? ''}:${lyrics.raw.hashCode}';
    if (identity != _lyricsIdentity) {
      _lyricsIdentity = identity;
      _hasTranslation = lyrics.lines.any(
        (line) => line.translation != null && line.translation!.isNotEmpty,
      );
      _lastScrolledIndex = -1;
      _resumeFollowTimer?.cancel();
      _isUserScrolling = false;
      _focusBlurController.value = 1.0;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToCurrent(force: true);
      });
    } else if (currentLineIndex != _lastScrolledIndex &&
        currentLineIndex >= 0 &&
        !_isUserScrolling) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _scrollToCurrent();
      });
    }

    if (loadState.isLoading) {
      return _buildStatusState(
        icon: AppLoadingIndicator(strokeWidth: 2.5, color: accent),
        title: S.of(context).lyricsLoading,
        message: currentMusic == null
            ? S.of(context).fetchingLyrics
            : '${currentMusic.name} - ${currentMusic.singer}',
        primary: primary,
        muted: muted,
        secondary: secondary,
      );
    }

    if (loadState.error != null) {
      return _buildStatusState(
        icon: KoyzeIcon(CupertinoIcons.exclamationmark_circle, size: 34, color: muted),
        title: S.of(context).lyricsFailed,
        message: S.of(context).checkNetwork,
        actionLabel: S.of(context).retry,
        onAction: () => _retryLyric(currentMusic),
        primary: primary,
        muted: muted,
        secondary: secondary,
      );
    }

    if (lyrics.isEmpty) {
      return _buildStatusState(
        icon: KoyzeIcon(CupertinoIcons.music_note, size: 34, color: muted),
        title: S.of(context).lyricsEmpty,
        message: currentMusic != null
            ? '${currentMusic.name} - ${currentMusic.singer}'
            : S.of(context).lyricsUnavailable,
        actionLabel: S.of(context).searchLyrics,
        onAction: () => _retryLyric(currentMusic),
        primary: primary,
        muted: muted,
        secondary: secondary,
      );
    }

    final scale = ref.watch(lyricScaleProvider);
    final align = ref.watch(lyricAlignProvider);
    final textAlign = ref.watch(lyricTextAlignProvider);
    final showTranslation = ref.watch(lyricTranslationProvider);
    final blurAmount = ref.watch(lyricBlurProvider);
    final wordEffect = ref.watch(lyricWordEffectProvider);
    // 进到这一段说明歌词已经拿到并要画出来了。置位放在 build 里而不是动画
    // 结束回调里：动画中途被打断（用户马上又切歌）也不该让下一首歌少播一次。
    final playEntranceOnMount = _entrancePlayedOnce;
    _entrancePlayedOnce = true;
    final entrance =
        LyricEntranceStyle.values[ref.watch(lyricEntranceProvider).clamp(0, 3)];
    // 自定义字体的字体族是异步注册的：没注册好之前 family 为 null，退回主题
    // 字体，注册完成后这个 provider 一变，整段歌词就换成新字体。
    final lyricFamily = ref.watch(lyricFontProvider).family;
    final upcomingColor = AppColors.isDark(context) ? AppColors.white : primary;
    final restInactiveColor = widget.isFullScreen
        ? primary.withValues(alpha: 0.35)
        : muted;
    final browseInactiveColor = primary.withValues(
      alpha: widget.isFullScreen ? 0.78 : 0.80,
    );
    final restTransColor = muted.withValues(alpha: 0.55);
    final browseTransColor = secondary.withValues(alpha: 0.78);

    final currentText =
        currentLineIndex >= 0 && currentLineIndex < lyrics.lines.length
        ? lyrics.lines[currentLineIndex].text
        : '';
    final previousIndex = lyrics.isEmpty || currentLineIndex < 0
        ? -1
        : (currentLineIndex - 1).clamp(0, lyrics.lines.length - 1);
    final nextIndex = lyrics.isEmpty || currentLineIndex < 0
        ? -1
        : (currentLineIndex + 1).clamp(0, lyrics.lines.length - 1);

    final interlude = _resolveInterlude(lyrics, timedLineIndex);
    // 用 LayoutBuilder 拿到精确视口高度，把首行和末行的上下留白精确对齐到
    // 滚轮锚点：第 index 行的吸附位置恒等于 index * itemExtent，首行到末行
    // 每一句都能完整滚进滚轮选中条正中。
    final lyricStack = LayoutBuilder(
      builder: (context, constraints) {
        final rawWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 0.0;
        _lastStageWidth = rawWidth;
        final stageScale = _stageScaleForWidth(rawWidth);
        final wideStage = widget.isFullScreen && rawWidth >= 440;
        final itemExtent = _itemExtent(lyrics, scale, stageWidth: rawWidth);
        _lastItemExtent = itemExtent;
        final viewport = constraints.maxHeight.isFinite &&
                constraints.maxHeight > 0
            ? constraints.maxHeight
            : 0.0;
        // 横屏全屏矮视口下将锚点严格居中（0.5），与左侧封面、中栏播放键保持同一水平中线；
        // 并按 (viewport - itemExtent) * align 计算留白，使当前行几何中心精确落在锚点上。
        final effectiveAlign =
            (widget.isFullScreen && viewport > 0 && viewport < 420)
            ? 0.5
            : align;
        final topPad = viewport > 0
            ? ((viewport - itemExtent) * effectiveAlign).clamp(0.0, viewport)
            : _verticalPadding;
        final bottomPad = viewport > 0
            ? math.max(0.0, viewport - topPad - itemExtent)
            : _verticalPadding;

        final lineHorizontalPadding =
            widget.horizontalPadding ??
            (constraints.maxWidth.isFinite && constraints.maxWidth < 280
                ? 14.0
                : 24.0);
        final bandHorizontalInset = widget.horizontalPadding != null
            ? widget.horizontalPadding!.clamp(0.0, 12.0)
            : (constraints.maxWidth.isFinite && constraints.maxWidth < 280
                  ? 4.0
                  : 12.0);

        final lyricList = NotificationListener<ScrollNotification>(
          onNotification: _handleScrollNotification,
          child: AnimatedBuilder(
            animation: _focusBlurController,
            builder: (context, _) {
              final focus = _focusBlurController.value.clamp(0.0, 1.0);
              final wheel = 1.0 - focus;
              final reduced = reduceMotion(context);
              final inactiveColor = Color.lerp(
                browseInactiveColor,
                restInactiveColor,
                focus,
              )!;
              final inactiveTransBase = Color.lerp(
                browseTransColor,
                restTransColor,
                focus,
              )!;
              final effectiveBlurAmount = blurAmount * focus;

              Color fadeByDistance(Color base, int index) {
                if (currentLineIndex < 0 || focus <= 0.001) return base;
                final distance = (index - currentLineIndex).abs();
                if (distance <= 1) return base;
                // 远处歌词自然淡出，省去包裹整屏列表的高开销 ShaderMask saveLayer；
                // 手动滚动浏览时平滑恢复清晰不透明度，避免远行歌词看不清。
                final restFactor = (1.0 - (distance - 1) * 0.22).clamp(
                  0.12,
                  1.0,
                );
                final factor = ui.lerpDouble(1.0, restFactor, focus)!;
                return base.withValues(alpha: base.a * factor);
              }

              return ScrollConfiguration(
                behavior: ScrollConfiguration.of(
                  context,
                ).copyWith(scrollbars: false),
                child: ListView.builder(
                  controller: _scrollController,
                  physics: _LyricWheelSnapPhysics(
                    itemExtent: itemExtent,
                    parent: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                  ),
                  padding: EdgeInsets.only(top: topPad, bottom: bottomPad),
                  itemExtent: itemExtent,
                  itemCount: lyrics.lines.length,
                  itemBuilder: (context, index) {
                  final line = lyrics.lines[index];
                  final isCurrent = index == currentLineIndex;
                  final isHighlighted = isCurrent && index == timedLineIndex;
                  final lineColor = isCurrent
                      ? (isHighlighted ? accent : upcomingColor)
                      : fadeByDistance(inactiveColor, index);
                  final transColor = fadeByDistance(
                    isCurrent ? secondary : inactiveTransBase,
                    index,
                  );

                  final baseFontSize = isCurrent
                      ? (widget.isFullScreen ? 20.0 : 16.0)
                      : (widget.isFullScreen ? 16.0 : 14.0);
                  final fontSize = baseFontSize * scale * stageScale;
                  final weight =
                      isCurrent ? FontWeight.bold : FontWeight.normal;

                  // AnimatedDefaultTextStyle 的样式是整体替换而非合并：直接给一个裸
                  // TextStyle 会把主题字体（以及中文回退）一起丢掉。
                  final baseStyle = DefaultTextStyle.of(context).style;
                  final blur = lyricBlurSigmaFor(
                    distance: (index - currentLineIndex).abs(),
                    amount: effectiveBlurAmount,
                  );

                  // 原文与译文合并进单个 RepaintBoundary + 单次 lyricBlurred，
                  // 将每行离屏模糊层减半，并让非当前行免受逐字 KTV 刷新牵连。
                  final lineAlignment = switch (textAlign) {
                    0 => Alignment.centerLeft,
                    2 => Alignment.centerRight,
                    _ => Alignment.center,
                  };
                  final lineContent = Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: lineHorizontalPadding,
                    ),
                    child: RepaintBoundary(
                      child: lyricBlurred(
                        LyricLineEntrance(
                          active: isCurrent,
                          style: entrance,
                          alignment: lineAlignment,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            // 必须 stretch：Column 默认 center 会让子项按内容宽度收缩，
                            // TextAlign / WrapAlignment 在没有富余宽度时完全不起作用，
                            // 设置里切换靠左/居中/靠右在真机上就看不到任何变化。
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // 整行套一层动画样式，而不是给 Text 单独套：当前行放大时，逐字
                              // 歌词也要跟着同一个插值变大。分开套的话，切到 KTV 的那一帧
                              // 字号会直接跳到终值，看起来就是"闪一下"。
                              AnimatedDefaultTextStyle(
                                duration: MotionDuration.normal,
                                curve: MotionCurve.easeOut,
                                style: baseStyle.copyWith(
                                  color: lineColor,
                                  fontFamily: lyricFamily,
                                  fontSize: fontSize,
                                  fontWeight: weight,
                                  height: 1.15,
                                ),
                                child:
                                    showWords &&
                                        isHighlighted &&
                                        line.hasWordTiming
                                    ? _PositionedKtvLyricLine(
                                        line: line,
                                        lineIndex: index,
                                        lyrics: lyrics,
                                        activeColor: accent,
                                        dimColor: AppColors.isDark(context)
                                            ? primary.withValues(alpha: 0.36)
                                            : primary.withValues(alpha: 0.32),
                                        textAlign: textAlign,
                                        effect: wordEffect,
                                      )
                                    : Text(
                                        line.text,
                                        // 回拖到开唱之前时，未开唱的行立即恢复非高亮色。
                                        style: index > timedLineIndex
                                            ? TextStyle(color: lineColor)
                                            : null,
                                        textAlign: lyricTextAlignOf(textAlign),
                                        maxLines:
                                            (isCurrent &&
                                                    widget.isFullScreen) ||
                                                wideStage
                                            ? 2
                                            : 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                              ),
                              if (showTranslation &&
                                  line.translation != null &&
                                  line.translation!.isNotEmpty)
                                AnimatedDefaultTextStyle(
                                  duration: MotionDuration.normal,
                                  curve: MotionCurve.easeOut,
                                  style: baseStyle.copyWith(
                                    color: transColor,
                                    fontFamily: lyricFamily,
                                    fontSize:
                                        (isCurrent ? 13.0 : 11.0) *
                                        scale *
                                        stageScale,
                                    height: 1.15,
                                  ),
                                  child: Text(
                                    line.translation!,
                                    textAlign: lyricTextAlignOf(textAlign),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        blur,
                      ),
                    ),
                  );

                  void seekToLine() {
                    _resumeFollowTimer?.cancel();
                    _wheelFocusedIndex = -1;
                    _setUserScrolling(false);
                    ref.read(seekProvider)(line.time);
                  }

                  Widget row = lineContent;
                  if (wheel > 0.001 && !reduced) {
                    row = AnimatedBuilder(
                      animation: _scrollController,
                      child: lineContent,
                      builder: (context, child) {
                        if (!_scrollController.hasClients) return child!;
                        final pos = _scrollController.position;
                        final vp = pos.viewportDimension;
                        if (vp <= 0) return child!;
                        final deltaPx = index * itemExtent - pos.pixels;
                        final normalized = (deltaPx / (vp * 0.48)).clamp(
                          -1.0,
                          1.0,
                        );
                        final cylinder = math.cos(normalized * math.pi * 0.5);
                        final tilt = -normalized * 0.52 * wheel;
                        final wheelScale = ui.lerpDouble(
                          1.0,
                          0.84 + 0.22 * cylinder,
                          wheel,
                        )!;
                        final wheelOpacity = ui.lerpDouble(
                          1.0,
                          0.55 + 0.45 * cylinder,
                          wheel,
                        )!;
                        final matrix = Matrix4.identity()
                          ..setEntry(3, 2, 0.0018 * wheel)
                          ..rotateX(tilt)
                          ..scaleByDouble(wheelScale, wheelScale, 1.0, 1.0);
                        final transformAlignment =
                            switch (lyricTextAlignOf(textAlign)) {
                              TextAlign.left ||
                              TextAlign.start => Alignment.centerLeft,
                              TextAlign.right ||
                              TextAlign.end => Alignment.centerRight,
                              _ => Alignment.center,
                            };
                        return Opacity(
                          opacity: wheelOpacity,
                          child: Transform(
                            alignment: transformAlignment,
                            transform: matrix,
                            child: child,
                          ),
                        );
                      },
                    );
                  }

                  return GestureDetector(
                    onTap: seekToLine,
                    behavior: HitTestBehavior.opaque,
                    child: Semantics(
                      button: true,
                      selected: isCurrent,
                      label: line.text,
                      value: _formatLyricTime(line.time),
                      onTap: seekToLine,
                      child: ExcludeSemantics(child: row),
                    ),
                  );
                },
                ),
              );
            },
          ),
        );

        final bandHeight = itemExtent.clamp(44.0, 82.0);
        final bandTop = topPad + (itemExtent - bandHeight) * 0.5;
        final isDark = AppColors.isDark(context);

        final resolvedTextAlign = lyricTextAlignOf(textAlign);
        final wheelSelectionBand = AnimatedBuilder(
          animation: _focusBlurController,
          builder: (context, _) {
            final wheel = (1.0 - _focusBlurController.value).clamp(0.0, 1.0);
            if (wheel <= 0.001 || viewport <= 0) {
              return const SizedBox.shrink();
            }
            final showSideBar =
                resolvedTextAlign == TextAlign.left ||
                resolvedTextAlign == TextAlign.start ||
                resolvedTextAlign == TextAlign.right ||
                resolvedTextAlign == TextAlign.end;
            final barOnRight =
                resolvedTextAlign == TextAlign.right ||
                resolvedTextAlign == TextAlign.end;
            return Stack(
              children: [
                Positioned(
                  left: bandHorizontalInset,
                  right: bandHorizontalInset,
                  top: bandTop,
                  height: bandHeight,
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: wheel,
                      child: DecoratedBox(
                        key: const ValueKey('lyric-wheel-selection-band'),
                        decoration: BoxDecoration(
                          color: (isDark ? AppColors.white : AppColors.black)
                              .withValues(alpha: isDark ? 0.065 : 0.045),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: showSideBar
                            ? Align(
                                alignment: barOnRight
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft,
                                child: Container(
                                  margin: barOnRight
                                      ? const EdgeInsets.only(right: 4)
                                      : const EdgeInsets.only(left: 4),
                                  width: 3,
                                  height: 18,
                                  decoration: BoxDecoration(
                                    color: accent.withValues(alpha: 0.85),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );

        final wheelTimeSeekChip = AnimatedBuilder(
          animation: Listenable.merge([_focusBlurController, _scrollController]),
          builder: (context, _) {
            final wheel = (1.0 - _focusBlurController.value).clamp(0.0, 1.0);
            if (wheel <= 0.001 || viewport <= 0 || !_scrollController.hasClients) {
              return const SizedBox.shrink();
            }
            final focusedIndex = _nearestWheelIndex(
              lyrics: lyrics,
              itemExtent: itemExtent,
            );
            if (focusedIndex < 0 || focusedIndex >= lyrics.lines.length) {
              return const SizedBox.shrink();
            }
            final targetLine = lyrics.lines[focusedIndex];
            final pillBg =
                (isDark ? const Color(0xFF1C2028) : AppColors.white)
                    .withValues(alpha: isDark ? 0.86 : 0.90);
            final pillBorder = (isDark ? AppColors.white : AppColors.black)
                .withValues(alpha: isDark ? 0.14 : 0.10);
            final pillAlignment = switch (lyricTextAlignOf(textAlign)) {
              TextAlign.left || TextAlign.start => Alignment.bottomLeft,
              TextAlign.right || TextAlign.end => Alignment.bottomRight,
              _ => Alignment.bottomCenter,
            };
            return Stack(
              children: [
                Positioned(
                  left: bandHorizontalInset,
                  right: bandHorizontalInset,
                  bottom: 8,
                  child: Align(
                    alignment: pillAlignment,
                    child: IgnorePointer(
                      ignoring: wheel < 0.5,
                      child: Opacity(
                        opacity: wheel,
                        child: Transform.scale(
                          scale: 0.92 + 0.08 * wheel,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: pillBg,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: pillBorder,
                                width: 0.7,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: AppColors.black.withValues(
                                    alpha: isDark ? 0.28 : 0.08,
                                  ),
                                  blurRadius: 12,
                                  offset: const Offset(0, 3),
                                ),
                              ],
                            ),
                            child: CupertinoButton(
                              key: const ValueKey('lyric-wheel-seek-chip'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 5,
                              ),
                              minimumSize: const Size(0, 30),
                              borderRadius: BorderRadius.circular(999),
                              onPressed: () {
                                _resumeFollowTimer?.cancel();
                                _wheelFocusedIndex = -1;
                                _setUserScrolling(false);
                                ref.read(seekProvider)(targetLine.time);
                              },
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  KoyzeIcon(
                                    CupertinoIcons.play_fill,
                                    size: 10,
                                    color: accent,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    _formatLyricTime(targetLine.time),
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: primary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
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
              ],
            );
          },
        );

        // 列表永远待在同一个 Stack 里，间奏点只是浮在上面的一层。
        //
        // 之前是「有间奏才包一层 Stack」：进到长间奏那一行时树结构从 ListView
        // 变成 Stack(ListView)，ListView 会被整个摘下来重建，滚动位置有一帧是
        // 0，看起来就是歌词闪一下再滚回去——而且刚好发生在换行的瞬间。
        final stageStack = Stack(
          children: [
            Positioned.fill(child: wheelSelectionBand),
            Positioned.fill(child: lyricList),
            Positioned.fill(child: wheelTimeSeekChip),
            if (interlude != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _scrollController,
                    builder: (context, _) {
                      if (!_scrollController.hasClients) {
                        return const SizedBox.shrink();
                      }
                      // 下一行的槽位（列表按固定行高排布，可以算术定位）。
                      final top =
                          topPad +
                          interlude.nextLineIndex * itemExtent -
                          _scrollController.offset;
                      return Stack(
                        children: [
                          Positioned(
                            top: top,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: InterludeDots(
                                start: interlude.start,
                                end: interlude.end,
                                position: () => ref.read(lyricPositionProvider),
                                playing:
                                    ref.watch(isPlayingProvider).valueOrNull ??
                                    false,
                                color: accent.withValues(alpha: 0.85),
                                dotSize: widget.isFullScreen ? 4.5 : 3.5,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
          ],
        );
        // 宽屏舞台保持舒适单行阅读版心（上限 540dp 并居中留白），避免歌词拉得过长难以扫视。
        if (widget.isFullScreen && rawWidth > 540) {
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 540),
              child: stageStack,
            ),
          );
        }
        return stageStack;
      },
    );
    final body = LyricEntrance(
      style: entrance,
      // 换歌才重放：同一个播放位置的重建不该让整片歌词再进场一次。
      playKey: currentMusic?.id ?? '',
      // 换歌一定会先过「正在加载歌词」，那段时间本组件被摘出树，回来时是新
      // State，playKey 那条路径永远走不到。首屏有页面转场，不再叠一次动画；
      // 之后每次重新挂载都意味着换了歌，交给动画。
      playOnMount: playEntranceOnMount,
      // 使用零 saveLayer 的 ClipRect 裁剪边界，配合按行距渐隐，避免整屏
      // ShaderMask(BlendMode.dstIn) 在 KTV 逐字刷新时每帧离屏全屏合成。
      child: widget.isFullScreen ? ClipRect(child: lyricStack) : lyricStack,
    );

    return Semantics(
      label: S.of(context).lyrics,
      value: currentText,
      decreasedValue: previousIndex < 0
          ? null
          : lyrics.lines[previousIndex].text,
      increasedValue: nextIndex < 0 ? null : lyrics.lines[nextIndex].text,
      onDecrease: previousIndex < 0
          ? null
          : () => ref.read(seekProvider)(lyrics.lines[previousIndex].time),
      onIncrease: nextIndex < 0
          ? null
          : () => ref.read(seekProvider)(lyrics.lines[nextIndex].time),
      child: body,
    );
  }

  /// 判断当前行之后是否存在一段值得画呼吸点的间奏。
  ///
  /// 判定依据是「到下一行的间隔」而不是「这一行唱了多久」——普通 LRC 没有行
  /// 结束时间，间隔是唯一可靠信号。间隔超过 3.8s 才画，否则间奏点会和正常的
  /// 换行重叠，看起来像卡顿。
  ({int nextLineIndex, Duration start, Duration end})? _resolveInterlude(
    Lyrics lyrics,
    int timedLineIndex,
  ) {
    final nextLineIndex = timedLineIndex + 1;
    if (timedLineIndex < 0 || nextLineIndex >= lyrics.lines.length) return null;

    final current = lyrics.lines[timedLineIndex];
    final next = lyrics.lines[nextLineIndex];
    final gap = next.time - current.time;
    if (gap < const Duration(milliseconds: 3800)) return null;

    // 与提前切行共用行尾估算，让呼吸点和换行在同一时刻开始。
    final estimated = lyrics.estimatedLineEnd(timedLineIndex);
    if (estimated == null) return null;
    final lineEnd = estimated < current.time ? current.time : estimated;
    if (lineEnd >= next.time) return null;

    return (nextLineIndex: nextLineIndex, start: lineEnd, end: next.time);
  }

  Widget _buildStatusState({
    required Widget icon,
    required String title,
    required String message,
    required Color primary,
    required Color muted,
    required Color secondary,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final pad = _shortFullScreen ? 16.0 : 40.0;
    final badgeSize = _shortFullScreen ? 56.0 : 80.0;
    return Center(
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: SingleChildScrollView(
          physics: const ClampingScrollPhysics(),
          padding: EdgeInsets.all(pad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: badgeSize,
              height: badgeSize,
              decoration: BoxDecoration(
                color: AppColors.fill(context),
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.cardBorder(context)),
              ),
              child: Center(child: icon),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: primary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              style: TextStyle(fontSize: 12, color: muted),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 20),
              CupertinoButton(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 38),
                onPressed: onAction,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.fill(context),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AppColors.cardBorder(context)),
                  ),
                  child: Text(
                    actionLabel,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: secondary,
                    ),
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

  Future<void> _retryLyric(MusicItem? music) async {
    if (music == null) return;
    await ref.read(currentLyricLoadProvider.notifier).retry();
  }
}

class _PositionedKtvLyricLine extends ConsumerStatefulWidget {
  final LyricLine line;
  final int lineIndex;
  final Lyrics lyrics;
  final Color activeColor;
  final Color dimColor;
  final int textAlign;
  final LyricWordEffect effect;

  const _PositionedKtvLyricLine({
    required this.line,
    required this.lineIndex,
    required this.lyrics,
    required this.activeColor,
    required this.dimColor,
    required this.textAlign,
    required this.effect,
  });

  @override
  ConsumerState<_PositionedKtvLyricLine> createState() =>
      _PositionedKtvLyricLineState();
}

class _PositionedKtvLyricLineState
    extends ConsumerState<_PositionedKtvLyricLine> {
  late Duration _anchorPosition;
  late DateTime _anchorTime;

  @override
  void initState() {
    super.initState();
    _anchorPosition = ref.read(lyricPositionProvider);
    _anchorTime = DateTime.now();
    // 仅在 seek / 跳转 / 暂停恢复等偏差 > 250ms 时才同步位置，不再每次进度流
    // 更新都整行重建（逐字动画本身由 _KtvLyricLine 本地 Ticker 推进）。
    ref.listenManual<Duration>(lyricPositionProvider, (prev, next) {
      final playing = ref.read(isPlayingProvider).valueOrNull ?? false;
      final estimated = playing
          ? _anchorPosition + DateTime.now().difference(_anchorTime)
          : _anchorPosition;
      if (!playing ||
          (next - estimated).abs() > const Duration(milliseconds: 250)) {
        _anchorPosition = next;
        _anchorTime = DateTime.now();
        if (mounted) setState(() {});
      }
    });
  }

  @override
  void didUpdateWidget(covariant _PositionedKtvLyricLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.line != widget.line || oldWidget.lyrics != widget.lyrics) {
      _anchorPosition = ref.read(lyricPositionProvider);
      _anchorTime = DateTime.now();
    }
  }

  @override
  Widget build(BuildContext context) {
    final playing = ref.watch(isPlayingProvider).valueOrNull ?? false;
    return RepaintBoundary(
      child: KtvLyricLine(
        line: widget.line,
        lineIndex: widget.lineIndex,
        lyrics: widget.lyrics,
        position: _anchorPosition,
        activeColor: widget.activeColor,
        dimColor: widget.dimColor,
        playing: playing,
        textAlign: widget.textAlign,
        effect: widget.effect,
      ),
    );
  }
}

/// 逐字流式歌词：已唱完的字高亮落定，当前字按所选 [LyricWordEffect] 呈现
/// 羽化流扫 / 流光溢彩 / 弹跳波浪 / 雾散聚焦 / 霓虹光晕等过渡效果。
class KtvLyricLine extends StatefulWidget {
  final LyricLine line;
  final int lineIndex;
  final Lyrics lyrics;
  final Duration position;
  final Color activeColor;
  final Color dimColor;

  /// 正在播放时才逐帧推进动画；暂停时停表，避免歌词自己往前跑。
  final bool playing;

  /// 水平对齐：0 靠左 / 1 居中 / 2 靠右。
  final int textAlign;

  /// 逐字视觉过渡特效。
  final LyricWordEffect effect;

  const KtvLyricLine({
    super.key,
    required this.line,
    required this.lineIndex,
    required this.lyrics,
    required this.position,
    required this.activeColor,
    required this.dimColor,
    required this.playing,
    required this.textAlign,
    this.effect = LyricWordEffect.softSweep,
  });

  @override
  State<KtvLyricLine> createState() => _KtvLyricLineState();
}

class _KtvLyricLineState extends State<KtvLyricLine>
    with SingleTickerProviderStateMixin {
  /// 本地推进的播放位置。
  ///
  /// 播放器每 100ms 才推一次位置，用这个值直接算动画会看到明显的台阶。这里
  /// 用 ticker 按帧推进，只在外部位置与本地推算偏差过大（拖动、跳转、暂停后
  /// 恢复）时才对齐一次。
  Duration _local = Duration.zero;
  Duration _lastElapsed = Duration.zero;
  Ticker? _ticker;
  bool _ticking = false;

  // 每行预计算的词时间表：相对行首的起止毫秒与强调标志。词表在一行内不变，
  // 算一次就够——以前 shouldEmphasize 的正则和词尾估算每帧每个词都重跑。
  List<int> _wordStartRel = const [];
  List<int> _wordEndRel = const [];
  List<bool> _wordEmphasis = const [];

  // 安定态词缓存：词的动画完全落定（浮动收尾或尚未起振）后外观就固定了，
  // 复用同一个 Widget 实例。框架 updateChild 遇到 child.widget == newWidget
  // 会跳过整棵子树的重建——贝塞尔、正则、TextStyle 构造、Text 重排全省掉。
  final Map<int, _SettledWord> _settledCache = {};
  double? _cachedFontSize;
  FontWeight? _cachedFontWeight;
  String? _cachedFontFamily;

  @override
  void initState() {
    super.initState();
    _local = widget.position;
    _recomputeWordTables();
  }

  @override
  void didUpdateWidget(covariant KtvLyricLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.line != widget.line ||
        oldWidget.lyrics != widget.lyrics ||
        oldWidget.activeColor != widget.activeColor ||
        oldWidget.dimColor != widget.dimColor ||
        oldWidget.effect != widget.effect) {
      _local = widget.position;
      _lastElapsed = Duration.zero;
      _recomputeWordTables();
      _settledCache.clear();
    } else {
      final drift = (widget.position - _local).abs();
      // 100ms 的正常步进不该被拉回，否则本地推进毫无意义；超过 250ms
      // 只可能是 seek / 切歌 / 暂停恢复，必须对齐。
      if (drift > const Duration(milliseconds: 250)) {
        _local = widget.position;
        // 位置跳变：安定态判定与缓存外观全部作废。
        _settledCache.clear();
      }
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }

  // ~60fps 丝滑刷新：仅当前激活行在唱时运行，羽化扫光与弹性波浪彻底告别步进感。
  static const Duration _ktvFrameInterval = Duration(milliseconds: 16);
  Duration _pendingDelta = Duration.zero;

  void _onTick(Duration elapsed) {
    final delta = elapsed - _lastElapsed;
    _lastElapsed = elapsed;
    if (!mounted) return;
    _pendingDelta += delta;
    // 限频到 ~30fps：逐字高亮人眼依旧丝滑，120Hz 高刷屏上省去 75% 重建与重绘。
    if (_pendingDelta < _ktvFrameInterval) return;
    final step = _pendingDelta;
    _pendingDelta = Duration.zero;
    setState(() => _local += step);
  }

  void _ensureTicking(bool shouldTick) {
    if (shouldTick) {
      if (_ticking) return;
      _ticking = true;
      _lastElapsed = Duration.zero;
      _pendingDelta = Duration.zero;
      _ticker ??= createTicker(_onTick);
      _ticker!.start();
    } else if (_ticking) {
      _ticking = false;
      _pendingDelta = Duration.zero;
      _ticker?.stop();
    }
  }

  /// 词的结束时间：有 duration 就用它，没有就按下一个词的起点估算。
  int _wordEndMs(int index, List<LyricWord> words, int lineStartMs) {
    final word = words[index];
    final start = word.time.inMilliseconds;
    final explicit = word.duration?.inMilliseconds ?? 0;
    if (explicit > 0) return start + explicit;
    if (index + 1 < words.length) return words[index + 1].time.inMilliseconds;
    return start + 400;
  }

  /// 词表变化时重算三张表：相对行首的起止毫秒、是否强调。
  /// 强调判定里的正则只在这里跑一次，不再每帧每词重跑。
  void _recomputeWordTables() {
    final words = widget.line.words;
    if (words == null || words.isEmpty) {
      _wordStartRel = const [];
      _wordEndRel = const [];
      _wordEmphasis = const [];
      return;
    }
    final lineStartMs = widget.line.time.inMilliseconds;
    _wordStartRel = [
      for (final word in words) word.time.inMilliseconds - lineStartMs,
    ];
    _wordEndRel = [
      for (var i = 0; i < words.length; i++)
        _wordEndMs(i, words, lineStartMs) - lineStartMs,
    ];
    _wordEmphasis = [
      for (var i = 0; i < words.length; i++)
        shouldEmphasize(
          durationMs: _wordEndRel[i] - _wordStartRel[i],
          text: words[i].text,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final words = widget.line.words!;
    final lineStartMs = widget.line.time.inMilliseconds;
    final positionMs = _local.inMilliseconds;
    final lineEndMs = _wordEndMs(words.length - 1, words, lineStartMs);
    final playing = widget.playing;

    // 只有这一行真的在唱的时候才逐帧推进：整页歌词里同时只有一行会是
    // active 行，成本可控；行外空转等于让引擎永远不休眠。
    _ensureTicking(
      playing &&
          positionMs >= lineStartMs - 250 &&
          positionMs <= lineEndMs + 250,
    );

    final active = widget.lyrics.getCurrentWordIndex(_local, widget.lineIndex);
    final relativeMs = (positionMs - lineStartMs).toDouble();

    // 字号和字重来自外层 AnimatedDefaultTextStyle：当前行变大的那 280ms 里，
    // 逐字歌词必须跟着同一条曲线一起插值，自己取终值就会在切换的那一帧跳一下。
    final inherited = DefaultTextStyle.of(context).style;
    final fontSize = inherited.fontSize ?? 16.0;
    final fontWeight = inherited.fontWeight ?? FontWeight.bold;
    final fontFamily = inherited.fontFamily;

    // 字体度量变了（切行时的缩放动画）：缓存里的外观全部过期，整批作废、
    // 当帧重建；动画结束缓存重新回暖，之后的帧又只剩 O(1) 的安定态判定。
    if (fontSize != _cachedFontSize ||
        fontWeight != _cachedFontWeight ||
        fontFamily != _cachedFontFamily) {
      _cachedFontSize = fontSize;
      _cachedFontWeight = fontWeight;
      _cachedFontFamily = fontFamily;
      _settledCache.clear();
    }

    final children = <Widget>[
      for (var i = 0; i < words.length; i++)
        _wordWidget(
          index: i,
          words: words,
          active: active,
          relativeMs: relativeMs,
          fontSize: fontSize,
          fontWeight: fontWeight,
          fontFamily: fontFamily,
        ),
    ];

    return Wrap(
      alignment: lyricWrapAlignmentOf(widget.textAlign),
      crossAxisAlignment: WrapCrossAlignment.center,
      children: children,
    );
  }

  /// 组装单个词：动画已安定的走缓存快路径，没安定的才逐帧解算。
  ///
  /// 安定态判定是纯区间算术（几次比较），不碰贝塞尔和正则：
  /// - **尚未起振**（未来词）：上浮为 0、强调缓动为 0、正弦前振还没开始；
  /// - **完全唱完**（过去词）：上浮到顶、强调缓动归 0、正弦浮动收尾。
  /// 两者任一成立时这个字的外观就固定了，可以复用缓存实例，让框架跳过重建。
  /// 判定边界与 [solveWordMotion] 的落定值严格衔接，切换帧不会有可见跳变。
  Widget _wordWidget({
    required int index,
    required List<LyricWord> words,
    required int active,
    required double relativeMs,
    required double fontSize,
    required FontWeight fontWeight,
    required String? fontFamily,
  }) {
    final settle = wordSettleState(
      positionMs: relativeMs,
      wordStartMs: _wordStartRel[index].toDouble(),
      wordEndMs: _wordEndRel[index].toDouble(),
      isEmphasized: _wordEmphasis[index],
    );

    if (index != active && settle != WordSettle.live) {
      return _settledWord(
        index: index,
        text: words[index].text,
        fill: index < active ? 1.0 : 0.0,
        raised: settle == WordSettle.done,
        fontSize: fontSize,
        fontWeight: fontWeight,
        fontFamily: fontFamily,
      );
    }

    return _animatedWord(
      index: index,
      words: words,
      active: active,
      relativeMs: relativeMs,
      fontSize: fontSize,
      fontWeight: fontWeight,
      fontFamily: fontFamily,
    );
  }

  /// 安定态词的缓存构建：参数不变时返回**同一个实例**，
  /// updateChild 据此跳过整棵子树。fill/raised 变化才产生新实例。
  Widget _settledWord({
    required int index,
    required String text,
    required double fill,
    required bool raised,
    required double fontSize,
    required FontWeight fontWeight,
    required String? fontFamily,
  }) {
    final entry = _settledCache[index];
    if (entry != null &&
        entry.fill == fill &&
        entry.raised == raised &&
        identical(entry.text, text)) {
      return entry.widget;
    }
    final style = TextStyle(
      fontFamily: fontFamily,
      fontSize: fontSize,
      fontWeight: fontWeight,
      height: 1.15,
    );
    final child = _PartialKtvWord(
      text: text,
      fill: fill,
      activeColor: widget.activeColor,
      dimColor: widget.dimColor,
      glowAlpha: 0,
      effect: widget.effect,
      style: style,
    );
    // 唱完的词停在上浮终点（solveWordMotion 的 offsetEm 落定值 -0.05em）。
    final built = raised
        ? Transform.translate(offset: Offset(0, -0.05 * fontSize), child: child)
        : child;
    _settledCache[index] = _SettledWord(built, text, fill, raised);
    return built;
  }

  /// 单个词的位移 / 缩放 / 辉光 / 填充比例（未安定的词走这里，逐帧解算）。
  Widget _animatedWord({
    required int index,
    required List<LyricWord> words,
    required int active,
    required double relativeMs,
    required double fontSize,
    required FontWeight fontWeight,
    required String? fontFamily,
  }) {
    final word = words[index];
    final motion = solveWordMotion(
      positionMs: relativeMs,
      wordStartMs: _wordStartRel[index].toDouble(),
      wordEndMs: _wordEndRel[index].toDouble(),
      isEmphasized: _wordEmphasis[index],
    );
    final fill = index < active
        ? 1.0
        : (index == active
              ? widget.lyrics
                    .getWordFillProgress(_local, widget.lineIndex, index)
                    .clamp(0.0, 1.0)
              : 0.0);

    final child = _PartialKtvWord(
      text: word.text,
      fill: fill,
      activeColor: widget.activeColor,
      dimColor: widget.dimColor,
      glowAlpha: motion.glowAlpha,
      effect: widget.effect,
      style: TextStyle(
        fontFamily: fontFamily,
        fontSize: fontSize,
        fontWeight: fontWeight,
        height: 1.15,
      ),
    );

    final double extraOffsetEm;
    final double extraScale;
    final double wave = (fill > 0 && fill < 1) ? math.sin(fill * math.pi) : 0.0;
    switch (widget.effect) {
      case LyricWordEffect.softSweep:
        extraOffsetEm = 0;
        extraScale = 1;
      case LyricWordEffect.auroraGlow:
        extraOffsetEm = -0.03 * wave;
        extraScale = 1 + 0.04 * wave;
      case LyricWordEffect.waveBounce:
        final bounce = wave > 0 ? math.pow(wave, 0.72).toDouble() : 0.0;
        extraOffsetEm = -0.15 * bounce;
        extraScale = 1 + 0.16 * bounce;
      case LyricWordEffect.mistFocus:
        final focusT = Curves.easeOutCubic.transform(fill);
        extraOffsetEm = 0;
        extraScale = fill <= 0
            ? 0.94
            : (fill >= 1 ? 1.0 : 0.94 + 0.06 * focusT + 0.04 * wave);
      case LyricWordEffect.neonBloom:
        extraOffsetEm = -0.025 * wave;
        extraScale = 1 + 0.09 * wave;
    }

    final totalOffsetEm = motion.offsetEm + extraOffsetEm;
    final totalScale = motion.scale * extraScale;
    if (totalOffsetEm == 0 && totalScale == 1) return child;
    return Transform.translate(
      offset: Offset(0, totalOffsetEm * fontSize),
      child: totalScale == 1
          ? child
          : Transform.scale(scale: totalScale, child: child),
    );
  }
}

/// 安定态词的缓存记录：Widget 实例 + 构建它时的参数。
/// 参数（[fill] / [raised] / [text]）都没变时直接复用 [widget]，
/// 让框架的 updateChild 跳过重建。
class _SettledWord {
  const _SettledWord(this.widget, this.text, this.fill, this.raised);

  final Widget widget;
  final String text;
  final double fill;
  final bool raised;
}

/// 逐字渲染单元：告别生硬刀切 `ClipRect`，按 [LyricWordEffect] 呈现羽化柔光
/// 流扫、虹彩流光、弹跳波浪、雾散聚焦或霓虹光晕。
class _PartialKtvWord extends StatelessWidget {
  final String text;
  final double fill;
  final Color activeColor;
  final Color dimColor;

  /// 长词强调的辉光强度 0~1。
  final double glowAlpha;
  final LyricWordEffect effect;
  final TextStyle style;

  const _PartialKtvWord({
    required this.text,
    required this.fill,
    required this.activeColor,
    required this.dimColor,
    required this.style,
    this.glowAlpha = 0,
    this.effect = LyricWordEffect.softSweep,
  });

  /// 构造精确连续的 4 停点羽化渐变：fill ∈ [0, 1] 全程无入边跳变与收尾断层。
  static ({List<double> stops, List<double> alphas}) _featherStops(
    double fill,
    double feather,
  ) {
    final center = fill * (1.0 + feather * 2.0) - feather;
    final x0 = (center - feather).clamp(0.0, 1.0);
    final x1 = (center + feather).clamp(0.0, 1.0);
    double alphaAt(double x) =>
        (((center + feather) - x) / (2.0 * feather)).clamp(0.0, 1.0);
    return (
      stops: [0.0, x0, x1, 1.0],
      alphas: [alphaAt(0.0), alphaAt(x0), alphaAt(x1), alphaAt(1.0)],
    );
  }

  Color _auroraShiftedColor(Color base) {
    final hsl = HSLColor.fromColor(base);
    return hsl
        .withHue((hsl.hue + 34) % 360)
        .withLightness((hsl.lightness + 0.10).clamp(0.0, 0.90))
        .withSaturation((hsl.saturation + 0.08).clamp(0.0, 1.0))
        .toColor();
  }

  TextStyle _withGlow(
    TextStyle base,
    Color color, {
    double extraGlow = 0,
    double blur = 12,
  }) {
    final strength = (glowAlpha * 0.55 + extraGlow).clamp(0.0, 0.92);
    if (strength <= 0.01) return base;
    return base.copyWith(
      shadows: [
        Shadow(
          color: color.withValues(alpha: color.a * strength),
          blurRadius: blur,
        ),
      ],
    );
  }

  Widget _buildFeatheredSweep({
    required double feather,
    required TextStyle litStyle,
    required Color baseColor,
  }) {
    final ramp = _featherStops(fill, feather);
    return Stack(
      children: [
        Text(text, style: style.copyWith(color: baseColor)),
        ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) => LinearGradient(
            colors: [
              for (final a in ramp.alphas)
                CupertinoColors.white.withValues(alpha: a),
            ],
            stops: ramp.stops,
          ).createShader(bounds),
          child: Text(text, style: litStyle),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    switch (effect) {
      case LyricWordEffect.softSweep:
        if (fill <= 0) {
          return Text(text, style: style.copyWith(color: dimColor));
        }
        if (fill >= 1) {
          return Text(
            text,
            style: _withGlow(style, activeColor).copyWith(color: activeColor),
          );
        }
        final peak = math.sin(fill * math.pi);
        return _buildFeatheredSweep(
          feather: 0.28,
          baseColor: dimColor,
          litStyle: _withGlow(
            style,
            activeColor,
            extraGlow: 0.28 * peak,
            blur: 11,
          ).copyWith(color: activeColor),
        );

      case LyricWordEffect.auroraGlow:
        if (fill <= 0) {
          return Text(text, style: style.copyWith(color: dimColor));
        }
        final secondaryHue = _auroraShiftedColor(activeColor);
        if (fill >= 1) {
          return Text(
            text,
            style: _withGlow(
              style,
              secondaryHue,
              extraGlow: 0.28,
              blur: 11,
            ).copyWith(color: activeColor),
          );
        }
        final peak = math.sin(fill * math.pi);
        final ramp = _featherStops(fill, 0.32);
        final sheen = Color.lerp(activeColor, CupertinoColors.white, 0.62)!;
        return Stack(
          children: [
            Text(text, style: style.copyWith(color: dimColor)),
            ShaderMask(
              blendMode: BlendMode.srcIn,
              shaderCallback: (bounds) => LinearGradient(
                colors: [
                  activeColor.withValues(alpha: ramp.alphas[0]),
                  secondaryHue.withValues(alpha: ramp.alphas[1]),
                  sheen.withValues(alpha: ramp.alphas[2]),
                  secondaryHue.withValues(alpha: ramp.alphas[3]),
                ],
                stops: ramp.stops,
              ).createShader(bounds),
              child: Text(
                text,
                style: style.copyWith(
                  color: CupertinoColors.white,
                  shadows: [
                    Shadow(
                      color: secondaryHue.withValues(
                        alpha: (0.45 + 0.35 * peak).clamp(0.0, 0.85),
                      ),
                      blurRadius: 16,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );

      case LyricWordEffect.waveBounce:
        if (fill <= 0) {
          return Text(text, style: style.copyWith(color: dimColor));
        }
        if (fill >= 1) {
          return Text(
            text,
            style: _withGlow(
              style,
              activeColor,
              extraGlow: 0.16,
              blur: 10,
            ).copyWith(color: activeColor),
          );
        }
        final peak = math.sin(fill * math.pi);
        return _buildFeatheredSweep(
          feather: 0.24,
          baseColor: dimColor,
          litStyle: _withGlow(
            style,
            activeColor,
            extraGlow: 0.42 * peak,
            blur: 13,
          ).copyWith(color: activeColor),
        );

      case LyricWordEffect.mistFocus:
        if (fill <= 0) {
          return lyricBlurred(
            Text(
              text,
              style: style.copyWith(
                color: dimColor.withValues(alpha: dimColor.a * 0.78),
              ),
            ),
            2.1,
          );
        }
        if (fill >= 1) {
          return Text(
            text,
            style: _withGlow(
              style,
              activeColor,
              extraGlow: 0.14,
              blur: 9,
            ).copyWith(color: activeColor),
          );
        }
        final focusT = Curves.easeOutCubic.transform(fill);
        final sigma = 2.1 * (1.0 - focusT);
        final peak = math.sin(fill * math.pi);
        final lit = _buildFeatheredSweep(
          feather: 0.30,
          baseColor: Color.lerp(
            dimColor.withValues(alpha: dimColor.a * 0.78),
            activeColor.withValues(alpha: 0.75),
            focusT,
          )!,
          litStyle: _withGlow(
            style,
            activeColor,
            extraGlow: 0.32 * peak,
            blur: 11,
          ).copyWith(color: activeColor),
        );
        return lyricBlurred(lit, sigma);

      case LyricWordEffect.neonBloom:
        if (fill <= 0) {
          return Text(text, style: style.copyWith(color: dimColor));
        }
        if (fill >= 1) {
          return Text(
            text,
            style: style.copyWith(
              color: activeColor,
              shadows: [
                Shadow(
                  color: activeColor.withValues(alpha: 0.44),
                  blurRadius: 8,
                ),
                Shadow(
                  color: activeColor.withValues(alpha: 0.24),
                  blurRadius: 18,
                ),
              ],
            ),
          );
        }
        final t = Curves.easeOutCubic.transform(fill);
        final peak = math.sin(fill * math.pi);
        final core = Color.lerp(
          activeColor,
          CupertinoColors.white,
          0.32 * peak,
        )!;
        final blended = Color.lerp(dimColor, core, t)!;
        return Text(
          text,
          style: style.copyWith(
            color: blended,
            shadows: [
              Shadow(
                color: activeColor.withValues(
                  alpha: ((0.48 + 0.40 * peak) * t).clamp(0.0, 0.92),
                ),
                blurRadius: 7,
              ),
              Shadow(
                color: activeColor.withValues(
                  alpha: ((0.24 + 0.38 * peak) * t).clamp(0.0, 0.75),
                ),
                blurRadius: 20,
              ),
            ],
          ),
        );
    }
  }
}

/// 仿 iOS `UIDatePicker` / `FixedExtentScrollPhysics` 的歌词滚轮吸附物理：
/// 慢拖松手后由弹簧吸附到最近一行歌词，快滑惯性终点自动修正并精准落到
/// 对应歌词行正中；边界越界仍交回 `BouncingScrollPhysics` 保留橡皮筋回弹。
class _LyricWheelSnapPhysics extends ScrollPhysics {
  const _LyricWheelSnapPhysics({
    required this.itemExtent,
    super.parent,
  });

  final double itemExtent;

  @override
  _LyricWheelSnapPhysics applyTo(ScrollPhysics? ancestor) {
    return _LyricWheelSnapPhysics(
      itemExtent: itemExtent,
      parent: buildParent(ancestor),
    );
  }

  double _nearestLineOffset(ScrollMetrics position, double proposedPixels) {
    if (itemExtent <= 0) return proposedPixels;
    final clamped = proposedPixels.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    final index = (clamped / itemExtent).round();
    return (index * itemExtent).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (itemExtent <= 0) {
      return super.createBallisticSimulation(position, velocity);
    }

    // 越界回弹交回父级物理。
    if ((velocity <= 0.0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0.0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }

    final testSimulation = super.createBallisticSimulation(position, velocity);
    if (testSimulation != null) {
      final naturalEnd = testSimulation.x(double.infinity);
      if (naturalEnd <= position.minScrollExtent ||
          naturalEnd >= position.maxScrollExtent) {
        return super.createBallisticSimulation(position, velocity);
      }
    }

    final proposed = testSimulation?.x(double.infinity) ?? position.pixels;
    final settlingPixels = _nearestLineOffset(position, proposed);
    final tolerance = toleranceFor(position);

    if (velocity.abs() < tolerance.velocity &&
        (settlingPixels - position.pixels).abs() < tolerance.distance) {
      return null;
    }

    final currentIndex = (position.pixels / itemExtent).round();
    final settlingIndex = (settlingPixels / itemExtent).round();
    final movingTowardTarget = (settlingPixels - position.pixels) * velocity > 0;

    // 慢速拖放或未越过下一行：用弹簧直接吸附回最近行。
    if (settlingIndex == currentIndex ||
        !movingTowardTarget ||
        velocity.abs() <= tolerance.velocity) {
      return ScrollSpringSimulation(
        spring,
        position.pixels,
        settlingPixels,
        velocity,
        tolerance: tolerance,
      );
    }

    // 快速甩动：平滑调整阻力使惯性恰好停在目标行正中。
    return FrictionSimulation.through(
      position.pixels,
      settlingPixels,
      velocity,
      tolerance.velocity * velocity.sign,
    );
  }

  @override
  bool get allowImplicitScrolling => false;
}
