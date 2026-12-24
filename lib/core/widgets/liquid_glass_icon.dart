// 图标本体液态玻璃。
//
// 玻璃只存在于播放/暂停/上一首/下一首符号本身，不画任何圆形或胶囊按钮底托：
// - Impeller 且液态玻璃开启时：走 liquid_glass_icon.frag 按符号轮廓折射背后真实内容，
//   带色散、微透镜放大与双向高光；
// - 其他后端或降级开关开启时：用同一轮廓路径绘制水晶玻璃渐变、斜向掠射高光与亮边。

import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter_sficon/flutter_sficon.dart';

import '../theme/app_colors.dart';
import '../theme/glass_config.dart';
import 'liquid_glass_filter.dart';

/// 液态玻璃图标种类。
enum LiquidGlassIconKind {
  play(0),
  pause(1),
  next(2),
  previous(3);

  const LiquidGlassIconKind(this.shaderType);

  final double shaderType;
}

/// 把切歌/播放常用的 Cupertino 或 SF Symbol IconData 映射到玻璃图标轮廓。
LiquidGlassIconKind liquidGlassIconKindFor(IconData icon) {
  if (icon == CupertinoIcons.backward_end_fill ||
      icon == CupertinoIcons.backward_end ||
      icon == SFIcons.sf_backward_end_fill ||
      icon == SFIcons.sf_backward_end) {
    return LiquidGlassIconKind.previous;
  }
  if (icon == CupertinoIcons.play_fill ||
      icon == CupertinoIcons.play ||
      icon == SFIcons.sf_play_fill ||
      icon == SFIcons.sf_play) {
    return LiquidGlassIconKind.play;
  }
  if (icon == CupertinoIcons.pause_fill ||
      icon == CupertinoIcons.pause ||
      icon == SFIcons.sf_pause_fill ||
      icon == SFIcons.sf_pause) {
    return LiquidGlassIconKind.pause;
  }
  return LiquidGlassIconKind.next;
}

/// 构造与 liquid_glass_icon.frag 的 SDF 轮廓对应的图标路径。
Path buildLiquidGlassIconPath(
  Size boxSize,
  LiquidGlassIconKind kind,
  double glyphRadius,
) {
  final center = boxSize.center(Offset.zero);
  double sx(double v) => center.dx + v * glyphRadius;
  double sy(double v) => center.dy + v * glyphRadius;
  Offset pt(double x, double y) => Offset(sx(x), sy(y));

  switch (kind) {
    case LiquidGlassIconKind.play:
      final path = _roundedPolygon(
        [pt(-0.60, -0.80), pt(0.88, 0.0), pt(-0.60, 0.80)],
        0.17 * glyphRadius,
        expand: 0.17 * glyphRadius,
      );
      return path;
    case LiquidGlassIconKind.pause:
      final w = 0.46 * glyphRadius;
      final h = 1.70 * glyphRadius;
      final r = Radius.circular(0.13 * glyphRadius);
      final path = Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(sx(-0.40), sy(0)),
              width: w,
              height: h,
            ),
            r,
          ),
        )
        ..addRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(sx(0.40), sy(0)),
              width: w,
              height: h,
            ),
            r,
          ),
        );
      return path;
    case LiquidGlassIconKind.next:
    case LiquidGlassIconKind.previous:
      final mirror = kind == LiquidGlassIconKind.previous ? -1.0 : 1.0;
      final tri = _roundedPolygon(
        [
          pt(-0.88 * mirror, -0.64),
          pt(0.02 * mirror, 0.0),
          pt(-0.88 * mirror, 0.64),
        ],
        0.13 * glyphRadius,
        expand: 0.13 * glyphRadius,
      );
      final bar = Path()
        ..addRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(sx(0.62 * mirror), sy(0)),
              width: 0.26 * glyphRadius,
              height: 1.32 * glyphRadius,
            ),
            Radius.circular(0.08 * glyphRadius),
          ),
        );
      return Path.combine(PathOperation.union, tri, bar);
  }
}

