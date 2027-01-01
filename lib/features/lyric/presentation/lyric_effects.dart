// 文件说明：歌词的视觉效果——上下两侧的景深模糊、整块歌词的入场动画，以及
// 逐行切换焦点时的单行入场动画。
//
// 抽出来是因为这些动效都要在「真实歌词」和「设置页预览」两处一致：预览里
// 看起来糊多少、怎么进场，播放页就必须是同一个公式。

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';

import '../../../core/motion/motion_tokens.dart';
import '../../settings/presentation/settings_notifiers.dart'
    show LyricWordEffect;

/// 入场动画。索引存进设置（`lyric_entrance`），改名不会让旧选择失效。
enum LyricEntranceStyle { slideUp, fade, zoom, blur }

/// 离当前行最远处（3 行及以上）的模糊半径上限，逻辑像素。
///
/// 6 已经把 16pt 的字糊成一团色块了；再大就只剩噪点，没有「景深」可言。
const double kLyricMaxBlurSigma = 6.0;

/// 距离当前行 [distance] 行的文字该糊多少。
///
/// 当前行恒为 0——用户要读的就是它。之后线性加深，到第 3 行封顶：
/// 再远的行本来就快滚出视口，继续加模糊只是白花 GPU。
///
/// [amount] 是设置里的 0~1 档位，0 表示完全不糊。
double lyricBlurSigmaFor({required int distance, required double amount}) {
  if (amount <= 0 || distance <= 0) return 0;
  final ramp = (distance / 3).clamp(0.0, 1.0);
  return amount.clamp(0.0, 1.0) * kLyricMaxBlurSigma * ramp;
}

/// 需要时套一层高斯模糊。
///
/// 用 [ImageFiltered] 而不是 `MaskFilter`：后者只能作用在 `TextStyle.foreground`
/// 上，而 `foreground` 与 `color` 互斥，逐字高亮那套多层文字渲染会直接断言
/// 失败；`ImageFiltered` 对任何子树都成立，代价是一次 saveLayer。
Widget lyricBlurred(Widget child, double sigma) {
  if (sigma < 0.05) return child;
  return ImageFiltered(
    imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
    child: child,
  );
}

/// 一块内容「进场」时按用户选的样式出现（用于切歌 / 换字体 / 预览重播）。
///
/// 触发有两条路径，缺一不可：
///
/// 1. [playKey] 变了——同一棵树内换了内容（歌词有缓存、不经过加载态）。
/// 2. [playOnMount] 为真时，挂载即播放——换歌一定会先经过「正在加载歌词」，
///    那段时间本组件被整个摘出树，等歌词回来是**新 State**，`value` 初始为 1，
///    `didUpdateWidget` 根本不会触发。只靠第 1 条的话，用户永远看不到动画。
///    调用方用「已经进过一次场」来区分首屏（有页面转场，不必再淡入一遍）
///    与后续换歌（值得播）。
class LyricEntrance extends StatefulWidget {
  const LyricEntrance({
    super.key,
    required this.style,
    required this.playKey,
    this.playOnMount = false,
    required this.child,
  });

  final LyricEntranceStyle style;
  final Object playKey;
  final bool playOnMount;
  final Widget child;

  @override
  State<LyricEntrance> createState() => _LyricEntranceState();
}

class _LyricEntranceState extends State<LyricEntrance>
    with SingleTickerProviderStateMixin {
  static const Duration _entranceDuration = Duration(milliseconds: 440);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _entranceDuration,
    // 默认首帧即终态。挂载就要播时在 initState 里压回 0。
    value: widget.playOnMount ? 0 : 1,
  );

  /// 挂载时该播、但要等 `didChangeDependencies` 拿到 reduceMotion 才能定。
  late bool _pendingMountPlay = widget.playOnMount;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = motionDuration(context, _entranceDuration);
    if (!_pendingMountPlay) return;
    _pendingMountPlay = false;
    if (_controller.duration == Duration.zero) {
      _controller.value = 1;
      return;
    }
    _controller.forward(from: 0);
  }

  @override
  void didUpdateWidget(covariant LyricEntrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(widget.playKey, oldWidget.playKey)) return;
    if (_controller.duration == Duration.zero) {
      _controller.value = 1;
      return;
    }
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final content = child!;
        final raw = _controller.value.clamp(0.0, 1.0);
        final progress = Curves.easeOutCubic.transform(raw);
        switch (widget.style) {
          case LyricEntranceStyle.fade:
            return Opacity(opacity: progress, child: content);
          case LyricEntranceStyle.slideUp:
            return Opacity(
              opacity: 0.12 + 0.88 * progress,
              child: Transform.translate(
                offset: Offset(0, 38 * (1 - progress)),
                child: content,
              ),
            );
          case LyricEntranceStyle.zoom:
            final scaleProgress = Curves.easeOutBack
                .transform(raw)
                .clamp(0.0, 1.08);
            return Opacity(
              opacity: 0.12 + 0.88 * progress,
              child: Transform.scale(
                scale: 0.86 + 0.14 * scaleProgress,
                child: content,
              ),
            );
          case LyricEntranceStyle.blur:
            if (raw >= 0.999) return content;
            return Opacity(
              opacity: 0.18 + 0.82 * progress,
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(
                  sigmaX: 16 * (1 - progress),
                  sigmaY: 16 * (1 - progress),
                ),
                child: content,
              ),
            );
        }
      },
    );
  }
}

