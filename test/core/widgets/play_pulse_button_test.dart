import 'package:flutter/cupertino.dart';
import 'package:flutter_sficon/flutter_sficon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/play_pulse_button.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

void main() {
  testWidgets('迷你和全屏播放按钮切换时，播放和暂停图标都在圆心', (tester) async {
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
        final icon = find.byType(SFIcon);
        expect(
          tester.widget<SFIcon>(icon).icon,
          playing ? SFIcons.sf_pause_fill : SFIcons.sf_play_fill,
        );
        expect(
          (tester.getCenter(icon) - tester.getCenter(button)).distance,
          lessThan(0.5),
          reason: '图标视觉中心必须与按钮圆心重合',
        );
        expect(tester.getSize(icon).longestSide, lessThan(size));
      }
    }
  });

  testWidgets('播放键与切歌键使用液态玻璃材质并正确响应点击', (tester) async {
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

    expect(find.byType(GlassButton), findsNWidgets(2));

    await tester.tap(find.byType(PlayPulseButton));
    await tester.pumpAndSettle();
    expect(playTaps, 1);

    final skipSemantics = tester.getSemantics(find.bySemanticsLabel('下一首'));
    expect(skipSemantics.flagsCollection.isButton, isTrue);
    await tester.tap(find.byType(GlassSkipButton));
    await tester.pumpAndSettle();
    expect(skipTaps, 1);

    // 禁用态不响应点击。
    await tester.pumpWidget(
      const CupertinoApp(
        home: Center(
          child: GlassSkipButton(
            icon: CupertinoIcons.backward_end_fill,
            semanticLabel: '上一首',
            onPressed: null,
            enabled: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(GlassSkipButton));
    await tester.pumpAndSettle();
    expect(skipTaps, 1);
  });
}
