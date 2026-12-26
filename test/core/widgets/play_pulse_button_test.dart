import 'package:flutter/cupertino.dart';
import 'package:flutter_sficon/flutter_sficon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/theme/app_colors.dart';
import 'package:koyze/core/widgets/play_pulse_button.dart';

void main() {
  testWidgets('播放与暂停跟随明暗主题，使用柔和前景色并保留强调色圆底与对比度', (tester) async {
    const black = CupertinoColors.black;
    const white = CupertinoColors.white;
    const darkInk = AppColors.playbackDarkInk;
    const lightInk = AppColors.playbackLightInk;
    const blue = Color(0xFF007AFF);
    for (final (brightness, accent, expected) in [
      (Brightness.light, blue, darkInk),
      (Brightness.dark, blue, lightInk),
      (Brightness.dark, const Color(0xFF1DB954), lightInk),
      (Brightness.dark, const Color(0xFFFF9500), lightInk),
      (Brightness.dark, const Color(0xFF999999), lightInk),
      (Brightness.dark, white, darkInk),
      (Brightness.light, black, lightInk),
    ]) {
      for (final playing in [false, true]) {
        await tester.pumpWidget(
          CupertinoApp(
            theme: CupertinoThemeData(
              brightness: brightness,
              primaryColor: accent,
              primaryContrastingColor: accent == white ? black : white,
            ),
            home: Center(
              child: PlayPulseButton(isPlaying: playing, onPressed: () {}),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.widget<SFIcon>(find.byType(SFIcon)).color, expected);
        final circle = tester.widget<DecoratedBox>(
          find.descendant(
            of: find.byType(PlayPulseButton),
            matching: find.byType(DecoratedBox),
          ),
        );
        expect((circle.decoration as BoxDecoration).color, accent);
      }
    }
  });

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
