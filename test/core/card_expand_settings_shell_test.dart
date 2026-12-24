import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:koyze/core/card_expand.dart';

/// 复刻真实设置页的导航结构：设置是 StatefulShellRoute 的一个 tab 分支，
/// 子界面用 `parentNavigatorKey: rootNavigatorKey` push 到根导航器上，行
/// 组件先 `await captureCardExpandOrigin` 再 push（_SettingsNavTile 同款）。
///
/// 设置行子界面进入走卡片 morph；退出走整页等比例缩放：
/// 窗口宽高按同一比例收缩、源行在下层持续可见，而不是普通横向滑出。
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

    // 退出：pop 之后窗口按屏幕原宽高比等比例缩小，源行保持可见。
    router.pop();
    await tester.pump();

    final source = find.byKey(rowAnchor);
    double sourceOpacity() => tester
        .widget<Opacity>(
          find.ancestor(of: source, matching: find.byType(Opacity)).first,
        )
        .opacity;

    expect(sourceOpacity(), 1, reason: '等比例缩放关闭时下层源行保持可见，不留空白缺口');

    // 逐帧记录窗口宽高：必须从全屏一路等比缩小，且宽高比恒定。
    final widths = <double>[];
    final heights = <double>[];
    for (var frame = 0; frame < 40; frame++) {
      for (final element in transitionWindow.evaluate()) {
        final box = element.renderObject;
        if (box is RenderBox && box.hasSize) {
          widths.add(box.size.width);
          heights.add(box.size.height);
        }
      }
      expect(sourceOpacity(), 1, reason: '第 $frame 帧源行必须可见');
      await tester.pump(const Duration(milliseconds: 8));
    }

    expect(heights, isNotEmpty, reason: '退出转场期间转场窗口必须可见（morph 在跑）');
    expect(
      heights.first,
      greaterThan(rowRect.height + 50),
      reason: '退出起点应接近全屏高度',
    );
    expect(heights.last, lessThan(heights.first), reason: '窗口必须一路缩小，不能停在半空');
    expect(widths.last, lessThan(widths.first), reason: '宽度必须随高度同步缩小（等比例缩放）');
    final initialAspect = widths.first / heights.first;
    for (var i = 0; i < heights.length; i++) {
      final aspect = widths[i] / heights[i];
      expect(
        aspect,
        closeTo(initialAspect, initialAspect * 0.02),
        reason: '第 $i 帧窗口宽高比必须恒定（等比例缩放）',
      );
    }

    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
