import 'package:koyze/core/widgets/cupertino_kit.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koyze/core/audio/equalizer_bridge.dart';
import 'package:koyze/core/player_route_progress.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/widgets/adaptive_song_list.dart';
import 'package:koyze/core/widgets/compact_high_resolution_scale.dart';
import 'package:koyze/core/widgets/frosted_tab_header.dart';
import 'package:koyze/core/widgets/gradient_bar_backgrounds.dart';
import 'package:koyze/core/widgets/koyze_icon.dart';
import 'package:koyze/core/widgets/koyze_page_app_bar.dart';
import 'package:koyze/core/widgets/landscape_split_pane.dart';
import 'package:koyze/core/widgets/play_pulse_button.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';
import 'package:koyze/features/cloud/presentation/cloud_provider.dart';
import 'package:koyze/features/download/domain/download_task.dart';
import 'package:koyze/features/download/presentation/download_provider.dart';
import 'package:koyze/features/download/presentation/download_screen.dart';
import 'package:koyze/features/equalizer/presentation/equalizer_provider.dart';
import 'package:koyze/features/home/presentation/home_hero_card.dart';
import 'package:koyze/features/home/presentation/home_screen.dart';
import 'package:koyze/features/home/presentation/independent_side_rail.dart';
import 'package:koyze/features/home/presentation/main_scaffold.dart';
import 'package:koyze/features/home/presentation/widgets/mini_bar.dart';
import 'package:koyze/features/lyric/domain/lyric.dart';
import 'package:koyze/features/lyric/presentation/lyric_provider.dart';
import 'package:koyze/features/lyric/presentation/lyric_view.dart';
import 'package:koyze/features/nas/presentation/nas_provider.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/player/domain/player_service.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/player/presentation/player_screen.dart';
import 'package:koyze/features/playlist/data/playlist_repository.dart';
import 'package:koyze/features/playlist/domain/playlist.dart';
import 'package:koyze/features/playlist/presentation/playlist_provider.dart';
import 'package:koyze/features/playlist/presentation/playlist_screen.dart';
import 'package:koyze/features/search/domain/album_tracks.dart';
import 'package:koyze/features/search/presentation/album_detail_screen.dart';
import 'package:koyze/features/search/presentation/album_tracks_provider.dart';
import 'package:koyze/features/settings/presentation/settings_provider.dart';
import 'package:koyze/features/settings/presentation/settings_screen.dart';
import 'package:koyze/features/stats/data/play_history_store.dart';
import 'package:koyze/features/stats/presentation/play_history_provider.dart';
import 'package:koyze/features/stats/presentation/stats_screen.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';

import '../../test_helpers/icon_finder.dart';
class _MemoryPlaylistRepository implements PlaylistRepository {
  _MemoryPlaylistRepository(this.snapshot);

  PlaylistSnapshot snapshot;

  @override
  Future<PlaylistSnapshot> load() async => snapshot;

