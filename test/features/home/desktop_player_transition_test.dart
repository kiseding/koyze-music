import 'dart:async';
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart' show OffsetLayer, RenderRepaintBoundary;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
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
import 'package:koyze/core/widgets/koyze_page_app_bar.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';
import 'package:koyze/core/windows/windows_caption_bar.dart';
import 'package:koyze/features/player/presentation/widgets/player_cover_frame.dart';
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
  Locale locale = const Locale('zh'),
  Brightness? brightness,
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
      GoRoute(
        path: '/',
        pageBuilder: (context, state) =>
            buildRootShellPage(context, state, content),
      ),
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
        theme: brightness == null
            ? null
            : CupertinoThemeData(brightness: brightness),
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
        builder: (_, child) => RepaintBoundary(
          key: const ValueKey('desktop-shell-frame'),
          child: WindowsCaptionFrame(child: IndependentSideRail(child: child!)),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}

// 从整个窗口取样，单独截取播放条无法发现 Navigator 叠在它上面的遮罩。
Future<List<int>> _barBackground(WidgetTester tester) async {
  final window = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('desktop-shell-frame')),
  );
  final bar = tester.getRect(find.byType(DesktopPlaybackBar));
  final layer = window.debugLayer! as OffsetLayer;
  final region = Rect.fromLTWH(bar.left + 8, bar.center.dy, bar.width - 16, 1);
  final pixels = await tester.runAsync(() async {
    final image = await layer.toImage(region);
    try {
      final bytes = (await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      ))!;
      // 仅比较两端留白区，避开飞行中的封面和按键。
      return [
        for (final x in [0, image.width - 1])
          for (var c = 0; c < 3; c++) bytes.getUint8(x * 4 + c),
      ];
    } finally {
      image.dispose();
    }
  });
  return pixels!;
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
      lessThanOrEqualTo(size.height - DesktopPlaybackBar.tvBarHeight),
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

  testWidgets('Windows 和 Linux 窗口键与侧栏同排，收起侧栏和播放页都不遮挡', (tester) async {
    const channel = MethodChannel('koyze/window');
    final methods = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      applyWindowsWindowState(false);
    });
    final router = await _pumpShell(
      tester,
      const Size(1088, 848),
      const SizedBox.expand(),
    );
    final toolbar = find.byType(DesktopToolbar);
    final sidebar = find.byType(DesktopSidebar);
    Finder control(String label) => find.descendant(
      of: find.byType(WindowsCaptionBar),
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == label,
      ),
    );
    Finder action(String label) => find.byWidgetPredicate(
      (w) => w is TvFocusable && w.semanticLabel == label,
    );
    Finder tool(String label) =>
        find.descendant(of: toolbar, matching: action(label));
    expect(tester.getTopLeft(toolbar).dy, 8);
    expect(tester.getTopLeft(sidebar).dy, 0);
    final close = tester.getRect(control('关闭'));
    final toggle = tester.getRect(action('收起为图标模式'));
    expect(close.center.dy, toggle.center.dy);
    expect(close.right, lessThan(toggle.left));
    expect(tester.getTopLeft(control('最小化')).dx, greaterThan(6));
    for (final label in ['切换深浅色', '专注听歌', '收起播放侧栏']) {
      expect(tool(label).hitTestable(), findsOneWidget);
    }
    await tester.tap(control('最小化'));
    await tester.tap(control('最大化'));
    applyWindowsWindowState(true);
    await tester.pumpAndSettle();
    await tester.tap(control('还原'));
    applyWindowsWindowState(false);
    await tester.pumpAndSettle();
    await tester.tap(control('关闭'));
    expect(methods, [
      'minimize',
      'toggleMaximize',
      'toggleMaximize',
      'closeWindow',
    ]);
    final blank = tester.getTopRight(toolbar) + const Offset(-142, 28);
    await tester.dragFrom(blank, const Offset(50, 0));
    await tester.pumpAndSettle();
    expect(methods.last, 'startDragging');
    await tester.tapAt(blank);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(blank);
    await tester.pumpAndSettle();
    expect(methods.last, 'toggleMaximize');
    await tester.tap(action('收起为图标模式'));
    await tester.pumpAndSettle();
    expect(tester.getRect(control('关闭')), close);
    expect(close.right, lessThan(tester.getTopRight(sidebar).dx));
    expect(tester.getTopLeft(action('展开侧边栏')).dy, greaterThan(close.bottom));
    await tester.tap(tool('收起播放侧栏'));
    await tester.pumpAndSettle();
    expect(tool('展开播放侧栏').hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(900, 600);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(toolbar).dy, 8);
    expect(tester.takeException(), isNull);
    unawaited(router.push<void>('/player'));
    await tester.pumpAndSettle();
    final collapse = find
        .byWidgetPredicate(
          (w) => w is KoyzeIcon && w.icon == CupertinoIcons.chevron_down,
        )
        .first;
    expect(tester.getRect(collapse).left, greaterThan(close.right));
    expect(control('关闭').hitTestable(), findsOneWidget);
    await tester.tap(collapse);
    await tester.pumpAndSettle();
    expect(playerRouteProgress.value, 0);
    expect(tester.takeException(), isNull);
  }, variant: const TargetPlatformVariant({TargetPlatform.windows, TargetPlatform.linux}));

  testWidgets(
    '整窗歌手页返回键避开左上角窗口按钮，普通窗格保持原位',
    (tester) async {
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        CupertinoApp(navigatorKey: key, home: const SizedBox()),
      );
      for (final (full, scale) in [(true, 1.0), (false, 1.0), (true, 2.0)]) {
        unawaited(
          key.currentState!.push(
            CupertinoPageRoute<void>(
              builder: (context) => DesktopShellScope(
                isDesktopShell: true,
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    devicePixelRatio: MediaQuery.devicePixelRatioOf(context) * scale,
                    size: full
                        ? MediaQuery.sizeOf(context) / scale
                        : const Size(580, 480),
                  ),
                  child: const CupertinoPageScaffold(
                    navigationBar: KoyzePageAppBar(title: '歌手'),
                    child: SizedBox(),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final backButton = find.byWidgetPredicate(
          (w) => w is TvFocusable && w.semanticLabel == '返回',
        );
        expect(
          tester.getTopLeft(backButton).dx,
          full
              ? (defaultTargetPlatform == TargetPlatform.macOS ? 84 : 108)
              : 28,
        );
        await tester.tap(backButton);
        await tester.pumpAndSettle();
        expect(find.text('歌手'), findsNothing);
      }
    },
    variant: const TargetPlatformVariant(<TargetPlatform>{
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets('桌面歌单铺到玻璃下方，最后一首能滚到浮窗上方并点选', (tester) async {
    var played = -1;
    await _pumpShell(
      tester,
      const Size(1088, 720),
      DesktopSongTable(
        songs: List.generate(
          30,
          (i) => MusicItem(id: '$i', name: '歌曲 $i', singer: '歌手', source: 'local'),
        ),
        topInset: 0,
        onTapSong: (i) => played = i,
      ),
    );
    final table = find.byType(DesktopSongTable);
    final bar = tester.getRect(find.byType(DesktopPlaybackBar));
    expect(tester.getRect(table).bottom, greaterThan(bar.bottom));
    await tester.dragFrom(tester.getCenter(table), const Offset(0, -2200));
    await tester.pumpAndSettle();
    final last = find.text('歌曲 29');
    expect(tester.getBottomLeft(last).dy, lessThan(bar.top));
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(played, 29);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('桌面拖动分隔线同步调整表头与歌曲行，双击复位', (tester) async {
    var sorted = false;
    await _pumpShell(
      tester,
      const Size(1440, 900),
      DesktopSongTable(
        songs: [
          MusicItem(id: '1', name: '测试曲目', singer: '测试歌手', source: 'local'),
        ],
        topInset: 0,
        onTapSong: (_) {},
        onSortChanged: (_) => sorted = true,
      ),
    );
    final table = find.byType(DesktopSongTable);
    Offset artist(String label) => tester.getTopLeft(
      find.descendant(of: table, matching: find.text(label)),
    );
    final before = artist('歌手').dx;
    Offset grip() => artist('歌手') + const Offset(-6, 7);
    await tester.dragFrom(grip(), const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(artist('歌手').dx, greaterThan(before + 20));
    expect(artist('测试歌手').dx, closeTo(artist('歌手').dx, 0.1));
    await tester.dragFrom(grip(), const Offset(600, 0));
    await tester.pumpAndSettle();
    await tester.tapAt(grip());
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(grip());
    await tester.pumpAndSettle();
    expect(artist('歌手').dx, closeTo(before, 0.1));
    expect(sorted, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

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
        lessThanOrEqualTo(size.height - DesktopPlaybackBar.tvBarHeight),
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

  testWidgets('英文 MiniPlay 的桌面歌词按钮和锁定提示使用英文', (tester) async {
    await _pumpShell(
      tester,
      const Size(1440, 800),
      const SizedBox.expand(),
      locale: const Locale('en'),
    );
    Finder control(String label) => find.descendant(
      of: find.byType(DesktopPlaybackBar),
      matching: find.byWidgetPredicate(
        (w) => w is TvFocusable && w.semanticLabel == label,
      ),
    );
    expect(control('Live lyrics'), findsOneWidget);
    expect(control('Play queue'), findsOneWidget);
    await tester.tap(control('Show desktop lyrics'));
    await tester.pumpAndSettle();
    expect(control('Close desktop lyrics'), findsOneWidget);
    await tester.tap(control('Lock desktop lyrics'));
    await tester.pumpAndSettle();
    expect(control('Unlock desktop lyrics'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    '桌面全屏从真实浮窗展开，铺满后保持窗口圆角',
    (tester) async {
      const size = Size(1088, 720);
      final router = await _pumpShell(tester, size, const SizedBox.expand());
      final bar = tester.getRect(find.byType(DesktopPlaybackBar));
      final cover = tester.getRect(find.byKey(miniPlayerCoverKey));
      expect(cover.left - bar.left, 8);
      expect(cover.top - bar.top, 8);
      expect(bar.bottom - cover.bottom, 8);
      final window = find.byKey(const ValueKey('desktop-player-window'));
      unawaited(router.push<void>('/player'));
      await tester.pump();
      var previous = 20.0;
      var sawBar = false;
      var sawRounding = false;
      final panelRadius = kDesktopPanelCorner.x;
      for (var i = 0; i < 50; i++) {
        await tester.pump(const Duration(milliseconds: 12));
        final p = playerRouteProgress.value;
        if (p == 0) continue;
        final clip = tester.widget<ClipRRect>(window);
        final frame = clip.clipper!.getClip(size);
        final expected = Rect.lerp(bar, Offset.zero & size, p)!;
        expect(frame.outerRect.left, closeTo(expected.left, .01));
        expect(frame.outerRect.right, closeTo(expected.right, .01));
        expect(frame.outerRect.top, closeTo(expected.top, .01));
        expect(frame.outerRect.bottom, closeTo(expected.bottom, .01));
        final radius = frame.tlRadiusX;
        expect(radius, inInclusiveRange(panelRadius, previous + .001));
        if (p < .65) {
          sawBar = true;
          expect(radius, 20);
        }
        if (radius > panelRadius && radius < 20) sawRounding = true;
        previous = radius;
        if (p == 1) {
          expect(clip.clipBehavior, Clip.antiAlias);
          break;
        }
      }
      expect(playerRouteProgress.value, 1);
      expect(previous, panelRadius);
      expect(sawBar && sawRounding, isTrue);
      await tester.pumpAndSettle();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets('桌面收起和展开侧栏时，播放栏随内容面板对齐', (tester) async {
    await _pumpShell(tester, const Size(1280, 760), const SizedBox.expand());
    final sidebar = find.byType(DesktopSidebar);
    final bar = find.byType(DesktopPlaybackBar);
    for (final collapsed in [true, false]) {
      final label = collapsed ? '收起为图标模式' : '展开侧边栏';
      await tester.tap(
        find.byWidgetPredicate(
          (w) => w is TvFocusable && w.semanticLabel == label,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(tester.getTopLeft(bar).dx, tester.getTopRight(sidebar).dx + 12);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(sidebar).width,
        collapsed ? DesktopSidebar.railWidth : 222,
      );
      expect(tester.getTopLeft(bar).dx, tester.getTopRight(sidebar).dx + 12);
      expect(tester.getBottomRight(bar), const Offset(1260, 744));
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  for (final brightness in Brightness.values) {
    for (final button in [true, false]) {
      testWidgets('桌面播放器${button ? '点击收起' : '路由返回'}最后几帧底栏不突然变亮 $brightness', (
        tester,
      ) async {
        final router = await _pumpShell(
          tester,
          const Size(1088, 848),
          const SizedBox.expand(),
          brightness: brightness,
        );
        final initial = await _barBackground(tester);
        unawaited(router.push<void>('/player'));
        await tester.pumpAndSettle();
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
        var closingSamples = 0;
        for (var i = 0; i < 32; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          final progress = playerRouteProgress.value;
          if (progress > .03) continue;
          final sample = await _barBackground(tester);
          for (var channel = 0; channel < sample.length; channel++) {
            expect(
              sample[channel],
              closeTo(initial[channel], 1),
              reason: '进度 $progress，播放条底色 $sample，静止时 $initial',
            );
          }
          if (progress == 0) break;
          closingSamples++;
        }
        expect(closingSamples, greaterThan(0));
        expect(playerRouteProgress.value, 0);
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    }
  }

  testWidgets('鼠标停在封面落点时收起播放器不压暗或缩放小封面', (tester) async {
    final router = await _pumpShell(
      tester,
      const Size(1088, 657),
      const SizedBox(),
    );
    final cover = find.byKey(miniPlayerCoverKey);
    final rest = tester.getRect(cover);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: rest.center);
    addTearDown(mouse.removePointer);
    await tester.pumpAndSettle();
    unawaited(router.push<void>('/player'));
    await tester.pumpAndSettle();
    router.pop();
    await tester.pumpAndSettle();
    final arrow = find.descendant(
      of: cover,
      matching: find.byWidgetPredicate(
        (w) => w is KoyzeIcon && w.icon == CupertinoIcons.chevron_up,
      ),
    );
    expect(arrow, findsOneWidget);
    expect(tester.getRect(cover), rest);
    expect(
      find.descendant(
        of: cover,
        matching: find.byWidgetPredicate(
          (w) =>
              w is DecoratedBox &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).color == const Color(0x66000000),
        ),
      ),
      findsNothing,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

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
        final barRect = tester.getRect(find.byType(DesktopPlaybackBar));
        expect(barRect.left, tester.getTopRight(sidebar).dx + 12);
        expect(start.bottom, size.height - 8);
        expect(start.bottom, greaterThan(barRect.bottom));
        expect(barRect.height, 66);
        expect(barRect.right, size.width - 20);
        expect(barRect.bottom, size.height - 16);
        expect(toolbarRect.top, 8);
        expect(
          find.descendant(of: toolbar, matching: find.text('Koyze')),
          findsNothing,
        );
        expect(
          find.descendant(of: sidebar, matching: find.text('Koyze')),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel('前进'), findsNothing);
        expect(find.bySemanticsLabel('后退'), findsNothing);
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
          final miniCover = find.descendant(
            of: find.byKey(miniPlayerCoverKey),
            matching: find.byType(PlayerCoverFrame),
          );
          expect(miniCover, findsOneWidget);
          final hidden = tester
              .widgetList<Opacity>(
                find.ancestor(of: miniCover, matching: find.byType(Opacity)),
              )
              .any((fade) => fade.opacity == 0);
          expect(hidden, progress > 0);
          final flight = find.descendant(
            of: find.byKey(const ValueKey('full-player-flight-artwork')),
            matching: find.byType(PlayerCoverFrame),
          );
          expect(flight, progress > 0 ? findsOneWidget : findsNothing);
          if (progress > 0) {
            final order = find.byWidgetPredicate(
              (w) =>
                  w.key == const ValueKey('desktop-playback-bar') ||
                  w.key == const ValueKey('side-content'),
            );
            expect(
              tester.firstWidget(order).key,
              const ValueKey('side-content'),
            );
          }
          expect(tester.element(sidebar), same(sidebarElement));
          expect(tester.element(drawer), same(drawerElement));
          expect(tester.getBottomLeft(sidebar).dy, size.height);
          expect(tester.getBottomLeft(drawer).dy, barTop - 8);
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
