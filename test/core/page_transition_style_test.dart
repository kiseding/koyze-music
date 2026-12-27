import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koyze/core/card_expand.dart';
import 'package:koyze/core/motion/transition_snapshot.dart';
import 'package:koyze/core/page_transition_style.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/features/settings/domain/settings_reset.dart';
import 'package:koyze/features/settings/presentation/settings_notifiers.dart';
import 'package:transition_lab/transition_lab.dart';

double _ratio(Rect r) => r.width / r.height;

void main() {
  const fullRect = Rect.fromLTWH(0, 0, 400, 800);
  const miniBar = Rect.fromLTWH(10, 720, 380, 64);

  tearDown(() {
    activePageTransitionStyle = PageTransitionStyle.defaultStyle;
    activeLyricTransitionStyle = LyricTransitionStyle.proportionalScale;
  });

  test('四种导航预设，旧值和未知值回退到经典平推', () {
    expect(PageTransitionStyle.values, [
      PageTransitionStyle.slidePush,
      PageTransitionStyle.anchorShrink,
      PageTransitionStyle.cardStack,
      PageTransitionStyle.island,
    ]);
    for (final style in PageTransitionStyle.values) {
      expect(PageTransitionStyle.fromStorage(style.name), style);
    }
    for (final raw in [
      null,
      'bogus',
      'sheetDrop',
      'fadeThrough',
      'proportionalScale',
    ]) {
      expect(
        PageTransitionStyle.fromStorage(raw),
        PageTransitionStyle.slidePush,
      );
    }
  });

  group('歌词页保留原有几何', () {
    test('anchorShrink 收进底部迷你栏胶囊', () {
      final end = lyricCollapseWindowFrame(
        style: LyricTransitionStyle.anchorShrink,
        fullRect: fullRect,
        collapseTarget: miniBar,
        progress: 0,
      );
      expect(end.rect.left, closeTo(miniBar.left, 0.01));
      expect(end.rect.top, closeTo(miniBar.top, 0.01));
      expect(end.rect.width, closeTo(miniBar.width, 0.01));
      expect(end.rect.height, closeTo(miniBar.height, 0.01));
    });

    test('proportionalScale 歌词收拢到 0.56 比例窗口', () {
      final end = lyricCollapseWindowFrame(
        style: LyricTransitionStyle.proportionalScale,
        fullRect: fullRect,
        collapseTarget: miniBar,
        progress: 0,
      );
      expect(end.rect.width, closeTo(fullRect.width * 0.56, 0.01));
      expect(end.rect.height, closeTo(fullRect.height * 0.56, 0.01));
      expect(_ratio(end.rect), closeTo(_ratio(fullRect), 0.001));
    });

    test('slidePush 歌词页向右滑出屏幕外', () {
      final end = lyricCollapseWindowFrame(
        style: LyricTransitionStyle.slidePush,
        fullRect: fullRect,
        collapseTarget: miniBar,
        progress: 0,
      );
      expect(end.rect.left, closeTo(fullRect.width, 0.5));
      expect(end.rect.size, fullRect.size);
      expect(end.reveal, 1.0);
      expect(end.radius, 0.0);
    });
  });

  test('PageTransitionStyleNotifier 默认经典平推，持久化并同步全局开关', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    expect(kResettablePreferenceKeys, contains('page_transition_style'));

    final notifier = PageTransitionStyleNotifier(storage: () async => storage);
    await Future<void>.delayed(Duration.zero);
    expect(notifier.value, PageTransitionStyle.slidePush);
    expect(activePageTransitionStyle, PageTransitionStyle.slidePush);

    await notifier.setStyle(PageTransitionStyle.anchorShrink);
    expect(storage.getString('page_transition_style'), 'anchorShrink');
    expect(activePageTransitionStyle, PageTransitionStyle.anchorShrink);

    final reloaded = PageTransitionStyleNotifier(storage: () async => storage);
    await Future<void>.delayed(Duration.zero);
    expect(reloaded.value, PageTransitionStyle.anchorShrink);
    expect(activeLyricTransitionStyle, LyricTransitionStyle.proportionalScale);
    expect(activePageTransitionStyle, PageTransitionStyle.anchorShrink);
  });

  for (final style in [
    PageTransitionStyle.cardStack,
    PageTransitionStyle.island,
  ]) {
    testWidgets('$style 固定前景布局并裁剪 45px 圆角', (tester) async {
      activePageTransitionStyle = style;
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        CupertinoApp(
          navigatorKey: nav,
          home: const ColoredBox(color: CupertinoColors.white),
        ),
      );
      final page = expandablePage(
        ValueKey('geometry-${style.name}'),
        const SizedBox.expand(
          child: ColoredBox(
            key: ValueKey('fixed-route-layout'),
            color: Color(0xff113355),
          ),
        ),
      );
      unawaited(nav.currentState!.push(page.createRoute(nav.currentContext!)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final full = tester.view.physicalSize / tester.view.devicePixelRatio;
      if (style == PageTransitionStyle.cardStack) {
        expect(
          tester.getSize(find.byKey(const ValueKey('card-stack-page-window'))),
          full,
        );
        expect(
          tester.getSize(find.byKey(const ValueKey('fixed-route-layout'))),
          full,
        );
        final clip = tester.widget<ClipRRect>(
          find.byKey(const ValueKey('card-stack-page-window')),
        );
        expect(
          clip.borderRadius.resolve(TextDirection.ltr).topLeft.x,
          greaterThan(kClosingCornerRadius * 0.8),
        );
      } else {
        expect(
          find.byKey(const ValueKey('fixed-route-layout')),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byKey(const ValueKey('fixed-route-layout'))),
          full,
        );
        final clip = tester.widget<ClipPath>(
          find.byKey(const ValueKey('island-page-window')),
        );
        expect(clip.clipper, isA<CustomClipper<Path>>());
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('$style 使用 transition_lab 路由并可完成进出场', (tester) async {
      activePageTransitionStyle = style;
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        CupertinoApp(
          navigatorKey: nav,
          home: const ColoredBox(color: CupertinoColors.white),
        ),
      );
      final page = expandablePage(
        ValueKey('route-${style.name}'),
        const ColoredBox(
          key: ValueKey('transition-route-body'),
          color: CupertinoColors.black,
        ),
      );
      final route = page.createRoute(nav.currentContext!);
      expect(
        route,
        style == PageTransitionStyle.cardStack
            ? isA<CardStackRoute<Object?>>()
            : isA<IslandPageRoute<Object?>>(),
      );
      unawaited(nav.currentState!.push(route));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('transition-route-body')),
        findsOneWidget,
      );
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(nav.currentState!.canPop(), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$style 的左缘右滑沿统一关闭路径提交和取消', (tester) async {
      activePageTransitionStyle = style;
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        CupertinoApp(
          navigatorKey: nav,
          home: const ColoredBox(color: CupertinoColors.white),
        ),
      );
      final page = expandablePage(
        ValueKey('gesture-${style.name}'),
        const ColoredBox(color: CupertinoColors.black),
      );
      unawaited(nav.currentState!.push(page.createRoute(nav.currentContext!)));
      await tester.pumpAndSettle();

      final cancel = await tester.startGesture(const Offset(2, 300));
      await cancel.moveBy(const Offset(80, 0));
      await tester.pump();
      await cancel.cancel();
      await tester.pumpAndSettle();
      expect(nav.currentState!.canPop(), isTrue);

      final commit = await tester.startGesture(const Offset(2, 300));
      await commit.moveBy(const Offset(260, 0));
      await tester.pump();
      await commit.up();
      await tester.pumpAndSettle();
      expect(nav.currentState!.canPop(), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$style 左缘右滑返回时背景层平滑放大并变亮，不反向缩放或压暗', (
      tester,
    ) async {
      activePageTransitionStyle = style;
      final nav = GlobalKey<NavigatorState>();
      const base = ValueKey('underlay-base');
      await tester.pumpWidget(
        CupertinoApp(
          navigatorKey: nav,
          home: const ColoredBox(key: base, color: CupertinoColors.white),
        ),
      );
      final full = tester.getRect(find.byKey(base));

      double underlayDimAlpha() {
        final boxes = tester.widgetList<DecoratedBox>(
          find.ancestor(
            of: find.byKey(base),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  w.position == DecorationPosition.foreground &&
                  w.decoration is BoxDecoration,
            ),
          ),
        );
        if (boxes.isEmpty) return 0;
        return (boxes.first.decoration as BoxDecoration).color?.a ?? 0;
      }

      double underlayScreenRadius() {
        final clip = tester.widget<ClipRRect>(
          find
              .ancestor(of: find.byKey(base), matching: find.byType(ClipRRect))
              .first,
        );
        final scale = tester.getRect(find.byKey(base)).width / full.width;
        return clip.borderRadius.resolve(TextDirection.ltr).topLeft.x * scale;
      }

      final page = expandablePage(
        ValueKey('underlay-${style.name}'),
        const ColoredBox(color: CupertinoColors.black),
      );
      unawaited(nav.currentState!.push(page.createRoute(nav.currentContext!)));
      await tester.pumpAndSettle();

      final coveredWidth = tester.getRect(find.byKey(base)).width;
      final coveredAlpha = underlayDimAlpha();
      final coveredRadius = underlayScreenRadius();
      expect(coveredWidth, closeTo(full.width * 0.94, 0.5));
      expect(coveredAlpha, closeTo(0x1A / 255, 0.01));
      expect(coveredRadius, closeTo(kClosingCornerRadius, 0.05));

      // 起手小幅右滑：背景层从 0.94/全暗/满圆角 连续起步恢复，不能瞬间跳回满屏直角。
      final gesture = await tester.startGesture(const Offset(2, 300));
      await gesture.moveBy(Offset(full.width * 0.08, 0));
      await tester.pump();
      final widthAtStart = tester.getRect(find.byKey(base)).width;
      final alphaAtStart = underlayDimAlpha();
      final radiusAtStart = underlayScreenRadius();
      expect(widthAtStart, greaterThan(coveredWidth));
      expect(widthAtStart, lessThan(full.width * 0.96));
      expect(alphaAtStart, lessThan(coveredAlpha));
      expect(alphaAtStart, greaterThan(coveredAlpha * 0.75));
      expect(radiusAtStart, lessThan(coveredRadius));
      expect(radiusAtStart, greaterThan(coveredRadius * 0.75));

      // 继续右滑关闭：背景层单调放大、单调变亮，视觉圆角同步平滑归零避免末帧突跳直角。
      await gesture.moveBy(Offset(full.width * 0.30, 0));
      await tester.pump();
      final widthAtMid = tester.getRect(find.byKey(base)).width;
      final alphaAtMid = underlayDimAlpha();
      final radiusAtMid = underlayScreenRadius();
      expect(widthAtMid, greaterThan(widthAtStart));
      expect(alphaAtMid, lessThan(alphaAtStart));
      expect(radiusAtMid, lessThan(radiusAtStart));
      expect(radiusAtMid, greaterThan(0));

      await gesture.moveBy(Offset(full.width * 0.30, 0));
      await tester.pump();
      final widthAtLate = tester.getRect(find.byKey(base)).width;
      final alphaAtLate = underlayDimAlpha();
      final radiusAtLate = underlayScreenRadius();
      expect(widthAtLate, greaterThan(widthAtMid));
      expect(alphaAtLate, lessThan(alphaAtMid));
      expect(radiusAtLate, lessThan(radiusAtMid));
      expect(radiusAtLate, greaterThan(0));
      if (style == PageTransitionStyle.cardStack) {
        // 卡片叠层只能给移动中的卡片本身加阴影，不能给整屏外框叠一层反向压暗的 BoxShadow。
        final shadowBoxes = tester.widgetList<DecoratedBox>(
          find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.decoration is BoxDecoration &&
                ((w.decoration as BoxDecoration).boxShadow?.isNotEmpty ??
                    false),
          ),
        );
        expect(shadowBoxes.length, 1);
      }

      // 回拉取消：背景层重新缩小并变暗。
      await gesture.moveBy(Offset(-full.width * 0.30, 0));
      await tester.pump();
      final widthAfterPullBack = tester.getRect(find.byKey(base)).width;
      final alphaAfterPullBack = underlayDimAlpha();
      expect(widthAfterPullBack, lessThan(widthAtLate));
      expect(alphaAfterPullBack, greaterThan(alphaAtLate));

      await gesture.up();
      await tester.pumpAndSettle();
      expect(nav.currentState!.canPop(), isFalse);
      expect(tester.getRect(find.byKey(base)).width, closeTo(full.width, 0.5));
      expect(tester.takeException(), isNull);
    });
  }

  test('更改导航预设后重启，保留升级前的歌词收拢方式', () async {
    SharedPreferences.setMockInitialValues({
      'page_transition_style': 'sheetDrop',
    });
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final notifier = PageTransitionStyleNotifier(storage: () async => storage);
    await Future<void>.delayed(Duration.zero);
    expect(notifier.value, PageTransitionStyle.slidePush);
    await notifier.setStyle(PageTransitionStyle.anchorShrink);
    await notifier.setStyle(PageTransitionStyle.slidePush);
    final reloaded = PageTransitionStyleNotifier(storage: () async => storage);
    await Future<void>.delayed(Duration.zero);
    expect(reloaded.value, PageTransitionStyle.slidePush);
    expect(activeLyricTransitionStyle, LyricTransitionStyle.sheetDrop);
  });

  for (final card in [false, true]) {
    testWidgets('默认平推入场与返回同步缩放、四角裁剪、手势取消 card=$card', (tester) async {
      debugResetCardExpandOrigins();
      final nav = GlobalKey<NavigatorState>();
      const base = ValueKey('base');
      const detail = ValueKey('detail');
      final frame = find.byKey(const ValueKey('slide-page-window'));
      await tester.pumpWidget(
        CupertinoApp(
          navigatorKey: nav,
          home: const ColoredBox(key: base, color: CupertinoColors.white),
        ),
      );
      final page = expandablePage(
        const ValueKey('route'),
        const ColoredBox(key: detail, color: CupertinoColors.black),
        expandRect: card ? const Rect.fromLTWH(25, 160, 340, 58) : null,
      );
      final full = tester.getRect(find.byKey(base));
      unawaited(nav.currentState!.push(page.createRoute(nav.currentContext!)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 85));
      bool snapshotActive() => tester
          .widget<SnapshotWidget>(
            find.descendant(of: frame, matching: find.byType(SnapshotWidget)),
          )
          .controller
          .allowSnapshotting;
      void checkMotion() {
        expect(snapshotActive(), isTrue);
        final front = tester.getRect(find.byKey(detail));
        final back = tester.getRect(find.byKey(base));
        expect(front.left, inExclusiveRange(0, full.width));
        expect(front.width, inExclusiveRange(0.95 * full.width, full.width));
        expect(back.width, inExclusiveRange(0.93 * full.width, full.width));
        expect(back.center, offsetMoreOrLessEquals(full.center));
        final clip = tester.widget<ClipRRect>(frame);
        final radius = clip.borderRadius.resolve(TextDirection.ltr);
        for (final corner in [
          radius.topLeft,
          radius.topRight,
          radius.bottomLeft,
          radius.bottomRight,
        ]) {
          expect(corner.x * front.width / full.width, closeTo(45, 0.01));
        }
        expect(clip.clipBehavior, Clip.antiAliasWithSaveLayer);
      }

      checkMotion();
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(detail)), full);
      expect(snapshotActive(), isFalse);
      expect(tester.widget<ClipRRect>(frame).clipBehavior, Clip.none);
      final gesture = await tester.startGesture(const Offset(4, 150));
      await gesture.moveBy(const Offset(100, 0));
      await tester.pump();
      checkMotion();
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(detail)), full);
      expect(snapshotActive(), isFalse);
      nav.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      checkMotion();
      final backWidth = tester.getRect(find.byKey(base)).width;
      await tester.pump(const Duration(milliseconds: 70));
      expect(tester.getRect(find.byKey(base)).width, greaterThan(backWidth));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(base)), full);
      expect(tester.takeException(), isNull);
    });
  }

  for (final style in PageTransitionStyle.values) {
    testWidgets('$style 首次打开单独页面时前背景均启用位图快照且首帧延迟起步', (
      tester,
    ) async {
      activePageTransitionStyle = style;
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        CupertinoApp(
          navigatorKey: nav,
          home: const ColoredBox(color: CupertinoColors.white),
        ),
      );
      final page = expandablePage(
        ValueKey('first-open-${style.name}'),
        const ColoredBox(color: Color(0xFF1A2B3C)),
      );
      unawaited(nav.currentState!.push(page.createRoute(nav.currentContext!)));
      // 刚推入时 TransitionStart 应处于 hold 状态，避免首次构建耗时吃掉转场前半段。
      expect(TransitionStart.holding, isTrue);
      await tester.pump();
      expect(TransitionStart.holding, isFalse);

      // 打开过程中前景与底页都应挂着 TransitionSnapshot 且处于激活态。
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 60));
      final snapshots = tester.stateList(find.byType(TransitionSnapshot));
      expect(snapshots.length, greaterThanOrEqualTo(2));
      for (final state in snapshots) {
        expect((state as dynamic).debugSnapshotting, isTrue);
      }

      await tester.pumpAndSettle();
      for (final state in tester.stateList(find.byType(TransitionSnapshot))) {
        expect((state as dynamic).debugSnapshotting, isFalse);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
