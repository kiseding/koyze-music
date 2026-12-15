import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koyze/core/app_version.dart';
import 'package:koyze/core/audio/equalizer_bridge.dart';
import 'package:koyze/core/music_source/platform/imported_platform_store.dart';
import 'package:koyze/core/music_source/platform/platform_api_config.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/features/equalizer/presentation/equalizer_provider.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/settings/presentation/settings_provider.dart';
import 'package:koyze/features/settings/presentation/settings_screen.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';

void main() {
  testWidgets('设置分区顺序正确，音源管理实时显示接入平台数', (tester) async {
    ImportedPlatformRegistry.clearForTesting();
    addTearDown(ImportedPlatformRegistry.clearForTesting);
    tester.view.physicalSize = const Size(390, 6000);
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
        // 频谱条要引擎真的吐 FFT 才可用，测试里没有播放引擎，直接放行。
        playerSpectrumSupportedProvider.overrideWithValue(true),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          // 裸 MaterialApp 的 supportedLocales 只有 en_US，localeOf 会回落到
          // 英文，下面按中文断言就全找不到。
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    double topOf(String label) {
      final finder = find.text(label);
      expect(finder, findsOneWidget, reason: '「$label」没找到');
      return tester.getTopLeft(finder).dy;
    }

    const sections = [
      '云端账号',
      '曲库与音源',
      '播放与音效',
      '外观与播放器',
      '歌词',
      '下载与缓存',
      '数据与隐私',
      '通用',
      '关于',
    ];
    final tops = [for (final title in sections) topOf(title)];
    for (var i = 1; i < tops.length; i++) {
      expect(
        tops[i],
        greaterThan(tops[i - 1]),
        reason: '「${sections[i]}」应该排在「${sections[i - 1]}」之后',
      );
    }

    for (final (index, labels) in [
      (1, ['音源管理', '本地音乐设置', '搜索偏好']),
      (2, ['播放音质', '音效', '播放淡入淡出']),
      (3, ['主题', '界面质感', '全屏播放器', '屏幕与布局']),
      (4, ['歌词显示', '锁屏歌词']),
      (5, ['下载设置', '缓存管理']),
      (6, ['备份与恢复']),
      (7, ['语言', '恢复默认设置']),
    ]) {
      var previous = tops[index];
      for (final label in labels) {
        final y = topOf(label);
        expect(y, greaterThan(previous));
        expect(y, lessThan(tops[index + 1]));
        previous = y;
      }
    }
    for (final label in [
      'AI 与自动化',
      '智能歌单',
      '自定义源',
      '平台接口',
      '下载管理',
      '清除缓存',
    ]) {
      expect(find.text(label), findsNothing);
    }
    expect(find.text(kAppVersionLabel), findsOneWidget);
    expect(
      tester.getCenter(find.text(kAppVersionLabel)).dy,
      closeTo(tester.getCenter(find.text('检查更新')).dy, 2),
    );
    await tester.tap(find.text('音源管理'));
    await tester.pumpAndSettle();
    expect(find.text('自定义源'), findsOneWidget);
    expect(find.text('平台接口'), findsOneWidget);
    expect(find.text('已接入 0 个平台'), findsOneWidget);
    ImportedPlatformRegistry.upsert(
      ImportedPlatform(
        api: const PlatformApi(
          platformId: 'example',
          name: '测试',
          shortName: '测试',
          baseUrl: '',
          userAgent: '',
          referer: '',
          calls: [],
        ),
        importedAt: DateTime(2026),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('已接入 1 个平台'), findsOneWidget);
    ImportedPlatformRegistry.clearForTesting();
    await tester.pumpAndSettle();
    expect(find.text('已接入 0 个平台'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('诊断信息'));
    await tester.pumpAndSettle();
    expect(find.text('实时诊断日志').hitTestable(), findsOneWidget);
    expect(find.text('设备 UUID'), findsNothing);
  });

  testWidgets('音效保留均衡器，频谱样式随播放器开关实时显隐', (tester) async {
    tester.view.physicalSize = const Size(390, 6000);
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
        // 频谱条要引擎真的吐 FFT 才可用，测试里没有播放引擎，直接放行。
        playerSpectrumSupportedProvider.overrideWithValue(true),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('音效'));
    await tester.pumpAndSettle();
    // 背后的音效分组也以「均衡器」作副标题，只检查弹层里能点的入口。
    expect(find.text('均衡器').hitTestable(), findsOneWidget);
    expect(find.text('响度归一化'), findsNothing);
    expect(find.text('实时频谱'), findsNothing);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全屏播放器'));
    await tester.pumpAndSettle();
    final before = container.read(playerSpectrumProvider).enabled;
    await tester.tap(find.text('实时频谱'));
    await tester.pumpAndSettle();
    expect(container.read(playerSpectrumProvider).enabled, !before);
    expect(find.text('频谱样式'), before ? findsNothing : findsOneWidget);
  });
}