/// 凸多边形向外等距扩张 + 指定圆角，得到与 `sdTriangle(...) - r` 一致的圆角三角形。
Path _roundedPolygon(
  List<Offset> vertices,
  double radius, {
  required double expand,
}) {
  final n = vertices.length;
  // 有符号面积判断顶点顺逆时针（屏幕 y 向下）。
  var area = 0.0;
  for (var i = 0; i < n; i++) {
    final a = vertices[i];
    final b = vertices[(i + 1) % n];
    area += a.dx * b.dy - b.dx * a.dy;
  }
  final outwardSign = area > 0 ? 1.0 : -1.0;
  final normals = <Offset>[];
  for (var i = 0; i < n; i++) {
    final a = vertices[i];
    final b = vertices[(i + 1) % n];
    final edge = b - a;
    final len = edge.distance;
    // 边的外法线（单位向量）。
    normals.add(
      Offset(outwardSign * edge.dy / len, -outwardSign * edge.dx / len),
    );
  }

  final expanded = <Offset>[];
  for (var i = 0; i < n; i++) {
    final prevIdx = (i - 1 + n) % n;
    final p0 = vertices[prevIdx] + normals[prevIdx] * expand;
    final p1 = vertices[i] + normals[i] * expand;
    // 相邻两条偏移边的交点：p0 + t * dir0 = p1 + s * dir1。
    final dir0 = vertices[i] - vertices[prevIdx];
    final dir1 = vertices[(i + 1) % n] - vertices[i];
    final denom = dir0.dx * dir1.dy - dir0.dy * dir1.dx;
    Offset vertex;
    if (denom.abs() < 1e-6) {
      vertex = p1;
    } else {
      final diff = p1 - p0;
      final t = (diff.dx * dir1.dy - diff.dy * dir1.dx) / denom;
      vertex = p0 + dir0 * t;
    }
    expanded.add(vertex);
  }

  // 在扩张后的多边形上做切角圆弧。
  final path = Path();
  for (var i = 0; i < n; i++) {
    final prev = expanded[(i - 1 + n) % n];
    final curr = expanded[i];
    final next = expanded[(i + 1) % n];
    final uPrev = (prev - curr) / (prev - curr).distance;
    final uNext = (next - curr) / (next - curr).distance;
    final cosTheta = (uPrev.dx * uNext.dx + uPrev.dy * uNext.dy).clamp(
      -1.0,
      1.0,
    );
    final theta = math.acos(cosTheta);
    final half = (theta / 2).clamp(0.05, math.pi - 0.05);
    final tangentDist = (radius / math.tan(half)).clamp(
      0.0,
      (prev - curr).distance * 0.5,
    );
    final start = curr + uPrev * tangentDist;
    final end = curr + uNext * tangentDist;
    if (i == 0) {
      path.moveTo(start.dx, start.dy);
    } else {
      path.lineTo(start.dx, start.dy);
    }
    path.quadraticBezierTo(curr.dx, curr.dy, end.dx, end.dy);
  }
  path.close();
  return path;
}

/// 图标本身的液态玻璃材质（无背景圆托）。
class LiquidGlassIconGlyph extends StatelessWidget {
  const LiquidGlassIconGlyph({
    super.key,
    required this.kind,
    required this.boxSize,
    required this.iconSize,
    this.tintColor,
    this.enabled = true,
    this.opacity = 1,
  });

  final LiquidGlassIconKind kind;

  /// 组件占位边长（等于触控热区尺寸）。
  final double boxSize;

  /// 图标符号的视觉高度（逻辑像素）。
  final double iconSize;

  /// 玻璃染色；播放键传主题色可带轻微宝石色调，切歌键默认中性玻璃。
  final Color? tintColor;
  final bool enabled;
  final double opacity;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final tint =
        tintColor ?? (isDark ? const Color(0xFFE8F2FF) : CupertinoColors.white);
    final opticalOpacity = opacity * (enabled ? 1.0 : 0.45);
    final glyphRadius = iconSize * 0.5;

    return ListenableBuilder(
      listenable: GlassEffectConfig.liquidGlassListenable,
      builder: (context, _) {
        if (GlassEffectConfig.liquidGlass && LiquidGlassIconShader.available) {
          return SizedBox(
            width: boxSize,
            height: boxSize,
            child: LiquidGlassIconFilter(
              iconType: kind.shaderType,
              glyphRadius: glyphRadius,
              tintColor: tint,
              tintStrength: kind == LiquidGlassIconKind.play ? 0.22 : 0.14,
              opacity: opticalOpacity,
              thickness: (glyphRadius * 0.34).clamp(3.2, 7.0),
              child: const SizedBox.expand(),
            ),
          );
        }
        return SizedBox(
          width: boxSize,
          height: boxSize,
          child: CustomPaint(
            painter: _LiquidGlassIconPainter(
              kind: kind,
              glyphRadius: glyphRadius,
              tintColor: tint,
              isDark: isDark,
              opacity: opacity,
              enabled: enabled,
            ),
          ),
        );
      },
    );
  }
}

