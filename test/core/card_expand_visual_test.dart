import 'package:koyze/core/theme/app_theme.dart';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/card_expand.dart';
import 'package:koyze/core/page_transition_style.dart';
import 'package:koyze/core/theme/glass_config.dart';
import 'package:koyze/core/widgets/koyze_page_app_bar.dart';
import 'package:koyze/core/widgets/liquid_glass_filter.dart';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassButton;

/// 容器转场的几何、快照交接、玻璃采样和景深联动。
void main() {
  setUp(() => activePageTransitionStyle = PageTransitionStyle.anchorShrink);
  tearDown(() => activePageTransitionStyle = PageTransitionStyle.defaultStyle);

  final transitionWindow = find.byKey(const ValueKey('card-reveal-window'));

  List<Rect> transitionWindows() {
    final rects = <Rect>[];
    for (final element in transitionWindow.evaluate()) {
      final box = element.renderObject as RenderBox?;
      if (box == null || !box.hasSize) continue;
      rects.add(box.localToGlobal(Offset.zero) & box.size);
    }
    return rects;
  }

  Future<void> pushExpandable(
    WidgetTester tester, {
    required ValueKey<String> pageKey,
    Rect? sourceRect,
    bool fullWidthSwipe = false,
    Widget body = const ColoredBox(color: Color(0xFF2B7A3D)),
    Widget? backdrop,
    Key? captureKey,
    CupertinoThemeData? theme,
  }) async {
    final page = expandablePage(
      pageKey,
      body,
      expandRect: sourceRect,
      fullWidthSwipe: fullWidthSwipe,
    );
    await tester.pumpWidget(
      CupertinoApp(
        theme: theme,
        builder: captureKey == null
            ? null
            : (context, child) =>
                  RepaintBoundary(key: captureKey, child: child),
        home: Builder(
          builder: (context) => CupertinoPageScaffold(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (backdrop != null) backdrop,
                Center(
                  child: CupertinoButton(
                    onPressed: () =>
                        Navigator.of(context).push(page.createRoute(context)),
                    child: const Text('open'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
  }

  testWidgets('展开落稳后铺满四角，返回途中恢复卡片圆角', (tester) async {
    debugResetCardExpandOrigins();
    const captureKey = ValueKey('capture-expanded-corners');
    const pageColor = Color(0xFF2B7A3D);
    await pushExpandable(
      tester,
      pageKey: const ValueKey('fullscreen-corners-probe'),
      sourceRect: const Rect.fromLTWH(16, 300, 380, 150),
      body: const ColoredBox(color: pageColor),
      captureKey: captureKey,
    );
    // 首帧由 TransitionStart 停在起点等待目标页首次构建，随后正常展开。
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 120));
    final opening = tester.widget<ClipRRect>(transitionWindow);
    final openingCorner =
        opening.borderRadius.resolve(TextDirection.ltr).topLeft.x;
    expect(
      openingCorner,
      inExclusiveRange(16.0, kClosingCornerRadius),
      reason: '打开途中前景窗口圆角应平滑放大趋近屏幕圆角，而非缩成直角',
    );
    expect(opening.clipBehavior, Clip.antiAliasWithSaveLayer);
    await tester.pumpAndSettle();

    final screenSize = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(tester.getRect(transitionWindow), Offset.zero & screenSize);
    final clip = tester.widget<ClipRRect>(transitionWindow);
    expect(clip.borderRadius, BorderRadius.zero);
    expect(clip.clipBehavior, Clip.none);

    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(captureKey),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      try {
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        for (final point in [
          const Offset(1, 1),
          Offset(image.width - 2, 1),
          Offset(1, image.height - 2),
          Offset(image.width - 2, image.height - 2),
        ]) {
          final index = 4 * (point.dy.toInt() * image.width + point.dx.toInt());
          expect(
            data.getUint32(index),
            0x2B7A3DFF,
            reason: '全屏页面的 $point 必须由页面本身覆盖',
          );
        }
      } finally {
        image.dispose();
      }
    });

    tester.state<NavigatorState>(find.byType(Navigator).last).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final closing = tester.widget<ClipRRect>(transitionWindow);
    final corner = closing.borderRadius.resolve(TextDirection.ltr).topLeft.x;
    expect(corner, inExclusiveRange(16.0, kClosingCornerRadius));
    expect(closing.clipBehavior, Clip.antiAliasWithSaveLayer);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('卡片展开和收回时可见的底页同步缩放', (tester) async {
    debugResetCardExpandOrigins();
    const base = ValueKey('card-depth-base');
    await pushExpandable(
      tester,
      pageKey: const ValueKey('backdrop-probe'),
      sourceRect: const Rect.fromLTWH(16, 300, 380, 150),
      backdrop: const ColoredBox(key: base, color: CupertinoColors.white),
    );
    double width() => tester.getRect(find.byKey(base)).width;
    final full = width();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 80));
    final middle = width();
    expect(middle, lessThan(full));
    await tester.pumpAndSettle();
    final covered = width();
    expect(covered, lessThan(middle));
    final depthClip = tester.widget<ClipRRect>(
      find.byKey(const ValueKey('card-depth-window')),
    );
    expect(
      depthClip.borderRadius,
      BorderRadius.circular(kClosingCornerRadius / 0.94),
    );
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(width(), inExclusiveRange(covered, full));
    await tester.pumpAndSettle();
    expect(width(), full);
  });

  testWidgets('收拢时窗口中心对齐，内容保持原尺寸', (tester) async {
    debugResetCardExpandOrigins();
    await pushExpandable(
      tester,
      pageKey: const ValueKey('align-probe'),
      sourceRect: const Rect.fromLTWH(16, 300, 380, 150),
      body: const _TopMarkedBody(),
    );
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    final frame = tester.getRect(transitionWindow);
    final body = tester.getRect(find.byType(_TopMarkedBody));
    expect(frame.height, lessThan(body.height));
    expect(body.size, const Size(800, 600));
    expect(body.center, offsetMoreOrLessEquals(frame.center));
  });

  testWidgets('收拢页的玻璃不采样下层 Tab 栏', (tester) async {
    debugResetCardExpandOrigins();
    const captureKey = ValueKey('capture-closing-card');
    final barColor = ValueNotifier(CupertinoColors.systemRed);
    addTearDown(barColor.dispose);
    await pushExpandable(
      tester,
      pageKey: const ValueKey('glass-overlap-probe'),
      sourceRect: const Rect.fromLTWH(16, 180, 380, 150),
      captureKey: captureKey,
      backdrop: Align(
        alignment: Alignment.topCenter,
        child: ValueListenableBuilder(
          valueListenable: barColor,
          builder: (context, color, _) => SizedBox(
            width: double.infinity,
            height: 90,
            child: ColoredBox(
              key: const ValueKey('glass-tab-probe'),
              color: color,
            ),
          ),
        ),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ClipRect(
          child: BackdropFilter(
            // Sample across the closing window edge, like a glass filter.
            filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: const SizedBox(width: double.infinity, height: 90),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator).last).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 28));

    final window = transitionWindows().single;
    final overlap = Offset(300, window.top.ceilToDouble() + 3);
    // 下层同步缩小，采样点取自真实栏内、收拢窗口外。
    final bar = tester.getRect(find.byKey(const ValueKey('glass-tab-probe')));
    final outside = Offset(bar.right - 15, bar.center.dy);
    expect(window.contains(overlap), isTrue);
    expect(window.contains(outside), isFalse);
    expect(
      tester.getRect(find.byType(BackdropFilter)).contains(overlap),
      isTrue,
    );

    Future<(int, int)> pixels() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(captureKey),
      );
      final result = await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          int at(Offset p) =>
              data.getUint32(4 * (p.dy.toInt() * image.width + p.dx.toInt()));
          return (at(overlap), at(outside));
        } finally {
          image.dispose();
        }
      });
      return result!;
    }

    final red = await pixels();
    barColor.value = CupertinoColors.systemBlue;
    await tester.pump(); // Same animation timestamp, different Tab backdrop.
    final blue = await pixels();
    expect(red.$2, isNot(blue.$2), reason: '下层 Tab 栏仍正常绘制');
    expect(red.$1, blue.$1, reason: '收拢页的玻璃不能读到下层 Tab 栏');
    await tester.pumpAndSettle();
  });

  for (final (name, sourceRect, fullWidthSwipe, elapsed) in [
    ('普通子页', null, false, 30),
    ('整页右滑子页', null, true, 30),
    ('卡片子页', const Rect.fromLTWH(16, 210, 368, 420), false, 20),
  ]) {
    testWidgets('$name返回时玻璃下缘跟随标题栏和正文', (tester) async {
      await tester.runAsync(LiquidGlassShader.init);
      expect(LiquidGlassShader.available, isTrue);
      final oldLiquidGlass = GlassEffectConfig.liquidGlass;
      final oldBlur = GlassEffectConfig.surfaceBlur;
      final oldOpacity = GlassEffectConfig.surfaceOpacity;
      addTearDown(() {
        GlassEffectConfig.setLiquidGlass(oldLiquidGlass);
        GlassEffectConfig.setSurfaceBlur(oldBlur);
        GlassEffectConfig.setSurfaceOpacity(oldOpacity);
      });
      GlassEffectConfig.setLiquidGlass(true);
      GlassEffectConfig.setSurfaceBlur(GlassEffectConfig.defaultSurfaceBlur);
      GlassEffectConfig.setSurfaceOpacity(0);
      const dpr = 3.0;
      tester.view.devicePixelRatio = dpr;
      tester.view.physicalSize = const Size(400, 800) * dpr;
      tester.view.padding = const FakeViewPadding(top: 48 * dpr);
      addTearDown(tester.view.reset);
      debugResetCardExpandOrigins();
      const captureKey = ValueKey('return-title-frame');
      const titleKey = ValueKey('return-title');
      const bodyKey = ValueKey('return-body');
      const background = Color(0xFF202020);
      await pushExpandable(
        tester,
        pageKey: ValueKey(name),
        sourceRect: sourceRect,
        fullWidthSwipe: fullWidthSwipe,
        captureKey: captureKey,
        theme: AppTheme.darkTheme(),
        body: const CupertinoPageScaffold(
          backgroundColor: background,
          navigationBar: KoyzePageAppBar(key: titleKey, title: 'Detail'),
          child: SizedBox.expand(
            key: bodyKey,
            child: ColoredBox(color: background),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> expectAlignedEdge() async {
        final bar = tester.getRect(find.byKey(titleKey));
        final body = tester.getRect(find.byKey(bodyKey));
        expect(bar.topLeft, body.topLeft);
        expect(bar.width, closeTo(body.width, 0.01));
        final x = ((bar.left + 85) * dpr).floor();
        final edge = ((bar.bottom - 2) * dpr).floor();
        final below = ((bar.bottom + 10) * dpr).floor();
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(captureKey),
        );
        final colors = await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: dpr);
          try {
            final rgba = (await image.toByteData())!;
            int red(int y) => rgba.getUint8((y * image.width + x) * 4);
            return (red(edge), red(below));
          } finally {
            image.dispose();
          }
        });
        expect(
          colors!.$1,
          greaterThan(colors.$2 + 5),
          reason: '玻璃下缘应该画在标题栏底部，位置 $bar，取样 x=$x，颜色 $colors',
        );
      }

      await expectAlignedEdge();

      final gestureStart = Offset(fullWidthSwipe ? 140 : 4, 240);
      final cancelled = await tester.startGesture(gestureStart);
      await cancelled.moveBy(const Offset(30, 0));
      await cancelled.moveBy(const Offset(10, 0));
      await tester.pump();
      expect(tester.getRect(transitionWindow).height, lessThan(800));
      await expectAlignedEdge();
      await cancelled.cancel();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.byKey(bodyKey)), Offset.zero);
      await expectAlignedEdge();

      await tester.tap(find.byType(GlassButton).first);
      await tester.pump();
      await tester.pump(Duration(milliseconds: elapsed));
      expect(tester.getRect(transitionWindow).height, lessThan(800));
      await expectAlignedEdge();
      await tester.pumpAndSettle();
      expect(find.byKey(titleKey), findsNothing);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final committed = await tester.startGesture(gestureStart);
      await committed.moveBy(const Offset(30, 0));
      await committed.moveBy(const Offset(65, 0));
      await tester.pump();
      await committed.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(tester.getRect(transitionWindow).height, lessThan(800));
      await expectAlignedEdge();
      await tester.pumpAndSettle();
      expect(find.byKey(titleKey), findsNothing);
    }, skip: !ui.ImageFilter.isShaderFilterSupported);
  }

  testWidgets('收拢全程窗口宽度单调收缩，不反向增长', (tester) async {
    debugResetCardExpandOrigins();
    await pushExpandable(
      tester,
      pageKey: const ValueKey('monotonic-probe'),
      sourceRect: const Rect.fromLTWH(16, 300, 380, 150),
    );

    // 先跑完展开
    await tester.pumpAndSettle();
    final expandedWidth = transitionWindows().isEmpty
        ? null
        : transitionWindows().first.width;
    expect(expandedWidth, isNotNull);
    // 源卡片 380 宽，屏幕 800 宽：展开后窗口应该已经接近整屏。
    expect(expandedWidth!, greaterThan(700));

    final navigator = tester.state<NavigatorState>(find.byType(Navigator).last);
    navigator.pop();
    await tester.pump();

    final widths = <double>[];
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final windows = transitionWindows();
      if (windows.isEmpty) break;
      widths.add(windows.first.width);
    }

    expect(
      widths.length,
      greaterThanOrEqualTo(6),
      reason: '收拢应该有中间态，实际只采到 ${widths.length} 帧',
    );

    // 允许极小抖动（亚像素），但绝不允许"先缩小又长大"这种反向。
    //
    // 反向增长意味着两个进度源在打架（路由动画 vs 手势 dismiss 进度），
    // 画面会先缩再涨，然后突然收束——现场录屏里窗口宽度
    // 203→163（收缩）→201（回涨）→冻结 7 帧→归零 就是这个形态。
    var regressions = 0;
    var worst = 0.0;
    for (var i = 1; i < widths.length; i++) {
      final delta = widths[i] - widths[i - 1];
      if (delta > 2.0) {
        regressions++;
        if (delta > worst) worst = delta;
      }
    }
    expect(
      regressions,
      0,
      reason:
          '收拢过程出现 $regressions 次反向增长（最大 +${worst.toStringAsFixed(1)}px）。'
          '宽度序列：${widths.map((w) => w.toStringAsFixed(0)).join(" → ")}',
    );
  });

  testWidgets('收尾窗口贴合源卡片边缘，源页面接棒时无空帧且不重叠', (tester) async {
    debugResetCardExpandOrigins();
    const sourceRect = Rect.fromLTWH(16, 300, 380, 150);
    await pushExpandable(
      tester,
      pageKey: const ValueKey('handoff-probe'),
      sourceRect: sourceRect,
      body: const ColoredBox(color: Color(0xFFFF00FF)),
    );

    await tester.pumpAndSettle();

    final navigator = tester.state<NavigatorState>(find.byType(Navigator).last);
    navigator.pop();
    await tester.pump();

    var sawTransition = false;
    var sawHandoff = false;
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final windows = transitionWindows();
      if (windows.isNotEmpty) {
        sawTransition = true;
        final window = windows.first;
        if (window.width <= sourceRect.width + 1 &&
            window.height <= sourceRect.height + 1) {
          expect(window.left, closeTo(sourceRect.left, 1));
          expect(window.top, closeTo(sourceRect.top, 1));
          expect(window.right, closeTo(sourceRect.right, 1));
          expect(window.bottom, closeTo(sourceRect.bottom, 1));
        }
      } else if (sawTransition) {
        sawHandoff = true;
        expect(find.byType(ColoredBox), findsWidgets);
        expect(
          cardExpandSourceHidden.value,
          isFalse,
          reason: 'morph 层退场时源卡片必须已恢复，不能再额外等待一帧',
        );
        expect(
          find.text('open'),
          findsOneWidget,
          reason: 'morph 层退出时下层源页面应仍然挂载并立即接管',
        );
        break;
      }
    }

    expect(sawTransition, isTrue, reason: '收拢阶段应保留 morph 窗口');
    expect(sawHandoff, isTrue, reason: '窗口退场后源页面应立即可见并接棒');
    expect(tester.takeException(), isNull);
  });

  testWidgets('收拢采用 ContainerTransformRoute 的 easeOutCubic，窗口与底页同步', (
    tester,
  ) async {
    debugResetCardExpandOrigins();
    const source = Rect.fromLTWH(16, 300, 380, 150);
    const base = ValueKey('curve-base');
    await pushExpandable(
      tester,
      pageKey: const ValueKey('rhythm-probe'),
      sourceRect: source,
      backdrop: const SizedBox.expand(key: base),
    );
    await tester.pumpAndSettle();
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    for (var i = 1; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 19));
      final t = Curves.easeOutCubic.transform(i / 20);
      final expected = Rect.lerp(
        const Rect.fromLTWH(0, 0, 800, 600),
        source,
        t,
      )!;
      expect(tester.getRect(transitionWindow), rectMoreOrLessEquals(expected));
      expect(
        tester.getRect(find.byKey(base)).width,
        closeTo(800 * (0.94 + 0.06 * t), 0.001),
      );
    }
    await tester.pumpAndSettle();
  });

  testWidgets('底页顶栏毛玻璃在缩放圆角外不漏出顶部灰色直角', (tester) async {
    debugResetCardExpandOrigins();
    const captureKey = ValueKey('underlay-corner-capture');
    const baseKey = ValueKey('underlay-corner-base');
    await pushExpandable(
      tester,
      pageKey: const ValueKey('underlay-corner-probe'),
      sourceRect: const Rect.fromLTWH(16, 300, 380, 150),
      captureKey: captureKey,
      backdrop: ColoredBox(
        key: baseKey,
        color: CupertinoColors.white,
        child: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: double.infinity,
            height: 80,
            child: ClipRect(
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: ColoredBox(
                  color: CupertinoColors.white.withValues(alpha: 0.72),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 退场中前景页缩至中部，底页顶部两角完整露在黑色背景前。
    tester.state<NavigatorState>(find.byType(Navigator).last).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));

    final depthClip = tester.widget<ClipRRect>(
      find.byKey(const ValueKey('card-depth-window')),
    );
    expect(depthClip.clipBehavior, Clip.antiAliasWithSaveLayer);

    final underlay = tester.getRect(find.byKey(baseKey));
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(captureKey),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      try {
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        int rgbaAt(double x, double y) =>
            data.getUint32(4 * (y.round() * image.width + x.round()));
        // 缩放后底页包围盒左上/右上角（圆角弧外侧）RGB 必须为纯黑且与底部圆角外侧一致，
        // 不能有顶栏毛玻璃的灰色直角溢出。
        final topLeft = rgbaAt(underlay.left + 2, underlay.top + 2);
        final topRight = rgbaAt(underlay.right - 3, underlay.top + 2);
        final bottomLeft = rgbaAt(underlay.left + 2, underlay.bottom - 3);
        final bottomRight = rgbaAt(underlay.right - 3, underlay.bottom - 3);
        expect(
          topLeft >> 8,
          0,
          reason: '底页左上角圆角外不应漏出顶栏模糊直角',
        );
        expect(
          topRight >> 8,
          0,
          reason: '底页右上角圆角外不应漏出顶栏模糊直角',
        );
        expect(topLeft, bottomLeft);
        expect(topRight, bottomRight);
      } finally {
        image.dispose();
      }
    });

    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}

/// 顶部有一块明显标记的内容，用来观察顶栏有没有被裁掉。
class _TopMarkedBody extends StatelessWidget {
  const _TopMarkedBody();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(height: 56, color: const Color(0xFFFF00FF)),
        const Expanded(child: ColoredBox(color: Color(0xFF101820))),
      ],
    );
  }
}
