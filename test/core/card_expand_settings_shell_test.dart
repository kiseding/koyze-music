import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:koyze/core/card_expand.dart';

/// 复刻真实设置页的导航结构：设置是 StatefulShellRoute 的一个 tab 分支，
/// 子界面用 `parentNavigatorKey: rootNavigatorKey` push 到根导航器上，行
/// 组件先 `await captureCardExpandOrigin` 再 push（_SettingsNavTile 同款）。
///
/// 设置行子界面进入走卡片 morph；退出收回到源行锚点矩形：
/// 窗口内容按窗宽等比缩放、源行在下层持续可见，尾段无缝交棒给真实源行。
void main() {
  testWidgets('设置 tab 行进入的子界面，退出时仍走卡片 morph', (tester) async {
    debugResetCardExpandOrigins();
    addTearDown(debugResetCardExpandOrigins);

    final rootNavigatorKey = GlobalKey<NavigatorState>();
    final rowAnchor = GlobalKey();
    late final GoRouter router;

    router = GoRouter(
      navigatorKey: rootNavigatorKey,
      initialLocation: '/settings',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, navigationShell) => navigationShell,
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
                  builder: (context, state) => CupertinoPageScaffold(
                    child: ListView(
                      children: [
                        // _SettingsNavTile 的同款结构：外层
                        // CardExpandSourceVisibility + 内层 RepaintBoundary。
                        CardExpandSourceVisibility(
                          sourceKey: rowAnchor,
                          child: RepaintBoundary(
                            key: rowAnchor,
                            child: CupertinoListTile(
                              key: const ValueKey('terms-row'),
                              title: const Text('条款行'),
                              onTap: () {},
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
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
            const CupertinoPageScaffold(child: Text('条款页')),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(CupertinoApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    // _SettingsNavTile 的点击序列：先等捕获（含 GPU 快照）完成，再 push。
    final rowRect = tester.getRect(find.byKey(rowAnchor));
    await tester.runAsync(
      () => captureCardExpandOrigin(rowAnchor.currentContext!),
    );
    unawaited(router.push('/terms'));
    await tester.pump();
    await tester.pump();

    final transitionWindow = find.byKey(const ValueKey('card-reveal-window'));
    expect(
      transitionWindow,
      findsOneWidget,
      reason: '设置行进入的子界面应当做矩形 morph，而不是普通滑入',
    );
    await tester.pumpAndSettle();

    // 退出：pop 之后窗口收回源行矩形，源行保持可见。
    router.pop();
    await tester.pump();

    final source = find.byKey(rowAnchor);
    double sourceOpacity() => tester
        .widget<Opacity>(
          find.ancestor(of: source, matching: find.byType(Opacity)).first,
        )
        .opacity;

    expect(sourceOpacity(), 1, reason: '等比例缩放关闭时下层源行保持可见，不留空白缺口');

    // 逐帧记录窗口矩形：必须从全屏一路收回源行锚点矩形，源行全程可见。
    final rects = <Rect>[];
    for (var frame = 0; frame < 40; frame++) {
      for (final element in transitionWindow.evaluate()) {
        final box = element.renderObject;
        if (box is RenderBox && box.hasSize) {
          rects.add(box.localToGlobal(Offset.zero) & box.size);
        }
      }
      expect(sourceOpacity(), 1, reason: '第 $frame 帧源行必须可见');
      await tester.pump(const Duration(milliseconds: 8));
    }

    expect(rects, isNotEmpty, reason: '退出转场期间转场窗口必须可见（morph 在跑）');
    expect(rects.first.height, greaterThan(rowRect.height + 50), reason: '退出起点应接近全屏高度');
    expect(rects.last.height, lessThan(rects.first.height), reason: '窗口高度必须一路收回源行');
    expect(rects.last.height, closeTo(rowRect.height, rowRect.height * 0.5 + 20), reason: '窗口最终高度应落回源行矩形高度');

    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