class _LiquidGlassIconPainter extends CustomPainter {
  const _LiquidGlassIconPainter({
    required this.kind,
    required this.glyphRadius,
    required this.tintColor,
    required this.isDark,
    required this.opacity,
    required this.enabled,
  });

  final LiquidGlassIconKind kind;
  final double glyphRadius;
  final Color tintColor;
  final bool isDark;
  final double opacity;
  final bool enabled;

  @override
  void paint(Canvas canvas, Size size) {
    final path = buildLiquidGlassIconPath(size, kind, glyphRadius);
    final alphaMul = opacity * (enabled ? 1.0 : 0.45);
    final bounds = Offset.zero & size;
    final topLeft = bounds.topLeft;

    // 1. 底部柔和投影，让玻璃图标浮在封面上而不是嵌在平面上。
    final shadowPaint = Paint()
      ..color = CupertinoColors.black.withValues(
        alpha: (isDark ? 0.22 : 0.10) * alphaMul,
      )
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.4);
    canvas.save();
    canvas.translate(0, glyphRadius * 0.045);
    canvas.drawPath(path, shadowPaint);
    canvas.restore();

    // 2. 玻璃体：左上受光偏白，中段透出冷色调，右下带主题色折射感。
    final bright = Color.lerp(
      CupertinoColors.white,
      tintColor,
      isDark ? 0.18 : 0.06,
    )!;
    final mid = Color.lerp(
      CupertinoColors.white,
      tintColor,
      isDark ? 0.34 : 0.20,
    )!;
    final deep = Color.lerp(
      tintColor,
      isDark ? CupertinoColors.white : const Color(0xFFD4DEEA),
      isDark ? 0.45 : 0.72,
    )!;
    final bodyPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          bright.withValues(alpha: (isDark ? 0.78 : 0.72) * alphaMul),
          mid.withValues(alpha: (isDark ? 0.62 : 0.58) * alphaMul),
          deep.withValues(alpha: (isDark ? 0.70 : 0.64) * alphaMul),
        ],
        stops: const [0.0, 0.52, 1.0],
      ).createShader(bounds);
    canvas.drawPath(path, bodyPaint);

    canvas.save();
    canvas.clipPath(path);

    // 3. 斜向抛光反光带。
    final sheenShader =
        LinearGradient(
          colors: [
            CupertinoColors.white.withValues(alpha: 0),
            CupertinoColors.white.withValues(alpha: 0.13 * alphaMul),
            CupertinoColors.white.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.5, 1.0],
        ).createShader(
          Rect.fromCircle(
            center: topLeft.translate(size.width * 0.35, size.height * 0.32),
            radius: size.width * 0.42,
          ),
        );
    canvas.drawRect(bounds, Paint()..shader = sheenShader);

    // 4. 内侧斜向暗部折光（让边缘有厚度差）。
    final innerShade = Paint()
      ..shader = LinearGradient(
        begin: Alignment.bottomRight,
        end: Alignment.topLeft,
        colors: [
          CupertinoColors.black.withValues(alpha: 0.07 * alphaMul),
          const Color(0x00000000),
        ],
        stops: const [0.0, 0.42],
      ).createShader(bounds);
    canvas.drawPath(path, innerShade);
    canvas.restore();

    // 5. 菲涅尔亮边：左上最亮，右下柔和收边。
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, glyphRadius * 0.045)
      ..strokeJoin = StrokeJoin.round
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          CupertinoColors.white.withValues(alpha: 0.62 * alphaMul),
          CupertinoColors.white.withValues(alpha: 0.20 * alphaMul),
          CupertinoColors.white.withValues(alpha: 0.42 * alphaMul),
        ],
        stops: const [0.0, 0.5, 1.0],
      ).createShader(bounds);
    canvas.drawPath(path, rimPaint);
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassIconPainter oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.glyphRadius != glyphRadius ||
      oldDelegate.tintColor != tintColor ||
      oldDelegate.isDark != isDark ||
      oldDelegate.opacity != opacity ||
      oldDelegate.enabled != enabled;
}
