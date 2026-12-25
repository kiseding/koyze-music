import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/card_expand.dart';
import 'package:koyze/core/page_transition_style.dart';
import 'package:koyze/core/performance/low_memory.dart';

/// 把 EdgeSwipeDismiss 放进一个透明（无系统手势）的路由里，测试自绘手势。
Widget _dismissHarness() {
  return CupertinoApp(
    theme: const CupertinoThemeData(),
    home: Builder(
      builder: (context) => CupertinoButton(
        onPressed: () => Navigator.of(context).push(
          PageRouteBuilder<void>(
            opaque: false,
            pageBuilder: (_, _, _) => const EdgeSwipeDismiss(
              child: ColoredBox(
                key: ValueKey('content'),
                color: CupertinoColors.black,
              ),
            ),
          ),
        ),
        child: const Text('open'),
      ),
    ),
  );
}

void main() {
  setUp(() {
    activePageTransitionStyle = PageTransitionStyle.anchorShrink;
    cardDismissProgress.value = 0;
    cardDismissOffset.value = 0;
    cardDismissLocked = false;
    edgeDragActive = false;
    cardExpandSourceHidden.value = false;
    cardExpandHiddenKey = null;
    debugResetCardExpandOrigins();
  });

  tearDown(() {
    activePageTransitionStyle = PageTransitionStyle.defaultStyle;
    debugResetCardExpandOrigins();
  });

  testWidgets('iOS classic page stays opaque at rest', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    activePageTransitionStyle = PageTransitionStyle.slidePush;
    final page = expandablePage(const ValueKey('detail'), const SizedBox());
    debugDefaultTargetPlatformOverride = null;

    expect(page.opaque, isTrue);
  });

  testWidgets('iOS card page stays transparent for the expand morph', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final page = expandablePage(
      const ValueKey('detail'),
      const SizedBox(),
      expandRect: const Rect.fromLTWH(20, 20, 120, 80),
    );
    debugDefaultTargetPlatformOverride = null;

    expect(page.opaque, isFalse);
    expect(page.child, isNot(isA<EdgeSwipeDismiss>()));
  });

  for (final style in [
    PageTransitionStyle.slidePush,
    PageTransitionStyle.anchorShrink,
  ]) {
    for (final kind in ['card', 'plain', 'full']) {
      testWidgets('finger tracking $kind ${style.name}', (tester) async {
        final saved = activePageTransitionStyle;
        addTearDown(() => activePageTransitionStyle = saved);
        activePageTransitionStyle = style;
        final nav = GlobalKey<NavigatorState>();
        const body = ValueKey('tracking-body');
        final card = kind == 'card';
        await tester.pumpWidget(
          CupertinoApp(navigatorKey: nav, home: const Text('under')),
        );
        final page = expandablePage(
          ValueKey('follow-$kind-${style.name}'),
          const ColoredBox(key: body, color: CupertinoColors.black),
          expandRect: card ? const Rect.fromLTWH(132, 216, 200, 70) : null,
          fullWidthSwipe: kind == 'full',
        );
        unawaited(
          nav.currentState!.push(page.createRoute(nav.currentContext!)),
        );
        await tester.pumpAndSettle();
        final surface = find.byKey(
          style == PageTransitionStyle.anchorShrink
              ? const ValueKey('card-reveal-window')
              : body,
        );
        final gesture = await tester.startGesture(const Offset(6, 230));
        double x = 0;
        for (final delta in [38.0, 122.0, 340.0, -180.0, -270.0]) {
          await gesture.moveBy(Offset(delta, 0));
          await tester.pump(const Duration(milliseconds: 16));
          x += delta;
          if (style == PageTransitionStyle.anchorShrink) {
            final target = card
                ? const Rect.fromLTWH(132, 216, 200, 70)
                : const Rect.fromLTWH(160, 120, 480, 360);
            expect(
              tester.getRect(surface),
              rectMoreOrLessEquals(
                Rect.lerp(
                  const Rect.fromLTWH(0, 0, 800, 600),
                  target,
                  x / 800,
                )!,
              ),
            );
          } else {
            expect(
              tester.getTopLeft(surface).dx,
              closeTo(x, 0.5),
              reason: 'dx=$x',
            );
          }
        }
        await gesture.cancel();
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(surface).dx, closeTo(0, 0.5));
        expect(nav.currentState!.canPop(), isTrue);
      });
    }
  }

  testWidgets('宽卡片展开和缩回时整页保持原尺寸并对齐窗口中心', (tester) async {
    final saved = activePageTransitionStyle;
    addTearDown(() => activePageTransitionStyle = saved);
    final nav = GlobalKey<NavigatorState>();
    const key = ValueKey('whole-card-body');
    final body = find.byKey(key);
    final window = find.byKey(const ValueKey('card-reveal-window'));
    await tester.pumpWidget(
      CupertinoApp(navigatorKey: nav, home: const Text('under')),
    );
    Future<void> checkFrames() async {
      var samples = 0;
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 10));
        if (window.evaluate().isEmpty || body.evaluate().isEmpty) continue;
        final frame = tester.getRect(window);
        if (frame.height >= 599 || frame.height < 60) continue;
        final page = tester.getRect(body);
        expect(page.center, offsetMoreOrLessEquals(frame.center));
        expect(page.size, const Size(800, 600));
        samples++;
      }
      expect(samples, greaterThan(1));
      await tester.pumpAndSettle();
    }

    for (final style in [PageTransitionStyle.anchorShrink]) {
      activePageTransitionStyle = style;
      final page = expandablePage(
        ValueKey('whole-${style.name}'),
        const ColoredBox(key: key, color: CupertinoColors.black),
        expandRect: const Rect.fromLTWH(16, 160, 768, 56),
      );
      unawaited(nav.currentState!.push(page.createRoute(nav.currentContext!)));
      await checkFrames();
      expect(tester.getRect(body), const Rect.fromLTWH(0, 0, 800, 600));
      nav.currentState!.pop();
      await checkFrames();
    }
  });

  testWidgets('anchor release continues from held frame and lands on row', (
    tester,
  ) async {
    final saved = activePageTransitionStyle;
    addTearDown(() => activePageTransitionStyle = saved);
    activePageTransitionStyle = PageTransitionStyle.anchorShrink;
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      CupertinoApp(navigatorKey: nav, home: const Text('under')),
    );
    const source = Rect.fromLTWH(0, 160, 800, 56);
    final page = expandablePage(
      const ValueKey('landing-row'),
      const Text('detail'),
      expandRect: source,
    );
    unawaited(nav.currentState!.push(page.createRoute(nav.currentContext!)));
    await tester.pumpAndSettle();
    final window = find.byKey(const ValueKey('card-reveal-window'));
    final gesture = await tester.startGesture(const Offset(5, 250));
    await gesture.moveBy(const Offset(300, 0));
    await tester.pump();
    final held = tester.getRect(window);
    expect(
      held,
      rectMoreOrLessEquals(
        Rect.lerp(const Rect.fromLTWH(0, 0, 800, 600), source, 300 / 800)!,
      ),
    );
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.getRect(window), held);
    await gesture.up();
    await tester.pump();
    expect(tester.getRect(window), held);
    var last = held;
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 6));
      if (window.evaluate().isEmpty) break;
      final rect = tester.getRect(window);
      expect(rect.left, lessThanOrEqualTo(last.left + 0.5));
      expect(rect.height, lessThanOrEqualTo(last.height + 0.5));
      last = rect;
    }
    await tester.pumpAndSettle();
    expect(last.left, closeTo(source.left, 12));
    expect(last.height, closeTo(source.height, 22));
    expect(nav.currentState!.canPop(), isFalse);
  });

  testWidgets('plain page enters by sliding in from the right', (tester) async {
    activePageTransitionStyle = PageTransitionStyle.slidePush;
    await tester.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (context) => CupertinoButton(
            onPressed: () => Navigator.of(context).push(
              expandablePage(
                const ValueKey('plain-page'),
                const ColoredBox(
                  key: ValueKey('plain-content'),
                  color: CupertinoColors.black,
                ),
              ).createRoute(context),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pump();
    // 首帧先停在起点（TransitionStart 把起步推迟一帧），下一帧才开始滑。
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump(const Duration(milliseconds: 60));

    // 普通二级页要像系统返回那样横着进来：转场中途一定有一层
    // FractionalTranslation 停在 0..1 之间。以前这里是淡出 + 下移
    // 24px，叠在整屏深色背景上像画面溶解，看不出返回方向。
    final slides = tester
        .widgetList<FractionalTranslation>(find.byType(FractionalTranslation))
        .where((w) => w.translation.dx > 0.01 && w.translation.dx < 0.99);
    expect(slides, isNotEmpty, reason: '普通页应横向滑入，而不是淡入');
  });

  testWidgets('expandFromCard false ignores a pending card rect', (
    tester,
  ) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      CupertinoApp(
        home: Center(child: SizedBox(key: key, width: 120, height: 80)),
      ),
    );
    final context = tester.element(find.byKey(key));

    // 对照：默认页面会消费这张矩形，走透明 morph 路由。
    captureCardExpandRect(context);
    final expanded = expandablePage(
      const ValueKey('card-page'),
      const SizedBox(),
    );
    expect(expanded.opaque, isFalse);

    expect(expanded.sourceRect, isNotNull);
    captureCardExpandRect(context);
    final plain = expandablePage(
      const ValueKey('plain-page-2'),
      const SizedBox(),
      expandFromCard: false,
    );
    expect(plain.sourceRect, isNull);
  });

  testWidgets('full-width page stays transparent for two-way fly', (
    tester,
  ) async {
    final page = expandablePage(
      const ValueKey('full-width-detail'),
      const SizedBox(),
      fullWidthSwipe: true,
    );

    expect(page.opaque, isFalse);
  });

  Future<NavigatorState> pushPage(
    WidgetTester tester,
    ExpandablePage page,
  ) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      CupertinoApp(navigatorKey: nav, home: const SizedBox()),
    );
    unawaited(nav.currentState!.push(page.createRoute(nav.currentContext!)));
    await tester.pump();
    await tester.pump();
    return nav.currentState!;
  }

  testWidgets('edge swipe wraps the complete card transition', (tester) async {
    final page = expandablePage(
      const ValueKey('detail'),
      const ColoredBox(key: ValueKey('content'), color: CupertinoColors.black),
      expandRect: const Rect.fromLTWH(20, 20, 120, 80),
    );
    await pushPage(tester, page);
    expect(find.byType(EdgeSwipeDismiss), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(EdgeSwipeDismiss),
        matching: find.byKey(const ValueKey('content')),
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'transparent route drives only the inner morph progress (no outer float)',
    (tester) async {
      await tester.pumpWidget(_dismissHarness());
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      final gesture = await tester.startGesture(const Offset(1, 200));
      await gesture.moveBy(const Offset(900, 0));
      await tester.pump();
      await tester.pump();

      // 透明路由只发布 morph 进度：没有外层浮窗缩放/位移叠加，
      // 避免出现与卡片缩小程度不一致的浮动层。
      expect(cardDismissProgress.value, greaterThan(0.9));
      final content = find.byKey(const ValueKey('content'));
      final transforms = tester.widgetList<Transform>(
        find.ancestor(of: content, matching: find.byType(Transform)),
      );
      expect(
        transforms.any(
          (w) => w.transform.storage[0] == 0.5 && w.transform.storage[5] == 0.5,
        ),
        isFalse,
      );
      final clips = tester.widgetList<ClipRRect>(find.byType(ClipRRect));
      expect(
        clips.any((clip) => clip.borderRadius == BorderRadius.circular(48)),
        isFalse,
      );
    },
  );

  testWidgets('zero-duration edge settle clears the active gesture flag', (
    tester,
  ) async {
    final previous = LowMemory.active;
    LowMemory.active = true;
    addTearDown(() => LowMemory.active = previous);

    await tester.pumpWidget(_dismissHarness());
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(1, 200));
    await gesture.moveBy(const Offset(60, 0));
    await gesture.up();
    await tester.pump();

    expect(edgeDragActive, isFalse);
    expect(cardDismissProgress.value, 0.0);
  });

  testWidgets('accepted drag settles while preserving route pop', (
    tester,
  ) async {
    final observer = _PopObserver();
    final app = CupertinoApp(
      theme: const CupertinoThemeData(),
      navigatorObservers: [observer],
      home: Builder(
        builder: (context) => CupertinoButton(
          onPressed: () => Navigator.of(context).push(
            PageRouteBuilder<void>(
              opaque: false,
              transitionDuration: Duration.zero,
              reverseTransitionDuration: const Duration(milliseconds: 280),
              pageBuilder: (_, _, _) => const EdgeSwipeDismiss(
                child: ColoredBox(
                  key: ValueKey('content'),
                  color: CupertinoColors.black,
                ),
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.pumpWidget(app);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(1, 200));
    await gesture.moveBy(const Offset(220, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));

    // 松手过阈值后从当前位置继续收拢成卡片（进度持续增长 → 1），
    // 成型后 pop；内容位置由内层矩形 morph 决定（无外层位移）。
    expect(cardDismissProgress.value, greaterThan(0.25));
    await tester.pumpAndSettle();
    expect(observer.popCount, 1);
  });

  testWidgets('under-threshold drag settles back without popping', (
    tester,
  ) async {
    final observer = _PopObserver();
    final app = CupertinoApp(
      theme: const CupertinoThemeData(),
      navigatorObservers: [observer],
      home: Builder(
        builder: (context) => CupertinoButton(
          onPressed: () => Navigator.of(context).push(
            PageRouteBuilder<void>(
              opaque: false,
              transitionDuration: Duration.zero,
              reverseTransitionDuration: const Duration(milliseconds: 280),
              pageBuilder: (_, _, _) => const EdgeSwipeDismiss(
                child: ColoredBox(
                  key: ValueKey('content'),
                  color: CupertinoColors.black,
                ),
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );
    await tester.pumpWidget(app);
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(1, 200));
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    // 未过阈值：进度跟手回弹到 0，路由保持。
    expect(cardDismissProgress.value, 0.0);
    expect(observer.popCount, 0);
  });

  testWidgets(
    'opaque route installs the custom edge gesture on every platform',
    (tester) async {
      final observer = _PopObserver();
      await tester.pumpWidget(
        CupertinoApp(
          theme: const CupertinoThemeData(),
          navigatorObservers: [observer],
          home: Builder(
            builder: (context) => CupertinoButton(
              onPressed: () => Navigator.of(context).push(
                PageRouteBuilder<void>(
                  opaque: true,
                  pageBuilder: (_, _, _) => const EdgeSwipeDismiss(
                    child: ColoredBox(color: CupertinoColors.black),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      // 这些页面用的是自定义 PageRoute，iOS 不会给它们注入系统左缘手势
      // （那是 CupertinoPageTransitionsBuilder 的职责），所以自绘手势带
      // 必须在所有平台都装上，否则页面完全没法右滑返回。
      final edges = tester.widgetList<GestureDetector>(
        find.byType(GestureDetector),
      );
      expect(edges.where((e) => e.onHorizontalDragUpdate != null), isNotEmpty);

      final gesture = await tester.startGesture(const Offset(2, 300));
      await gesture.moveBy(const Offset(240, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(observer.popCount, 1);
    },
  );

  testWidgets('opaque expandablePage pops by edge drag on iOS', (tester) async {
    activePageTransitionStyle = PageTransitionStyle.slidePush;
    final observer = _PopObserver();
    final page = expandablePage(
      const ValueKey('settings-child'),
      const ColoredBox(color: CupertinoColors.black),
    );
    expect(page.opaque, isTrue);

    await tester.pumpWidget(
      CupertinoApp(
        theme: const CupertinoThemeData(),
        navigatorObservers: [observer],
        home: Builder(
          builder: (context) => CupertinoButton(
            onPressed: () =>
                Navigator.of(context).push(page.createRoute(context)),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(observer.popCount, 0);

    // 设置里点进去的普通子页（均衡器、同步、统计……）就是这条路径：
    // 自定义 PageRoute 没有 iOS 系统手势，必须由自绘窄条接管。
    final gesture = await tester.startGesture(const Offset(2, 300));
    await gesture.moveBy(const Offset(240, 0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(observer.popCount, 1);
  });

  testWidgets('opaque route exposes the page below while dragging', (
    tester,
  ) async {
    final route = PageRouteBuilder<void>(
      opaque: true,
      pageBuilder: (_, _, _) => const EdgeSwipeDismiss(
        child: ColoredBox(color: CupertinoColors.black),
      ),
    );
    await tester.pumpWidget(
      CupertinoApp(
        theme: const CupertinoThemeData(),
        home: Builder(
          builder: (context) => CupertinoButton(
            onPressed: () => Navigator.of(context).push(route),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(route.overlayEntries.first.opaque, isTrue);

    final gesture = await tester.startGesture(const Offset(2, 300));
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    // 拖动中要让 Overlay 继续绘制下层页面，否则滑开的区域是窗口底色。
    expect(route.overlayEntries.first.opaque, isFalse);

    await gesture.up();
    await tester.pumpAndSettle();
    // 未过阈值回弹后恢复，稳定状态仍只画最上面一页。
    expect(route.overlayEntries.first.opaque, isTrue);
  });

  testWidgets('full-width swipe overrides iOS system edge gesture', (
    tester,
  ) async {
    await tester.pumpWidget(
      CupertinoApp(
        theme: const CupertinoThemeData(),
        home: Builder(
          builder: (context) => CupertinoButton(
            onPressed: () => Navigator.of(context).push(
              PageRouteBuilder<void>(
                opaque: true,
                pageBuilder: (_, _, _) => const EdgeSwipeDismiss(
                  fullWidthSwipe: true,
                  child: ColoredBox(color: CupertinoColors.black),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final dragDetectors = tester.widgetList<GestureDetector>(
      find.byType(GestureDetector),
    );
    expect(
      dragDetectors.where(
        (detector) => detector.onHorizontalDragUpdate != null,
      ),
      isNotEmpty,
    );

    final gesture = await tester.startGesture(const Offset(400, 300));
    await gesture.moveBy(const Offset(240, 0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
    expect(cardDismissLocked, isFalse);
  });

  testWidgets('classic full-width transition uses scale and rounded surface', (
    tester,
  ) async {
    activePageTransitionStyle = PageTransitionStyle.slidePush;
    final page = expandablePage(
      const ValueKey('full-width-card-motion'),
      const ColoredBox(color: CupertinoColors.black),
      fullWidthSwipe: true,
    );
    await pushPage(tester, page);
    await tester.pump(const Duration(milliseconds: 100));
    final frame = find.byKey(const ValueKey('slide-page-window'));
    expect(tester.getRect(frame).width, lessThan(800));
    expect(
      tester.widget<ClipRRect>(frame).borderRadius,
      isNot(BorderRadius.zero),
    );
  });

  testWidgets(
    'inverted edge drag progresses gradually from full screen instead of jumping',
    (tester) async {
      final progress = ValueNotifier<double>(1);
      addTearDown(progress.dispose);
      await tester.pumpWidget(
        CupertinoApp(
          theme: const CupertinoThemeData(),
          home: Builder(
            builder: (context) => CupertinoButton(
              onPressed: () => Navigator.of(context).push(
                PageRouteBuilder<void>(
                  opaque: false,
                  pageBuilder: (_, _, _) => EdgeSwipeDismiss(
                    progress: progress,
                    invertProgress: true,
                    child: const ColoredBox(color: CupertinoColors.black),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      // 拖动刚过 slop（约 18px）时：progress 必须仍接近 1（全屏），
      // 随手指线性下降，绝不瞬间跳到 0（迷你形态）。
      final gesture = await tester.startGesture(const Offset(1, 200));
      await gesture.moveBy(const Offset(40, 0));
      await tester.pump();
      final early = progress.value;
      debugPrint('early after 40px drag progress=$early');
      expect(early, greaterThan(0.8));
      await gesture.moveBy(const Offset(400, 0));
      await tester.pump();
      final later = progress.value;
      debugPrint('later after 440px drag progress=$later');
      // 拖 55%（440/800）→ 收拢过半，进度应介于 0.3~0.6 之间。
      expect(later, greaterThan(0.3));
      expect(later, lessThan(0.6));
      await gesture.up();
      await tester.pumpAndSettle();
    },
  );

  testWidgets('container opens from card with centered full-size content', (
    tester,
  ) async {
    const source = Rect.fromLTWH(20, 400, 352, 80);
    final page = expandablePage(
      const ValueKey('detail'),
      const ColoredBox(key: ValueKey('content'), color: CupertinoColors.black),
      expandRect: source,
    );
    await pushPage(tester, page);
    await tester.pump(page.transitionDuration * 0.5);
    final expected = Rect.lerp(
      source,
      const Rect.fromLTWH(0, 0, 800, 600),
      Curves.easeOutCubic.transform(0.5),
    )!;
    final frame = tester.getRect(
      find.byKey(const ValueKey('card-reveal-window')),
    );
    expect(frame, rectMoreOrLessEquals(expected));
    final content = tester.getRect(find.byKey(const ValueKey('content')));
    expect(content.center, offsetMoreOrLessEquals(frame.center));
    expect(content.size, const Size(800, 600));
  });

  testWidgets(
    'card library stays full screen even if leftover global dismiss progress remains',
    (tester) async {
      // 模拟上层设置页拖回后留下的全局进度。乐库必须用自己的会话，
      // 不能据此收成空层，否则歌单会透出来、点击也被透明 barrier 吃掉。
      cardDismissProgress.value = 1;
      cardDismissLocked = true;
      cardDismissOffset.value = 390;
      edgeDragActive = true;

      await tester.pumpWidget(
        CupertinoApp(
          home: Builder(
            builder: (context) => CupertinoButton(
              onPressed: () {
                Navigator.of(context).push<Object?>(
                  expandablePage(
                    const ValueKey('library-page'),
                    const Center(child: Text('library-live')),
                    expandRect: const Rect.fromLTWH(20, 400, 352, 80),
                  ).createRoute(context),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('library-live'), findsOneWidget);
      final rect = tester.getRect(find.text('library-live'));
      expect(rect.width, greaterThan(50));
      expect(rect.height, greaterThan(10));
    },
  );

  testWidgets(
    'popping a full-width settings page does not collapse the library underneath',
    (tester) async {
      await tester.pumpWidget(
        CupertinoApp(
          home: Builder(
            builder: (context) => CupertinoButton(
              onPressed: () {
                Navigator.of(context).push<Object?>(
                  expandablePage(
                    const ValueKey('library-page'),
                    CupertinoPageScaffold(
                      child: Column(
                        children: [
                          const Expanded(
                            child: Center(child: Text('library-live')),
                          ),
                          Builder(
                            builder: (inner) => CupertinoButton(
                              onPressed: () {
                                Navigator.of(inner).push<Object?>(
                                  expandablePage(
                                    const ValueKey('settings-page'),
                                    const CupertinoPageScaffold(
                                      child: Center(
                                        child: Text('settings-live'),
                                      ),
                                    ),
                                    fullWidthSwipe: true,
                                  ).createRoute(inner),
                                );
                              },
                              child: const Text('open-settings'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    expandRect: const Rect.fromLTWH(20, 400, 352, 80),
                  ).createRoute(context),
                );
              },
              child: const Text('open-library'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open-library'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('open-settings'));
      await tester.pumpAndSettle();
      expect(find.text('settings-live'), findsOneWidget);

      Navigator.of(tester.element(find.text('settings-live'))).pop();
      await tester.pumpAndSettle();

      expect(find.text('settings-live'), findsNothing);
      expect(find.text('library-live'), findsOneWidget);
      final rect = tester.getRect(find.text('library-live'));
      expect(rect.width, greaterThan(50));
      expect(rect.height, greaterThan(10));
    },
  );

  testWidgets(
    'dragging settings restores only the depth scale of the library underneath',
    (tester) async {
      await tester.pumpWidget(
        CupertinoApp(
          home: Builder(
            builder: (context) => CupertinoButton(
              onPressed: () {
                Navigator.of(context).push<Object?>(
                  expandablePage(
                    const ValueKey('library-page'),
                    CupertinoPageScaffold(
                      child: Column(
                        children: [
                          const Expanded(
                            child: Center(child: Text('library-live')),
                          ),
                          Builder(
                            builder: (inner) => CupertinoButton(
                              onPressed: () {
                                Navigator.of(inner).push<Object?>(
                                  expandablePage(
                                    const ValueKey('settings-page'),
                                    const Center(child: Text('settings-live')),
                                    fullWidthSwipe: true,
                                  ).createRoute(inner),
                                );
                              },
                              child: const Text('open-settings'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    expandRect: const Rect.fromLTWH(20, 400, 352, 80),
                  ).createRoute(context),
                );
              },
              child: const Text('open-library'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open-library'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('open-settings'));
      await tester.pumpAndSettle();

      final libraryBefore = tester.getRect(find.text('library-live'));
      final gesture = await tester.startGesture(const Offset(200, 400));
      await gesture.moveBy(const Offset(220, 0));
      await tester.pump();

      final libraryDuring = tester.getRect(find.text('library-live'));
      expect(libraryDuring.width, greaterThan(libraryBefore.width));
      expect(libraryDuring.width / libraryBefore.width, lessThan(1.07));
      expect(
        libraryDuring.height / libraryBefore.height,
        closeTo(libraryDuring.width / libraryBefore.width, 0.001),
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('library-live'), findsOneWidget);
    },
  );

  testWidgets(
    'rebuilding a card page without expandRect keeps morph and custom swipe',
    (tester) async {
      const source = Rect.fromLTWH(20, 400, 352, 80);
      const pageKey = ValueKey('library-page');
      var includeSettings = true;

      libraryPage() => expandablePage(
        pageKey,
        const CupertinoPageScaffold(child: Center(child: Text('library-live'))),
        expandRect: includeSettings ? source : null,
      );

      settingsPage() => expandablePage(
        const ValueKey('settings-page'),
        const CupertinoPageScaffold(
          child: Center(child: Text('settings-live')),
        ),
        fullWidthSwipe: true,
      );

      Widget app() {
        return CupertinoApp(
          theme: const CupertinoThemeData(),
          home: Navigator(
            pages: [
              const CupertinoPage<void>(
                key: ValueKey('home'),
                child: SizedBox.shrink(),
              ),
              libraryPage(),
              if (includeSettings) settingsPage(),
            ],
            onDidRemovePage: (page) {},
          ),
        );
      }

      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('settings-live'), findsOneWidget);

      // 模拟 go_router 从设置页 pop 后重跑 pageBuilder：矩形已被消费。
      includeSettings = false;
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();

      expect(find.text('settings-live'), findsNothing);
      expect(find.text('library-live'), findsOneWidget);
      expect(libraryPage().sourceRect, source);

      final dragDetectors = tester.widgetList<GestureDetector>(
        find.byType(GestureDetector),
      );
      expect(
        dragDetectors.where(
          (detector) => detector.onHorizontalDragUpdate != null,
        ),
        isNotEmpty,
      );
    },
  );

  testWidgets('disposing a card route forgets the expand origin', (
    tester,
  ) async {
    const source = Rect.fromLTWH(20, 400, 352, 80);
    const pageKey = ValueKey('library-page');

    await tester.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (context) => CupertinoButton(
            onPressed: () {
              Navigator.of(context).push<Object?>(
                expandablePage(
                  pageKey,
                  const Center(child: Text('library-live')),
                  expandRect: source,
                ).createRoute(context),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text('library-live'))).pop();
    await tester.pumpAndSettle();

    final later = expandablePage(pageKey, const SizedBox());
    expect(later.sourceRect, isNull);
  });

  testWidgets('explicit source wins over the full-width gesture fallback', (
    tester,
  ) async {
    const source = Rect.fromLTWH(20, 400, 120, 80);
    final page = expandablePage(
      const ValueKey('detail'),
      const SizedBox(),
      expandRect: source,
      fullWidthSwipe: true,
    );
    await pushPage(tester, page);
    expect(find.byType(EdgeSwipeDismiss), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const ValueKey('card-reveal-window'))),
      source,
    );
  });

  testWidgets('plain pop lands at source and fades over last 30 percent', (
    tester,
  ) async {
    const source = Rect.fromLTWH(210, 300, 120, 80);
    final page = expandablePage(
      const ValueKey('detail'),
      const SizedBox(),
      expandRect: source,
    );
    final nav = await pushPage(tester, page);
    await tester.pumpAndSettle();
    nav.pop();
    await tester.pump();
    for (var i = 1; i < 10; i++) {
      await tester.pump(page.reverseTransitionDuration * 0.1);
      final p = 1 - Curves.easeOutCubic.transform(i / 10);
      final rect = tester.getRect(
        find.byKey(const ValueKey('card-reveal-window')),
      );
      expect(
        rect,
        rectMoreOrLessEquals(
          Rect.lerp(source, const Rect.fromLTWH(0, 0, 800, 600), p)!,
        ),
      );
      final opacity = tester.widget<Opacity>(
        find.byKey(const ValueKey('card-reveal-page')),
      );
      expect(opacity.opacity, closeTo((p / 0.3).clamp(0, 1), 0.0001));
    }
    await tester.pumpAndSettle();
    expect(nav.canPop(), isFalse);
  });
}

class _PopObserver extends NavigatorObserver {
  int popCount = 0;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    popCount++;
    super.didPop(route, previousRoute);
  }
}
