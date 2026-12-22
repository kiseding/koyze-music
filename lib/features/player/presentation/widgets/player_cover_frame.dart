import 'dart:ui' show lerpDouble;

import 'package:flutter/cupertino.dart';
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
          PlayerCoverStyle.cdCase => blend(3, side * 0.021),
          PlayerCoverStyle.photoStack => blend(4, side * 0.03),
          PlayerCoverStyle.circle || PlayerCoverStyle.vinyl => side / 2,
          PlayerCoverStyle.framed => blend(6, side * 0.047),
        };
        final corners = BorderRadius.circular(radius);
        final lift = scale * progress;
        final shadow = BoxShadow(
          color: CupertinoColors.black.withValues(alpha: 0.08 * progress),
          blurRadius: 14 * lift,
          spreadRadius: -2 * lift,
          offset: Offset(0, 4 * lift),
        );
        // 小封面只保留材质轮廓，细刻纹随实际绘制尺寸浮现，避免预览里挤成灰线。
        final detail = ((side - 64) / 132).clamp(0.0, 1.0);
        if (style == PlayerCoverStyle.photoStack) {
          // 两张背片分别露出冷灰、暖灰的印面。只让正片加载图片和播放切歌动画。
          final spread = blend(0.65, 1);
          final paperEdge = side * blend(0.025, 0.021);
          final inner = corners * 0.52;
          return Padding(
            padding: EdgeInsets.all(side * 0.071 * spread),
            child: Stack(
              fit: StackFit.expand,
              children: [
                for (final (angle, start, end) in const [
                  (-0.155, Color(0xFF8F99A4), Color(0xFFD3D7D9)),
                  (0.115, Color(0xFFE4DAD1), Color(0xFF9A908A)),
                ])
                  Transform.rotate(
                    angle: angle * spread,
                    child: _PhotoPrint(
                      corners: corners,
                      inner: inner,
                      edge: paperEdge,
                      shadow: shadow.copyWith(
                        blurRadius: 6 * lift,
                        offset: Offset(0, 2 * lift),
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [start, end],
                          ),
                        ),
                      ),
                    ),
                  ),
                _PhotoPrint(
                  corners: corners,
                  inner: inner,
                  edge: paperEdge,
                  shadow: shadow,
                  child: child,
                ),
              ],
            ),
          );
        }
        Widget content = child;
        if (style == PlayerCoverStyle.cdCase) {
          // 盒脊占左侧空间，上下等量留边，保留完整的方形内页。
          final rim = side * blend(0.018, 0.021);
          final spine = side * blend(0.047, 0.064);
          final inset = EdgeInsets.fromLTRB(
            rim + spine,
            rim + spine / 2,
            rim,
            rim + spine / 2,
          );
          content = DecoratedBox(
            decoration: const BoxDecoration(gradient: _CdCasePainter.acrylic),
            child: CustomPaint(
              foregroundPainter: _CdCasePainter(inset, radius, detail),
              child: Padding(
                padding: inset,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(side * 0.005),
                  child: child,
                ),
              ),
            ),
          );
        } else if (style == PlayerCoverStyle.framed) {
          final edge = side * blend(0.043, 0.055);
          final innerRadius = blend(3.8, side * 0.014);
          content = CustomPaint(
            painter: _MatPainter(radius, edge, innerRadius),
            child: Padding(
              padding: EdgeInsets.all(edge),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(innerRadius),
                child: content,
              ),
            ),
          );
        } else if (style == PlayerCoverStyle.vinyl) {
          final band = side * blend(0.105, 0.17);
          content = CustomPaint(
            painter: _VinylPainter(band, detail),
            child: Padding(
              padding: EdgeInsets.all(band),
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

/// 相纸上沿偏亮、下沿露出一线纸芯，三张使用同一裁切半径。
class _PhotoPrint extends StatelessWidget {
  const _PhotoPrint({
    required this.corners,
    required this.inner,
    required this.edge,
    required this.shadow,
    required this.child,
  });

  final BorderRadius corners;
  final BorderRadius inner;
  final double edge;
  final BoxShadow shadow;
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [CupertinoColors.white, Color(0xFFFBFAF6), Color(0xFFEDEBE6)],
      ),
      borderRadius: corners,
      border: Border.all(color: const Color(0x18000000), width: 0.55),
      boxShadow: [shadow],
    ),
    child: Padding(
      padding: EdgeInsets.all(edge),
      child: ClipRRect(borderRadius: inner, child: child),
    ),
  );
}

