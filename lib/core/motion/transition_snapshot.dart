import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// 转场期间把页面画成一张位图，位移/缩放只作用在这张图上。
///
/// 不加这层时，整页在每个动画帧都要重新记录、重新光栅化：列表里的文字、
/// 封面、顶栏的磨砂都在跟着动，一次 280ms 的滑入要画十七遍。改成位图后
/// 每帧只剩一次贴图，页面里有多少内容都一样快。
///
/// 位图只在动画进行时存在，动画结束立刻丢掉并换回实时绘制，所以页面不会
/// 一直占着一张全屏纹理。默认不在动画中途重拍，避免在首次打开单独页面的
/// 转场高峰期触发第二次整页离屏光栅化导致掉帧。
class TransitionSnapshot extends StatefulWidget {
  const TransitionSnapshot({
    super.key,
    required this.animations,
    this.gestureProgress,
    required this.child,
    this.refreshDelay,
    this.forwardOnly = false,
  });

  /// 其中任意一个在播放（forward / reverse）时使用快照。
  final List<Animation<double>> animations;

  /// 自绘侧滑时路由动画仍停在 completed，单独观察拖动和回弹。
  final ValueListenable<double>? gestureProgress;
  final Widget child;
  final Duration? refreshDelay;

  /// 仅在前进（打开）阶段启用快照；用于锚点缩回的底页，打开时复用位图保持
  /// 流畅，关闭时保持实时绘制以配合源行显隐交接。
  final bool forwardOnly;

  @override
  State<TransitionSnapshot> createState() => _TransitionSnapshotState();
}

class _TransitionSnapshotState extends State<TransitionSnapshot> {
  final SnapshotController _controller = SnapshotController();

  @visibleForTesting
  bool get debugSnapshotting => _controller.allowSnapshotting;
  final _PixelAlignedPainter _painter = _PixelAlignedPainter();
  Timer? _refresh;
  bool _releaseScheduled = false;

  bool get _animating {
    if (widget.forwardOnly) {
      return (widget.gestureProgress?.value ?? 0) == 0 &&
          widget.animations.any(
            (animation) => animation.status == AnimationStatus.forward,
          );
    }
    return (widget.gestureProgress?.value ?? 0) > 0 ||
        widget.animations.any(
          (animation) =>
              animation.status == AnimationStatus.forward ||
              animation.status == AnimationStatus.reverse,
        );
  }

  void _syncGesture() {
    if (_animating != _controller.allowSnapshotting || _releaseScheduled) {
      _sync(AnimationStatus.dismissed);
    }
  }

  void _sync(AnimationStatus _) {
    if (_animating) {
      _releaseScheduled = false;
      // 每次重新起动画都重拍一张：上一次动画期间页面内容可能已经变了。
      if (!_controller.allowSnapshotting) _controller.clear();
      _controller.allowSnapshotting = true;
      final refreshDelay = widget.refreshDelay;
      if (refreshDelay != null) {
        _refresh ??= Timer(refreshDelay, _controller.clear);
      }
      return;
    }

    _refresh?.cancel();
    _refresh = null;
    if (!_controller.allowSnapshotting || _releaseScheduled) return;

    // 动画状态在最终帧绘制前同步变更。把快照释放推迟到该帧提交后，
    // 避免同一帧里旧快照与已恢复的实时页面叠画或闪切。
    _releaseScheduled = true;
    final scheduler = SchedulerBinding.instance;
    scheduler.addPostFrameCallback((_) {
      _releaseScheduled = false;
      if (!mounted || _animating) return;
      _controller.allowSnapshotting = false;
    });
    scheduler.scheduleFrame();
  }

  @override
  void initState() {
    super.initState();
    widget.gestureProgress?.addListener(_syncGesture);
    for (final animation in widget.animations) {
      animation.addStatusListener(_sync);
    }
    _sync(AnimationStatus.dismissed);
  }

  @override
  void didUpdateWidget(TransitionSnapshot oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed = oldWidget.gestureProgress != widget.gestureProgress;
    if (changed) {
      oldWidget.gestureProgress?.removeListener(_syncGesture);
      widget.gestureProgress?.addListener(_syncGesture);
    }
    if (!changed && listEquals(oldWidget.animations, widget.animations)) return;
    for (final animation in oldWidget.animations) {
      animation.removeStatusListener(_sync);
    }
    for (final animation in widget.animations) {
      animation.addStatusListener(_sync);
    }
    _sync(AnimationStatus.dismissed);
  }

  @override
  void dispose() {
    widget.gestureProgress?.removeListener(_syncGesture);
    _refresh?.cancel();
    for (final animation in widget.animations) {
      animation.removeStatusListener(_sync);
    }
    _controller.dispose();
    _painter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SnapshotWidget(
    controller: _controller,
    // 子组件含平台视图等无法截图的内容时退回实时绘制，不报错。
    mode: SnapshotMode.permissive,
    autoresize: true,
    painter: _painter,
    child: widget.child,
  );
}

/// 把快照贴在整数个物理像素的位置上。
///
/// 默认贴图按逻辑坐标走：位置落在半个像素上时位图被重新采样，滑动中的
/// 页面发虚，动画结束换回实时绘制的那一帧还会错开半个像素，看起来一闪。
/// 对齐到物理像素后，缩放为 1 时快照与实时绘制逐像素相同。
class _PixelAlignedPainter extends SnapshotPainter {
  @override
  void paint(
    PaintingContext context,
    Offset offset,
    Size size,
    PaintingContextCallback painter,
  ) => painter(context, offset);

