import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:koyze/core/card_expand.dart';

/// 记录被 push 的路由，用来判断转场走的是哪一条分支。
class _RouteRecorder extends NavigatorObserver {
  final List<Route<dynamic>> pushed = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route);
    super.didPush(route, previousRoute);
  }

  /// 只有拿到源矩形的页面才会被设成非不透明（做矩形 morph）；
  /// 拿不到就是普通不透明页 + 上滑淡入。
  bool get lastOpaque => (pushed.last as ModalRoute<dynamic>).opaque;
}

/// 模拟「卡片 / 设置行」：点一下先记住自己的矩形，再跳到 [path]。
class _Opener extends StatelessWidget {
  const _Opener({
    required this.label,
    required this.path,
    required this.anchor,
  });

  final String label;
  final String path;
  final GlobalKey anchor;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: CardExpandSourceVisibility(
        sourceKey: anchor,
        child: RepaintBoundary(
          key: anchor,
          child: CupertinoButton(
            onPressed: () async {
              await captureCardExpandOrigin(anchor.currentContext!);
              if (context.mounted) unawaited(context.push(path));
            },
            child: Text(label),
          ),
        ),
      ),
    );
  }
}

void main() {
  testWidgets('嵌套层级里的页面也能拿到展开原点', (tester) async {
    debugResetCardExpandOrigins();
    addTearDown(debugResetCardExpandOrigins);

    final recorder = _RouteRecorder();
    final parentAnchor = GlobalKey();
    final childAnchor = GlobalKey();
    final router = GoRouter(
      observers: [recorder],
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => CupertinoPageScaffold(
            child: _Opener(
              label: 'open-parent',
              path: '/parent',
              anchor: parentAnchor,
            ),
          ),
        ),
        GoRoute(
          path: '/parent',
          pageBuilder: (context, state) => expandablePage(
            state.pageKey,
            CupertinoPageScaffold(
              child: _Opener(
                label: 'open-child',
                path: '/child',
                anchor: childAnchor,
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/child',
          pageBuilder: (context, state) => expandablePage(
            state.pageKey,
            const CupertinoPageScaffold(child: Text('child')),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(CupertinoApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    Future<void> open(GlobalKey anchor, String path) async {
      await tester.runAsync(
        () => captureCardExpandOrigin(anchor.currentContext!),
      );
      unawaited(router.push(path));
      await tester.pump();
      await tester.pump();
      expect(
        find.byWidgetPredicate((w) => w is RawImage && w.image != null),
        findsOneWidget,
        reason: '测试必须捕获到真实的原行快照',
      );
      await tester.pumpAndSettle();
    }

    await open(parentAnchor, '/parent');
    expect(recorder.lastOpaque, isFalse, reason: '第一层应当从卡片矩形展开');

    // 模拟立即导航的卡片：几何先消费，GPU 回读在路由建好以后才发布。
    await tester.runAsync(() async {
      final capture = captureCardExpandOrigin(childAnchor.currentContext!);
      unawaited(router.push('/child'));
      await tester.pump();
      await capture;
    });
    await tester.pumpAndSettle();
    expect(find.text('child'), findsOneWidget);
    // 关键：改栈时整栈的 pageBuilder 都会重跑，祖先页先跑。若祖先把这次
    // 新记录的原点消费掉，第三层（设置 → 本地音乐 → 文件管理）就永远只能
    // 上滑淡入——和别的设置页手感对不上。
    expect(recorder.lastOpaque, isFalse, reason: '祖先页不能抢走子页的展开原点');

    double opacityOf(Finder child) => tester
        .widget<Opacity>(
          find.ancestor(of: child, matching: find.byType(Opacity)).first,
        )
        .opacity;

    Future<void> popAndCheck(GlobalKey anchor) async {
      final source = find.byKey(anchor);
      final sourceRect = tester.getRect(source);
      final transitionWindow = find.byKey(const ValueKey('card-reveal-window'));
      expect(opacityOf(source), 1);
      router.pop();
      await tester.pump();

      // 缩回锚点关闭：源行在下层持续可见，子页窗口从全屏收回源按钮矩形。
      // 下层父页静止全屏态也有同名 key，过滤掉尺寸等于屏幕的窗口只看正在收拢的窗口。
      expect(cardExpandSourceHidden.value, isFalse);
      final screenSize =
          tester.view.physicalSize / tester.view.devicePixelRatio;
      final rects = <Rect>[];
      for (var frame = 0; frame < 50; frame++) {
        expect(opacityOf(source), 1, reason: '第 $frame 帧源行必须保持可见');
        for (final element in transitionWindow.evaluate()) {
          final box = element.renderObject;
          if (box is RenderBox && box.hasSize && box.size.height > 0) {
            final r = box.localToGlobal(Offset.zero) & box.size;
            if ((r.height - screenSize.height).abs() > 1 ||
                (r.width - screenSize.width).abs() > 1) {
              rects.add(r);
            }
          }
        }
        await tester.pump(const Duration(milliseconds: 4));
      }
      await tester.pumpAndSettle();
      expect(rects, isNotEmpty, reason: '关闭途中必须渲染收回锚点的 morph 窗口');
      final last = rects.last;
      expect(last.width, closeTo(sourceRect.width, sourceRect.width * 0.2 + 8));
      expect(last.height, closeTo(sourceRect.height, sourceRect.height * 0.5 + 12));
      expect(
        (last.center - sourceRect.center).distance,
        lessThan(30),
        reason: '窗口中心最终应落回源按钮矩形中心',
      );
      expect(opacityOf(source), 1);
    }

    final gesture = await tester.startGesture(const Offset(8, 240));
    await gesture.moveBy(const Offset(48, 0));
    await gesture.moveBy(const Offset(48, 0));
    await tester.pump();
    expect(opacityOf(find.byKey(childAnchor)), 1, reason: '侧滑期间源行保持可见');
    expect(opacityOf(find.byKey(parentAnchor)), 1, reason: '不影响上一层的落点');
    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(find.text('child'), findsOneWidget);
    expect(opacityOf(find.byKey(childAnchor)), 1, reason: '取消侧滑后子页回到全屏');

    await popAndCheck(childAnchor);
    await popAndCheck(parentAnchor);
  });
}
