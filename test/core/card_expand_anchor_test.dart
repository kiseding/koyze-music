import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/card_expand.dart';
import 'package:koyze/core/page_transition_style.dart';

class _DelayedBoundary extends RepaintBoundary {
  const _DelayedBoundary({
    required super.key,
    required this.image,
    required super.child,
  });
  final Future<ui.Image> image;
  @override
  RenderRepaintBoundary createRenderObject(BuildContext context) =>
      _DelayedRenderBoundary(image);
}

class _DelayedRenderBoundary extends RenderRepaintBoundary {
  _DelayedRenderBoundary(this.image);
  final Future<ui.Image> image;
  @override
  Future<ui.Image> toImage({double pixelRatio = 1}) => image;
}

void main() {
  final window = find.byKey(const ValueKey('card-reveal-window'));
  final page = find.byKey(const ValueKey('card-reveal-page'));
  const initial = Rect.fromLTWH(30, 60, 220, 90);
  const corners = BorderRadius.only(
    topLeft: Radius.circular(8),
    bottomRight: Radius.circular(23),
  );
  late GlobalKey anchor;
  late GlobalKey<NavigatorState> nav;
  late ValueNotifier<Rect?> position;
  late PageTransitionStyle saved;
  late Duration duration;
  setUp(() {
    saved = activePageTransitionStyle;
    activePageTransitionStyle = PageTransitionStyle.anchorShrink;
    debugResetCardExpandOrigins();
    anchor = GlobalKey();
    nav = GlobalKey<NavigatorState>();
    position = ValueNotifier(initial);
  });
  tearDown(() {
    activePageTransitionStyle = saved;
    position.dispose();
    debugResetCardExpandOrigins();
  });

  Future<void> mount(
    WidgetTester tester, {
    double scale = 1,
    Future<ui.Image>? delayed,
  }) async {
    const tile = ColoredBox(color: Color(0xff00ee00));
    await tester.pumpWidget(
      CupertinoApp(
        navigatorKey: nav,
        home: ValueListenableBuilder<Rect?>(
          valueListenable: position,
          builder: (_, rect, child) => Stack(
            fit: StackFit.expand,
            children: [
              if (rect != null) Positioned.fromRect(rect: rect, child: child!),
            ],
          ),
          child: CardExpandSourceVisibility(
            sourceKey: anchor,
            borderRadius: corners,
            child: Transform.scale(
              scale: scale,
              child: delayed == null
                  ? RepaintBoundary(key: anchor, child: tile)
                  : _DelayedBoundary(key: anchor, image: delayed, child: tile),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
    final route = expandablePage(
      const ValueKey('anchor-test'),
      const ColoredBox(color: Color(0xffbb0000)),
    ).createRoute(nav.currentContext!);
    duration = route.reverseTransitionDuration;
    unawaited(nav.currentState!.push(route));
    await tester.pumpAndSettle();
    expect(window, findsOneWidget);
  }

  double sourceOpacity(WidgetTester tester) => tester
      .widget<Opacity>(
        find.descendant(
          of: find.byType(CardExpandSourceVisibility),
          matching: find.byType(Opacity),
        ),
      )
      .opacity;

  testWidgets('capture uses layout size and center during a press', (
    tester,
  ) async {
    await mount(tester, scale: 0.96);
    captureCardExpandRect(anchor.currentContext!);
    expect(consumeCardExpandRect(), rectMoreOrLessEquals(initial));
  });

  testWidgets(
    'a moved and resized source controls the return and its corner radii without a bitmap',
    (tester) async {
      await mount(tester);
      captureCardExpandRect(anchor.currentContext!);
      await open(tester);
      final full = tester.getRect(window);
      const moved = Rect.fromLTWH(108, 367, 360, 72);
      position.value = moved;
      await tester.pump();
      nav.currentState!.pop();
      await tester.pump();
      await tester.pump(duration * 0.75);
      expect(
        tester.getRect(window),
        rectMoreOrLessEquals(
          Rect.lerp(full, moved, Curves.easeOutCubic.transform(0.75))!,
        ),
      );
      final radius = tester
          .widget<ClipRRect>(window)
          .borderRadius
          .resolve(TextDirection.ltr);
      // 收尾阶段（p <= 0.25）已完全贴合源卡片圆角，不再用大圆角裁剪卡片边角。
      expect(radius, corners);
      // 收尾阶段不在透明源快照底下铺额外的页面底色块，避免盖住设置分组卡片原本颜色。
      final directColoredBacking = find.descendant(
        of: window,
        matching: find.byWidgetPredicate(
          (w) =>
              w is ColoredBox &&
              w.color == const Color(0xFFF2F2F7),
        ),
      );
      expect(
        tester.widgetList<ColoredBox>(directColoredBacking).length,
        1,
        reason: '窗口内仅详情页自身保留页面底色并随 pageOpacity 淡出，不能再叠一层实心底色盖住原卡片颜色',
      );
      expect(sourceOpacity(tester), 0);
      expect(tester.widget<Opacity>(page).opacity, 1);
      // A ticker may render the exact endpoint before reporting dismissed.
      // Check both frames; neither a gap nor two painted layers is allowed.
      await tester.pump(duration * 0.25);
      expect(sourceOpacity(tester), window.evaluate().isEmpty ? 1 : 0);
      if (window.evaluate().isNotEmpty) {
        expect(tester.getRect(window), rectMoreOrLessEquals(moved));
        expect(tester.widget<Opacity>(page).opacity, 1);
        expect(tester.widget<ClipRRect>(window).borderRadius, corners);
      }
      await tester.pump(const Duration(milliseconds: 1));
      expect(window, findsNothing);
      expect(sourceOpacity(tester), 1);
    },
  );

  for (final removed in [true, false]) {
    testWidgets(
      'center fallback when source is ${removed ? "unmounted" : "off screen"}',
      (tester) async {
        await mount(tester);
        captureCardExpandRect(anchor.currentContext!);
        await open(tester);
        final full = tester.getRect(window);
        position.value = removed ? null : initial.shift(Offset(0, full.height));
        await tester.pump();
        nav.currentState!.pop();
        await tester.pump();
        await tester.pump(duration * 0.5);
        final rect = tester.getRect(window);
        expect(rect.center, offsetMoreOrLessEquals(full.center));
        expect(rect.width, inExclusiveRange(full.width * 0.6, full.width));
        expect(cardExpandSourceHidden.value, isFalse);
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets(
    'drag follows the current source vertically and cancel restores it',
    (tester) async {
      await mount(tester);
      captureCardExpandRect(anchor.currentContext!);
      await open(tester);
      final full = tester.getRect(window);
      position.value = initial.shift(const Offset(0, 280));
      await tester.pump();
      final gesture = await tester.startGesture(const Offset(2, 280));
      await gesture.moveBy(const Offset(44, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();
      final held = tester.getRect(window);
      final snapshot = find.descendant(
        of: window,
        matching: find.byType(SnapshotWidget),
      );
      expect(
        tester.widget<SnapshotWidget>(snapshot).controller.allowSnapshotting,
        isTrue,
      );
      final heldCorner = tester
          .widget<ClipRRect>(window)
          .borderRadius
          .resolve(TextDirection.ltr)
          .topLeft
          .x;
      expect(heldCorner, inExclusiveRange(corners.topLeft.x, 45.0));
      expect(held.left, greaterThan(0));
      final t = 104 / full.width;
      expect(held, rectMoreOrLessEquals(Rect.lerp(full, position.value, t)!));
      expect(sourceOpacity(tester), 0);
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(tester.getRect(window), full);
      expect(
        tester.widget<SnapshotWidget>(snapshot).controller.allowSnapshotting,
        isFalse,
      );
      expect(sourceOpacity(tester), 1);
    },
  );

  testWidgets('committed swipe hands off exactly once to the relocated row', (
    tester,
  ) async {
    await mount(tester);
    captureCardExpandRect(anchor.currentContext!);
    await open(tester);
    const moved = Rect.fromLTWH(45, 355, 307, 74);
    position.value = moved;
    await tester.pump();
    final gesture = await tester.startGesture(const Offset(2, 250));
    await gesture.moveBy(const Offset(50, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(290, 0));
    await tester.pump();
    var previous = tester.getRect(window);
    await gesture.up();
    await tester.pump();
    expect(tester.getRect(window), rectMoreOrLessEquals(previous));
    for (var i = 0; i < 90; i++) {
      await tester.pump(const Duration(milliseconds: 5));
      if (window.evaluate().isEmpty) break;
      expect(sourceOpacity(tester), 0);
      final rect = tester.getRect(window);
      expect(rect.left, greaterThanOrEqualTo(previous.left - 0.01));
      expect(rect.left, lessThanOrEqualTo(moved.left + 0.01));
      expect(rect.height, lessThanOrEqualTo(previous.height + 0.01));
      previous = rect;
    }
    expect(previous.left, closeTo(moved.left, 15));
    expect(previous.height, closeTo(moved.height, 25));
    expect(window, findsNothing);
    expect(sourceOpacity(tester), 1);
    expect(nav.currentState!.canPop(), isFalse);
  });

  for (final timing in ['before', 'during', 'before resize']) {
    final lateImage = timing == 'during';
    final resized = timing == 'before resize';
    final useBitmap = !lateImage && !resized;
    testWidgets(
      'bitmap received $timing: only a ready, matching image takes over',
      (tester) async {
        final pending = Completer<ui.Image>();
        await mount(tester, delayed: pending.future);
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawRect(Offset.zero & initial.size, Paint());
        final picture = recorder.endRecording();
        final image = picture.toImageSync(220, 90);
        picture.dispose();
        final capture = captureCardExpandOrigin(anchor.currentContext!);
        await open(tester);
        if (!lateImage) {
          pending.complete(image);
          await capture;
        }
        if (resized) {
          position.value = const Rect.fromLTWH(60, 182, 405, 60);
          await tester.pump();
        }
        nav.currentState!.pop();
        await tester.pump();
        await tester.pump(duration * 0.25);
        expect(sourceOpacity(tester), 0);
        if (lateImage) {
          pending.complete(image);
          await capture;
        }
        await tester.pump(duration * 0.6);
        expect(sourceOpacity(tester), 0);
        expect(
          find.descendant(of: window, matching: find.byType(RawImage)),
          useBitmap ? findsOneWidget : findsNothing,
        );
        expect(
          tester.widget<Opacity>(page).opacity,
          useBitmap ? lessThan(0.1) : equals(1),
        );
        await tester.pumpAndSettle();
        expect(sourceOpacity(tester), 1);
        expect(cardExpandSourceHidden.value, isFalse);
      },
    );
  }
}
