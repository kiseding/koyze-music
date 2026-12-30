import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Koyze 矢量应用图标（严格按 `assets/icon/app_icon.png` 的三段等半径圆弧三角 +
/// 四道等距白色声波胶囊精确还原，无需打包源图资源，任意 DPI 下矢量锐利）。
class KoyzeBrandIcon extends StatelessWidget {
  const KoyzeBrandIcon({super.key, this.size = 24});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _KoyzeBrandIconPainter()),
    );
  }
}

class _KoyzeBrandIconPainter extends CustomPainter {
  // 源自 assets/icon/app_icon.png (1024×1024) 的实测归一化几何参数（IoU 99.5%）：
  // 绿色主体占据 [0.1495, 0.8505] × [0.1495, 0.8505]，这里裁去外围白边并留 4% 呼吸边距。
  static const double _srcOrigin = 0.1495;
  static const double _srcSpan = 0.7010;
  static const double _dstInset = 0.04;
  static const double _dstSpan = 1.0 - _dstInset * 2;

  static double _mapCoord(double v, double extent) =>
      (_dstInset + ((v - _srcOrigin) / _srcSpan) * _dstSpan) * extent;

  static double _mapLen(double len, double extent) =>
      (len / _srcSpan) * _dstSpan * extent;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // 三个等半径圆弧圆心（与 app_icon.png 实测值一致，斜边严格 2:1）
    final r = _mapLen(0.0900, w);
    final cTopLeft = Offset(_mapCoord(0.2395, w), _mapCoord(0.2395, h));
    final cRight = Offset(_mapCoord(0.7600, w), _mapCoord(0.5000, h));
    final cBottomLeft = Offset(_mapCoord(0.2395, w), _mapCoord(0.7605, h));

    // 斜边外法线角：atan2(dx, dy) = atan2(0.5205, 0.2605) ≈ 1.1068 rad (63.42°)
    final normalAngle = math.atan2(
      cRight.dx - cTopLeft.dx,
      cRight.dy - cTopLeft.dy,
    );
    final cornerSweep = math.pi - normalAngle;

    final path = Path()
      ..arcTo(
        Rect.fromCircle(center: cTopLeft, radius: r),
        math.pi,
        cornerSweep,
        true,
      )
      ..arcTo(
        Rect.fromCircle(center: cRight, radius: r),
        -normalAngle,
        normalAngle * 2,
        false,
      )
      ..arcTo(
        Rect.fromCircle(center: cBottomLeft, radius: r),
        normalAngle,
        cornerSweep,
        false,
      )
      ..close();

    final bounds = path.getBounds();
    final bgPaint = Paint()
      ..isAntiAlias = true
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xFF35D987),
          Color(0xFF1CC06F),
          Color(0xFF089E54),
        ],
      ).createShader(bounds);

    canvas.drawPath(path, bgPaint);

    // 内部 4 道等宽等距白色圆角声波胶囊（宽 0.0625，中心间距 0.0957；
    // 相对外框几何中线略向左视觉校准 0.042，贴合右指三角形的重心）。
    final barPaint = Paint()
      ..isAntiAlias = true
      ..color = const Color(0xFFFFFFFF);
    final barWidth = _mapLen(0.0625, w);
    const barSpecs = <(double cx, double height)>[
      (0.2891, 0.2012),
      (0.3848, 0.3350),
      (0.4805, 0.2314),
      (0.5762, 0.1260),
    ];
    final centerY = _mapCoord(0.5000, h);
    for (final (cx, bh) in barSpecs) {
      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(_mapCoord(cx, w), centerY),
          width: barWidth,
          height: _mapLen(bh, h),
        ),
        Radius.circular(barWidth / 2),
      );
      canvas.drawRRect(rect, barPaint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
