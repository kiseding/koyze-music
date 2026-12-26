import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../motion/motion_tokens.dart';
import '../performance/low_memory.dart';

/// 主题切换扩散动效时长与曲线：从屏幕中心向外平滑扩散。
const Duration kThemeRevealDuration = Duration(milliseconds: 560);
const Curve kThemeRevealCurve = Cubic(0.32, 0.0, 0.2, 1.0);

/// 控制整屏主题切换的圆形扩散动画。
///
/// 工作方式：在切换主题前截取当前帧（旧主题）为 GPU 位图，立刻在底层切到新主题，
/// 同时把旧主题位图盖在最上层，并以从屏幕中心向外扩张的圆形镂空
/// （`PathFillType.evenOdd`）逐步揭开底层真实的新主题。这样既不会出现一帧闪跳，
/// 也不会给底层的实时 `BackdropFilter` / 液态玻璃增加额外的裁剪层。
class ThemeRevealController {
  ThemeRevealController._();

  static final ThemeRevealController instance = ThemeRevealController._();

  _ThemeRevealHostState? _host;

  /// 触发一次从屏幕中心扩散的主题切换。
  ///
  /// 若当前未挂载 [ThemeRevealHost]、系统开启减弱动态效果或截图失败，
  /// 都会安全降级为直接调用 [apply]，绝不阻塞主题切换。
  Future<void> transition({
    required VoidCallback apply,
    Offset? origin,
  }) {
    final host = _host;
    if (host == null || !host.mounted) {
      apply();
      return Future<void>.value();
    }
    return host.runTransition(apply: apply, origin: origin);
  }
}

/// 挂载在应用根部的主题扩散宿主。静止态不绘制任何覆盖层，仅在切换瞬间展示旧主题快照。
class ThemeRevealHost extends StatefulWidget {
  const ThemeRevealHost({super.key, required this.child});

  final Widget child;

  @override
  State<ThemeRevealHost> createState() => _ThemeRevealHostState();
}

