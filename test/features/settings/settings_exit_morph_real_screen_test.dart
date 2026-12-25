import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koyze/core/audio/equalizer_bridge.dart';
import 'package:koyze/core/card_expand.dart';
import 'package:koyze/core/page_transition_style.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/widgets/koyze_sheet.dart';
import 'package:koyze/features/equalizer/presentation/equalizer_provider.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/settings/presentation/settings_screen.dart';

/// 设置页在 shell 的分支导航器里，弹窗和独立页面都由根导航器展示。
void main() {
  Future<GoRouter> openSettings(WidgetTester tester) async {
    debugResetCardExpandOrigins();
    addTearDown(debugResetCardExpandOrigins);
    activePageTransitionStyle = PageTransitionStyle.anchorShrink;
    addTearDown(() {
      activePageTransitionStyle = PageTransitionStyle.defaultStyle;
    });

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final container = ProviderContainer(
      overrides: [
        equalizerBridgeProvider.overrideWithValue(
          const UnsupportedEqualizerBridge(),
        ),
        equalizerStorageProvider.overrideWithValue(() async => storage),
        sleepTimerProvider.overrideWith(() => SleepTimerNotifier(() async {})),
      ],
    );
    addTearDown(container.dispose);

    final rootNavigatorKey = GlobalKey<NavigatorState>();
    late final GoRouter router;
    router = GoRouter(
      navigatorKey: rootNavigatorKey,
      initialLocation: '/',
      routes: [
        StatefulShellRoute(
          builder: (context, state, navigationShell) => navigationShell,
          navigatorContainerBuilder: (context, navigationShell, children) =>
              IndexedStack(
                index: navigationShell.currentIndex,
                children: children,
              ),
          branches: [
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/',
                  builder: (context, state) => const CupertinoPageScaffold(
                    child: Center(child: Text('home')),
                  ),
                ),
              ],
            ),
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/settings',
                  builder: (context, state) => const SettingsScreen(),
                ),
              ],
            ),
          ],
        ),
        GoRoute(
          path: '/terms',
          parentNavigatorKey: rootNavigatorKey,
          pageBuilder: (context, state) => expandablePage(
            state.pageKey,
            const CupertinoPageScaffold(child: Center(child: Text('条款页'))),
          ),
        ),
        for (final path in ['/platform-apis', '/download', '/custom-source'])
          GoRoute(
            path: path,
            parentNavigatorKey: rootNavigatorKey,
            pageBuilder: (context, state) => expandablePage(
              state.pageKey,
              CupertinoPageScaffold(
                key: ValueKey(path),
                navigationBar: const CupertinoNavigationBar(),
                child: const SizedBox.shrink(),
              ),
            ),
          ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: CupertinoApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    // 真实用户的走法：从首页切到设置 tab，再点行。
    router.go('/settings');
    await tester.pumpAndSettle();
    // 本文件验证的是原点矩形 morph；全局默认值可以由设置 notifier 异步加载，
    // 因此在路由稳定后显式锁定该测试所需的预设。
    activePageTransitionStyle = PageTransitionStyle.anchorShrink;
    return router;
  }

  Future<Finder> openFromSheet(
    WidgetTester tester,
    String group,
    String row,
    String path,
  ) async {
    await tester.scrollUntilVisible(find.text(group), 240);
    await tester.pumpAndSettle();
    await tester.tap(find.text(group));
    await tester.pumpAndSettle();
    final entry = find.descendant(
      of: find.byType(KoyzeDragToDismiss),
      matching: find.text(row),
    );
    await tester.runAsync(() => tester.tap(entry));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final window = find.byKey(const ValueKey('card-reveal-window'));
    expect(tester.getSize(window).height, lessThan(844), reason: '入场仍从弹窗行展开');
    await tester.pumpAndSettle();
    expect(find.byType(KoyzeDragToDismiss), findsNothing);
    final page = find.byKey(ValueKey(path));
    expect(tester.getRect(page), const Rect.fromLTWH(0, 0, 390, 844));
    return page;
  }

  testWidgets('平台接口和LX音源可以直接从设置列表打开并返回', (tester) async {
    final router = await openSettings(tester);
    for (final (label, path) in [
      ('Platform APIs', '/platform-apis'),
      ('LX sources', '/custom-source'),
    ]) {
      await tester.runAsync(() => tester.tap(find.text(label)));
      await tester.pumpAndSettle();
      expect(find.byType(KoyzeDragToDismiss), findsNothing);
      expect(find.byKey(ValueKey(path)), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
  });

  final window = find.byKey(const ValueKey('card-reveal-window'));
  void expectCentered(WidgetTester tester, Finder page) {
    final frame = tester.getRect(window);
    expect(frame.center, offsetMoreOrLessEquals(const Offset(195, 422)));
    expect(frame.width, inExclusiveRange(234, 390));
    expect(frame.height, inExclusiveRange(506.4, 844));
    expect(
      tester.getRect(page),
      rectMoreOrLessEquals(const Rect.fromLTWH(0, 0, 390, 844)),
    );
  }

  testWidgets('弹窗入口消失后，叠加子页再点返回仍然居中收拢', (tester) async {
    final router = await openSettings(tester);
    final page = await openFromSheet(
      tester,
      'Download settings',
      'Download manager',
      '/download',
    );
    unawaited(router.push('/terms'));
    await tester.pumpAndSettle();
    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CupertinoNavigationBarBackButton));
    await tester.pump();
    var width = 390.0;
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expectCentered(tester, page);
      final next = tester.getRect(window).width;
      expect(next, lessThan(width));
      width = next;
    }
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(find.text('Download settings'), findsOneWidget);
  });

  testWidgets('系统返回时弹窗子页居中收拢', (tester) async {
    await openSettings(tester);
    final page = await openFromSheet(
      tester,
      'Download settings',
      'Download manager',
      '/download',
    );
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    expectCentered(tester, page);
    await tester.pumpAndSettle();
    expect(page, findsNothing);
  });

  testWidgets('弹窗子页侧滑居中收拢，短滑后复位，长滑可退出', (tester) async {
    await openSettings(tester);
    final page = await openFromSheet(
      tester,
      'Download settings',
      'Download manager',
      '/download',
    );
    final state = tester.state(page);
    final gesture = await tester.startGesture(const Offset(8, 400));
    await gesture.moveBy(const Offset(30, 0));
    await gesture.moveBy(const Offset(35, 0));
    await tester.pump();
    expectCentered(tester, page);
    expect(tester.getRect(window).width, closeTo(390 - 65 * 0.4, 0.01));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.getRect(page), const Rect.fromLTWH(0, 0, 390, 844));
    expect(tester.state(page), same(state));
    await tester.dragFrom(const Offset(8, 400), const Offset(220, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expectCentered(tester, page);
    expect(tester.getRect(window).width, lessThan(390 - 220 * 0.4));
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(find.text('Download settings'), findsOneWidget);
  });

  testWidgets('真实设置页的行进入子界面，退出时走卡片 morph', (tester) async {
    final router = await openSettings(tester);

    // 条款行在设置列表最底部，先滚到它。
    final rowText = find.text('Terms of Use and Disclaimer');
    expect(rowText, findsNothing, reason: '条款行不应在首屏');
    await tester.scrollUntilVisible(rowText, 240);
    await tester.pumpAndSettle();
    expect(rowText, findsOneWidget);

    final rowRect = tester.getRect(rowText);

    // _SettingsNavTile 的真实点击：onTap 内部 await captureCardExpandOrigin
    // （含 GPU 回读），runAsync 让这段真异步在测试里跑完。
    await tester.runAsync(() async {
      await tester.tap(rowText);
    });
    await tester.pumpAndSettle();

    expect(find.text('条款页'), findsOneWidget, reason: '子界面应当被 push');

    // 退出：pop 之后窗口必须从全屏收拢回行矩形，落点行先隐藏后接棒。
    router.pop();
    await tester.pump();

    double sourceOpacity() => tester
        .widget<Opacity>(
          find.ancestor(of: rowText, matching: find.byType(Opacity)).first,
        )
        .opacity;

    expect(sourceOpacity(), 0, reason: '返回第一帧就应隐藏真实落点行，等 morph 收尾接棒');

    final transitionWindow = find.byKey(const ValueKey('card-reveal-window'));
    final heights = <double>[];
    for (var frame = 0; frame < 40; frame++) {
      for (final element in transitionWindow.evaluate()) {
        final box = element.renderObject;
        if (box is RenderBox && box.hasSize) heights.add(box.size.height);
      }
      await tester.pump(const Duration(milliseconds: 8));
    }

    expect(heights, isNotEmpty, reason: '退出转场期间转场窗口必须可见（morph 在跑）');
    expect(
      heights.first,
      greaterThan(rowRect.height + 50),
      reason: '退出起点应接近全屏高度',
    );
    expect(heights.last, lessThan(heights.first), reason: '窗口必须一路收拢，不能停在半空');
    expect(
      heights.any((h) => h > rowRect.height && h < heights.first - 10),
      isTrue,
      reason: '收拢过程必须有可感知的中间帧',
    );

    await tester.pumpAndSettle();
    expect(sourceOpacity(), 1, reason: '收尾后落点行必须恢复可见');
    expect(tester.takeException(), isNull);
  });
}
