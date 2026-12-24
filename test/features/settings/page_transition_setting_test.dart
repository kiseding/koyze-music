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
  testWidgets('外观里默认显示锚点缩回，可在五种转场中切换并持久化', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() {
      activePageTransitionStyle = PageTransitionStyle.anchorShrink;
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
    expect(find.text('Anchor shrink'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(rowTitle);
    await tester.pumpAndSettle();

    for (final label in [
      'Anchor shrink',
      'Proportional scale',
      'Sheet drop',
      'Fade through',
      'Classic slide',
    ]) {
      expect(find.text(label), findsWidgets);
    }
    expect(find.textContaining('previous version'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Proportional scale').last);
    await tester.pumpAndSettle();

    expect(storage.getString('page_transition_style'), 'proportionalScale');
    expect(
      container.read(pageTransitionStyleProvider),
      PageTransitionStyle.proportionalScale,
    );
    expect(activePageTransitionStyle, PageTransitionStyle.proportionalScale);
    expect(find.text('Proportional scale'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
