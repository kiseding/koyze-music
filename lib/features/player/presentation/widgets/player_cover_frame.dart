import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../settings/presentation/settings_provider.dart';

/// 迷你栏、飞行封面、正文共用同一外框。进度 0 和 1 分别是两端的真实样式。
/// 装饰向内绘制，始终保持封面占位和图片宽高比。
class PlayerCoverFrame extends ConsumerWidget {
  const PlayerCoverFrame({
    super.key,
    required this.child,
    this.progress = 1,
    this.floatingMini = false,
    this.previewStyle,
  }) : assert(progress >= 0 && progress <= 1);

  final Widget child;
  final double progress;
  final bool floatingMini;
  final PlayerCoverStyle? previewStyle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final PlayerCoverStyle style =
        previewStyle ?? ref.watch(playerCoverStyleProvider);
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = constraints.biggest.shortestSide;
        final scale = (side / 300).clamp(0.0, 1.0);
        // 外框矩形已经跟随路由曲线。装饰使用相同的进度，反向拖动也能原路返回。
        double blend(double mini, double full) =>
            lerpDouble(mini, full, progress)!;
        final radius = switch (style) {
          PlayerCoverStyle.floating => blend(
            floatingMini ? 17 : 13,
            previewStyle == null ? 22 : 22 * scale,
          ),
          PlayerCoverStyle.cdCase => blend(3, side * 0.018),
          PlayerCoverStyle.photoStack => blend(4, side * 0.035),
          PlayerCoverStyle.circle || PlayerCoverStyle.vinyl => side / 2,
          PlayerCoverStyle.framed => blend(6, side * 0.04),
        };
        final corners = BorderRadius.circular(radius);
        final lift = scale * progress;
        final shadow = BoxShadow(
          color: Colors.black.withValues(alpha: 0.08 * progress),
          blurRadius: 14 * lift,
          spreadRadius: -2 * lift,
          offset: Offset(0, 4 * lift),
        );
        Widget content = child;
        if (style == PlayerCoverStyle.photoStack) {
          // 两张背纸反向错开，只让最上层加载歌曲图片。旋转时四角留在原矩形内。
          final spread = blend(0.68, 1);
          final paper = BoxDecoration(
            color: const Color(0xFFFCFBF8),
            borderRadius: corners,
            border: Border.all(
              color: Colors.black.withValues(alpha: 0.08),
              width: blend(0.5, 1),
            ),
            boxShadow: [shadow],
          );
          return Padding(
            padding: EdgeInsets.all(side * 0.065 * spread),
            child: Stack(
              alignment: Alignment.center,
              fit: StackFit.expand,
              children: [
                for (final angle in [-0.15, 0.12])
                  Transform.rotate(
                    angle: angle * spread,
                    child: DecoratedBox(decoration: paper),
                  ),
                DecoratedBox(
                  decoration: paper,
                  child: Padding(
                    padding: EdgeInsets.all(side * blend(0.023, 0.017)),
                    child: ClipRRect(
                      borderRadius: corners * 0.55,
                      child: child,
                    ),
                  ),
                ),
              ],
            ),
          );
        } else if (style == PlayerCoverStyle.cdCase) {
          // 盒脊占左侧空间，上下等量留边，保留完整的方形内页。
          final inset = side * blend(0.8, 1);
          content = ColoredBox(
            color: const Color(0x70C6C9CB),
            child: CustomPaint(
              foregroundPainter: _CdCasePainter(progress),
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
              padding: EdgeInsets.all(side * blend(0.036, 0.05)),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(blend(4, 0)),
                child: content,
              ),
            ),
          );
        } else if (style == PlayerCoverStyle.vinyl) {
          content = CustomPaint(
            painter: const _VinylPainter(),
            child: Padding(
              padding: EdgeInsets.all(side * blend(0.105, 0.17)),
              child: ClipOval(child: content),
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
    if (side == 0) return;
    final bounds = Offset.zero & size;
    final spine = Rect.fromLTWH(
      0,
      0,
      side * 0.07 * lerpDouble(0.8, 1, progress)!,
      size.height,
    );
    final light = Colors.white.withValues(alpha: 0.58);
    final dark = Colors.black.withValues(alpha: 0.42);
    final paint = Paint();
    paint.shader = LinearGradient(
      colors: [light, dark, Colors.black.withValues(alpha: 0.72), light],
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