  @override
  Future<void> save(PlaylistSnapshot value) async => snapshot = value;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    playerRouteProgress.value = 1;
  });

  tearDown(() {
    playerRouteProgress.value = 0;
  });

  Widget playerHarness({required MusicItem music, double textScale = 1.0}) {
    return ProviderScope(
      overrides: [
        currentMusicProvider.overrideWithValue(music),
        playerServiceProvider.overrideWithValue(PlayerService()),
        currentMediaItemProvider.overrideWith((ref) => Stream.value(null)),
        playbackStateProvider.overrideWith(
          (ref) => Stream.value(
            PlaybackState(
              playing: false,
              processingState: AudioProcessingState.idle,
              controls: const [],
              systemActions: const {},
            ),
          ),
        ),
        durationProvider.overrideWithValue(
          const AsyncValue.data(Duration(seconds: 210)),
        ),
        playModeProvider.overrideWithValue(PlayMode.sequential),
        playerPositionProvider.overrideWith(PositionNotifier.new),
        beginScrubProvider.overrideWithValue(() async => 0),
        finishScrubProvider.overrideWithValue(
          (int gen, Duration target, {required bool resumeAfter}) async {},
        ),
        cancelScrubProvider.overrideWithValue((int gen) async {}),
        currentLyricProvider.overrideWithValue(
          const Lyrics(
            raw: '[00:05.00]Studio landscape first lyric line',
            lines: [
              LyricLine(
                time: Duration(seconds: 5),
                text: 'Studio landscape first lyric line',
              ),
              LyricLine(
                time: Duration(seconds: 12),
                text: 'Studio landscape second lyric line',
              ),
            ],
          ),
        ),
        currentLineIndexProvider.overrideWithValue(0),
      ],
      child: CupertinoApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: const PlayerScreen(),
      ),
    );
  }

  testWidgets('桌面/平板横屏全屏播放器启用 Studio 双栏舞台并可切换歌词与队列', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final music = MusicItem(
      id: 'studio-1',
      name: 'Studio Song',
      singer: 'Studio Artist',
      duration: const Duration(seconds: 210),
      source: 'local',
    );

    await tester.pumpWidget(playerHarness(music: music));
    await tester.pump(const Duration(milliseconds: 300));

    final rightStage = find.byKey(const ValueKey('studio-player-right-stage'));
    expect(rightStage, findsOneWidget);
    expect(find.byKey(const ValueKey('studio-stage-lyrics')), findsOneWidget);
    expect(find.byType(LyricView), findsOneWidget);
    expect(find.text('Studio Song'), findsWidgets);

    // 右侧舞台严格在左侧播放台右侧
    expect(tester.getTopLeft(rightStage).dx, greaterThan(450));

    // 点击顶栏分段胶囊切换到内联队列
    await tester.tap(findKoyzeIcon(kPlayQueueIcon).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('studio-stage-queue')), findsOneWidget);
    expect(find.byType(LyricView), findsNothing);

    // 切回歌词
    await tester.tap(findKoyzeIcon(CupertinoIcons.text_quote).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('studio-stage-lyrics')), findsOneWidget);
    expect(find.byType(LyricView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('手机矮横屏放大字体下全屏播放器不发生溢出', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final music = MusicItem(
      id: 'phone-1',
      name: 'Very Long Landscape Track Title That Wraps Or Ellipsizes',
      singer: 'Phone Landscape Artist',
      duration: const Duration(seconds: 185),
      source: 'local',
    );

    await tester.pumpWidget(playerHarness(music: music, textScale: 1.35));
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.byKey(const ValueKey('studio-player-right-stage')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('横屏首页在桌面视口启用双栏布局并发布卡片管理胶囊到侧栏', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final headers = RootHeaderController();
    addTearDown(headers.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [playlistsProvider.overrideWithValue(const [])],
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RootHeaderScope(
            controller: headers,
            child: const RootShellLayout(
              usesSideNavigation: true,
              child: CupertinoPageScaffold(child: HomeScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(HomeHeroCard), findsOneWidget);
    expect(headers.headerFor(0)?.actions, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('横屏歌单页按 NAS 连接状态切换 2+2 和 2+3 布局且不显示空自定义栏', (tester) async {
    tester.view.physicalSize = const Size(1280, 480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final connected = StateProvider<bool>((ref) => false);
    final container = ProviderContainer(
      overrides: [
        anyNasConnectedProvider.overrideWith((ref) => ref.watch(connected)),
        playlistRepositoryProvider.overrideWithValue(
          _MemoryPlaylistRepository(
            PlaylistSnapshot(schemaVersion: 1, playlists: const []),
          ),
        ),
      ],
    );
    await container.read(playlistServiceProvider).init();

    final headers = RootHeaderController();
    addTearDown(headers.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RootHeaderScope(
            controller: headers,
            child: const RootShellLayout(
              usesSideNavigation: true,
              child: CupertinoPageScaffold(child: PlaylistScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final s = S.fromLocale(const Locale('zh'));
    // 第一行 2 卡（收藏 + 推荐）并排
    final favorites = find.text(s.favorites);
    final recommend = find.text(s.forYou);
    expect(favorites, findsOneWidget);
    expect(recommend, findsOneWidget);
    expect(
      (tester.getTopLeft(favorites).dy - tester.getTopLeft(recommend).dy).abs(),
      lessThan(2),
    );
    expect(
      tester.getTopLeft(recommend).dx,
      greaterThan(tester.getTopRight(favorites).dx),
    );

    // 未连接时第二行和第一行的两列对齐。
    final local = find.text(s.localMusic);
    final subsonic = find.text(s.nasLibrary);
    final smart = find.text(s.smartPlaylists);
    expect(local, findsOneWidget);
    expect(subsonic, findsNothing);
    expect(smart, findsOneWidget);
    expect(find.text(s.recentPlays), findsNothing);
    expect(tester.getTopLeft(local).dx, tester.getTopLeft(favorites).dx);
    expect(tester.getTopLeft(smart).dx, tester.getTopLeft(recommend).dx);
    container.read(connected.notifier).state = true;
    await tester.pumpAndSettle();
    expect(subsonic, findsOneWidget);
    expect(
      tester.getTopLeft(subsonic).dx,
      greaterThan(tester.getTopRight(local).dx),
    );
    expect(
      tester.getTopLeft(smart).dx,
      greaterThan(tester.getTopRight(subsonic).dx),
    );

    // 无自建歌单时不显示空自定义栏，搜索栏旁提供新建入口，导入入口发布到侧栏动作槽
    expect(find.text(s.customPlaylists), findsNothing);
    expect(find.text(s.create), findsOneWidget);
    expect(headers.headerFor(2)?.actions, hasLength(1));
    await tester.tap(smart);
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text(s.recentPlays)).dy,
      greaterThan(tester.getBottomLeft(smart).dy),
    );
    container.read(connected.notifier).state = false;
    await tester.pumpAndSettle();
    expect(subsonic, findsNothing);
    expect(find.text(s.recentPlays), findsOneWidget);
    expect(tester.getTopLeft(smart).dx, tester.getTopLeft(recommend).dx);
    expect(find.text(s.recentPlays).hitTestable(), findsOneWidget);
    await tester.ensureVisible(find.text(s.smartNeverPlayed));
    await tester.pumpAndSettle();
    expect(find.text(s.smartNeverPlayed).hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });

  testWidgets('横屏歌单页有自建歌单时上方全宽 Bento 下方多列展示自建歌单', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final now = DateTime.utc(2026);
    final customPlaylist = Playlist(
      id: 'custom-1',
      name: '夜听歌单',
      createdAt: now,
      updatedAt: now,
    );
    final container = ProviderContainer(
      overrides: [
        playlistRepositoryProvider.overrideWithValue(
          _MemoryPlaylistRepository(
            PlaylistSnapshot(schemaVersion: 1, playlists: [customPlaylist]),
          ),
        ),
      ],
    );
    await container.read(playlistServiceProvider).init();

    final headers = RootHeaderController();
    addTearDown(headers.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RootHeaderScope(
            controller: headers,
            child: const RootShellLayout(
              usesSideNavigation: true,
              child: CupertinoPageScaffold(child: PlaylistScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final favorites = find.text('收藏列表');
    final custom = find.text('夜听歌单');
    expect(favorites, findsOneWidget);
    expect(custom, findsOneWidget);
    // 自建歌单紧随全宽内置 Bento 区下方展示，不再产生半屏空洞
    expect(
      tester.getTopLeft(custom).dy,
      greaterThan(tester.getBottomLeft(favorites).dy),
    );
    expect(headers.headerFor(2)?.actions, hasLength(1));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });

  testWidgets('横屏侧栏不展示快捷功能，保持四个主导航清爽聚焦', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        cloudSessionProvider.overrideWith(
          () => CloudSessionNotifier(autoRefresh: false),
        ),
      ],
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CupertinoPageScaffold(
            child: SizedBox(
              width: 260,
              height: 680,
              child: RootSideNav(
                selectedIndex: 0,
                headers: RootHeaderController(),
                onTap: (_) {},
                currentPath: '/',
                onOpenSync: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('首页'), findsOneWidget);
    expect(find.text('榜单'), findsOneWidget);
    expect(find.text('歌单'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('快捷功能'), findsNothing);
    expect(find.text('搜索'), findsNothing);
    expect(find.text('收藏列表'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });

  testWidgets('横屏设置页采用平衡双列并保留搜索入口', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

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
        playerSpectrumSupportedProvider.overrideWithValue(true),
      ],
    );
    addTearDown(container.dispose);

    final headers = RootHeaderController();
    addTearDown(headers.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RootHeaderScope(
            controller: headers,
            child: const RootShellLayout(
              usesSideNavigation: true,
              child: CupertinoPageScaffold(child: SettingsScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 横屏设置页去掉冗余标题栏，搜索入口通过 RootHeaderController 呈现在左侧栏动作胶囊位
    expect(headers.headerFor(3)?.actions, hasLength(1));
    // 账号卡在分栏上方，曲库和播放分别落在左右两列。
    final playback = find.text('播放与音效');
    final source = find.text('曲库与音源');
    expect(playback, findsOneWidget);
    expect(source, findsOneWidget);
    expect(
      tester.getTopLeft(find.text('云端账号')).dy,
      lessThan(tester.getTopLeft(source).dy),
    );
    expect(
      (tester.getTopLeft(playback).dx - tester.getTopLeft(source).dx).abs(),
      greaterThan(250),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('横屏专辑详情直接展示曲目，不预留封面栏', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          albumTracksProvider.overrideWith(
            (ref, query) async => AlbumTrackList(
              origin: AlbumTracksOrigin.search,
              albumName: 'Midnight Tape',
              artistName: 'Echoes',
              songs: List.generate(
                10,
                (i) => MusicItem(
                  id: 'a-$i',
                  name: 'Album Track $i',
                  singer: 'Echoes',
                  source: 'tx',
                ),
              ),
            ),
          ),
          currentMusicProvider.overrideWithValue(null),
        ],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AlbumDetailScreen(
            albumName: 'Midnight Tape',
            artistName: 'Echoes',
            albumId: 'al-1',
            platform: 'tx',
            source: 'tx',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LandscapeSplitPane), findsNothing);
    final albumTrack = find.text('Album Track 0');
    expect(tester.getTopLeft(albumTrack).dx, lessThan(180));
    expect(tester.takeException(), isNull);
  });

  testWidgets('横屏下载管理启用左进度摘要右任务流分栏', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          downloadTasksProvider.overrideWithValue([
            for (var i = 0; i < 6; i++)
              DownloadTask(
                id: 'd-$i',
                musicId: 'm-$i',
                name: 'Download Track $i',
                singer: 'Artist',
                createdAt: DateTime.utc(2026),
              ),
          ]),
        ],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: DownloadScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LandscapeSplitPane), findsOneWidget);
    final progressBar = find.byType(CupertinoLinearProgress);
    final downloadTrack = find.text('Download Track 0');
    expect(
      tester.getTopLeft(downloadTrack).dx,
      greaterThan(tester.getTopRight(progressBar).dx),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('横屏听歌统计启用左图表右榜单仪表盘分栏', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final store = PlayHistoryStore(() async => throw StateError('unused'))
      ..record(
        songId: 'st-1',
        songTitle: '仪表盘测试曲',
        artistName: '测试音乐人',
        albumTitle: '测试专',
        source: 'tx',
        startedAt: DateTime.now(),
        listenedSec: 120,
      );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [playHistoryStoreProvider.overrideWithValue(store)],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: StatsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LandscapeSplitPane), findsOneWidget);
    final hourChart = find.text('一天中的收听分布');
    final topSong = find.text('仪表盘测试曲');
    expect(
      tester.getTopLeft(topSong).dx,
      greaterThan(tester.getTopLeft(hourChart).dx + 200),
    );
    expect(tester.takeException(), isNull);

    // 显式释放 store，在 testWidgets 检查挂起定时器前取消 2 秒防抖保存定时器。
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });

  test('威朗 Pro 1920×720 8:3 超宽屏几何参数与四列断点正确', () {
    expect(isUltraWideViewport(const Size(1920, 720)), isTrue);
    expect(isUltraWideViewport(const Size(1280, 480)), isTrue);
    expect(isUltraWideViewport(const Size(998, 432)), isTrue);
    expect(isUltraWideViewport(const Size(844, 390)), isFalse);
    expect(isUltraWideViewport(const Size(1280, 800)), isFalse);

    expect(AdaptiveSongList.columnCountFor(1520), 4);
    expect(AdaptiveSongList.columnCountFor(1080), 3);
    expect(AdaptiveSongList.columnCountFor(900), 2);

    // 8:3 超宽屏悬浮迷你播放条不再被收窄到 900pt
    expect(
      miniPlayerSideInset(
        pageWidth: 1580,
        usesSideNavigation: true,
        ultraWide: true,
      ),
      closeTo((1580 - 1360) / 2, 0.01),
    );
  });

  for (final (width, fullscreen, tv, three) in [
    (1024.0, false, false, false),
    (1024.0, true, false, true),
    (1200.0, false, false, true),
    (960.0, false, true, true),
  ]) {
    testWidgets('桌面三分区 width=$width fullscreen=$fullscreen tv=$tv', (
      tester,
    ) async {
      final size = Size(width, 640);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.view.display.size = fullscreen ? size : const Size(1920, 1080);
      addTearDown(tester.view.reset);
      addTearDown(tester.view.display.reset);
      final music = MusicItem(
        id: 'desktop',
        name: 'Desktop Track',
        singer: 'Artist',
        source: 'local',
      );
      await tester.pumpWidget(DesktopShellScope(
        isDesktopShell: true,
        isTv: tv,
        child: playerHarness(music: music),
      ));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const ValueKey('cockpit-player-body')),
          three ? findsOneWidget : findsNothing);
      if (three) {
        final cover = tester.getRect(find.byKey(const ValueKey('full-player-artwork-reveal')));
        final controls = tester.getRect(find.byType(PlayPulseButton));
        final lyrics = tester.getRect(find.byKey(const ValueKey('studio-player-right-stage')));
        expect(cover.right, lessThan(controls.left));
        expect(controls.right, lessThan(lyrics.left));
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('威朗 Pro 1920×720 (1.5x 带车机栏 998×432) 启用三分区座舱全屏播放器', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(998, 432);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final music = MusicItem(
      id: 'verano-1',
      name: 'Verano Cockpit Track',
      singer: 'Buick Drive',
      duration: const Duration(seconds: 225),
      source: 'local',
    );

    await tester.pumpWidget(playerHarness(music: music));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('cockpit-player-body')), findsOneWidget);
    final cover = find.byKey(const ValueKey('full-player-artwork-reveal'));
    final title = find.text('Verano Cockpit Track').first;
    final rightStage = find.byKey(const ValueKey('studio-player-right-stage'));

    expect(cover, findsOneWidget);
    expect(rightStage, findsOneWidget);
    expect(find.byType(LyricView), findsOneWidget);

    // 左大封面 + 下方歌名歌手 -> 中播控 -> 右歌词三分区严格从左到右排列，且封面尺寸充裕
    final coverRect = tester.getRect(cover);
    final titleRect = tester.getRect(title);
    final playRect = tester.getRect(find.byType(PlayPulseButton));
    final stageRect = tester.getRect(rightStage);
    expect(coverRect.width, greaterThanOrEqualTo(220));
    expect(titleRect.top, greaterThanOrEqualTo(coverRect.bottom));
    expect(playRect.left, greaterThan(coverRect.right));
    expect(stageRect.left, greaterThan(playRect.right));

    // 可一键切换队列且无溢出
    await tester.tap(findKoyzeIcon(kPlayQueueIcon).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('studio-stage-queue')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('威朗 Pro 2.0x 高缩放 (749×360 右侧视口) 通过作用域仍启用座舱三分区且零溢出', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(749, 360);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final music = MusicItem(
      id: 'verano-2x',
      name: 'High DPI Cockpit Track',
      singer: 'Artist',
      duration: const Duration(seconds: 200),
      source: 'local',
    );

    await tester.pumpWidget(
      UltraWideCockpitScope(
        isUltraWide: true,
        child: playerHarness(music: music),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('cockpit-player-body')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('studio-player-right-stage')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('威朗 Pro 8:3 首页快捷网格与专辑详情布局', (tester) async {
    tester.view.physicalSize = const Size(998, 432);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 1. 首页 8:3 看板
    final headers = RootHeaderController();
    addTearDown(headers.dispose);
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('verano-home'),
        overrides: [playlistsProvider.overrideWithValue(const [])],
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RootHeaderScope(
            controller: headers,
            child: const UltraWideCockpitScope(
              isUltraWide: true,
              child: RootShellLayout(
                usesSideNavigation: true,
                obscuredBottom: 88,
                child: CupertinoPageScaffold(child: HomeScreen()),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(HomeHeroCard), findsOneWidget);
    expect(headers.headerFor(0)?.actions, hasLength(1));
    expect(tester.takeException(), isNull);

    // 专辑详情在矮屏下也只保留歌曲播放入口。
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('verano-album'),
        overrides: [
          albumTracksProvider.overrideWith(
            (ref, query) async => AlbumTrackList(
              origin: AlbumTracksOrigin.search,
              albumName: 'Cruising Night',
              artistName: 'Verano',
              songs: List.generate(
                8,
                (i) => MusicItem(
                  id: 'v-$i',
                  name: 'Drive Track $i',
                  singer: 'Verano',
                  source: 'tx',
                ),
              ),
            ),
          ),
          currentMusicProvider.overrideWithValue(null),
        ],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AlbumDetailScreen(
            albumName: 'Cruising Night',
            artistName: 'Verano',
            albumId: 'va-1',
            platform: 'tx',
            source: 'tx',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('播放全部'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('威朗 Pro 1920×720 原生 1x (右侧 1600×720) 设置页解锁三列平衡排布', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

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
        playerSpectrumSupportedProvider.overrideWithValue(true),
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
          home: UltraWideCockpitScope(
            isUltraWide: true,
            child: RootShellLayout(
              usesSideNavigation: true,
              child: CupertinoPageScaffold(child: SettingsScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 账号卡下的前三组应落在 3 个不同的水平列中。
    final xs = {
      tester.getTopLeft(find.text('曲库与音源')).dx.round(),
      tester.getTopLeft(find.text('播放与音效')).dx.round(),
      tester.getTopLeft(find.text('外观与播放器')).dx.round(),
    };
    expect(xs.length, 3);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('威朗 Pro 1.0x 原生 1920×720 (右侧 1600×720) 放大座舱播放器封面与首页竖排快捷卡', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    // 1. 全屏播放器在 1.0x 大座舱下封面放大至 >= 400dp
    final music = MusicItem(
      id: 'verano-1x',
      name: 'Verano 1.0x HD Track',
      singer: 'Buick Studio',
      duration: const Duration(seconds: 240),
      source: 'local',
    );
    await tester.pumpWidget(
      UltraWideCockpitScope(
        isUltraWide: true,
        child: playerHarness(music: music),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    final cover = find.byKey(const ValueKey('full-player-artwork-reveal'));
    final actualCoverRect = tester.getRect(cover);
    expect(actualCoverRect.width, greaterThanOrEqualTo(400));
    // 校验飞行封面 morph 终点与真实封面几何严格对齐（误差 <= 1.0px，消除最后一帧跳动）
    final expectedRect = fullArtworkRectForTesting(
      tester.element(cover),
      screenW: 1600,
      screenH: 720,
    );
    expect(
      (actualCoverRect.left - expectedRect.left).abs(),
      lessThanOrEqualTo(1.0),
    );
    expect(
      (actualCoverRect.top - expectedRect.top).abs(),
      lessThanOrEqualTo(1.0),
    );
    expect(
      (actualCoverRect.width - expectedRect.width).abs(),
      lessThanOrEqualTo(1.0),
    );
    // 1.0x 座舱播放器主播放键放大至 72dp 保障车机触控安全
    final playBtn = tester.getSize(find.byType(PlayPulseButton));
    expect(playBtn.width, greaterThanOrEqualTo(72));
    expect(tester.takeException(), isNull);

    // 2. 首页在 1.0x (1600×720) 下快捷卡自然撑高至 >= 150dp 与主卡齐平
    await tester.pumpWidget(
      ProviderScope(
        key: const ValueKey('verano-1x-home'),
        overrides: [playlistsProvider.overrideWithValue(const [])],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: UltraWideCockpitScope(
            isUltraWide: true,
            child: RootShellLayout(
              usesSideNavigation: true,
              obscuredBottom: 94,
              child: CupertinoPageScaffold(child: HomeScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    final heroRect = tester.getRect(find.byType(HomeHeroCard));
    final firstQuick = tester.getRect(find.byKey(const ValueKey('quick-ai')));
    final lastQuick = tester.getRect(
      find.byKey(const ValueKey('quick-equalizer')),
    );
    expect(firstQuick.height, greaterThanOrEqualTo(150));
    expect(heroRect.height, greaterThanOrEqualTo(540));
    expect(heroRect.top, closeTo(34.0, 1.0));
    expect((heroRect.bottom - lastQuick.bottom).abs(), lessThanOrEqualTo(24));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('设置页「横屏缩放」仅在横屏下可见，并支持切换 1.0× / 1.5× / 2.0×', (tester) async {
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
        playerSpectrumSupportedProvider.overrideWithValue(false),
      ],
    );

    // 1. 竖屏下不显示「横屏缩放」
    tester.view.physicalSize = const Size(390, 6000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CupertinoPageScaffold(child: SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('横屏缩放'), findsNothing);

    // 2. 进入横屏后显示「横屏缩放」，默认「自动」，点开可选择 自动 / 1.0× / 1.5× / 2.0×
    tester.view.physicalSize = const Size(1600, 1400);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: UltraWideCockpitScope(
            isUltraWide: true,
            child: RootShellLayout(
              usesSideNavigation: true,
              child: CupertinoPageScaffold(child: SettingsScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('屏幕与布局'));
    await tester.pumpAndSettle();
    final scaleRow = find.text('横屏缩放');
    expect(scaleRow, findsOneWidget);
    expect(find.text('自动'), findsOneWidget);

    await tester.tap(scaleRow);
    await tester.pumpAndSettle();
    expect(find.text('1.0×'), findsOneWidget);
    expect(find.text('1.5×'), findsOneWidget);
    expect(find.text('2.0×'), findsOneWidget);

    await tester.tap(find.text('1.5×'));
    await tester.pumpAndSettle();
    expect(container.read(landscapeScaleProvider), LandscapeUiScale.x15);
    expect(tester.takeException(), isNull);

    // 3. 小屏手机横屏（852×393）打开选择器时 1.5× / 2.0× 诚实置灰不可点，绝不误选
    tester.view.physicalSize = const Size(852, 393);
    tester.view.devicePixelRatio = 1.0;
    await container
        .read(landscapeScaleProvider.notifier)
        .setScale(LandscapeUiScale.auto);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppFrameRawViewportScope(
            rawLogicalSize: Size(852, 393),
            rawDevicePixelRatio: 3.0,
            child: RootShellLayout(
              usesSideNavigation: true,
              child: CupertinoPageScaffold(child: SettingsScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('屏幕与布局'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('屏幕与布局'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('横屏缩放'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('1.5×'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(container.read(landscapeScaleProvider), LandscapeUiScale.auto);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });

  testWidgets('1.0x 无顶栏时左侧栏保持清爽主导航，右侧子页标题栏保持 60dp 不虚胖', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    double? rightTopPadding;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          cloudSessionProvider.overrideWith(
            () => CloudSessionNotifier(autoRefresh: false),
          ),
        ],
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              IndependentSideRail(child: child ?? const SizedBox.shrink()),
          home: Builder(
            builder: (context) {
              rightTopPadding = MediaQuery.paddingOf(context).top;
              return const CupertinoPageScaffold(
                navigationBar: KoyzePageAppBar(title: '详情'),
                child: SizedBox.expand(),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 右侧子页不注入伪造 padding.top，KoyzePageAppBar 保持清爽 60dp 而非 94dp 玻璃块
    expect(rightTopPadding, 0.0);
    expect(
      tester.getSize(find.byType(KoyzePageAppBar)).height,
      koyzeToolbarHeight,
    );
    expect(find.text('Koyze'), findsOneWidget);
    expect(find.text('首页'), findsOneWidget);
    expect(find.text('快捷功能'), findsNothing);
    expect(find.text('搜索'), findsNothing);
    expect(find.text('收藏列表'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('侧栏 2×3 宫格在 560–666dp 各临界高度下绝不溢出', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    for (final h in <double>[560, 590, 600, 610, 620, 635, 650, 666]) {
      tester.view.physicalSize = Size(1200, h);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            cloudSessionProvider.overrideWith(
              () => CloudSessionNotifier(autoRefresh: false),
            ),
          ],
          child: CupertinoApp(
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: CupertinoPageScaffold(child: SizedBox(
                width: 268,
                height: h,
                child: RootSideNav(
                  selectedIndex: 0,
                  headers: RootHeaderController(),
                  onTap: (_) {},
                  currentPath: '/',
                  onOpenSync: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'height=$h overflowed');
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('横屏高缩放下侧栏宽度与悬浮迷你条高度平滑收缩，不影响常规尺寸', () {
    // 常规 >= 800dp 宽度保持原契约
    expect(sideRailContentWidth(800), 180);
    expect(sideRailContentWidth(1200), closeTo(264, 0.01));
    expect(sideRailContentWidth(1600), 320);
    // 2.0× 高缩放窄横屏（512–720dp）平滑收窄侧栏把宽度还给内容区
    expect(sideRailContentWidth(720), closeTo(162, 0.01));
    expect(sideRailContentWidth(640), 148);
    expect(sideRailContentWidth(512), 148);

    // 高度 < 380dp（如 2.0× 车机 960×360 / 300dp 最小短边）启用紧凑悬浮迷你条
    final compactMini = KoyzeMiniBarMetrics(
      screen: const Size(749, 360),
      bottomInset: 0,
      floating: true,
    );
    expect(compactMini.compactFloating, isTrue);
    expect(compactMini.height, kMiniBarCompactFloatingHeight);
    expect(compactMini.artworkSize, kMiniBarCompactFloatingArtworkSize);

    // 常规横屏（>= 380dp）保持标准 78dp 悬浮迷你条
    final normalMini = KoyzeMiniBarMetrics(
      screen: const Size(998, 480),
      bottomInset: 0,
      floating: true,
    );
    expect(normalMini.compactFloating, isFalse);
    expect(normalMini.height, kMiniBarFloatingHeight);
    expect(normalMini.artworkSize, kMiniBarFloatingArtworkSize);
  });

  testWidgets('高缩放超矮侧栏 (278dp) 仍完整保留标题与四个主入口且不溢出', (tester) async {
    tester.view.physicalSize = const Size(650, 300);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          cloudSessionProvider.overrideWith(
            () => CloudSessionNotifier(autoRefresh: false),
          ),
        ],
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CupertinoPageScaffold(
            child: SizedBox(
              width: 148,
              height: 278,
              child: RootSideNav(
                selectedIndex: 0,
                headers: RootHeaderController(),
                onTap: (_) {},
                currentPath: '/',
                onOpenSync: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Koyze'), findsOneWidget);
    expect(find.text('首页'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('2.0× 窄横屏全屏播放器 (512×384 与 749×312) 大字体下零溢出', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final music = MusicItem(
      id: 'scaled-2x',
      name: '超长测试歌曲标题用于检验 2.0 倍缩放下的横向排布',
      singer: '测试歌手组合',
      duration: const Duration(minutes: 4, seconds: 12),
      source: 'local',
    );

    // 1024×768 @ 2.0× → 512×384（紧凑横屏 5:6 分栏）
    tester.view.physicalSize = const Size(512, 384);
    await tester.pumpWidget(playerHarness(music: music, textScale: 1.2));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);

    // 1920×720 @ 2.0× 带车机栏 → 749×312（三分区座舱）
    tester.view.physicalSize = const Size(749, 312);
    await tester.pumpWidget(
      UltraWideCockpitScope(
        isUltraWide: true,
        child: playerHarness(music: music, textScale: 1.15),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('cockpit-player-body')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('2.0× 窄横屏首页 (460×400) 仍保持双栏布局且搜索条不被挤扁', (tester) async {
    tester.view.physicalSize = const Size(460, 400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [playlistsProvider.overrideWithValue(const [])],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: RootShellLayout(
            usesSideNavigation: true,
            obscuredBottom: 76,
            topInsetConsumed: true,
            child: CupertinoPageScaffold(child: HomeScreen()),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    final heroRect = tester.getRect(find.byType(HomeHeroCard));
    final shortcutsRect = tester.getRect(find.text('快捷功能'));
    // 双栏验证：右侧快捷功能位于主卡右侧而非下方
    expect(shortcutsRect.left, greaterThan(heroRect.right - 2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('横屏侧栏将设置放回歌单下方并在底部呈现当前页动作胶囊', (tester) async {
    tester.view.physicalSize = const Size(874, 402);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final headers = RootHeaderController();
    addTearDown(headers.dispose);
    headers.publish(
      3,
      RootHeader(
        title: '设置',
        actions: [
          FrostedHeaderButton(
            icon: CupertinoIcons.search,
            label: '搜索',
            onTap: () {},
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          cloudSessionProvider.overrideWith(
            () => CloudSessionNotifier(autoRefresh: false),
          ),
        ],
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CupertinoPageScaffold(
            child: SizedBox(
              width: 192,
              height: 374,
              child: RootSideNav(
                selectedIndex: 3,
                headers: headers,
                currentPath: '/settings',
                onTap: (_) {},
                onOpenSync: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final playlistsRect = tester.getRect(find.text('歌单'));
    final settingsRect = tester.getRect(find.text('设置'));
    final searchPillRect = tester.getRect(find.text('搜索'));

    // 顺序验证：歌单 → 设置（上方主 Tab 组）→ 搜索胶囊（底部），不再显示多余登录行
    expect(settingsRect.top, greaterThan(playlistsRect.bottom));
    expect(searchPillRect.top, greaterThan(settingsRect.bottom));
    expect(find.text('登录'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('全屏播放器与主壳在 874×402 与 960×440 横屏下计算的迷你封面落点完全一致', (
    tester,
  ) async {
    for (final (windowSize, leading, trailing) in const [
      (Size(874, 402), 62.0, 62.0),
      (Size(960, 440), 0.0, 0.0),
    ]) {
      tester.view.physicalSize = windowSize;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fullRail =
          leading +
          sideRailContentWidth(
            windowSize.width,
            screenHeight: windowSize.height,
          );
      final contentW = windowSize.width - fullRail;
      final railBottom = landscapeChromeBottomGap(
        viewportHeight: windowSize.height,
        systemTopInset: 0,
        systemBottomInset: leading > 0 ? 21 : 0,
      );

      Rect? mainArtworkInWindow;
      Rect? playerArtworkInWindow;

      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(
            size: windowSize,
            padding: EdgeInsets.only(
              left: leading,
              right: trailing,
              bottom: leading > 0 ? 21 : 0,
            ),
            viewPadding: EdgeInsets.only(
              left: leading,
              right: trailing,
              bottom: leading > 0 ? 21 : 0,
            ),
          ),
          child: SideRailTransitionScope(
            fullRailWidth: fullRail,
            trailingSafeInset: trailing,
            chromeBottomGap: railBottom,
            active: true,
            child: CupertinoApp(
              home: Stack(
                fit: StackFit.expand,
                children: [
                  Padding(
                    padding: EdgeInsets.only(left: fullRail),
                    child: MediaQuery(
                      data: MediaQueryData(
                        size: Size(contentW, windowSize.height),
                        padding: EdgeInsets.only(
                          right: trailing,
                          bottom: leading > 0 ? 21 : 0,
                        ),
                        viewPadding: EdgeInsets.only(
                          right: trailing,
                          bottom: leading > 0 ? 21 : 0,
                        ),
                      ),
                      child: Builder(
                        builder: (context) {
                          final m = KoyzeMiniBarMetrics.of(
                            context,
                            floating: true,
                          );
                          mainArtworkInWindow = m.artworkRect.shift(
                            Offset(fullRail, 0),
                          );
                          return const SizedBox.shrink();
                        },
                      ),
                    ),
                  ),
                  Builder(
                    builder: (context) {
                      final m = KoyzeMiniBarMetrics.of(
                        context,
                        floating: true,
                        paneLeftOffset: fullRail,
                      );
                      playerArtworkInWindow = m.artworkRect;
                      return const SizedBox.shrink();
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(
        playerArtworkInWindow!.left,
        closeTo(mainArtworkInWindow!.left, 0.01),
      );
      expect(
        playerArtworkInWindow!.top,
        closeTo(mainArtworkInWindow!.top, 0.01),
      );
      expect(
        playerArtworkInWindow!.width,
        closeTo(mainArtworkInWindow!.width, 0.01),
      );
      expect(
        playerArtworkInWindow!.height,
        closeTo(mainArtworkInWindow!.height, 0.01),
      );
    }
  });
}
