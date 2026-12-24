import 'package:flutter/cupertino.dart';
import 'package:flutter_sficon/flutter_sficon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/play_pulse_button.dart';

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
        expect(tester.getCenter(icon), tester.getCenter(button));
        expect(tester.getSize(icon).longestSide, lessThan(size));
      }
    }
  });
}
