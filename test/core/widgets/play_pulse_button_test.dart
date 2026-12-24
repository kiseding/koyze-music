import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/liquid_glass_icon.dart';
import 'package:koyze/core/widgets/play_pulse_button.dart';

void main() {
  testWidgets('迷你和全屏播放键切换时玻璃三角与双竖条居中，且没有圆形玻璃底', (tester) async {
    for (final size in [38.0, 64.0]) {
      for (final playing in [false, true, false]) {
        await tester.pumpWidget(
          CupertinoApp(
            home: Center(
              child: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(2)),
                child: PlayPulseButton(
                  isPlaying: playing,
                  onPressed: () {},
                  size: size,
                  iconSize: size == 38 ? 25 : 34,
                  mini: size == 38,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final button = find.byType(PlayPulseButton);
        final glyph = find.byType(LiquidGlassIconGlyph);
        expect(glyph, findsOneWidget);
        final glyphWidget = tester.widget<LiquidGlassIconGlyph>(glyph);
        expect(
          glyphWidget.kind,
          playing ? LiquidGlassIconKind.pause : LiquidGlassIconKind.play,
        );
        expect(
          (tester.getCenter(glyph) - tester.getCenter(button)).distance,
          lessThan(0.01),
          reason: '玻璃图标必须与按钮热区圆心重合',
        );
        expect(tester.getSize(glyph).longestSide, size);

        // 液态玻璃在图标图案本身：按钮内不允许再出现圆形玻璃底托或实心圆背景。
        expect(
          find.descendant(of: button, matching: find.byType(Container)),
          findsNothing,
        );
        expect(
          find.descendant(
            of: button,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is DecoratedBox &&
                  w.decoration is BoxDecoration &&
                  (w.decoration as BoxDecoration).shape == BoxShape.circle,
            ),
          ),
          findsNothing,
          reason: '播放键不能有圆形背景装饰',
        );
      }
    }
  });

  testWidgets('切歌键按上一首/下一首映射玻璃符号轮廓', (tester) async {
    for (final (icon, kind) in [
      (CupertinoIcons.backward_end_fill, LiquidGlassIconKind.previous),
      (CupertinoIcons.forward_end_fill, LiquidGlassIconKind.next),
    ]) {
      await tester.pumpWidget(
        CupertinoApp(
          home: Center(
            child: GlassSkipButton(
              icon: icon,
              semanticLabel: 'skip',
              onPressed: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final glyph = tester.widget<LiquidGlassIconGlyph>(
        find.byType(LiquidGlassIconGlyph),
      );
      expect(glyph.kind, kind);
      expect(tester.getSize(find.byType(GlassSkipButton)), const Size(50, 50));
    }
  });

  testWidgets('玻璃播放/切歌键响应点击、键盘与禁用态', (tester) async {
    var playTaps = 0;
    var skipTaps = 0;
    await tester.pumpWidget(
      CupertinoApp(
        home: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PlayPulseButton(isPlaying: false, onPressed: () => playTaps++),
              const SizedBox(width: 12),
              GlassSkipButton(
                icon: CupertinoIcons.forward_end_fill,
                semanticLabel: '下一首',
                onPressed: () => skipTaps++,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(PlayPulseButton));
    await tester.pumpAndSettle();
    expect(playTaps, 1);

    final skipSemantics = tester.getSemantics(find.bySemanticsLabel('下一首'));
    expect(skipSemantics.flagsCollection.isButton, isTrue);
    await tester.tap(find.byType(GlassSkipButton));
    await tester.pumpAndSettle();
    expect(skipTaps, 1);

    await tester.tap(find.byType(GlassSkipButton));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(skipTaps, 3, reason: '切歌键聚焦后 Enter 也应触发一次');

    await tester.pumpWidget(
      CupertinoApp(
        home: Center(
          child: GlassSkipButton(
            icon: CupertinoIcons.backward_end_fill,
            semanticLabel: '上一首',
            onPressed: () => skipTaps++,
            enabled: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(GlassSkipButton));
    await tester.pumpAndSettle();
    expect(skipTaps, 3);
  });
}
