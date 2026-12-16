import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/motion/motion_tokens.dart';
import '../../../settings/presentation/settings_provider.dart';

/// 正文、转场和样式预览共用同一外框。外框始终占满原有封面矩形，
/// 相框和唱片的留边向内绘制，避免改变播放器布局和转场落点。
class PlayerCoverFrame extends ConsumerWidget {
  const PlayerCoverFrame({
    super.key,
    required this.child,
    this.progress = 1,
    this.previewStyle,
  });

  final Widget child;
  final double progress;
  final PlayerCoverStyle? previewStyle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final PlayerCoverStyle style =
        previewStyle ?? ref.watch(playerCoverStyleProvider);
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.biggest.shortestSide;
        final scale = (side / 300).clamp(0.0, 1.0);
        final t = MotionCurve.iosSpring.transform(progress);
        final radius = switch (style) {
          PlayerCoverStyle.floating => previewStyle == null ? 22.0 : 22 * scale,
          PlayerCoverStyle.cdCase => side * 0.018,
          PlayerCoverStyle.photoStack => side * 0.035,
          PlayerCoverStyle.circle || PlayerCoverStyle.vinyl => side / 2,
          PlayerCoverStyle.framed => side * 0.04,
        };
        // 迷你栏一端固定为 10dp 圆角，边框随展开进度出现。
        final corners = BorderRadius.circular(lerpDouble(10, radius, t)!);
        final lift = scale * t;
        final shadow = BoxShadow(
          color: Colors.black.withValues(alpha: 0.08 * t),
          blurRadius: 14 * lift,
          spreadRadius: -2 * lift,
          offset: Offset(0, 4 * lift),
        );
        Widget content = child;
        if (style == PlayerCoverStyle.photoStack) {
          // 两张背纸反向错开，只让最上层加载歌曲图片。旋转时四角留在原矩形内。
          final paper = BoxDecoration(
            color: const Color(0xFFFCFBF8),
            borderRadius: corners,
            border: Border.all(color: Colors.black.withValues(alpha: 0.08 * t)),
            boxShadow: [shadow],
          );
          return Padding(
            padding: EdgeInsets.all(side * 0.065 * t),
            child: Stack(
              alignment: Alignment.center,
              fit: StackFit.expand,
              children: [
                for (final angle in [-0.15, 0.12])
                  Transform.rotate(
                    angle: angle * t,
                    child: DecoratedBox(decoration: paper),
                  ),
                DecoratedBox(
                  decoration: paper,
                  child: Padding(
                    padding: EdgeInsets.all(side * 0.017 * t),
                    child: ClipRRect(
                      borderRadius: corners * (1 - 0.45 * t),
                      child: child,
                    ),
                  ),
                ),
              ],
            ),
          );
        } else if (style == PlayerCoverStyle.cdCase) {
          // 盒脊占左侧空间，上下等量留边，保留完整的方形内页。
          final inset = side * t;
          content = ColoredBox(
            color: const Color(0x70C6C9CB),
            child: CustomPaint(
              foregroundPainter: _CdCasePainter(t),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  inset * 0.08,
                  inset * 0.05,
                  inset * 0.02,
                  inset * 0.05,
                ),
                child: ClipRect(child: child),
              ),
            ),
          );
        } else if (style == PlayerCoverStyle.framed) {
          content = ColoredBox(
            color: const Color(0xFFFAFAF9),
            child: Padding(
              padding: EdgeInsets.all(side * 0.05 * t),
              child: content,
            ),
          );
        } else if (style == PlayerCoverStyle.vinyl) {
          content = CustomPaint(
            painter: const _VinylPainter(),
            child: Padding(
              padding: EdgeInsets.all(side * 0.17 * t),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(side * 0.34 * t),
                child: content,
              ),
            ),
          );
        }
        return DecoratedBox(
          decoration: BoxDecoration(borderRadius: corners, boxShadow: [shadow]),
          child: ClipRRect(borderRadius: corners, child: content),
        );
      },
    );
  }
}

class _CdCasePainter extends CustomPainter {
  const _CdCasePainter(this.progress);

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    if (side == 0 || progress == 0) return;
    final bounds = Offset.zero & size;
    final spine = Rect.fromLTWH(0, 0, side * 0.07 * progress, size.height);
    final light = Colors.white.withValues(alpha: 0.58 * progress);
    final dark = Colors.black.withValues(alpha: 0.42 * progress);
    final paint = Paint();
    paint.shader = LinearGradient(
      colors: [
        light,
        dark,
        Colors.black.withValues(alpha: 0.72 * progress),
        light,
      ],
      stops: const [0, 0.12, 0.9, 1],
    ).createShader(spine);
    canvas.drawRect(spine, paint);
    paint
      ..shader = null
      ..color = Colors.white.withValues(alpha: 0.28 * progress)
      ..strokeWidth = side * 0.0025;
    for (var i = 2; i <= 8; i++) {
      final x = spine.width * i / 10;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    // 盒盖的斜向反光和内外边线均为中性色。
    paint.color = Colors.white;
    paint.shader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Colors.transparent,
        Colors.white.withValues(alpha: 0.13 * progress),
        Colors.transparent,
        Colors.white.withValues(alpha: 0.07 * progress),
      ],
      stops: const [0.12, 0.32, 0.325, 1],
    ).createShader(bounds);
    canvas.drawRect(bounds, paint);
    paint
      ..shader = null
      ..style = PaintingStyle.stroke
      ..strokeWidth = side * 0.005
      ..color = light;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        bounds.deflate(side * 0.004),
        Radius.circular(side * 0.014),
      ),
      paint,
    );
    paint
      ..strokeWidth = side * 0.003
      ..color = dark;
    canvas.drawRect(bounds.deflate(side * 0.012), paint);
  }

  @override
  bool shouldRepaint(_CdCasePainter oldDelegate) =>
      progress != oldDelegate.progress;
}

/// 静态反光与同心刻纹只画在唱片表面，不叠到专辑图片上。
class _VinylPainter extends CustomPainter {
  const _VinylPainter();

  @override
  void paint(Canvas canvas, Size size) {
    const dark = Color(0xFF141415);
    const sheen = Color(0xFF454547);
    const gradient = SweepGradient(
      colors: [dark, sheen, dark, dark, sheen, dark, dark],
    );
    final bounds = Offset.zero & size;
    canvas.drawRect(bounds, Paint()..shader = gradient.createShader(bounds));
    final radius = size.shortestSide / 2;
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6
      ..color = const Color(0x29FFFFFF);
    for (var r = radius * 0.68; r < radius; r += 3) {
      canvas.drawCircle(bounds.center, r, groove);
    }
  }

  @override
  bool shouldRepaint(_VinylPainter oldDelegate) => false;
}
