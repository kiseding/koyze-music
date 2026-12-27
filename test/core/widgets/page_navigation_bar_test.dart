import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/koyze_modal.dart';
import 'package:koyze/core/widgets/liquid_glass.dart';
import 'package:koyze/core/widgets/page_navigation_bar.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';

/// 页码选择弹窗：块要够大，且不能被安全区撑出上下空白。
///
/// 之前 GridView 没显式给 padding，滚动组件默认会把 `MediaQuery.padding`
/// 的上下安全区当成内边距吃掉（刘海屏 47 + 34），弹窗里就成了标题下面
/// 空一大块、最后一个块下面再空一块。
Future<void> _openPicker(WidgetTester tester, {int pageCount = 20}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MediaQuery(
      data: const MediaQueryData(
        size: Size(390, 844),
        padding: EdgeInsets.only(top: 47, bottom: 34),
        viewPadding: EdgeInsets.only(top: 47, bottom: 34),
      ),
      child: CupertinoApp(
        home: CupertinoPageScaffold(child: Align(
            alignment: Alignment.bottomCenter,
            child: PageNavigationBar(
              pageIndex: 0,
              pageCount: pageCount,
              onPageChanged: (_) {},
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byType(CupertinoButton).at(1));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('page blocks stay compact on a phone width', (tester) async {
    await _openPicker(tester);

    final block = find
        .ancestor(of: find.text('1'), matching: find.byType(DecoratedBox))
        .first;
    final size = tester.getSize(block);
    // 390 宽的屏幕上下限：块要能舒服点中，但也别撑成大方块
    // （4 列时是 65×52，明显偏大）。
    expect(size.width, inInclusiveRange(44, 58));
    expect(size.height, inInclusiveRange(38, 50));
  });

  testWidgets('the grid does not inherit the vertical safe area', (
    tester,
  ) async {
    await _openPicker(tester);

    final title = find
        .descendant(of: find.byType(KoyzeDialog), matching: find.byType(Text))
        .first;
    final firstBlock = find
        .ancestor(of: find.text('1'), matching: find.byType(DecoratedBox))
        .first;

    final gap = tester.getRect(firstBlock).top - tester.getRect(title).bottom;
    // 标题与网格之间只有 8pt 的固定间距；超过 30 说明网格把安全区吃进来了。
    expect(gap, lessThan(30));
  });

  testWidgets('the last row is never clipped in half', (tester) async {
    await _openPicker(tester, pageCount: 23);

    final lastBlock = find
        .ancestor(of: find.text('23'), matching: find.byType(DecoratedBox))
        .first;
    // 网格高度按整行算：最后一个页码块要完整落在可视区域内。
    final grid = tester.getRect(find.byType(GridView));
    expect(
      tester.getRect(lastBlock).bottom,
      lessThanOrEqualTo(grid.bottom + 0.5),
    );
  });

  testWidgets('tapping a page reports the zero-based index', (tester) async {
    var picked = -1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      CupertinoApp(
        home: CupertinoPageScaffold(child: Align(
            alignment: Alignment.bottomCenter,
            child: PageNavigationBar(
              pageIndex: 0,
              pageCount: 20,
              onPageChanged: (index) => picked = index,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(CupertinoButton).at(1));
    await tester.pumpAndSettle();

    await tester.tap(find.text('7'));
    await tester.pumpAndSettle();

    expect(picked, 6);
  });

  testWidgets('aligns pill bottom with landscape side rail chrome gap', (
    tester,
  ) async {
    const viewport = Size(874, 402);
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(558, 402),
          // 模拟 CupertinoPageScaffold 把导航栏高度写进 padding.top，
          // 而真实系统顶部安全区 viewPadding.top 为 0 的场景。
          padding: EdgeInsets.only(top: 56, bottom: 21),
          viewPadding: EdgeInsets.only(bottom: 21),
        ),
        child: SideRailTransitionScope(
          fullRailWidth: 254,
          trailingSafeInset: 62,
          chromeBottomGap: 14,
          active: false,
          child: CupertinoApp(
            home: CupertinoPageScaffold(
              navigationBar: const CupertinoNavigationBar(middle: Text('收藏')),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: PageNavigationBar(
                  pageIndex: 0,
                  pageCount: 18,
                  onPageChanged: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final pillRect = tester.getRect(find.byType(LiquidGlassSurface));
    final expectedBottomGap = landscapeChromeBottomGap(
      viewportHeight: 402,
      systemTopInset: 0,
      systemBottomInset: 21,
    );
    expect(402 - pillRect.bottom, closeTo(expectedBottomGap, 0.5));
  });
}
