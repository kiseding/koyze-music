import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koyze/core/audio/equalizer_bridge.dart';
import 'package:koyze/core/card_expand.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/features/equalizer/presentation/equalizer_provider.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/settings/presentation/settings_screen.dart';
import 'package:koyze/features/settings/presentation/settings_section_card.dart';

/// 分区卡片自己管理图层，只有展开到新页面的行需要独立的动画起点。
void main() {
  testWidgets('设置列表不重复包裹图层，跳转行有独立的展开动画起点', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final container = ProviderContainer(
      overrides: [
        equalizerBridgeProvider.overrideWithValue(
          const UnsupportedEqualizerBridge(),
        ),
        equalizerStorageProvider.overrideWithValue(() async => storage),
        sleepTimerProvider.overrideWith(() => SleepTimerNotifier(() async {})),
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

    final listView = tester.widget<ListView>(find.byType(ListView).first);
    // ignore: avoid_dynamic_calls
    final delegate = listView.childrenDelegate;
    expect(delegate, isA<SliverChildListDelegate>());
    expect(
      (delegate as SliverChildListDelegate).addRepaintBoundaries,
      isFalse,
      reason: '分区已有独立图层，列表不需要重复包裹',
    );

    final section = find.widgetWithText(
      SettingsSectionCard,
      'Library & sources',
    );
    final anchors = find.descendant(
      of: section,
      matching: find.byType(CardExpandSourceVisibility),
    );
    for (final label in ['NAS music server', 'Local music']) {
      expect(
        find.descendant(of: anchors, matching: find.text(label)),
        findsOneWidget,
      );
    }
    for (final anchor in tester.widgetList<CardExpandSourceVisibility>(
      anchors,
    )) {
      expect(anchor.child, isA<RepaintBoundary>());
      expect(anchor.child.key, same(anchor.sourceKey));
    }
  });
}