  @override
  void paintSnapshot(
    PaintingContext context,
    Offset offset,
    Size size,
    ui.Image image,
    Size sourceSize,
    double pixelRatio,
  ) {
    final canvas = context.canvas;
    final matrix = canvas.getTransform();
    // 只有平移与正的等比缩放（页面转场都是这种）时才能对齐，其余按原样画。
    final sx = matrix[0], sy = matrix[5];
    final aligned = matrix[1] == 0 && matrix[4] == 0 && sx > 0 && sy > 0;
    var origin = offset;
    if (aligned) {
      // 画布变换不含设备像素比（根图层单独按像素比缩放），取整要乘上它。
      double snap(double value, double scale, double translate) =>
          (((value * scale + translate) * pixelRatio).roundToDouble() /
                  pixelRatio -
              translate) /
          scale;
      origin = Offset(
        snap(offset.dx, sx, matrix[12]),
        snap(offset.dy, sy, matrix[13]),
      );
    }
    final source = Rect.fromLTWH(0, 0, sourceSize.width, sourceSize.height);
    // 缩放为 1 时 1:1 贴图，不需要过滤；缩放中用较好的过滤，减少锯齿。
    final exact =
        aligned &&
        ((sx * size.width * pixelRatio) - sourceSize.width).abs() < 0.5;
    canvas.drawImageRect(
      image,
      source,
      origin & size,
      Paint()
        ..filterQuality = exact ? FilterQuality.none : FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_PixelAlignedPainter oldPainter) => false;
}

/// 把页面转场的起点推迟到首帧画完。
///
/// 新页面推入的那一帧要先构建、布局，页面重的时候这一步就要几十毫秒。
/// 动画若从这一帧开始计时，下一帧会直接跳过一大截，看起来就是「卡一下」。
/// 推迟起点后动画从 0 平滑播到 1（总时长不变），代价只是起步晚一两帧。
abstract final class TransitionStart {
  static bool _holding = false;

  /// 当前是否处在「首帧还没画完」的那一帧里。
  static bool get holding => _holding;

  /// 在路由的 `didPush` 里调用：这一帧之内新起的前进动画都停在起点。
  static void hold() {
    if (_holding) return;
    _holding = true;
    SchedulerBinding.instance.addPostFrameCallback((_) => _holding = false);
  }

  /// 创建「首帧画完后才开始计时」的线性推入模拟。
  ///
  /// 普通的 `AnimationController.forward()` 从 `didPush` 当帧就开始倒计时，
  /// 在模拟器或中低端设备的冷开首帧耗时 150~300ms 时会把总时长吃掉大半甚至
  /// 全部，导致转场被压进几十毫秒里闪完。交给 `TransitionRoute.createSimulation`
  /// 后，首帧释放后才从 0 开始跑满完整 [duration]。
  static Simulation deferredSimulation(Duration duration) =>
      _DeferredLinearSimulation(duration);

  static final Expando<_DeferredStart> _cache = Expando<_DeferredStart>();

  /// 包装转场动画：推入时延后起步（见 [hold]），手势与反向动画照常跟手。
  ///
  /// 必须按 [parent] 缓存：`transitionsBuilder` 每次重建都会重新调用这里，
  /// 每次返回新包装就会丢掉「首帧走到哪了」的记录，动画会原地跳一下。
  static Animation<double> of(Animation<double> parent) =>
      _cache[parent] ??= _DeferredStart(parent);
}

class _DeferredStart extends Animation<double>
    with AnimationWithParentMixin<double> {
  _DeferredStart(this.parent) {
    parent.addStatusListener((status) {
      if (status == AnimationStatus.forward && parent.value == 0) {
        // 从 0 起步的前进动画（页面推入）才需要推迟；中途续播不推迟。
        _fromZero = true;
      }
      if (status != AnimationStatus.forward) {
        _fromZero = false;
        _start = null;
      }
    });
  }

  @override
  final Animation<double> parent;

  /// 这次前进是从 0 开始的（只有推入时是这样，才延后起步）。
  bool _fromZero = false;

  /// 首帧画完之后原动画已经走到的位置；之后把 [_start]..1 映射成 0..1。
  double? _start;

  @override
  double get value {
    final current = parent.value;
    if (parent.status != AnimationStatus.forward) return current;
    if (TransitionStart._holding) return _fromZero ? 0 : current;
    if (!_fromZero) return current;
    final start = _start ??= current;
    return start >= 1 ? 1 : ((current - start) / (1 - start)).clamp(0.0, 1.0);
  }
}

class _DeferredLinearSimulation extends Simulation {
  _DeferredLinearSimulation(Duration duration)
    : _durationSeconds =
          duration.inMicroseconds / Duration.microsecondsPerSecond;

  final double _durationSeconds;
  double? _originSeconds;

  double _elapsed(double time) {
    if (TransitionStart.holding) return 0.0;
    final origin = _originSeconds ??= time;
    return time - origin;
  }

  @override
  double x(double time) {
    if (_durationSeconds <= 0) return 1.0;
    final elapsed = _elapsed(time);
    if (elapsed <= 0) return 0.0;
    return (elapsed / _durationSeconds).clamp(0.0, 1.0);
  }

  @override
  double dx(double time) {
    if (_durationSeconds <= 0) return 0.0;
    final elapsed = _elapsed(time);
    return (elapsed >= 0 && elapsed < _durationSeconds)
        ? 1.0 / _durationSeconds
        : 0.0;
  }

  @override
  bool isDone(double time) {
    if (_durationSeconds <= 0) return true;
    if (TransitionStart.holding) return time >= _durationSeconds + 2.0;
    final origin = _originSeconds;
    if (origin == null) return false;
    return (time - origin) >= _durationSeconds;
  }
}
