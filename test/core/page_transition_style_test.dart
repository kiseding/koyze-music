import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koyze/core/card_expand.dart';
import 'package:koyze/core/page_transition_style.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/features/settings/domain/settings_reset.dart';
import 'package:koyze/features/settings/presentation/settings_notifiers.dart';

double _ratio(Rect r) => r.width / r.height;

void main() {
  const fullRect = Rect.fromLTWH(0, 0, 400, 800);
  const sourceRect = Rect.fromLTWH(24, 180, 352, 72);
  const miniBar = Rect.fromLTWH(10, 720, 380, 64);

  tearDown(() {
    activePageTransitionStyle = PageTransitionStyle.anchorShrink;
  });

  test('5 种预设齐全，fromStorage 往返且未知值回退默认锚点缩回', () {
    expect(PageTransitionStyle.values.length, 5);
    expect(
      PageTransitionStyle.values.toSet(),
      containsAll(<PageTransitionStyle>[
        PageTransitionStyle.anchorShrink,
        PageTransitionStyle.proportionalScale,
        PageTransitionStyle.sheetDrop,
        PageTransitionStyle.fadeThrough,
        PageTransitionStyle.slidePush,
      ]),
    );
    for (final style in PageTransitionStyle.values) {
      expect(PageTransitionStyle.fromStorage(style.name), style);
    }
    expect(
      PageTransitionStyle.fromStorage(null),
      PageTransitionStyle.anchorShrink,
    );
    expect(
      PageTransitionStyle.fromStorage('bogus'),
      PageTransitionStyle.anchorShrink,
    );
  });

  group('卡片页关闭窗口几何', () {
    test('anchorShrink 精确收回到源矩形锚点', () {
      final start = cardWindowCloseFrame(
        style: PageTransitionStyle.anchorShrink,
        fullRect: fullRect,
        sourceRect: sourceRect,
        dismissT: 0,
      );
      final mid = cardWindowCloseFrame(
        style: PageTransitionStyle.anchorShrink,
        fullRect: fullRect,
        sourceRect: sourceRect,
        dismissT: 0.5,
      );
      final end = cardWindowCloseFrame(
        style: PageTransitionStyle.anchorShrink,
        fullRect: fullRect,
        sourceRect: sourceRect,
        dismissT: 1,
      );
      expect(start.rect, fullRect);
      expect(end.rect.left, closeTo(sourceRect.left, 0.01));
      expect(end.rect.top, closeTo(sourceRect.top, 0.01));
      expect(end.rect.width, closeTo(sourceRect.width, 0.01));
      expect(end.rect.height, closeTo(sourceRect.height, 0.01));
      expect(mid.rect.width, lessThan(fullRect.width));
      expect(mid.rect.width, greaterThan(sourceRect.width));
      expect(end.radius, kTransitionClosingRadius);
    });

    test('proportionalScale 保持屏幕比例缩到 0.56，不收成源行尺寸', () {
      final mid = cardWindowCloseFrame(
        style: PageTransitionStyle.proportionalScale,
        fullRect: fullRect,
        sourceRect: sourceRect,
        dismissT: 0.5,
      );
      final end = cardWindowCloseFrame(
        style: PageTransitionStyle.proportionalScale,
        fullRect: fullRect,
        sourceRect: sourceRect,
        dismissT: 1,
      );
      expect(end.rect.width, closeTo(fullRect.width * 0.56, 0.01));
      expect(end.rect.height, closeTo(fullRect.height * 0.56, 0.01));
      expect(_ratio(mid.rect), closeTo(_ratio(fullRect), 0.001));
      expect(_ratio(end.rect), closeTo(_ratio(fullRect), 0.001));
      expect((end.rect.center - sourceRect.center).distance, lessThan(200));
      expect(mid.reveal, closeTo(1.0, 0.001));
      expect(end.reveal, 0.0);
    });

    test('sheetDrop 窗口向下滑落且等比缩小', () {
      Rect? prev;
      for (final t in <double>[0.0, 0.2, 0.4, 0.6, 0.8, 1.0]) {
        final frame = cardWindowCloseFrame(
          style: PageTransitionStyle.sheetDrop,
          fullRect: fullRect,
          sourceRect: sourceRect,
          dismissT: t,
        );
        expect(_ratio(frame.rect), closeTo(_ratio(fullRect), 0.001));
        if (prev != null) {
          expect(frame.rect.top, greaterThan(prev.top));
          expect(frame.rect.width, lessThan(prev.width));
        }
        prev = frame.rect;
      }
    });

    test('fadeThrough 从开头就连续淡出，仅轻微后退缩小', () {
      final early = cardWindowCloseFrame(
        style: PageTransitionStyle.fadeThrough,
        fullRect: fullRect,
        sourceRect: sourceRect,
        dismissT: 0.2,
      );
      final end = cardWindowCloseFrame(
        style: PageTransitionStyle.fadeThrough,
        fullRect: fullRect,
        sourceRect: sourceRect,
        dismissT: 1,
      );
      expect(early.reveal, lessThan(1.0));
      expect(early.reveal, greaterThan(0.7));
      expect(end.reveal, 0.0);
      expect(end.rect.width, closeTo(fullRect.width * 0.90, 0.5));
    });

    test('slidePush 窗口保持全屏尺寸横向平推出屏，无缩放无淡出', () {
      final mid = cardWindowCloseFrame(
        style: PageTransitionStyle.slidePush,
        fullRect: fullRect,
        sourceRect: sourceRect,
        dismissT: 0.5,
      );
      final end = cardWindowCloseFrame(
        style: PageTransitionStyle.slidePush,
        fullRect: fullRect,
        sourceRect: sourceRect,
        dismissT: 1,
      );
      expect(mid.rect.size, fullRect.size);
      expect(mid.rect.left, greaterThan(0));
      expect(mid.reveal, 1.0);
      expect(mid.radius, 0.0);
      expect(end.rect.left, closeTo(fullRect.width, 0.5));
      expect(end.rect.size, fullRect.size);
    });
  });

  group('歌词页收拢窗口几何', () {
    test('anchorShrink 收进底部迷你栏胶囊', () {
      final end = lyricCollapseWindowFrame(
        style: PageTransitionStyle.anchorShrink,
        fullRect: fullRect,
        collapseTarget: miniBar,
        progress: 0,
      );
      expect(end.rect.left, closeTo(miniBar.left, 0.01));
      expect(end.rect.top, closeTo(miniBar.top, 0.01));
      expect(end.rect.width, closeTo(miniBar.width, 0.01));
      expect(end.rect.height, closeTo(miniBar.height, 0.01));
    });

    test('proportionalScale 歌词收拢到 0.56 比例窗口', () {
      final end = lyricCollapseWindowFrame(
        style: PageTransitionStyle.proportionalScale,
        fullRect: fullRect,
        collapseTarget: miniBar,
        progress: 0,
      );
      expect(end.rect.width, closeTo(fullRect.width * 0.56, 0.01));
      expect(end.rect.height, closeTo(fullRect.height * 0.56, 0.01));
      expect(_ratio(end.rect), closeTo(_ratio(fullRect), 0.001));
    });

    test('slidePush 歌词页向右滑出屏幕外', () {
      final end = lyricCollapseWindowFrame(
        style: PageTransitionStyle.slidePush,
        fullRect: fullRect,
        collapseTarget: miniBar,
        progress: 0,
      );
      expect(end.rect.left, closeTo(fullRect.width, 0.5));
      expect(end.rect.size, fullRect.size);
      expect(end.reveal, 1.0);
      expect(end.radius, 0.0);
    });
  });

  test('PageTransitionStyleNotifier 默认当前锚点缩回，持久化并同步全局开关', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    expect(kResettablePreferenceKeys, contains('page_transition_style'));

    final notifier = PageTransitionStyleNotifier(storage: () async => storage);
    await Future<void>.delayed(Duration.zero);
    expect(notifier.value, PageTransitionStyle.anchorShrink);
    expect(activePageTransitionStyle, PageTransitionStyle.anchorShrink);

    await notifier.setStyle(PageTransitionStyle.proportionalScale);
    expect(storage.getString('page_transition_style'), 'proportionalScale');
    expect(activePageTransitionStyle, PageTransitionStyle.proportionalScale);

    final reloaded = PageTransitionStyleNotifier(storage: () async => storage);
    await Future<void>.delayed(Duration.zero);
    expect(reloaded.value, PageTransitionStyle.proportionalScale);
    expect(activePageTransitionStyle, PageTransitionStyle.proportionalScale);
  });

  testWidgets('普通二级页在非手势返回时响应所选预设', (tester) async {
    Future<void> openAndPop(PageTransitionStyle style) async {
      activePageTransitionStyle = style;
      await tester.pumpWidget(
        CupertinoApp(
          home: Builder(
            builder: (context) => CupertinoButton(
              onPressed: () => Navigator.of(context).push(
                expandablePage(
                  const ValueKey('styled-plain-page'),
                  const ColoredBox(
                    key: ValueKey('styled-plain-body'),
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
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pump();
    }

    // 1. 上一版等比缩放：最小比例接近 0.56，且 sx == sy。
    await openAndPop(PageTransitionStyle.proportionalScale);
    final proportionalScales = <double>[];
    for (var i = 0; i < 24; i++) {
      for (final element
          in find
              .ancestor(
                of: find.byKey(const ValueKey('styled-plain-body')),
                matching: find.byType(Transform),
              )
              .evaluate()) {
        final m = (element.widget as Transform).transform.storage;
        if (m[0] < 0.999) {
          expect(m[5], closeTo(m[0], 0.0001));
          proportionalScales.add(m[0]);
          break;
        }
      }
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(proportionalScales, isNotEmpty);
    expect(
      proportionalScales.reduce((a, b) => a < b ? a : b),
      closeTo(0.56, 0.05),
    );
    await tester.pumpAndSettle();

    // 2. 经典平推：出现非零 FractionalTranslation.dx，页面不做整体缩小。
    await openAndPop(PageTransitionStyle.slidePush);
    var maxSlideDx = 0.0;
    for (var i = 0; i < 20; i++) {
      for (final element
          in find
              .ancestor(
                of: find.byKey(const ValueKey('styled-plain-body')),
                matching: find.byType(FractionalTranslation),
              )
              .evaluate()) {
        final dx = (element.widget as FractionalTranslation).translation.dx;
        if (dx > maxSlideDx) maxSlideDx = dx;
      }
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(maxSlideDx, greaterThan(0.3));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
