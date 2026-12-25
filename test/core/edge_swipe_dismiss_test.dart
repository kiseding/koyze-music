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
    cardDismissProgress.value = 0;
    cardDismissOffset.value = 0;
    cardDismissLocked = false;
    edgeDragActive = false;
    cardExpandSourceHidden.value = false;
    cardExpandHiddenKey = null;
    debugResetCardExpandOrigins();
  });

  tearDown(debugResetCardExpandOrigins);

  testWidgets('iOS plain page stays opaque so system back gesture works', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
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

  for (final style in PageTransitionStyle.values) {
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
          card ? const ValueKey('card-reveal-window') : body,
        );
        final gesture = await tester.startGesture(const Offset(6, 230));
        double x = 0;
        for (final delta in [38.0, 122.0, 340.0, -180.0, -270.0]) {
          await gesture.moveBy(Offset(delta, 0));
          await tester.pump(const Duration(milliseconds: 16));
          x += delta;
          final proportional = style == PageTransitionStyle.proportionalScale;
          expect(
            tester.getTopLeft(surface).dx,
            closeTo(proportional ? x * 800 / 794 : x, 0.5),
            reason: 'dx=$x',
          );
        }
        if (style == PageTransitionStyle.proportionalScale) {
          var previous = 800.0;
          for (final finger in [540.0, 640.0, 730.0, 799.0]) {
            await gesture.moveTo(Offset(finger, 230));
            await tester.pump();
            final rect = tester.getRect(surface);
            expect(rect.right, closeTo(800, 0.5));
            expect(rect.width, lessThan(previous));
            expect(rect.width / rect.height, closeTo(800 / 600, 0.001));
            expect(rect.center.dy, closeTo(300, 0.5));
            previous = rect.width;
            final layers = tester.widgetList<Opacity>(
              find.ancestor(
                of: find.byKey(body),
                matching: find.byType(Opacity),
              ),
            );
            expect(layers.map((layer) => layer.opacity), everyElement(1.0));
          }
          expect(previous, closeTo(144, 0.5));
          await gesture.moveTo(const Offset(56, 230));
          await tester.pump();
          expect(
            tester.getRect(surface).width,
            closeTo(800 * (1 - 50 / 794), 0.5),
          );
        }
        await gesture.cancel();
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(surface).dx, closeTo(0, 0.5));
        expect(nav.currentState!.canPop(), isTrue);
      });
    }
  }

  testWidgets('宽卡片展开和缩回时正文底部不被窗口逐行裁掉', (tester) async {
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
        expect(page.bottom, lessThanOrEqualTo(frame.bottom + 0.5));
        expect(page.top, closeTo(frame.top, 0.5));
        expect(page.width / page.height, closeTo(800 / 600, 0.001));
        samples++;
      }
      expect(samples, greaterThan(1));
      await tester.pumpAndSettle();
    }

    for (final style in [
      PageTransitionStyle.defaultStyle,
      PageTransitionStyle.anchorShrink,
    ]) {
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
    expect(held.left, closeTo(300, 0.5));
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

  testWidgets('right swipe uses the selected page exit preset', (tester) async {
    final savedStyle = activePageTransitionStyle;
    addTearDown(() => activePageTransitionStyle = savedStyle);
    activePageTransitionStyle = PageTransitionStyle.proportionalScale;
    await tester.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (context) => CupertinoButton(
            onPressed: () => Navigator.of(context).push(
              expandablePage(
                const ValueKey('swipe-style-page'),
                const ColoredBox(
                  key: ValueKey('swipe-style-body'),
                  color: CupertinoColors.black,
                ),
                fullWidthSwipe: true,
              ).createRoute(context),
            ),
            child: const Text('open swipe-style'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open swipe-style'));
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(const Offset(200, 300));
    await gesture.moveBy(const Offset(120, 0));
    await tester.pump();
    final scales = tester
        .widgetList<Transform>(
          find.ancestor(
            of: find.byKey(const ValueKey('swipe-style-body')),
            matching: find.byType(Transform),
          ),
        )
        .map((widget) => widget.transform.storage[0])
        .where((scale) => scale < 0.999);
    expect(scales, isNotEmpty, reason: '右滑应实时呈现所选等比缩放预设');
    await gesture.moveTo(const Offset(799, 300));
    await tester.pump();
    final endScales = tester
        .widgetList<Transform>(
          find.ancestor(
            of: find.byKey(const ValueKey('swipe-style-body')),
            matching: find.byType(Transform),
          ),
        )
        .map((widget) => widget.transform.storage[0])
        .where((scale) => scale < 0.999);
    expect(
      endScales,
      contains(closeTo(kProportionalSwipeMinScale, 0.03)),
      reason: '手势到末端时页面应已收拢到小尺寸',
    );
    final body = find.byKey(const ValueKey('swipe-style-body'));
    final held = tester.getRect(body);
    expect(held.right, closeTo(800, 0.5));
    expect(held.width, closeTo(144, 0.5));
    await gesture.moveTo(const Offset(680, 300));
    await tester.pump();
    final release = tester.getRect(body);
    expect(release.width, greaterThan(held.width));
    await gesture.up();
    await tester.pump();
    expect(tester.getRect(body), release);
    await tester.pump(const Duration(milliseconds: 80));
    if (body.evaluate().isNotEmpty) {
      final settling = tester.getRect(body);
      expect(settling.right, closeTo(release.right, 0.5));
      expect(settling.width, lessThanOrEqualTo(release.width));
    }
    expect(
      tester
          .widgetList<Opacity>(
            find.ancestor(of: body, matching: find.byType(Opacity)),
          )
          .map((layer) => layer.opacity),
      everyElement(1.0),
    );
    await tester.pumpAndSettle();
    expect(body, findsNothing);
  });

  testWidgets('plain page enters by sliding in from the right', (tester) async {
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

  testWidgets('等比缩放预设下普通二级页点返回时等比退场', (tester) async {
    final savedStyle = activePageTransitionStyle;
    addTearDown(() => activePageTransitionStyle = savedStyle);
    activePageTransitionStyle = PageTransitionStyle.proportionalScale;
    await tester.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (context) => CupertinoButton(
            onPressed: () => Navigator.of(context).push(
              expandablePage(
                const ValueKey('plain-scale-close'),
                const ColoredBox(
                  key: ValueKey('plain-scale-body'),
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
    await tester.pumpAndSettle();

    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    navigator.pop();
    await tester.pump();

    final scales = <double>[];
    for (var i = 0; i < 40; i++) {
      for (final element
          in find
              .ancestor(
                of: find.byKey(const ValueKey('plain-scale-body')),
                matching: find.byType(Transform),
              )
              .evaluate()) {
        final widget = element.widget as Transform;
        final sx = widget.transform.storage[0];
        final sy = widget.transform.storage[5];
        if (sx < 0.999) {
          expect(sy, closeTo(sx, 0.0001), reason: '宽高缩放系数必须相等（等比例）');
          scales.add(sx);
          break;
        }
      }
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();

    expect(scales.length, greaterThanOrEqualTo(5), reason: '关闭途中应有可见的等比缩小中间帧');
    expect(scales.first, lessThan(1.0));
    expect(scales.last, lessThan(scales.first));
    expect(scales.last, closeTo(kProportionalClosingMinScale, 0.05));
    expect(find.text('open'), findsOneWidget);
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

    // 显式声明不展开的页面必须忽略它，并保持不透明。
    captureCardExpandRect(context);
    final plain = expandablePage(
      const ValueKey('plain-page-2'),
      const SizedBox(),
      expandFromCard: false,
    );
    expect(plain.opaque, isTrue);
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

  testWidgets('edge swipe wraps the complete card transition', (tester) async {
    final page = expandablePage(
      const ValueKey('detail'),
      const ColoredBox(key: ValueKey('content'), color: CupertinoColors.black),
      expandRect: const Rect.fromLTWH(20, 20, 120, 80),
    );

    await tester.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (context) => page.transitionsBuilder(
            context,
            const AlwaysStoppedAnimation(1),
            const AlwaysStoppedAnimation(0),
            page.child,
          ),
        ),
      ),
    );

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

  testWidgets('full-width transition uses card scale and rounded surface', (
    tester,
  ) async {
    final page = expandablePage(
      const ValueKey('full-width-card-motion'),
      const ColoredBox(color: CupertinoColors.black),
      fullWidthSwipe: true,
    );

    await tester.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (context) => page.transitionsBuilder(
            context,
            const AlwaysStoppedAnimation(0.5),
            const AlwaysStoppedAnimation(0),
            page.child,
          ),
        ),
      ),
    );

    expect(find.byType(Transform), findsWidgets);
    expect(
      tester
          .widgetList<ClipRRect>(find.byType(ClipRRect))
          .any((clip) => clip.borderRadius != BorderRadius.zero),
      isTrue,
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

  testWidgets(
    'card reveal scales destination content with the expanding source rect',
    (tester) async {
      // 半宽矮卡：窗高比和宽比差很大，独立 scaleY 会压扁，等比跟宽则不会。
      const source = Rect.fromLTWH(20, 400, 352, 80);
      final page = expandablePage(
        const ValueKey('detail'),
        const ColoredBox(
          key: ValueKey('content'),
          color: CupertinoColors.black,
        ),
        expandRect: source,
      );

      await tester.pumpWidget(
        CupertinoApp(
          home: Builder(
            builder: (context) => page.transitionsBuilder(
              context,
              const AlwaysStoppedAnimation(0.5),
              const AlwaysStoppedAnimation(0),
              page.child,
            ),
          ),
        ),
      );

      final media = tester.getSize(find.byType(CupertinoApp));
      final curvedT = Curves.easeOutCubic.transform(0.5);
      final expected = Rect.lerp(source, Offset.zero & media, curvedT)!;
      final positioned = tester
          .widgetList<Positioned>(find.byType(Positioned))
          .where((w) => w.width != null && w.width! > 50)
          .first;
      expect(positioned.left, closeTo(expected.left, 1));
      expect(positioned.top, closeTo(expected.top, 1));
      expect(positioned.width, closeTo(expected.width, 1));
      expect(positioned.height, closeTo(expected.height, 1));

      // 目的页按窗口宽高中的更小比例整体等比缩放，避免底部被窗口裁出卷起感。
      final content = find.byKey(const ValueKey('content'));
      final scales = tester.widgetList<Transform>(
        find.ancestor(of: content, matching: find.byType(Transform)),
      );
      final expectedScale = (expected.width / media.width).clamp(
        0.0,
        expected.height / media.height,
      );
      expect(
        scales.any((w) {
          final sx = w.transform.storage[0];
          final sy = w.transform.storage[5];
          return (sx - expectedScale).abs() < 0.02 &&
              (sy - expectedScale).abs() < 0.02;
        }),
        isTrue,
      );

      final overflow = tester
          .widgetList<OverflowBox>(
            find.ancestor(of: content, matching: find.byType(OverflowBox)),
          )
          .first;
      // 必须是 topCenter，不能是 center。
      //
      // 窗口收到比整屏矮时，居中裁切会把页面**上下对称**截掉——顶栏和
      // 返回键正好落在被裁掉的上半截里，收拢过程看起来像页面散架。
      // 顶对齐保证只要窗口还有高度，顶栏就一直在窗口内。
      // （本条断言原本写的是 center，那是把当时的实现缺陷当成了契约。）
      expect(overflow.alignment, Alignment.topCenter);
      expect(
        scales.any(
          (w) =>
              w.alignment == Alignment.topCenter &&
              (w.transform.storage[0] - expectedScale).abs() < 0.02,
        ),
        isTrue,
      );
    },
  );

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
    'dragging a full-width settings page does not shrink the library underneath',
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

      // 上层在拖，底下乐库必须仍是全屏，不能跟着全局进度收成卡片。
      final libraryDuring = tester.getRect(find.text('library-live'));
      expect(libraryDuring.width, closeTo(libraryBefore.width, 1));
      expect(libraryDuring.height, closeTo(libraryBefore.height, 1));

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
      expect(libraryPage().opaque, isFalse);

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
    expect(later.opaque, isTrue);
  });

  testWidgets(
    'expandRect wins over fullWidthSwipe so shortcuts keep the card morph',
    (tester) async {
      const source = Rect.fromLTWH(20, 400, 120, 80);
      final page = expandablePage(
        const ValueKey('detail'),
        const ColoredBox(
          key: ValueKey('content'),
          color: CupertinoColors.black,
        ),
        expandRect: source,
        fullWidthSwipe: true,
      );

      await tester.pumpWidget(
        CupertinoApp(
          home: Builder(
            builder: (context) => page.transitionsBuilder(
              context,
              const AlwaysStoppedAnimation(0),
              const AlwaysStoppedAnimation(0),
              page.child,
            ),
          ),
        ),
      );

      expect(find.byType(EdgeSwipeDismiss), findsOneWidget);
      final positioned = tester
          .widgetList<Positioned>(find.byType(Positioned))
          .where((w) => w.left != null && w.width != null && w.width! > 50)
          .first;
      expect(positioned.left, closeTo(source.left, 1));
      expect(positioned.top, closeTo(source.top, 1));
      expect(positioned.width, closeTo(source.width, 1));
      expect(positioned.height, closeTo(source.height, 1));
    },
  );

  testWidgets(
    'plain pop without drag collapses the card back to its source position',
    (tester) async {
      const source = Rect.fromLTWH(210, 300, 120, 80);
      final page = expandablePage(
        const ValueKey('detail'),
        const ColoredBox(
          key: ValueKey('content'),
          color: CupertinoColors.black,
        ),
        expandRect: source,
      );

      // 路由反向动画完成（t=1）：卡片必须回到源卡片原位，不能飞到左缘。
      await tester.pumpWidget(
        CupertinoApp(
          home: Builder(
            builder: (context) => page.transitionsBuilder(
              context,
              const AlwaysStoppedAnimation(0),
              const AlwaysStoppedAnimation(0),
              page.child,
            ),
          ),
        ),
      );

      final positioned = tester
          .widgetList<Positioned>(find.byType(Positioned))
          .where((w) => w.left != null && w.width != null && w.width! > 50)
          .first;
      expect(positioned.left, closeTo(source.left, 1));
      expect(positioned.top, closeTo(source.top, 1));
    },
  );

  testWidgets(
    'card reveal keeps background and content opacity synced to the rect',
    (tester) async {
      final page = expandablePage(
        const ValueKey('detail'),
        const ColoredBox(
          key: ValueKey('content'),
          color: CupertinoColors.black,
        ),
        expandRect: const Rect.fromLTWH(20, 20, 120, 80),
      );

      // 收拢中途（t=0.4）：背景与内容必须与矩形进度同源，不得出现
      // 全屏内容或独立淡出的半透明背景（各自不同步）。
      for (final t in [0.4, 0.7, 0.9]) {
        await tester.pumpWidget(
          CupertinoApp(
            home: Builder(
              builder: (context) => page.transitionsBuilder(
                context,
                AlwaysStoppedAnimation<double>(t),
                const AlwaysStoppedAnimation(0),
                page.child,
              ),
            ),
          ),
        );
        final synced = tester
            .widgetList<Opacity>(find.byType(Opacity))
            .where((w) => w.opacity > 0 && w.opacity < 1)
            .map((w) => w.opacity)
            .toList();
        // 背景与内容必须取相同矩形进度（成对出现）；快照仅收尾浮现。
        // 收缩早期保持实心（无过渡透明度），允许该帧没有过渡元素。
        if (synced.isNotEmpty) {
          final grouped = synced.fold<Map<double, int>>({}, (m, o) {
            m[o] = (m[o] ?? 0) + 1;
            return m;
          });
          expect(grouped.values.any((count) => count >= 2), isTrue);
        }
      }
    },
  );
}

class _PopObserver extends NavigatorObserver {
  int popCount = 0;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    popCount++;
    super.didPop(route, previousRoute);
  }
}