/// 暖白卡纸的内切斜面：光从左上来，内沿上方较暗、下方较亮。
class _MatPainter extends CustomPainter {
  const _MatPainter(this.radius, this.edge, this.innerRadius);

  final double radius;
  final double edge;
  final double innerRadius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final outer = RRect.fromRectAndRadius(bounds, Radius.circular(radius));
    final opening = RRect.fromRectAndRadius(
      bounds.deflate(edge),
      Radius.circular(innerRadius),
    );
    final bevel = edge * 0.15;
    const paper = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [CupertinoColors.white, Color(0xFFFBFAF7), Color(0xFFF1F0EC)],
    );
    const cut = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Color(0xFFC6C4BE),
        Color(0xFFE1DFD9),
        CupertinoColors.white,
        CupertinoColors.white,
      ],
      stops: [0, 0.46, 0.58, 1],
    );
    final paint = Paint()..shader = paper.createShader(bounds);
    canvas.drawRRect(outer, paint);
    canvas.drawRRect(
      opening.inflate(bevel),
      paint..shader = cut.createShader(bounds),
    );
    paint
      ..shader = null
      ..style = PaintingStyle.stroke
      ..strokeWidth = (edge * 0.08).clamp(0.45, 0.9)
      ..color = const Color(0x19000000);
    canvas.drawRRect(outer.deflate(paint.strokeWidth / 2), paint);
    canvas.drawRRect(
      opening.inflate(bevel),
      paint..color = const Color(0x10000000),
    );
  }

  @override
  bool shouldRepaint(_MatPainter old) =>
      radius != old.radius ||
      edge != old.edge ||
      innerRadius != old.innerRadius;
}

/// 刻纹盒脊、嵌片卡扣和透明盒盖。所有细节由内页的真实边界定位。
class _CdCasePainter extends CustomPainter {
  const _CdCasePainter(this.inset, this.radius, this.detail);

