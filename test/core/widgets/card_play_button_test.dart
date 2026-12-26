import 'package:flutter/cupertino.dart';
import 'package:flutter_sficon/flutter_sficon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/card_play_button.dart';
import 'package:koyze/core/widgets/koyze_icon.dart';

void main() {
  testWidgets('tap immediately triggers play and visible feedback', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      CupertinoApp(
        home: CupertinoPageScaffold(child: CardPlayButton(
            color: CupertinoColors.systemGreen,
            backgroundColor: CupertinoColors.systemGreen,
            onPressed: () => taps++,
            icon: const Icon(CupertinoIcons.play_fill),
          ),
        ),
      ),
    );

    expect(
      tester
          .widget<Opacity>(
            find.byKey(const ValueKey('card-play-feedback-ring')),
          )
          .opacity,
      0,
    );

    await tester.tap(find.byType(CardPlayButton));
    await tester.pump();

    expect(taps, 1);
    expect(
      tester
          .widget<Opacity>(
            find.byKey(const ValueKey('card-play-feedback-ring')),
          )
          .opacity,
      greaterThan(0),
    );

    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Opacity>(
            find.byKey(const ValueKey('card-play-feedback-ring')),
          )
          .opacity,
      0,
    );
  });

  testWidgets('disabled button does not trigger', (tester) async {
    await tester.pumpWidget(
      const CupertinoApp(
        home: CupertinoPageScaffold(child: CardPlayButton(
            color: CupertinoColors.systemGreen,
            backgroundColor: CupertinoColors.systemGreen,
            onPressed: null,
            icon: Icon(CupertinoIcons.play_fill),
          ),
        ),
      ),
    );

    await tester.tap(find.byType(CardPlayButton));
    await tester.pump();

    expect(
      tester
          .widget<Opacity>(
            find.byKey(const ValueKey('card-play-feedback-ring')),
          )
          .opacity,
      0,
    );
  });

  testWidgets('SF Symbols play_fill 不再叠加额外右移，严格居中于圆按钮内', (
    tester,
  ) async {
    await tester.pumpWidget(
      const CupertinoApp(
        home: Center(
          child: CardPlayButton(
            size: 42,
            color: CupertinoColors.label,
            backgroundColor: CupertinoColors.systemFill,
            onPressed: null,
            icon: KoyzeIcon(CupertinoIcons.play_fill, size: 24),
          ),
        ),
      ),
    );

    expect(
      tester.getCenter(find.byType(SFIcon)).dx,
      closeTo(tester.getCenter(find.byType(CardPlayButton)).dx, 0.01),
    );
  });
}
