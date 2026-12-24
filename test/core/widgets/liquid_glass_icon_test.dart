import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/liquid_glass_icon.dart';

void main() {
  test('图标玻璃路径四种形态几何有效且包围在盒内', () {
    const box = Size(64, 64);
    for (final kind in LiquidGlassIconKind.values) {
      final path = buildLiquidGlassIconPath(box, kind, 18);
      final bounds = path.getBounds();
      expect(bounds.isEmpty, isFalse, reason: '$kind 路径不能为空');
      expect(
        bounds.left >= 0 &&
            bounds.right <= 64 &&
            bounds.top >= 0 &&
            bounds.bottom <= 64,
        isTrue,
        reason: '$kind 路径必须落在按钮盒内：$bounds',
      );
      expect(bounds.center.dy, closeTo(32, 1.5), reason: '$kind 图标视觉中心应垂直居中');
      expect(bounds.center.dx, closeTo(32, 6));
    }

    // 暂停图标由两条独立竖条组成：正中缝隙不应被路径覆盖。
    final pause = buildLiquidGlassIconPath(box, LiquidGlassIconKind.pause, 18);
    expect(
      pause.contains(const Offset(32.0, 32.0)),
      isFalse,
      reason: '暂停键中央必须有缝隙',
    );
    expect(pause.contains(const Offset(25.0, 32.0)), isTrue);
    expect(pause.contains(const Offset(39.0, 32.0)), isTrue);
  });

  group('liquid_glass_icon.frag 像素验证（玻璃在图标本身而非背景）', () {
    const size = 120;
    const rect = Rect.fromLTWH(0, 0, 120.0, 120.0);

    Future<ui.Image> rasterize(Paint paint) async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawRect(rect, paint);
      final picture = recorder.endRecording();
      try {
        return await picture.toImage(size, size);
      } finally {
        picture.dispose();
      }
    }

    test('uniform 数量与顺序和 Dart 端一致', () async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass_icon.frag',
      );
      final shader = program.fragmentShader();
      addTearDown(shader.dispose);
      for (var i = 0; i < 19; i++) {
        expect(
          () => shader.setFloat(i, 1),
          returnsNormally,
          reason: 'uniform $i',
        );
      }
      expect(() => shader.setFloat(19, 1), throwsRangeError);
    });

    Future<ByteData> renderIcon(double iconType, ui.Image background) async {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/liquid_glass_icon.frag',
      );
      final shader = program.fragmentShader();
      try {
        final uniforms = <double>[
          size.toDouble(), size.toDouble(), // uSize
          size.toDouble(), size.toDouble(), // uBoxSize
          1, // uDpr
          iconType, // uIconType
          36, // uGlyphRadius
          6, // uThickness
          1, // uRefraction
          7, // uDispersion
          1, // uGlare
          0.22, // uTintStrength
          1, // uOpacity
          0, 0, // uOrigin
          1, 1, 1, // uTintColor
          0, // uDark
        ];
        for (var i = 0; i < uniforms.length; i++) {
          shader.setFloat(i, uniforms[i]);
        }
        shader.setImageSampler(0, background);
        final image = await rasterize(Paint()..shader = shader);
        try {
          return (await image.toByteData())!;
        } finally {
          image.dispose();
        }
      } finally {
        shader.dispose();
      }
    }

    test('播放三角内被玻璃提亮、四角保持纯背景（无圆形玻璃底）', () async {
      final background = await rasterize(
        Paint()..color = const Color(0xFF3C3C3C),
      );
      addTearDown(background.dispose);

      final pixels = await renderIcon(0, background);
      int red(int x, int y) => pixels.getUint8((y * size + x) * 4);

      for (final (x, y) in [(6, 6), (113, 6), (6, 113), (113, 113)]) {
        expect(red(x, y), closeTo(0x3C, 4), reason: '角点 ($x,$y) 必须是未改动的背景');
      }
      expect(red(54, 60), greaterThan(0x3C + 30), reason: '播放三角内部应有玻璃提亮与染色');
    });

    test('暂停双竖条是玻璃体，中央缝隙透出原背景', () async {
      final background = await rasterize(
        Paint()..color = const Color(0xFF3C3C3C),
      );
      addTearDown(background.dispose);

      final pixels = await renderIcon(1, background);
      int red(int x, int y) => pixels.getUint8((y * size + x) * 4);

      expect(red(45, 60), greaterThan(0x3C + 30), reason: '左竖条内部是玻璃');
      expect(red(75, 60), greaterThan(0x3C + 30), reason: '右竖条内部是玻璃');
      expect(red(60, 60), closeTo(0x3C, 7), reason: '双竖条之间缝隙必须透出原背景');
      expect(red(60, 20), closeTo(0x3C, 4), reason: '双竖条上方也是纯背景，没有圆底');
    });

    test('上一首与下一首轮廓互为左右镜像', () async {
      final background = await rasterize(
        Paint()..color = const Color(0xFF3C3C3C),
      );
      addTearDown(background.dispose);

      final next = await renderIcon(2, background);
      final prev = await renderIcon(3, background);
      int red(ByteData d, int x, int y) => d.getUint8((y * size + x) * 4);

      // 下一首：左侧三角体与右侧竖条亮，切缝暗。
      expect(red(next, 40, 60), greaterThan(0x3C + 25));
      expect(red(next, 82, 60), greaterThan(0x3C + 25));
      // 上一首：右侧三角体与左侧竖条亮。
      expect(red(prev, 80, 60), greaterThan(0x3C + 25));
      expect(red(prev, 38, 60), greaterThan(0x3C + 25));
      // 四角均无背景圆托。
      expect(red(next, 6, 6), closeTo(0x3C, 4));
      expect(red(prev, 6, 6), closeTo(0x3C, 4));
    });
  });
}
