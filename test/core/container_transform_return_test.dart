import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/card_expand.dart';
import 'package:koyze/core/page_transition_style.dart';
import 'package:transition_lab/transition_lab.dart';

void main() {
  setUp(() {
    debugResetCardExpandOrigins();
    activePageTransitionStyle = PageTransitionStyle.anchorShrink;
  });
  tearDown(() {
    activePageTransitionStyle = PageTransitionStyle.defaultStyle;
    debugResetCardExpandOrigins();
  });

  const full = Rect.fromLTWH(0, 0, 800, 600);
  const base = ValueKey('underlying-page');
  const body = ValueKey('detail');
  final window = find.byKey(const ValueKey('card-reveal-window'));
  final page = find.byKey(const ValueKey('card-reveal-page'));

  for (final (label, source) in <(String, Rect?)>[
    ('偏心卡片', const Rect.fromLTWH(440, 380, 250, 130)),
    ('全宽设置行', const Rect.fromLTWH(0, 120, 800, 56)),
    ('无来源普通子页', null),
  ]) {
    testWidgets('$label：点按返回和左缘右滑在同一进度下绘制相同的窗口', (tester) async {
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        CupertinoApp(
          navigatorKey: nav,
          home: const ColoredBox(key: base, color: CupertinoColors.white),
        ),
      );
      final target = source ?? const Rect.fromLTWH(160, 120, 480, 360);
      Future<void> open() async {
        ui.Image? image;
        if (source != null) {
          final recorder = ui.PictureRecorder();
          Canvas(recorder).drawRect(Offset.zero & source.size, Paint());
          final picture = recorder.endRecording();
          image = picture.toImageSync(
            source.width.toInt(),
            source.height.toInt(),
          );
          picture.dispose();
        }
        final route = expandablePage(
          const ValueKey('same-return-path'),
          Center(
            key: body,
            child: CupertinoButton(
              onPressed: () => nav.currentState!.maybePop(),
              child: const Text('back'),
            ),
          ),
          expandRect: source,
          expandSnapshot: image,
        ).createRoute(nav.currentContext!);
        expect(route, isA<ContainerTransformRoute<Object?>>());
        unawaited(nav.currentState!.push(route));
        await tester.pumpAndSettle();
        expect(tester.getRect(window), full);
      }

      final times = [0.05, 0.12, 0.23, 0.38, 0.52, 0.70];
      final frames =
          <
            ({
              Rect rect,
              Rect content,
              Rect back,
              double opacity,
              BorderRadiusGeometry corners,
            })
          >[];
      await open();
      await tester.tap(find.text('back'));
      await tester.pump();
      var elapsed = Duration.zero;
      for (final time in times) {
        final next = const Duration(milliseconds: 380) * time;
        await tester.pump(next - elapsed);
        elapsed = next;
        final rect = tester.getRect(window);
        expect(
          rect,
          rectMoreOrLessEquals(
            Rect.lerp(full, target, Curves.easeOutCubic.transform(time))!,
          ),
        );
        frames.add((
          rect: rect,
          content: tester.getRect(find.byKey(body)),
          back: tester.getRect(find.byKey(base)),
          opacity: tester.widget<Opacity>(page).opacity,
          corners: tester.widget<ClipRRect>(window).borderRadius,
        ));
      }
      await tester.pumpAndSettle();
      await open();
      final gesture = await tester.startGesture(const Offset(1, 260));
      for (final frame in frames) {
        final fraction =
            (full.height - frame.rect.height) / (full.height - target.height);
        await gesture.moveTo(Offset(1 + fraction * full.width, 260));
        await tester.pump();
        expect(
          tester.getRect(window),
          rectMoreOrLessEquals(frame.rect, epsilon: 0.001),
        );
        expect(
          tester.getRect(find.byKey(body)),
          rectMoreOrLessEquals(frame.content, epsilon: 0.001),
        );
        expect(
          tester.getRect(find.byKey(base)),
          rectMoreOrLessEquals(frame.back, epsilon: 0.001),
        );
        expect(
          tester.widget<Opacity>(page).opacity,
          closeTo(frame.opacity, 0.0001),
        );
        final actualCorner = tester
            .widget<ClipRRect>(window)
            .borderRadius
            .resolve(TextDirection.ltr)
            .topLeft
            .x;
        final expectedCorner = frame.corners
            .resolve(TextDirection.ltr)
            .topLeft
            .x;
        expect(actualCorner, closeTo(expectedCorner, 0.001));
        expect(expectedCorner, inInclusiveRange(16.0, 45.0));
      }
      // 起手阶段大于源圆角，收尾阶段（time = 0.70）已收敛到源卡片自身圆角。
      expect(
        frames.first.corners.resolve(TextDirection.ltr).topLeft.x,
        greaterThan(16.0),
      );
      expect(frames.last.corners, BorderRadius.circular(16));
      await gesture.moveTo(const Offset(321, 260));
      await tester.pump();
      var held = tester.getRect(window);
      await gesture.up();
      await tester.pump();
      expect(tester.getRect(window), rectMoreOrLessEquals(held));
      for (var i = 0; i < 50 && window.evaluate().isNotEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 8));
        if (window.evaluate().isEmpty) break;
        final rect = tester.getRect(window);
        final t = (full.height - rect.height) / (full.height - target.height);
        expect(rect, rectMoreOrLessEquals(Rect.lerp(full, target, t)!));
        expect(rect.height, lessThanOrEqualTo(held.height + 0.001));
        held = rect;
      }
      expect(held, rectMoreOrLessEquals(target, epsilon: 1));
      expect(window, findsNothing);
      expect(nav.currentState!.canPop(), isFalse);
    });
  }

  testWidgets('PopScope 拦截时左缘右滑不移动窗口', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      CupertinoApp(navigatorKey: nav, home: const SizedBox()),
    );
    final route = expandablePage(
      const ValueKey('guarded'),
      const PopScope(canPop: false, child: SizedBox()),
    ).createRoute(nav.currentContext!);
    unawaited(nav.currentState!.push(route));
    await tester.pumpAndSettle();
    final gesture = await tester.startGesture(const Offset(1, 200));
    await gesture.moveBy(const Offset(400, 0));
    await tester.pump();
    expect(tester.getRect(window), full);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(route.isCurrent, isTrue);
    expect(tester.getRect(window), full);
  });
}
