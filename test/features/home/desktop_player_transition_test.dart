import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:koyze/core/music_source/platform/music_platform.dart';
import 'package:koyze/core/player_route_progress.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/widgets/desktop_song_table.dart';
import 'package:koyze/core/widgets/koyze_glass_slider.dart';
import 'package:koyze/core/widgets/koyze_icon.dart';
import 'package:koyze/core/widgets/koyze_modal.dart';
import 'package:koyze/core/widgets/play_pulse_button.dart';
import 'package:koyze/core/widgets/tv_focusable.dart';
import 'package:koyze/features/cloud/presentation/cloud_provider.dart';
import 'package:koyze/features/download/presentation/download_provider.dart';
import 'package:koyze/features/home/presentation/desktop/desktop_playback_bar.dart';
import 'package:koyze/features/home/presentation/desktop/desktop_right_drawer.dart';
import 'package:koyze/features/home/presentation/desktop/desktop_sidebar.dart';
import 'package:koyze/features/home/presentation/desktop/desktop_toolbar.dart';
import 'package:koyze/features/home/presentation/independent_side_rail.dart';
import 'package:koyze/features/leaderboard/presentation/desktop_chart_cards.dart';
import 'package:koyze/features/leaderboard/presentation/desktop_leaderboard_view.dart';
import 'package:koyze/features/leaderboard/presentation/leaderboard_provider.dart';
import 'package:koyze/features/lyric/domain/lyric.dart';
import 'package:koyze/features/lyric/presentation/lyric_provider.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/player/domain/player_service.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/playlist/presentation/playlist_provider.dart';
import 'package:koyze/features/settings/presentation/desktop_settings_view.dart';
import 'package:koyze/features/settings/presentation/settings_entry.dart';
import 'package:koyze/features/settings/presentation/settings_provider.dart';
import 'package:koyze/features/stats/data/play_history_store.dart';
import 'package:koyze/features/stats/presentation/play_history_provider.dart';
import 'package:koyze/features/stats/presentation/stats_screen.dart';
import 'package:koyze/features/sync/presentation/cloud_sync_provider.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';
import 'package:koyze/router/app_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Player extends PlayerService {
  @override
  List<MediaItem> get queue => const [];
  @override
  int get currentIndex => -1;
}

Future<GoRouter> _pumpShell(
  WidgetTester tester,
  Size size,
  Widget content, {
  bool tv = false,
  PlayHistoryStore? history,
  ValueChanged<Duration>? onSeek,
}) async {
  SharedPreferences.setMockInitialValues({});
  StorageService.resetInstanceForTesting();
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);

  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    routes: [
      GoRoute(path: '/', builder: (_, _) => content),
      ...appRouter.configuration.routes.whereType<GoRoute>().where(
        (route) => route.path == '/player',
      ),
    ],
  );
  addTearDown(router.dispose);
  addTearDown(() {
    playerRouteProgress.value = 0;
    setPlayerRouteMounted(false);
    playerRouteDismissLocked = false;
  });
  final song = MusicItem(id: 's', name: '示例', singer: '歌手', source: 'local');
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        tvModeProvider.overrideWithValue(tv),
        if (history != null)
          playHistoryStoreProvider.overrideWithValue(history),
        leaderboardSongsProvider('a:1').overrideWith((_) async => [song]),
        seekProvider.overrideWithValue((d) async => onSeek?.call(d)),
        currentMusicProvider.overrideWithValue(song),
        playerServiceProvider.overrideWithValue(_Player()),
        currentMediaItemProvider.overrideWith((ref) => Stream.value(null)),
        playbackQueueProvider.overrideWith((ref) => Stream.value(const [])),
        playbackStateProvider.overrideWith(
          (ref) => Stream.value(PlaybackState()),
        ),
        durationProvider.overrideWithValue(
          const AsyncData(Duration(minutes: 3)),
        ),
        beginScrubProvider.overrideWithValue(() async => 0),
        finishScrubProvider.overrideWithValue(
          (int gen, Duration target, {required bool resumeAfter}) async {},
        ),
        cancelScrubProvider.overrideWithValue((int gen) async {}),
        playModeProvider.overrideWithValue(PlayMode.sequential),
        currentLyricProvider.overrideWithValue(Lyrics.empty()),
        currentLineIndexProvider.overrideWithValue(-1),
        desktopVisibleChartsProvider.overrideWithValue(const []),
        platformDisplayNamesProvider.overrideWithValue(const {}),
        playlistsProvider.overrideWithValue(const []),
        favoriteSongsProvider.overrideWith((_) async => const []),
        downloadCountProvider.overrideWithValue(0),
        cloudSyncProvider.overrideWith(
          () => CloudSyncNotifier(loggedIn: () => false),
        ),
        cloudSessionProvider.overrideWith(
          () => CloudSessionNotifier(autoRefresh: false),
        ),
      ],
      child: CupertinoApp.router(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
        builder: (_, child) => IndependentSideRail(child: child!),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  if (key == LogicalKeyboardKey.goBack) {
    await tester.binding.handlePopRoute();
  } else {
    await tester.sendKeyEvent(key);
  }
  await tester.pumpAndSettle();
}

