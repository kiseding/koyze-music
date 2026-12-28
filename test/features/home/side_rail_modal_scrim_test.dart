import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/player_route_progress.dart';
import 'package:koyze/features/home/presentation/independent_side_rail.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';

void main() {
  testWidgets(
    '横屏侧栏模态遮罩仅在侧栏停靠（contentLeft > 0）时显示，全屏播放器展开时不叠加阴阳色',
    (tester) async {
      tester.view.physicalSize = const Size(844, 390);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final token = Object();
      addTearDown(() {
        RootModalScrimController.instance.remove(token);
        playerRouteProgress.value = 0.0;
      });

      await tester.pumpWidget(
        const ProviderScope(
          child: CupertinoApp(
            locale: Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: IndependentSideRail(
              child: CupertinoPageScaffold(child: Center(child: Text('body'))),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 正常横屏（侧栏停靠）：打开弹窗时左侧应有同步遮罩。
      RootModalScrimController.instance.update(token, 1.0);
      await tester.pump();
      expect(find.byKey(const ValueKey('side-rail-modal-scrim')), findsOneWidget);

      // 全屏播放器展开（contentLeft == 0）：Navigator 自身已覆盖全屏，
      // 左侧不得再叠加第二层遮罩。
      playerRouteProgress.value = 1.0;
      await tester.pump();
      expect(find.byKey(const ValueKey('side-rail-modal-scrim')), findsNothing);
    },
  );
}