  static const acrylic = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color(0xDBE6EBED),
      Color(0xB5A3ACB1),
      Color(0xCFE7EAEB),
      Color(0xC48B949B),
    ],
    stops: [0, 0.38, 0.77, 1],
  );

  final EdgeInsets inset;
  final double radius;
  final double detail;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final side = size.shortestSide;
    final page = inset.deflateRect(bounds);
    final rim = inset.right;
    final spine = Rect.fromLTRB(
      rim * 0.42,
      rim * 0.52,
      page.left - rim * 0.36,
      size.height - rim * 0.52,
    );
    const ridgedPlastic = LinearGradient(
      colors: [
        Color(0xFF99A0A4),
        Color(0xFF33383C),
        Color(0xFF16191E),
        Color(0xFF44494E),
        Color(0xFF131619),
      ],
      stops: [0, 0.1, 0.42, 0.88, 1],
    );
    final paint = Paint()..shader = ridgedPlastic.createShader(spine);
    canvas.drawRect(spine, paint);
    final shell = RRect.fromRectAndRadius(bounds, Radius.circular(radius));
    paint
      ..shader = null
      ..style = PaintingStyle.stroke
      ..strokeWidth = rim * 0.32
      ..color = const Color(0x660D141A);
    canvas.drawRRect(shell.deflate(rim * 0.16), paint);
    canvas.drawRRect(
      shell.deflate(rim * 0.46),
      paint..color = const Color(0xBFFFFFFF),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(page, Radius.circular(side * 0.005)),
      paint
        ..strokeWidth = rim * 0.24
        ..color = const Color(0x60000000),
    );
    if (detail == 0) return;
    paint
      ..color = CupertinoColors.white.withValues(alpha: 0.26 * detail)
      ..strokeWidth = side * 0.0023;
    for (var i = 1; i <= 9; i++) {
      final x = spine.left + spine.width * i / 10;
      canvas.drawLine(Offset(x, spine.top), Offset(x, spine.bottom), paint);
    }
    // 盒盖上下各两处透明卡扣，只在内页边缘露出一小截。
    for (final x in [
      page.left + page.width * 0.18,
      page.right - page.width * 0.18,
    ]) {
      for (final y in [page.top, page.bottom]) {
        final tab = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(x, y),
            width: side * 0.086,
            height: rim * 1.1,
          ),
          Radius.circular(rim * 0.3),
        );
        canvas.drawRRect(
          tab,
          paint
            ..style = PaintingStyle.fill
            ..color = CupertinoColors.white.withValues(alpha: 0.23 * detail),
        );
        canvas.drawRRect(
          tab,
          paint
            ..style = PaintingStyle.stroke
            ..strokeWidth = rim * 0.12
            ..color = CupertinoColors.white.withValues(alpha: 0.64 * detail),
        );
      }
    }
    const reflection = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Color(0x05FFFFFF),
        Color(0x20FFFFFF),
        Color(0x03FFFFFF),
        Color(0x00FFFFFF),
        Color(0x0EFFFFFF),
      ],
      stops: [0, 0.26, 0.265, 0.71, 1],
    );
    canvas.drawRect(
      bounds,
      paint
        ..style = PaintingStyle.fill
        ..color = CupertinoColors.white.withValues(alpha: detail)
        ..shader = reflection.createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(_CdCasePainter old) =>
      inset != old.inset || radius != old.radius || detail != old.detail;
}

/// 静态反光与同心刻纹只画在唱片表面，不叠到专辑图片上。
class _VinylPainter extends CustomPainter {
  const _VinylPainter(this.band, this.detail);

  final double band;
  final double detail;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final center = bounds.center;
    final radius = size.shortestSide / 2;
    final label = radius - band;
    const black = Color(0xFF0E0F12);
    const graphite = Color(0xFF292A2F);
    const glint = Color(0xFF606269);
    // 两束对向的扇形反光，中间夹一线窄高光，盘面随播放保持静止。
    const sheen = SweepGradient(
      transform: GradientRotation(-1.72),
      colors: [
        black,
        graphite,
        glint,
        graphite,
        black,
        black,
        graphite,
        glint,
        graphite,
        black,
        black,
      ],
      stops: [0, 0.12, 0.16, 0.19, 0.32, 0.5, 0.62, 0.66, 0.69, 0.82, 1],
    );
    final paint = Paint()..shader = sheen.createShader(bounds);
    canvas.drawCircle(center, radius, paint);
    final line = (band * 0.02).clamp(0.5, 1.1).clamp(0.0, band / 3);
    paint
      ..shader = null
      ..style = PaintingStyle.stroke
      ..strokeWidth = line;
    canvas.drawCircle(
      center,
      radius - line,
      paint..color = const Color(0x54FFFFFF),
    );
    canvas.drawCircle(
      center,
      label + line,
      paint..color = const Color(0x94FFFFFF),
    );
    if (detail == 0) return;
    // 留出光滑的导入槽、退片区和曲间带。线条按盘宽分布，缩放时不会跳圈。
    for (var i = 0; i < 24; i++) {
      final r = label + band * (0.13 + i * 0.034);
      final gap = i == 6 || i == 15 || i == 20;
      paint
        ..strokeWidth = band * (gap ? 0.025 : 0.012)
        ..color = gap
            ? CupertinoColors.black.withValues(alpha: 0.48 * detail)
            : CupertinoColors.white.withValues(alpha: 0.14 * detail);
      canvas.drawCircle(center, r, paint);
    }
  }

  @override
  bool shouldRepaint(_VinylPainter old) =>
      band != old.band || detail != old.detail;
}
