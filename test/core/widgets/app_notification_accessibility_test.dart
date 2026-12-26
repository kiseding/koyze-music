import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/app_notification.dart';

import '../../test_helpers/icon_finder.dart';
void main() {
  testWidgets('error notification is a live region with keyboard dismiss', (
    tester,
  ) async {
    await tester.pumpWidget(
      const CupertinoApp(
        home: AppNotificationHost(child: CupertinoPageScaffold(child: Text('content'))),
      ),
    );

    expect(
      showAppNotification('无法收藏', type: AppNotificationType.error),
      isTrue,
    );
    await tester.pump();

    final liveRegion = tester
        .widgetList<Semantics>(find.byType(Semantics))
        .singleWhere((widget) => widget.properties.liveRegion == true);
    expect(liveRegion.properties.label, 'Error: 无法收藏');
    expect(liveRegion.properties.onDismiss, isNotNull);
    expect(findKoyzeIcon(CupertinoIcons.xmark), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('无法收藏'), findsNothing);
  });

  /// 生产环境的挂载位置：`MaterialApp.builder` 里，也就是 Navigator **之上**。
  /// 那里没有 Overlay 祖先，横幅内任何 Tooltip 都会抛
  /// `No Overlay widget found`，debug 下整页变红屏。
  ///
  /// 上面的测试用的是 `home:`（Navigator 内部，有 Overlay），所以历史上
  /// 一直是通过的——这个用例专门按生产的结构挡回归。
  testWidgets('banner survives without an Overlay ancestor', (tester) async {
    await tester.pumpWidget(
      CupertinoApp(
        builder: (context, child) =>
            AppNotificationHost(child: child ?? const SizedBox.shrink()),
        home: const CupertinoPageScaffold(child: Text('content')),
      ),
    );

    expect(showAppNotification('已收藏'), isTrue);
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.text('已收藏'), findsOneWidget);
  });

  testWidgets('只有从通知区域上滑才关闭，短拖回弹，下滑和区域外滑动都不关闭', (tester) async {
    await tester.pumpWidget(
      const CupertinoApp(
        home: AppNotificationHost(
          child: CupertinoPageScaffold(child: SizedBox.shrink()),
        ),
      ),
    );
    showAppNotification('上滑关闭');
    await tester.pumpAndSettle();
    final banner = find.text('上滑关闭');
    final original = tester.getCenter(banner);
    await tester.dragFrom(const Offset(50, 180), const Offset(0, -120));
    await tester.drag(banner, const Offset(0, 70));
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(original);
    await drag.moveBy(const Offset(0, -22));
    await tester.pump();
    expect(tester.getCenter(banner).dy, lessThan(original.dy));
    await drag.up();
    await tester.pumpAndSettle();
    expect(tester.getCenter(banner), original);
    await tester.drag(
      findKoyzeIcon(CupertinoIcons.info_circle),
      const Offset(0, -65),
    );
    await tester.pumpAndSettle();
    expect(banner, findsNothing);
  });

  testWidgets('notification timeout pauses while focused', (tester) async {
    await tester.pumpWidget(
      const CupertinoApp(
        home: AppNotificationHost(child: CupertinoPageScaffold(child: Text('content'))),
      ),
    );

    expect(showAppNotification('处理中'), isTrue);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('处理中'), findsOneWidget);
  });

  testWidgets('notification stays readable then dismisses automatically', (
    tester,
  ) async {
    await tester.pumpWidget(
      const CupertinoApp(
        home: AppNotificationHost(child: CupertinoPageScaffold(child: Text('content'))),
      ),
    );

    expect(showAppNotification('已更新'), isTrue);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('已更新'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('已更新'), findsNothing);
  });
}
