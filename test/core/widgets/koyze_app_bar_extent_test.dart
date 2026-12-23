import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/theme/app_theme.dart';
import 'package:koyze/core/widgets/gradient_bar_backgrounds.dart';
import 'package:koyze/core/widgets/koyze_page_app_bar.dart';

void main() {
  group('koyzeAppBarExtent', () {
    testWidgets('页面自身 build context（CupertinoPageScaffold 之上）包含导航栏高度', (
      tester,
    ) async {
      double? measured;
      await tester.pumpWidget(
        CupertinoApp(
          theme: AppTheme.lightTheme(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(393, 852),
              padding: EdgeInsets.only(top: 40),
            ),
            child: Builder(
              builder: (outerContext) {
                measured = koyzeAppBarExtent(outerContext);
                return const CupertinoPageScaffold(
                  navigationBar: KoyzePageAppBar(title: '设置'),
                  child: SizedBox.expand(),
                );
              },
            ),
          ),
        ),
      );

      expect(measured, 40 + kMinInteractiveDimensionCupertino);
    });

    testWidgets('CupertinoPageScaffold 子树内不重复叠加导航栏高度（含 bottom）', (
      tester,
    ) async {
      double? measured;
      await tester.pumpWidget(
        CupertinoApp(
          theme: AppTheme.lightTheme(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(393, 852),
              padding: EdgeInsets.only(top: 40),
            ),
            child: CupertinoPageScaffold(
              navigationBar: const KoyzePageAppBar(
                title: '音源库',
                bottom: PreferredSize(
                  preferredSize: Size.fromHeight(44),
                  child: SizedBox(height: 44),
                ),
              ),
              child: Builder(
                builder: (bodyContext) {
                  measured = koyzeAppBarExtent(bodyContext);
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );

      expect(measured, 40 + kMinInteractiveDimensionCupertino + 44);
    });

    testWidgets('不透明导航栏（showGlassBackground: false）子树内返回 0', (
      tester,
    ) async {
      double? measured;
      await tester.pumpWidget(
        CupertinoApp(
          theme: AppTheme.lightTheme(),
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(393, 852),
              padding: EdgeInsets.only(top: 40),
            ),
            child: CupertinoPageScaffold(
              navigationBar: const KoyzePageAppBar(
                title: '听歌统计',
                showGlassBackground: false,
              ),
              child: Builder(
                builder: (bodyContext) {
                  measured = koyzeAppBarExtent(bodyContext);
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        ),
      );

      expect(measured, 0);
    });
  });
}
