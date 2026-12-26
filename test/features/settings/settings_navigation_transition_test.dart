import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koyze/core/audio/equalizer_bridge.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/theme/app_tokens.dart';
import 'package:koyze/core/widgets/koyze_sheet.dart';
import 'package:koyze/features/equalizer/presentation/equalizer_provider.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/player/presentation/widgets/cover_transition.dart';
import 'package:koyze/features/player/presentation/widgets/player_cover_frame.dart';
import 'package:koyze/features/settings/presentation/settings_provider.dart';
import 'package:koyze/features/settings/presentation/settings_screen.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
import '../../test_helpers/icon_finder.dart';
void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  Future<({StorageService storage, ProviderContainer container})>
  openPlayerSettings(WidgetTester tester) async {
    _setViewport(tester, const Size(390, 844));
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
        playerCoverStyleProvider.overrideWith(
          () => PlayerCoverStyleNotifier(storage: () async => storage),
        ),
        coverTransitionProvider.overrideWith(
          () => CoverTransitionNotifier(storage: () async => storage),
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
    final group = find.text('Full-screen player');
    await tester.scrollUntilVisible(group, 200);
    await tester.pumpAndSettle();
    await tester.tap(group);
    await tester.pumpAndSettle();
    return (storage: storage, container: container);
  }

  testWidgets('切歌动效点选即预览，重复点击重播，关闭后保留选项', (tester) async {
    final (:storage, :container) = await openPlayerSettings(tester);
    expect(find.text('Soft zoom'), findsOneWidget);
    await tester.tap(find.text('Cover transition'));
    await tester.pumpAndSettle();
    final view = find.byType(CoverTransitionView);
    final frame = tester.getRect(find.byType(PlayerCoverFrame));
    for (final label in [
      'Soft zoom',
      'Slide',
      'Slide',
      'Slide up',
      'Iris',
      'Spin fade',
      'Instant',
    ]) {
      await tester.tap(find.text(label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      final preview = tester.widget<CoverTransitionView>(view);
      expect(tester.getRect(find.byType(PlayerCoverFrame)), frame);
      if (label == 'Instant') {
        expect(preview.animation.value, 1);
      } else {
        expect(preview.animation.value, inExclusiveRange(0, 1));
        expect(
          find.descendant(of: view, matching: find.byType(KoyzeIcon)),
          findsNWidgets(2),
        );
      }
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: view, matching: find.byType(KoyzeIcon)),
        findsOneWidget,
      );
    }
    tester.view.physicalSize = const Size(844, 390);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Iris'));
    await tester.pumpAndSettle();
    await tester.tap(findKoyzeIcon(CupertinoIcons.xmark));
    await tester.pumpAndSettle();
    expect(storage.getString('player_cover_transition'), 'iris');
    container.invalidate(coverTransitionProvider);
    await tester.pumpAndSettle();
    expect(container.read(coverTransitionProvider), CoverTransition.iris);
    expect(container.read(playerCoverStyleProvider), PlayerCoverStyle.floating);
  });

  testWidgets('全屏播放器可预览六种封面样式，无歌曲时也能选择并保存', (tester) async {
    final (:storage, :container) = await openPlayerSettings(tester);
    expect(find.text('Floating'), findsOneWidget);
    await tester.tap(find.text('Cover style'));
    await tester.pumpAndSettle();
    final previews = find.byType(PlayerCoverFrame);
    expect(previews, findsNWidgets(6));
    expect(find.text('CD case'), findsOneWidget);
    expect(find.text('Photo stack'), findsOneWidget);
    for (final size in [
      const Size(390, 844),
      const Size(320, 600),
      const Size(844, 390),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      for (final element in previews.evaluate()) {
        expect(element.size!.width, element.size!.height);
      }
      expect(tester.takeException(), isNull);
    }
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Photo stack'));
    await tester.pumpAndSettle();
    expect(previews, findsNothing);
    expect(storage.getString('player_cover_style'), 'photoStack');
    container.invalidate(playerCoverStyleProvider);
    await tester.pumpAndSettle();
    expect(
      container.read(playerCoverStyleProvider),
      PlayerCoverStyle.photoStack,
    );
  });

  testWidgets('setting pickers use one floating glass dialog rail', (
    tester,
  ) async {
    _setViewport(tester, const Size(390, 844));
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
        sleepTimerProvider.overrideWith(
          () => SleepTimerNotifier(() async {}),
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
    debugPrint(
      'settings texts: ${find.byType(Text).evaluate().map((element) => (element.widget as Text).data).whereType<String>().toList()}',
    );

    Future<void> open(String label) async {
      // 设置页是懒加载列表，靠后的分组在首屏根本没被构建出来；
      // 先滚到目标行，再按行点击。
      //
      // 每次从顶部重新往下找：上一条可能已经把列表滚到很下面，而
      // scrollUntilVisible 只朝一个方向拖，目标在上方时永远找不到。
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      position.jumpTo(0);
      await tester.pumpAndSettle();
      if (find.text(label).evaluate().isEmpty) {
        await tester.scrollUntilVisible(find.text(label), 240);
        await tester.pumpAndSettle();
      }
      final target = find.text(label).first;
      await Scrollable.ensureVisible(target.evaluate().single, alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
      // 选项面板统一走底部玻璃弹层：有把手、大标题、圆形关闭键，
      // 左右留白而不是贴边铺满。
      final sheet = find.byType(KoyzeDragToDismiss);
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.byType(KoyzeSheetTitle)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.byType(KoyzeSheetGrabber)),
        findsNothing,
      );
      final panel = tester.getRect(find.byType(GlassSurface).last);
      expect(panel.left, greaterThanOrEqualTo(12));
      expect(panel.right, lessThanOrEqualTo(390 - 12));
      final close = find.descendant(
        of: sheet,
        matching: findKoyzeIcon(CupertinoIcons.xmark),
      );
      expect(close, findsOneWidget);
      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(find.byType(KoyzeDragToDismiss), findsNothing);
    }

    await open('Audio quality');
    expect(find.text('Default search source'), findsNothing);
    await open('Language');
    await open('Download settings');
  });

  testWidgets('quality picker keeps the selected option and updates state', (
    tester,
  ) async {
    _setViewport(tester, const Size(390, 844));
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
        sleepTimerProvider.overrideWith(
          () => SleepTimerNotifier(() async {}),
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

    // 设置项越加越多，播放设置已经不在首屏内；列表是惰性构建的，
    // 不先滚到位连 finder 都找不到它，所以要滚到可见再点。
    final quality = find.text('Audio quality').first;
    await tester.scrollUntilVisible(
      find.text('Audio quality'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(quality);
    await tester.pumpAndSettle();
    final sheet = find.byType(KoyzeDragToDismiss);
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text('High (320 kbps)')),
      findsOneWidget,
    );
    // 每一行都预置了勾，只有选中项的勾被放大到 1。
    expect(
      find.descendant(
        of: sheet,
        matching: find.byWidgetPredicate(
          (widget) => widget is AnimatedScale && widget.scale == 1,
        ),
      ),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(of: sheet, matching: find.text('Lossless (FLAC)')),
    );
    await tester.pumpAndSettle();

    expect(container.read(audioQualityProvider), AudioQualityOption.lossless);
    expect(find.byType(KoyzeDragToDismiss), findsNothing);
  });

  test('settings page routes capture their tile expansion origin', () {
    final source = File(
      'lib/features/settings/presentation/settings_screen.dart',
    ).readAsStringSync();

    for (final route in [
      '/stats',
      '/download',
      '/download-folder',
      '/local-music',
      '/custom-source',
      '/subsonic-settings',
      '/equalizer',
      '/sync',
      '/lyric-display',
    ]) {
      expect(
        RegExp(
          "context\\.push\\('$route'\\),\\s*captureExpandOrigin: true",
        ).hasMatch(source),
        isTrue,
        reason: '$route must return to its settings tile',
      );
    }

    expect(source, isNot(contains('重复歌曲')));
    expect(source, isNot(contains('/duplicates')));
    // 音源检测在音源卡片上，AI 设置和定时任务在聊天页。
    for (final retired in [
      '/source-check',
      '/ai-playlist',
      '/ai-assistant',
      '/ai-settings',
      '/ai-schedules',
    ]) {
      expect(
        source,
        isNot(contains(retired)),
        reason: '$retired should not be reachable from settings',
      );
    }
  });

  test(
    'sync rail entry pushes directly without selecting the settings tab',
    () {
      final source = File(
        'lib/features/home/presentation/independent_side_rail.dart',
      ).readAsStringSync();
      final scaffold = File(
        'lib/features/home/presentation/main_scaffold.dart',
      ).readAsStringSync();

      expect(source, contains("appRouter.push('/sync')"));
      expect(
        scaffold,
        isNot(contains("onTap: () => _open(context, 3, '/sync')")),
      );
    },
  );
  test('every settings row is an entry so search cannot miss one', () {
    final source = File(
      'lib/features/settings/presentation/settings_screen.dart',
    ).readAsStringSync();

    // 页面按 SettingsEntry 渲染，搜索按同一张表建索引。谁要是又在 build 里
    // 手写一行，那一行就会「看得见、搜不到」——这里把它摁住。
    expect(source, contains('List<SettingsSectionSpec> _buildSections('));
    expect(source, isNot(contains('Widget _buildSection(')));
    expect(source, isNot(contains('_buildNavTile(')));
    expect(RegExp(r'return _SettingsNavTile\(').allMatches(source), hasLength(1));
    // 右上角的搜索入口。
    expect(source, contains('s.settingsSearch'));
    expect(source, contains('SettingsSearchLayer('));
  });

  test('lyric display opens through the shared expandable route', () {
    final router = File('lib/router/app_router.dart').readAsStringSync();
    final screen = File(
      'lib/features/lyric/presentation/lyric_display_screen.dart',
    ).readAsStringSync();

    // 歌词设置页曾用 CupertinoPageRoute 直接 push，转场是系统默认整页横推，
    // 与其它子页的「卡片长成整页 + 右滑收拢」不是一套。现在统一挂到
    // expandablePage 上，这里摁住它别再退回去。
    expect(router, contains("path: '/lyric-display'"));
    expect(
      RegExp(
        r"path: '/lyric-display',[\s\S]{0,400}?expandablePage\(",
      ).hasMatch(router),
      isTrue,
      reason: '/lyric-display 必须和其它子页一样走 expandablePage',
    );
    expect(screen, isNot(contains('CupertinoPageRoute(')));
  });

  test('default search setting is removed while search keeps self-hosted and nas sources', () {
    final settings = File(
      'lib/features/settings/presentation/settings_screen.dart',
    ).readAsStringSync();
    final search = File(
      'lib/features/search/presentation/search_provider.dart',
    ).readAsStringSync();

    expect(settings, isNot(contains('_showDefaultPlatformDialog')));
    expect(settings, isNot(contains('s.defaultSearchPlatform')));
    expect(settings, contains('platformPickerIcon'));

    expect(search, contains("SearchSourceItem(id: 'subsonic', name: 'NAS')"));
    expect(search, contains('_searchConnectedNas'));
    expect(search, isNot(contains('kind.shortSearchLabel')));
    expect(search, isNot(contains('if (connected) SearchSourceItem')));
    expect(
      search,
      isNot(contains('if (ref.watch(nasConnectedProvider(kind)))')),
    );
  });
}
