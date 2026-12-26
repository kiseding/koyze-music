import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/koyze_glass_slider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koyze/core/audio/equalizer_bridge.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/theme/glass_config.dart';
import 'package:koyze/features/equalizer/presentation/equalizer_provider.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/settings/presentation/settings_provider.dart';
import 'package:koyze/features/settings/presentation/settings_screen.dart';
import 'package:koyze/features/settings/presentation/settings_section_card.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';

import '../../../test_helpers/icon_finder.dart';
/// 设置页的行高与「外观」分区的归位：
///
/// * 纯标题行、带副标题行、带开关行必须是同一个高度，不能再出现三级台阶；
/// * 不透明度和虚化合并成一行、点开面板才出现两根滑杆；
/// * 「跟随封面取色」收进强调色面板，列表里不再单占一行。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    GlassEffectConfig.setSurfaceOpacity(
      GlassEffectConfig.defaultSurfaceOpacity,
    );
    GlassEffectConfig.setSurfaceBlur(GlassEffectConfig.defaultSurfaceBlur);
  });

  Future<ProviderContainer> pumpSettings(WidgetTester tester) async {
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
        miniPlayerSettingsProvider.overrideWith(
          () => MiniPlayerSettingsNotifier(storage: () async => storage),
        ),
        resumeAfterInterruptionProvider.overrideWith(
          () => ResumeAfterInterruptionNotifier(storage: () async => storage),
        ),
        searchHiddenKeywordsProvider.overrideWith(
          () => SearchHiddenKeywordsNotifier(storage: () async => storage),
        ),
        sleepTimerProvider.overrideWith(() => SleepTimerNotifier(() async {})),
        playerSpectrumSupportedProvider.overrideWithValue(true),
        // 面板里的预览会读当前封面；测试里没有播放引擎，直接当作没在播。
        currentMusicProvider.overrideWithValue(null),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  double rowHeight(WidgetTester tester, String label) {
    final row = find.ancestor(
      of: find.text(label),
      matching: find.byType(GestureDetector),
    );
    expect(row, findsWidgets, reason: '「$label」不在任何一行里');
    return tester.getSize(row.first).height;
  }

  testWidgets('迷你播放器各项可独立修改，保存按钮选择和顺序', (tester) async {
    final container = await pumpSettings(tester);
    Future<void> tap(String label) async {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await tap('迷你播放器');
    expect(find.text('实时歌词'), findsOneWidget);
    for (final label in [
      '没有播放歌曲时隐藏',
      '显示底部播放进度',
      '左右滑动切歌',
      '上滑展开播放器',
      '长按打开播放队列',
    ]) {
      await tap(label);
    }
    await tap('副标题内容');
    await tap('歌手与歌词交替');
    await tap('迷你播放器');
    await tap('控制按钮自定义');
    await tap('收藏');
    await tester.drag(
      findKoyzeIcon(CupertinoIcons.line_horizontal_3).first,
      const Offset(0, 110),
    );
    await tester.pumpAndSettle();
    await tap('保存');
    container.invalidate(miniPlayerSettingsProvider);
    await tester.pumpAndSettle();
    final settings = container.read(miniPlayerSettingsProvider);
    expect(settings.hideIdle, isTrue);
    expect(settings.progress, isFalse);
    expect(settings.swipeTrack, isFalse);
    expect(settings.swipeExpand, isFalse);
    expect(settings.holdQueue, isFalse);
    expect(settings.subtitle, MiniSubtitle.alternate);
    expect(settings.controls, [
      MiniControl.playPause,
      MiniControl.next,
      MiniControl.previous,
      MiniControl.favorite,
    ]);
  });

  testWidgets('焦点恢复默认开，能独立保存并重新加载', (tester) async {
    final container = await pumpSettings(tester);
    const title = '其他应用停止后自动恢复';
    expect(container.read(resumeAfterInterruptionProvider), isTrue);
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    container.invalidate(resumeAfterInterruptionProvider);
    await tester.pumpAndSettle();
    expect(container.read(resumeAfterInterruptionProvider), isFalse);
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    expect(container.read(resumeAfterInterruptionProvider), isTrue);
    expect(container.read(autoResumePlaybackProvider), isFalse);
  });

  testWidgets('搜索偏好保存去重的多词过滤，关闭时放弃草稿，清空后恢复显示', (tester) async {
    final container = await pumpSettings(tester);
    Future<void> openPreferences() async {
      await tester.tap(find.text('搜索偏好'));
      await tester.pumpAndSettle();
    }

    await openPreferences();
    await tester.enterText(find.byType(CupertinoTextField), ' Live，伴奏\nlive, DJ Mix, ');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    container.invalidate(searchHiddenKeywordsProvider);
    await tester.pumpAndSettle();
    expect(container.read(searchHiddenKeywordsProvider), [
      'Live',
      '伴奏',
      'DJ Mix',
    ]);

    await openPreferences();
    expect(
      tester.widget<CupertinoTextField>(find.byType(CupertinoTextField)).controller!.text,
      'Live, 伴奏, DJ Mix',
    );
    await tester.enterText(find.byType(CupertinoTextField), 'Remix');
    await tester.tap(findKoyzeIcon(CupertinoIcons.xmark));
    await tester.pumpAndSettle();
    expect(container.read(searchHiddenKeywordsProvider), [
      'Live',
      '伴奏',
      'DJ Mix',
    ]);

    await openPreferences();
    await tester.enterText(find.byType(CupertinoTextField), '');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(container.read(searchHiddenKeywordsProvider), isEmpty);
  });

  testWidgets('下载设置面板的三种行高度一致，目录可直达', (tester) async {
    await pumpSettings(tester);
    await tester.tap(find.text('下载设置'));
    await tester.pumpAndSettle();
    expect(find.text('下载目录'), findsOneWidget);

    final manage = rowHeight(tester, '下载管理');
    final quality = rowHeight(tester, '下载音质');
    final wifi = rowHeight(tester, '仅 Wi-Fi 下载');

    expect(quality, kSettingsRowMinHeight);
    expect(manage, quality, reason: '纯标题行不该比带副标题行矮');
    expect(wifi, quality, reason: '带开关行不该是第三种高度');
  });

  testWidgets('外观：两根滑杆收进「界面质感」面板', (tester) async {
    await pumpSettings(tester);

    // 列表里不再直接摆滑杆。
    expect(find.byType(KoyzeGlassSlider), findsNothing);
    expect(find.text('界面不透明度'), findsNothing);
    expect(find.text('界面质感'), findsOneWidget);

    await tester.tap(find.text('界面质感'));
    await tester.pumpAndSettle();

    expect(find.text('界面不透明度'), findsOneWidget);
    expect(find.text('虚化'), findsOneWidget);
    expect(find.byType(KoyzeGlassSlider), findsNWidgets(2));
  });

  testWidgets('拖动面板里的滑杆会即时改掉全局不透明度', (tester) async {
    final container = await pumpSettings(tester);
    // 默认是 0（出厂关掉界面不透明度），先把它拉起来才有可往下拖的余量。
    // 要放在 pumpSettings 之后：它会把偏好设置重建成空表。
    container.read(glassOpacityProvider.notifier).setOpacity(1);
    await tester.pumpAndSettle();
    addTearDown(
      () => GlassEffectConfig.setSurfaceOpacity(
        GlassEffectConfig.defaultSurfaceOpacity,
      ),
    );

    await tester.tap(find.text('界面质感'));
    await tester.pumpAndSettle();

    final before = container.read(glassOpacityProvider);
    expect(before, 1);
    await tester.drag(find.byType(KoyzeGlassSlider).first, const Offset(-80, 0));
    await tester.pumpAndSettle();

    expect(container.read(glassOpacityProvider), lessThan(before));
    expect(
      GlassEffectConfig.surfaceAlpha,
      closeTo(container.read(glassOpacityProvider), 1e-9),
      reason: '拖动时要立刻写进静态配置，预览才能当帧变化',
    );
  });

  testWidgets('「跟随封面取色」搬进强调色面板', (tester) async {
    final container = await pumpSettings(tester);

    // 列表里已经不再单独占一行。
    expect(find.text('跟随封面取色'), findsNothing);

    await tester.tap(find.text('强调色'));
    await tester.pumpAndSettle();

    expect(find.text('跟随封面取色'), findsOneWidget);

    final before = container.read(coverThemedAccentProvider);
    await tester.tap(find.text('跟随封面取色'));
    await tester.pumpAndSettle();

    expect(container.read(coverThemedAccentProvider), !before);
  });
}
