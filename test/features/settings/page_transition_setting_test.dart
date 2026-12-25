import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koyze/core/audio/equalizer_bridge.dart';
import 'package:koyze/core/page_transition_style.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/features/equalizer/presentation/equalizer_provider.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/settings/presentation/settings_provider.dart';
import 'package:koyze/features/settings/presentation/settings_screen.dart';

void main() {
  testWidgets('外观默认经典平推，四种页面预设均可选择并持久化', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() {
      activePageTransitionStyle = PageTransitionStyle.defaultStyle;
    });

    SharedPreferences.setMockInitialValues({});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final container = ProviderContainer(
      overrides: [
        currentMusicProvider.overrideWithValue(null),
        equalizerBridgeProvider.overrideWithValue(
          const UnsupportedEqualizerBridge(),
        ),
        equalizerStorageProvider.overrideWithValue(() async => storage),
        sleepTimerProvider.overrideWith(() => SleepTimerNotifier(() async {})),
        pageTransitionStyleProvider.overrideWith(
          () => PageTransitionStyleNotifier(storage: () async => storage),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const CupertinoApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final rowTitle = find.text('Page transition');
    await tester.scrollUntilVisible(rowTitle, 200);
    await tester.pumpAndSettle();
    expect(find.text('Classic slide'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(rowTitle);
    await tester.pumpAndSettle();

    expect(find.text('Classic slide'), findsWidgets);
    expect(find.text('Anchor shrink'), findsOneWidget);
    expect(find.text('Card stack'), findsOneWidget);
    expect(find.text('Dynamic Island'), findsOneWidget);
    for (final label in ['Proportional scale', 'Sheet drop', 'Fade through']) {
      expect(find.text(label), findsNothing);
    }
    expect(find.textContaining('previous version'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Anchor shrink').last);
    await tester.pumpAndSettle();

    expect(storage.getString('page_transition_style'), 'anchorShrink');
    expect(
      container.read(pageTransitionStyleProvider),
      PageTransitionStyle.anchorShrink,
    );
    expect(activePageTransitionStyle, PageTransitionStyle.anchorShrink);
    expect(find.text('Anchor shrink'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