/// 每一句歌词切入「当前高亮焦点」时的入场动效。
///
/// 以前入场动画只包在整个列表外层、只在切歌那一瞬闪一下，正常听歌逐行
/// 推进时几乎察觉不到。加上逐行焦点入场后，每切换到新一句都会清晰呈现
/// 用户所选的上滑 / 淡入 / 缩放 / 模糊入场风格；动画结束后直接透传 [child]，
/// 不多占额外图层。
class LyricLineEntrance extends StatefulWidget {
  const LyricLineEntrance({
    super.key,
    required this.active,
    required this.style,
    this.replayToken = 0,
    this.alignment = Alignment.center,
    required this.child,
  });

  final bool active;
  final LyricEntranceStyle style;
  final int replayToken;
  final Alignment alignment;
  final Widget child;

  @override
  State<LyricLineEntrance> createState() => _LyricLineEntranceState();
}

class _LyricLineEntranceState extends State<LyricLineEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: lyricLineDuration,
    value: 1.0,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller.duration = motionDuration(context, lyricLineDuration);
    if (_controller.duration == Duration.zero) {
      _controller.value = 1.0;
    }
  }

  @override
  void didUpdateWidget(covariant LyricLineEntrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    final becameActive = widget.active && !oldWidget.active;
    final replayed =
        widget.active && widget.replayToken != oldWidget.replayToken;
    if (becameActive || replayed) {
      if (_controller.duration == Duration.zero) {
        _controller.value = 1.0;
      } else {
        _controller.forward(from: 0.0);
      }
    } else if (!widget.active && _controller.value < 1.0) {
      _controller.value = 1.0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active && _controller.value >= 0.999) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final content = child!;
        final raw = _controller.value.clamp(0.0, 1.0);
        if (raw >= 0.999) return content;
        final progress = Curves.easeOutCubic.transform(raw);
        switch (widget.style) {
          case LyricEntranceStyle.fade:
            return Opacity(opacity: 0.14 + 0.86 * progress, child: content);
          case LyricEntranceStyle.slideUp:
            return Opacity(
              opacity: 0.28 + 0.72 * progress,
              child: Transform.translate(
                offset: Offset(0, 22 * (1 - progress)),
                child: content,
              ),
            );
          case LyricEntranceStyle.zoom:
            final bounce = Curves.easeOutBack.transform(raw).clamp(0.0, 1.08);
            return Opacity(
              opacity: 0.26 + 0.74 * progress,
              child: Transform.scale(
                scale: 0.84 + 0.16 * bounce,
                alignment: widget.alignment,
                child: content,
              ),
            );
          case LyricEntranceStyle.blur:
            return Opacity(
              opacity: 0.24 + 0.76 * progress,
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(
                  sigmaX: 10 * (1 - progress),
                  sigmaY: 10 * (1 - progress),
                ),
                child: content,
              ),
            );
        }
      },
    );
  }
}

const lyricLineDuration = Duration(milliseconds: 420);

/// 逐字偏移量（em）与缩放倍数，由播放页和原生桌面歌词共用。
(double, double) lyricWordTransform(LyricWordEffect effect, double fill) {
  final double extraOffsetEm;
  final double extraScale;
  final double wave = (fill > 0 && fill < 1) ? math.sin(fill * math.pi) : 0.0;
  switch (effect) {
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

  return (extraOffsetEm, extraScale);
}

Color lyricAuroraColor(Color base) {
  final hsl = HSLColor.fromColor(base);
  return hsl
      .withHue((hsl.hue + 34) % 360)
      .withLightness((hsl.lightness + 0.10).clamp(0.0, 0.90))
      .withSaturation((hsl.saturation + 0.08).clamp(0.0, 1.0))
      .toColor();
}