String? _focusLabel() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context?.findAncestorWidgetOfExactType<PlayPulseButton>() != null) {
    return '播放';
  }
  if (context?.findAncestorWidgetOfExactType<TvTextEntry>() != null) {
    return '输入框';
  }
  return context?.findAncestorWidgetOfExactType<TvFocusable>()?.semanticLabel;
}

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  const size = Size(960, 540);
  const up = LogicalKeyboardKey.arrowUp,
      down = LogicalKeyboardKey.arrowDown,
      left = LogicalKeyboardKey.arrowLeft,
      right = LogicalKeyboardKey.arrowRight,
      ok = LogicalKeyboardKey.select,
      back = LogicalKeyboardKey.goBack;
  testWidgets('电视滑杆按步进调整，弹窗关闭后返回原按钮', (tester) async {
    var volume = .5;
    var confirmed = false;
    await _pumpShell(
      tester,
      size,
      StatefulBuilder(
        builder: (context, update) => Column(
          children: [
            KoyzeGlassSlider(
              value: volume,
              divisions: 10,
              onChanged: (v) => update(() => volume = v),
            ),
            TvFocusable(
              semanticLabel: '打开',
              onTap: () => showKoyzeDialog<void>(
                context: context,
                builder: (context) => KoyzeDialog(
                  title: const Text('确认修改'),
                  actions: [
                    CupertinoButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'),
                    ),
                    CupertinoButton(
                      onPressed: () {
                        confirmed = true;
                        Navigator.pop(context);
                      },
                      child: const Text('确定'),
                    ),
                  ],
                ),
              ),
              child: const Text('打开'),
            ),
          ],
        ),
      ),
      tv: true,
    );
    await _press(tester, right);
    await _press(tester, right);
    expect(volume, closeTo(.6, .001));
    await _press(tester, down);
    expect(_focusLabel(), '打开');
    await _press(tester, ok);
    expect(find.text('确认修改'), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.escape);
    expect(confirmed, isFalse);
    expect(_focusLabel(), '打开');
    await _press(tester, ok);
    await _press(tester, right);
    await _press(tester, ok);
    expect(confirmed, isTrue);
  }, variant: android);

  testWidgets('电视听歌统计可以逐行查看排行并滚动到屏幕外的数据', (tester) async {
    final history = PlayHistoryStore(() => StorageService.instance);
    addTearDown(history.dispose);
    for (var i = 0; i < 15; i++) {
      history.record(
        songId: '$i',
        songTitle: '歌曲 $i',
        artistName: '歌手',
        albumTitle: '专辑',
        source: 'local',
        startedAt: DateTime.now(),
        listenedSec: 120,
      );
    }
    await _pumpShell(
      tester,
      size,
      const StatsScreen(),
      tv: true,
      history: history,
    );
    await _press(tester, right);
    for (var i = 0; i < 9; i++) {
      await _press(tester, down);
    }
    final focused = FocusManager.instance.primaryFocus!;
    expect(
      focused.context!.findAncestorWidgetOfExactType<TvFocusable>()?.readOnly,
      isTrue,
    );
    expect(
      focused.rect.bottom,
      lessThanOrEqualTo(size.height - DesktopPlaybackBar.barHeight),
    );
    expect(tester.getTopLeft(find.text('每日播放')).dy, lessThan(0));
  }, variant: android);

  testWidgets('电视设置按确认进入编辑，返回后方向键继续移动', (tester) async {
    var toggles = 0;
    await _pumpShell(
      tester,
      size,
      DesktopSettingsView(
        sections: [
          SettingsSectionSpec(
            title: '播放',
            entries: [
              SettingsEntry(
                title: '开关',
                toggleValue: false,
                onToggle: (_) => toggles++,
              ),
              SettingsEntry(title: '下一项', onTap: () {}),
            ],
          ),
        ],
      ),
      tv: true,
    );
    await _press(tester, right);
    expect(_focusLabel(), '输入框');
    expect(tester.testTextInput.isVisible, isFalse);
    await _press(tester, ok);
    expect(tester.testTextInput.isVisible, isTrue);
    await _press(tester, back);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(_focusLabel(), '输入框');
    await _press(tester, down);
    expect(_focusLabel(), '开关');
    await _press(tester, ok);
    expect(toggles, 1);
    await _press(tester, down);
    expect(_focusLabel(), '下一项');
  }, variant: android);

  testWidgets('电视榜单横向切换平台不抢输入焦点', (tester) async {
    var opened = 0;
    await _pumpShell(
      tester,
      size,
      DesktopLeaderboardView(
        platforms: const ['a', 'b'],
        charts: const [
          LeaderboardCategory(id: 'a:1', name: '热歌榜', platform: 'a'),
        ],
        names: const {'a': '甲', 'b': '乙'},
        fullNames: const {},
        icons: const {},
        onOpenSettings: () => opened++,
      ),
      tv: true,
    );
    await _press(tester, right);
    expect(_focusLabel(), '输入框');
    await _press(tester, right);
    await _press(tester, ok);
    expect(opened, 1);
    await _press(tester, left);
    await _press(tester, down);
    await _press(tester, left);
    await _press(tester, left);
    await _press(tester, left);
    expect(_focusLabel(), '全部平台');
    await _press(tester, right);
    expect(_focusLabel(), '甲');
    await _press(tester, ok);
    await _press(tester, down);
    expect(_focusLabel(), '甲 热歌榜');
    await tester.sendKeyDownEvent(ok);
    await tester.pump(const Duration(milliseconds: 520));
    await tester.sendKeyUpEvent(ok);
    await tester.pumpAndSettle();
    expect(find.text('播放整个榜单'), findsOneWidget);
    await _press(tester, back);
    expect(_focusLabel(), '甲 热歌榜');
    expect(tester.testTextInput.isVisible, isFalse);
  }, variant: android);

  testWidgets('电视歌单每首歌一个焦点，长按打开歌曲菜单', (tester) async {
    var played = -1;
    await _pumpShell(
      tester,
      size,
      DesktopSongTable(
        songs: List.generate(
          15,
          (i) =>
              MusicItem(id: '$i', name: '歌曲 $i', singer: '歌手', source: 'local'),
        ),
        topInset: 0,
        onTapSong: (i) => played = i,
      ),
      tv: true,
    );
    await _press(tester, right);
    await _press(tester, ok);
    expect(played, 0);
    await _press(tester, down);
    await tester.sendKeyDownEvent(ok);
    await tester.pump(const Duration(milliseconds: 520));
    await tester.sendKeyUpEvent(ok);
    await tester.pumpAndSettle();
    expect(find.text('立即播放'), findsOneWidget);
    expect(played, 0);
    await _press(tester, back);
    expect(find.text('立即播放'), findsNothing);
    await _press(tester, ok);
    expect(played, 1);
  }, variant: android);

  testWidgets('电视全屏播放器聚焦播放键，退出还原焦点', (tester) async {
    final router = await _pumpShell(
      tester,
      size,
      const SizedBox.expand(),
      tv: true,
    );
    await _press(tester, up);
    await _press(tester, ok);
    await _press(tester, left);
    expect(_focusLabel(), '上一首');
    unawaited(router.push<void>('/player'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
    expect(_focusLabel(), '播放');
    await tester.binding.handlePopRoute();
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_focusLabel(), '上一首');
  }, variant: android);

  for (final size in const [Size(640, 360), Size(960, 540), Size(1280, 720)]) {
    testWidgets('电视 $size 遥控器跨区、菜单、播控和返回', (tester) async {
      var taps = 0, menus = 0;
      Duration? seek;
      await _pumpShell(
        tester,
        size,
        ListView.builder(
          itemCount: 40,
          itemExtent: 54,
          itemBuilder: (_, i) => TvFocusable(
            semanticLabel: '歌曲 $i',
            onTap: () => taps++,
            onContextMenu: (_) => menus++,
            child: Text('歌曲 $i'),
          ),
        ),
        tv: true,
        onSeek: (d) => seek = d,
      );
      Future<void> key(LogicalKeyboardKey k) => _press(tester, k);
      expect(_focusLabel(), '发现音乐');
      expect(find.byType(DesktopRightDrawer), findsNothing);
      await key(right);
      expect(_focusLabel(), '歌曲 0');
      await key(ok);
      expect(taps, 1);
      await tester.sendKeyDownEvent(ok);
      await tester.pump(const Duration(milliseconds: 550));
      await tester.sendKeyUpEvent(ok);
      await tester.pumpAndSettle();
      expect(menus, 1);
      expect(taps, 1);
      for (var i = 1; i <= 12; i++) {
        await key(down);
        expect(_focusLabel(), '歌曲 $i');
      }
      expect(
        tester.getRect(find.text('歌曲 12')).bottom,
        lessThanOrEqualTo(size.height - DesktopPlaybackBar.barHeight),
      );
      await key(left);
      expect(_focusLabel(), '发现音乐');
      await key(right);
      expect(_focusLabel(), '歌曲 12');
      await key(back);
      expect(_focusLabel(), '发现音乐');
      await key(up);
      expect(_focusLabel(), '播放控制');
      await key(ok);
      expect(_focusLabel(), '播放');
      await key(down);
      await key(right);
      expect(seek, const Duration(seconds: 10));
      await key(up);
      expect(_focusLabel(), '播放');
      await key(right);
      expect(_focusLabel(), '下一首');
      await key(right);
      await key(right);
      expect(_focusLabel(), '实时歌词');
      await key(ok);
      expect(_focusLabel(), '显示队列');
      await key(ok);
      expect(_focusLabel(), '显示歌词');
      await key(back);
      expect(find.byType(DesktopRightDrawer), findsNothing);
      expect(_focusLabel(), '实时歌词');
      await key(back);
      expect(_focusLabel(), '播放控制');
      await key(down);
      expect(_focusLabel(), '发现音乐');
      await key(down);
      expect(_focusLabel(), '搜索');
      for (final label in [
        '排行榜',
        '猜你喜欢',
        'AI 音乐助手',
        '收藏列表',
        '最近播放',
        '本地音乐',
        '导入歌单',
      ]) {
        await key(down);
        expect(_focusLabel(), label);
      }
      await key(right);
      expect(_focusLabel(), '新建歌单');
      await key(down);
      expect(_focusLabel(), '下载管理');
      await key(down);
      expect(_focusLabel(), '听歌统计');
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  for (final size in const [Size(1440, 900), Size(1088, 657)]) {
    for (final button in [true, false]) {
      testWidgets('$size 桌面播放器${button ? '点击收起' : '路由返回'}时侧栏与中间页保持原尺寸', (
        tester,
      ) async {
        const paneKey = ValueKey('desktop-test-pane');
        final router = await _pumpShell(
          tester,
          size,
          const SizedBox.expand(key: paneKey),
        );
        final pane = find.byKey(paneKey);
        final sidebar = find.byType(DesktopSidebar);
        final drawer = find.byType(DesktopRightDrawer);
        final toolbar = find.byType(DesktopToolbar);
        final start = tester.getRect(pane);
        final barTop = tester.getTopLeft(find.byType(DesktopPlaybackBar)).dy;
        final toolbarRect = tester.getRect(toolbar);
        final sidebarElement = tester.element(sidebar);
        final drawerElement = tester.element(drawer);
        unawaited(router.push<void>('/player'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump();
        expect(playerRouteProgress.value, 1);
        if (button) {
          await tester.tap(
            find
                .byWidgetPredicate(
                  (w) =>
                      w is KoyzeIcon && w.icon == CupertinoIcons.chevron_down,
                )
                .first,
          );
        } else {
          router.pop();
        }
        // 逐帧检查到转场结束后，避免 pumpAndSettle 跳过撤掉底页约束的那一帧。
        var sawClosingFrame = false;
        var settledFrames = 0;
        for (var frame = 0; frame < 40 && settledFrames < 3; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          final progress = playerRouteProgress.value;
          if (progress > 0.25) continue;
          expect(tester.element(sidebar), same(sidebarElement));
          expect(tester.element(drawer), same(drawerElement));
          expect(tester.getBottomLeft(sidebar).dy, barTop);
          expect(tester.getBottomLeft(drawer).dy, barTop);
          expect(tester.getRect(toolbar), toolbarRect);
          // 底页仍有缩放动效，布局尺寸应始终不变，归零时绘制位置也必须还原。
          expect(tester.getSize(pane), start.size);
          if (progress == 0) {
            expect(tester.getRect(pane), start);
            settledFrames++;
          } else {
            sawClosingFrame = true;
          }
        }
        expect(sawClosingFrame, isTrue);
        expect(settledFrames, 3);
        expect(playerRouteMounted.value, isFalse);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }
  }
}