class _ThemeRevealHostState extends State<ThemeRevealHost>
    with SingleTickerProviderStateMixin {
  final GlobalKey _captureKey = GlobalKey(debugLabel: 'themeRevealCapture');
  late final AnimationController _controller;

  ui.Image? _snapshot;
  Offset _origin = Offset.zero;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: kThemeRevealDuration,
    )..addStatusListener(_handleStatus);
    ThemeRevealController.instance._host = this;
  }

  @override
  void dispose() {
    if (identical(ThemeRevealController.instance._host, this)) {
      ThemeRevealController.instance._host = null;
    }
    _controller.removeStatusListener(_handleStatus);
    _controller.dispose();
    _snapshot?.dispose();
    _snapshot = null;
    super.dispose();
  }

  void _handleStatus(AnimationStatus status) {
    // 仅在扩散完成时清理快照；不能在 dismissed 时清理，否则第二次切换调用
    // forward(from: 0) 把 value 从 1 复位到 0 时会同步触发 dismissed 并立刻清掉新快照。
    if (status == AnimationStatus.completed) {
      _clearSnapshot();
    }
  }

  void _clearSnapshot() {
    final image = _snapshot;
    if (image == null) return;
    _snapshot = null;
    if (mounted) {
      setState(() {});
    }
    image.dispose();
  }

  Offset _resolveOrigin(RenderRepaintBoundary root) =>
      root.size.center(Offset.zero);

  Future<void> runTransition({
    required VoidCallback apply,
    Offset? origin,
  }) async {
    if (!mounted) {
      apply();
      return;
    }
    final duration = motionDuration(context, kThemeRevealDuration);
    if (duration == Duration.zero || LowMemory.active) {
      _clearSnapshot();
      apply();
      return;
    }
    final boundary =
        _captureKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null || !boundary.hasSize || boundary.size.isEmpty) {
      apply();
      return;
    }

    final generation = ++_generation;

    // 按钮点击 / 弹窗关闭会立刻把根图层标脏；等当前帧完成绘制后再抓图。
    // 注意：release 构建下 RenderObject.debugNeedsPaint 恒为 false，因此
    // 非 debug 模式下也要先等一帧（带超时兜底），避免在手势回调同步抓脏图层。
    if (!kDebugMode || boundary.debugNeedsPaint) {
      SchedulerBinding.instance.scheduleFrame();
      try {
        await SchedulerBinding.instance.endOfFrame.timeout(
          const Duration(milliseconds: 200),
        );
      } catch (_) {
        // 帧等待超时或被中断时继续走安全降级，不阻塞主题切换。
      }
      if (!mounted || generation != _generation) {
        if (generation == _generation) apply();
        return;
      }
    }

    final liveBoundary =
        _captureKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (liveBoundary == null ||
        !liveBoundary.hasSize ||
        liveBoundary.size.isEmpty) {
      apply();
      return;
    }

    final resolvedOrigin = origin ?? _resolveOrigin(liveBoundary);
    final dpr = MediaQuery.devicePixelRatioOf(context).clamp(1.0, 2.0);

    ui.Image? captured;
    try {
      // 优先使用同步 GPU 纹理快照，避免实机 Impeller + 液态玻璃下 async toImage
      // 挂起或长耗时阻塞 apply()；不支持时再回退到带超时的异步 toImage。
      captured = liveBoundary.toImageSync(pixelRatio: dpr);
    } catch (syncError) {
      debugPrint('[ThemeReveal] toImageSync failed: $syncError');
      try {
        captured = await liveBoundary
            .toImage(pixelRatio: dpr)
            .timeout(const Duration(milliseconds: 250));
      } catch (error) {
        debugPrint('[ThemeReveal] snapshot failed: $error');
        captured = null;
      }
    }

    if (!mounted || generation != _generation) {
      captured?.dispose();
      if (generation == _generation) apply();
      return;
    }
    if (captured == null) {
      apply();
      return;
    }

    _controller
      ..stop()
      ..duration = duration
      ..value = 0;
    final previous = _snapshot;
    _snapshot = captured;
    _origin = resolvedOrigin;
    setState(() {});
    previous?.dispose();

    // 旧主题快照先在 progress = 0 完整盖住屏幕，立即切换底层新主题；
    // 若 apply 抛出异常立即清掉快照，绝不让旧快照卡死在屏幕上。
    try {
      apply();
    } catch (_) {
      _clearSnapshot();
      rethrow;
    }
    // 等新主题整棵树完成首帧重建后再启动计时，避免重建耗时吃掉扩散动画帧。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || generation != _generation || _snapshot == null) return;
      unawaited(_controller.forward(from: 0));
    });
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    return RepaintBoundary(
      key: _captureKey,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (snapshot != null)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _controller,
                  builder: (context, _) => CustomPaint(
                    key: const ValueKey('theme-reveal-overlay'),
                    painter: _ThemeRevealPainter(
                      snapshot: snapshot,
                      origin: _origin,
                      progress: kThemeRevealCurve.transform(_controller.value),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ThemeRevealPainter extends CustomPainter {
  const _ThemeRevealPainter({
    required this.snapshot,
    required this.origin,
    required this.progress,
  });

  final ui.Image snapshot;
  final Offset origin;
  final double progress;

  static double maxRadiusFor(Offset origin, Size size) {
    final dx = math.max(origin.dx, size.width - origin.dx);
    final dy = math.max(origin.dy, size.height - origin.dy);
    return math.sqrt(dx * dx + dy * dy);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final maxRadius = maxRadiusFor(origin, size);
    final radius = (maxRadius * progress.clamp(0.0, 1.0)).toDouble();
    if (radius >= maxRadius) return;

    canvas.save();
    if (radius > 0) {
      final clip = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addOval(Rect.fromCircle(center: origin, radius: radius));
      canvas.clipPath(clip);
    }
    canvas.drawImageRect(
      snapshot,
      Rect.fromLTWH(
        0,
        0,
        snapshot.width.toDouble(),
        snapshot.height.toDouble(),
      ),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.low,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ThemeRevealPainter oldDelegate) =>
      !identical(oldDelegate.snapshot, snapshot) ||
      oldDelegate.origin != origin ||
      oldDelegate.progress != progress;
}
