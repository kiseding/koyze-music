import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../../../../core/motion/motion_tokens.dart';
import '../../../settings/presentation/settings_provider.dart';

/// 预览和播放器使用同一时间线，外面的唱片、相框等装饰始终固定。
class CoverTransitionView extends StatelessWidget {
  const CoverTransitionView({
    super.key,
    required this.animation,
    required this.effect,
    required this.previous,
    required this.current,
    this.backwards = false,
  });

  final Animation<double> animation;
  final CoverTransition effect;
  final Widget previous;
  final Widget current;
  final bool backwards;

  static Duration duration(CoverTransition effect) => switch (effect) {
    CoverTransition.none => Duration.zero,
    CoverTransition.slide || CoverTransition.rise => MotionDuration.container,
    _ => MotionDuration.page,
  };

  @override
  Widget build(BuildContext context) {
    if (effect == CoverTransition.none || reduceMotion(context)) return current;
    return ClipRect(
      child: AnimatedBuilder(
        animation: animation,
        builder: (context, _) {
          final raw = animation.value;
          if (raw == 1) return current;
          final t = MotionCurve.easeInOut.transform(raw);
          final remaining = 1 - MotionCurve.easeOut.transform(raw);
          final direction = backwards ? -1.0 : 1.0;
          Widget outgoing = previous;
          Widget incoming = current;
          switch (effect) {
            case CoverTransition.zoom:
              // 底图保持不透明，避免两张图同时半透明时透出底色。
              outgoing = Transform.scale(scale: 1 + 0.08 * t, child: previous);
              incoming = Opacity(
                opacity: t,
                child: Transform.scale(
                  scale: 1 + 0.12 * (1 - t),
                  child: current,
                ),
              );
            case CoverTransition.slide:
              outgoing = FractionalTranslation(
                translation: Offset(-direction * 0.32 * t, 0),
                child: previous,
              );
              incoming = FractionalTranslation(
                translation: Offset(direction * (1 - t), 0),
                child: current,
              );
            case CoverTransition.rise:
              outgoing = Transform.scale(scale: 1 + 0.06 * t, child: previous);
              incoming = FractionalTranslation(
                translation: Offset(0, 1 - t),
                child: current,
              );
            case CoverTransition.iris:
              incoming = ClipOval(
                clipper: _IrisClipper(t),
                child: Transform.scale(
                  scale: 1 + 0.12 * remaining,
                  child: current,
                ),
              );
            case CoverTransition.spin:
              // 旋转时按角度补足四角，方形、圆形封面都不会露底。
              Widget rotate(Widget image, double angle) => Transform.rotate(
                angle: angle,
                child: Transform.scale(
                  scale: math.cos(angle) + math.sin(angle).abs(),
                  child: image,
                ),
              );
              outgoing = rotate(previous, direction * 0.28 * t);
              incoming = Opacity(
                opacity: t,
                child: rotate(current, -direction * 0.42 * (1 - t)),
              );
            case CoverTransition.none:
              return current;
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              ExcludeSemantics(child: outgoing),
              incoming,
            ],
          );
        },
      ),
    );
  }
}

class _IrisClipper extends CustomClipper<Rect> {
  const _IrisClipper(this.progress);

  final double progress;

  @override
  Rect getClip(Size size) => Rect.fromCircle(
    center: size.center(Offset.zero),
    radius: size.center(Offset.zero).distance * progress,
  );

  @override
  bool shouldReclip(_IrisClipper oldClipper) => progress != oldClipper.progress;
}
