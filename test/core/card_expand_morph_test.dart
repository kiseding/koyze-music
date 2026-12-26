import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/card_expand.dart';
import 'package:koyze/core/page_transition_style.dart';

/// 卡片展开转场的行为契约。
///
/// 之前的版本靠 `readAsStringSync` + `contains('Rect.lerp(...)')` 来"保证"
/// morph，那种测试在重命变量时误报、在真正删掉 morph 时却可能仍然通过。
/// 这里改为实际构造路由并检查产出。
void main() {
  setUp(() => activePageTransitionStyle = PageTransitionStyle.anchorShrink);
  tearDown(() => activePageTransitionStyle = PageTransitionStyle.defaultStyle);

  Widget appWithPage(ExpandablePage page) {
    return CupertinoApp(
      home: Builder(
        builder: (context) => CupertinoPageScaffold(
          child: Center(
            child: CupertinoButton(
              onPressed: () =>
                  Navigator.of(context).push(page.createRoute(context)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('有源矩形时页面透明，才能透视下层做 morph', (tester) async {
    final page = expandablePage(
      const ValueKey('k'),
      const ColoredBox(color: CupertinoColors.white),
      expandRect: const Rect.fromLTWH(20, 400, 380, 120),
    );
    expect(page.opaque, isFalse);
    expect(page.barrierColor, const Color(0x00000000));
    expect(page.barrierDismissible, isTrue);
  });

  testWidgets('无源子页保留透明背景以便居中收拢', (tester) async {
    final page = expandablePage(
      const ValueKey('k2'),
      const ColoredBox(color: CupertinoColors.white),
    );
    expect(page.opaque, isFalse);
    expect(page.sourceRect, isNull);
    expect(page.barrierDismissible, isFalse);
  });

  testWidgets('整页右滑页也是透明的，飞入时才能露出下层', (tester) async {
    final page = expandablePage(
      const ValueKey('k3'),
      const ColoredBox(color: CupertinoColors.white),
      fullWidthSwipe: true,
    );
    expect(page.opaque, isFalse);
  });

  testWidgets('同一个 key 第二次调用会记住第一次的源矩形', (tester) async {
    const key = ValueKey('remember-me');
    final first = expandablePage(
      key,
      const ColoredBox(color: CupertinoColors.white),
      expandRect: const Rect.fromLTWH(0, 0, 100, 100),
    );
    expect(first.opaque, isFalse);

    // go_router 重跑 pageBuilder 时通常不会再传 rect，
    // 此时必须复用第一次记住的矩形和预设。
    activePageTransitionStyle = PageTransitionStyle.slidePush;
    final second = expandablePage(
      key,
      const ColoredBox(color: CupertinoColors.white),
    );
    expect(second.opaque, isFalse, reason: '同一 pageKey 应沿用记住的源矩形，保持 morph 能力');
    expect(second.sourceRect, const Rect.fromLTWH(0, 0, 100, 100));
  });

  testWidgets('打开展开页后能正常渲染内容', (tester) async {
    final page = expandablePage(
      const ValueKey('render'),
      const Center(child: Text('detail')),
      expandRect: const Rect.fromLTWH(20, 400, 380, 120),
    );
    await tester.pumpWidget(appWithPage(page));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('detail'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('自绘转场关闭 Flutter 路由快照避免收尾重复合成', (tester) async {
    final page = expandablePage(
      const ValueKey('snapshotting'),
      const ColoredBox(color: CupertinoColors.white),
    );
    late Route<Object?> route;
    await tester.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (context) {
            route = page.createRoute(context);
            return const SizedBox();
          },
        ),
      ),
    );

    expect(route, isA<PageRoute<Object?>>());
    expect((route as PageRoute<Object?>).allowSnapshotting, isFalse);
  });

  testWidgets('锚点使用 ContainerTransformRoute 默认时长', (tester) async {
    final page = expandablePage(
      const ValueKey('timing'),
      const ColoredBox(color: CupertinoColors.white),
    );
    expect(page.transitionDuration, const Duration(milliseconds: 450));
    expect(page.reverseTransitionDuration, const Duration(milliseconds: 380));
  });

  testWidgets('锚点模式使用 Container Transform 窗口并保持正文原尺寸', (tester) async {
    final page = expandablePage(
      const ValueKey('container-transform'),
      const ColoredBox(
        key: ValueKey('container-content'),
        color: CupertinoColors.white,
      ),
      expandRect: const Rect.fromLTWH(20, 100, 200, 80),
    );
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      CupertinoApp(
        navigatorKey: nav,
        home: const ColoredBox(color: CupertinoColors.black),
      ),
    );
    unawaited(nav.currentState!.push(page.createRoute(nav.currentContext!)));
    await tester.pump();
    // 首帧由 TransitionStart 停在起点等待首次构建，下一帧开始展开。
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.byKey(const ValueKey('card-reveal-window')), findsOneWidget);
    final content = tester.getRect(
      find.byKey(const ValueKey('container-content')),
    );
    expect(content.size, const Size(800, 600));
    final window = tester.getRect(
      find.byKey(const ValueKey('card-reveal-window')),
    );
    expect(window.width, inExclusiveRange(200, 800));
    expect(window.height, inExclusiveRange(80, 600));
  });
}
