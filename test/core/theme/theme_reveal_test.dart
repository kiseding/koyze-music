import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/performance/low_memory.dart';
import 'package:koyze/core/theme/theme_reveal.dart';

void main() {
  tearDown(() {
    LowMemory.active = false;
  });

  test('未挂载 ThemeRevealHost 时直接执行 apply 不报错', () async {
    var applied = false;
    await ThemeRevealController.instance.transition(
      apply: () => applied = true,
    );
    expect(applied, isTrue);
  });

  testWidgets('切换主题时从屏幕中心向外圆形扩散揭开新主题', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);

    const frameKey = ValueKey('reveal-frame');
    final isDark = ValueNotifier<bool>(false);
    addTearDown(isDark.dispose);

    await tester.pumpWidget(
      CupertinoApp(
        home: RepaintBoundary(
          key: frameKey,
          child: ThemeRevealHost(
            child: ValueListenableBuilder<bool>(
              valueListenable: isDark,
              builder: (context, dark, _) {
                final bg = dark
                    ? const Color(0xFF141820)
                    : const Color(0xFFF4F6FA);
                return ColoredBox(color: bg);
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    const screenCenter = Offset(200, 400);

    // 启动主题切换扩散动画（需在 runAsync 中等待 toImage GPU 回读完成）。
    await tester.runAsync(() async {
      await ThemeRevealController.instance.transition(
        apply: () => isDark.value = true,
      );
    });
    // 第一帧完成新主题整树重建并在帧末启动扩散时钟，随后推进动画。
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));

    expect(find.byKey(const ValueKey('theme-reveal-overlay')), findsOneWidget);

    Future<int> rgbaAt(Offset point) async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(frameKey),
      );
      final value = await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          return data.getUint32(
            4 * (point.dy.round() * image.width + point.dx.round()),
          );
        } finally {
          image.dispose();
        }
      });
      return value!;
    }

    // 动画中段：屏幕中心已切为新主题深色，屏幕四角仍为旧主题浅色。
    expect(await rgbaAt(screenCenter), 0x141820FF);
    expect(await rgbaAt(const Offset(10, 10)), 0xF4F6FAFF);
    expect(await rgbaAt(const Offset(390, 790)), 0xF4F6FAFF);

    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('theme-reveal-overlay')), findsNothing);
    expect(await rgbaAt(const Offset(10, 10)), 0x141820FF);

    // 连续第二次切回浅色：不能因 forward(from: 0) 触发 dismissed 而立刻清掉快照。
    await tester.runAsync(() async {
      await ThemeRevealController.instance.transition(
        apply: () => isDark.value = false,
      );
    });
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expect(find.byKey(const ValueKey('theme-reveal-overlay')), findsOneWidget);
    expect(await rgbaAt(screenCenter), 0xF4F6FAFF);
    expect(await rgbaAt(const Offset(10, 10)), 0x141820FF);
    expect(await rgbaAt(const Offset(390, 790)), 0x141820FF);

    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('theme-reveal-overlay')), findsNothing);
    expect(await rgbaAt(const Offset(10, 10)), 0xF4F6FAFF);
    expect(tester.takeException(), isNull);
  });

  testWidgets('减弱动态效果开启时跳过覆盖层并立即应用主题', (tester) async {
    final isDark = ValueNotifier<bool>(false);
    addTearDown(isDark.dispose);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: CupertinoApp(
          home: ThemeRevealHost(
            child: ValueListenableBuilder<bool>(
              valueListenable: isDark,
              builder: (context, dark, _) => ColoredBox(
                color: dark ? CupertinoColors.black : CupertinoColors.white,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    unawaited(
      ThemeRevealController.instance.transition(
        apply: () => isDark.value = true,
      ),
    );
    await tester.pump();

    expect(isDark.value, isTrue);
    expect(find.byKey(const ValueKey('theme-reveal-overlay')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('根图层已标脏（按钮点击同帧）仍能等待帧末完成抓图并播放扩散动画', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);

    final isDark = ValueNotifier<bool>(false);
    final tick = ValueNotifier<int>(0);
    addTearDown(isDark.dispose);
    addTearDown(tick.dispose);

    await tester.pumpWidget(
      CupertinoApp(
        home: ThemeRevealHost(
          child: ValueListenableBuilder<int>(
            valueListenable: tick,
            builder: (context, count, _) => ValueListenableBuilder<bool>(
              valueListenable: isDark,
              builder: (context, dark, _) => ColoredBox(
                color: dark ? CupertinoColors.black : CupertinoColors.white,
                child: Center(
                  child: CupertinoButton(
                    onPressed: () {
                      // 模拟按钮交互 / 弹窗关闭在同一帧标脏。
                      tick.value = count + 1;
                      unawaited(
                        ThemeRevealController.instance.transition(
                          apply: () => isDark.value = true,
                        ),
                      );
                    },
                    child: const Text('toggle'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('toggle'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    expect(isDark.value, isTrue);
    expect(find.byKey(const ValueKey('theme-reveal-overlay')), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('theme-reveal-overlay')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('apply 抛异常时立即清理旧主题快照，不会把旧画面卡死在屏幕上', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const CupertinoApp(
        home: ThemeRevealHost(child: ColoredBox(color: CupertinoColors.white)),
      ),
    );
    await tester.pump();

    Object? caught;
    await tester.runAsync(() async {
      try {
        await ThemeRevealController.instance.transition(
          apply: () => throw StateError('boom'),
        );
      } catch (error) {
        caught = error;
      }
    });
    await tester.pump();

    expect(caught, isA<StateError>());
    expect(find.byKey(const ValueKey('theme-reveal-overlay')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
