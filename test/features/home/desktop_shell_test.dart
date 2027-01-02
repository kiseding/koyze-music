import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/music_source/platform/music_platform.dart';
import 'package:koyze/core/widgets/cupertino_kit.dart';
import 'package:koyze/core/widgets/favorite_button.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';
import 'package:koyze/features/cloud/presentation/cloud_provider.dart';
import 'package:koyze/features/download/presentation/download_provider.dart';
import 'package:koyze/features/home/presentation/desktop/desktop_home_view.dart';
import 'package:koyze/features/home/presentation/desktop/desktop_right_drawer.dart';
import 'package:koyze/features/leaderboard/presentation/desktop_chart_cards.dart';
import 'package:koyze/features/leaderboard/presentation/desktop_leaderboard_view.dart';
import 'package:koyze/features/home/presentation/desktop/desktop_shell_state.dart';
import 'package:koyze/features/home/presentation/desktop/desktop_sidebar.dart';
import 'package:koyze/features/leaderboard/presentation/leaderboard_provider.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/playlist/domain/playlist.dart';
import 'package:koyze/features/playlist/presentation/playlist_provider.dart';
import 'package:koyze/features/recommend/domain/recommendation_engine.dart';
import 'package:koyze/features/recommend/presentation/recommendation_provider.dart';
import 'package:koyze/features/settings/presentation/desktop_settings_view.dart';
import 'package:koyze/features/settings/presentation/settings_entry.dart';
import 'package:koyze/features/stats/data/play_history_store.dart';
import 'package:koyze/features/stats/presentation/play_history_provider.dart';
import 'package:koyze/features/sync/presentation/cloud_sync_provider.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';

class _FixedLeaderboardCategoriesNotifier
    extends LeaderboardCategoriesNotifier {
  _FixedLeaderboardCategoriesNotifier(this._categories);
  final List<LeaderboardCategory> _categories;

  @override
  AsyncValue<List<LeaderboardCategory>> build() => AsyncValue.data(_categories);
}

class _FixedRecommendationNotifier extends RecommendationNotifier {
  _FixedRecommendationNotifier(this._songs)
    : super(loader: () async => _songs, startupDelay: Duration.zero);
  final List<RecommendedSong> _songs;

  @override
  AsyncValue<List<RecommendedSong>> build() => AsyncValue.data(_songs);

  @override
  Future<void> refreshIfStale({bool urgent = false}) async {}
}

class _InMemoryPlayHistoryStore extends PlayHistoryStore {
  _InMemoryPlayHistoryStore(this._items)
    : super(() => throw UnimplementedError());

  final List<RankedItem> _items;

  @override
  Future<void> load() async {}

  @override
  List<RankedItem> topArtists(
    StatsRange range, {
    int limit = 20,
    DateTime? now,
  }) => _items.take(limit).toList();
}

MusicItem _song(String id, String name, String singer) => MusicItem(
  id: id,
  name: name,
  singer: singer,
  album: 'Test Album',
  duration: const Duration(minutes: 3, seconds: 20),
  source: 'srcA',
  platform: 'srcA',
);

void main() {
  group('shouldUseDesktopShell', () {
    test('enables only on desktop platforms with sufficient window size', () {
      expect(
        shouldUseDesktopShell(
          size: const Size(1280, 800),
          platform: TargetPlatform.macOS,
          isWeb: false,
        ),
        isTrue,
      );
      expect(
        shouldUseDesktopShell(
          size: const Size(1024, 720),
          platform: TargetPlatform.windows,
          isWeb: false,
        ),
        isTrue,
      );
      expect(
        shouldUseDesktopShell(
          size: const Size(900, 600),
          platform: TargetPlatform.linux,
          isWeb: false,
        ),
        isTrue,
      );
      // 桌面端即使拉窄窗口也保持桌面主壳，不突然跳回移动端
      expect(
        shouldUseDesktopShell(
          size: const Size(760, 700),
          platform: TargetPlatform.macOS,
          isWeb: false,
        ),
        isTrue,
      );
      // 原生移动端不启用桌面三栏壳
      expect(
        shouldUseDesktopShell(
          size: const Size(1366, 1024),
          platform: TargetPlatform.iOS,
          isWeb: false,
        ),
        isFalse,
      );
      expect(
        shouldUseDesktopShell(
          size: const Size(1440, 900),
          platform: TargetPlatform.android,
          isWeb: false,
        ),
        isFalse,
      );
      // Web 端按 UA（桌面 OS + 足够视口宽度启用桌面壳；移动 UA 或窄视口走移动端 UI）
      expect(
        shouldUseDesktopShell(
          size: const Size(1440, 900),
          platform: TargetPlatform.macOS,
          isWeb: true,
        ),
        isTrue,
      );
      expect(
        shouldUseDesktopShell(
          size: const Size(1280, 800),
          platform: TargetPlatform.windows,
          isWeb: true,
        ),
        isTrue,
      );
      expect(
        shouldUseDesktopShell(
          size: const Size(540, 800),
          platform: TargetPlatform.macOS,
          isWeb: true,
        ),
        isFalse,
      );
      expect(
        shouldUseDesktopShell(
          size: const Size(1024, 768),
          platform: TargetPlatform.iOS,
          isWeb: true,
        ),
        isFalse,
      );
      expect(
        shouldUseDesktopShell(
          size: const Size(1024, 768),
          platform: TargetPlatform.android,
          isWeb: true,
        ),
        isFalse,
      );
    });
  });

  group('Desktop shell state helpers', () {
    test('right drawer defaults by width and respects manual override', () {
      expect(
        isDesktopRightDrawerOpen(windowWidth: 1300, userOverride: null),
        isTrue,
      );
      expect(
        isDesktopRightDrawerOpen(windowWidth: 1040, userOverride: null),
        isTrue,
      );
      expect(
        isDesktopRightDrawerOpen(windowWidth: 1039, userOverride: null),
        isFalse,
      );
      expect(
        isDesktopRightDrawerOpen(windowWidth: 1440, userOverride: false),
        isFalse,
      );
      expect(
        isDesktopRightDrawerOpen(windowWidth: 960, userOverride: true),
        isTrue,
      );
    });

    test(
      'DesktopNavHistory supports back, forward, dedupe, and player skip',
      () {
        final history = DesktopNavHistory();
        expect(history.canGoBack, isFalse);
        expect(history.canGoForward, isFalse);

        history.record('/');
        expect(history.canGoBack, isFalse);

        history.record('/leaderboard');
        history.record('/player'); // 播放器不入历史栈
        history.record('/playlist/detail/favorites');

        expect(history.canGoBack, isTrue);
        expect(history.stepBack(), '/leaderboard');
        expect(history.canGoForward, isTrue);
        expect(history.stepBack(), '/');
        expect(history.canGoBack, isFalse);
        expect(history.stepForward(), '/leaderboard');

        // 从中间跳转新路径后截断前进历史
        history.record('/recommend');
        expect(history.canGoForward, isFalse);
        expect(history.currentLocation, '/recommend');
        history.dispose();
      },
    );

    test('isNewSongsLeaderboardCategory matches platform-agnostic names', () {
      expect(
        isNewSongsLeaderboardCategory(
          const LeaderboardCategory(id: 'a:1', name: '新歌榜', platform: 'a'),
        ),
        isTrue,
      );
      expect(
        isNewSongsLeaderboardCategory(
          const LeaderboardCategory(
            id: 'b:2',
            name: 'New Releases',
            platform: 'b',
          ),
        ),
        isTrue,
      );
      expect(
        isNewSongsLeaderboardCategory(
          const LeaderboardCategory(id: 'a:3', name: '热歌榜', platform: 'a'),
        ),
        isFalse,
      );
    });
  });

  group('DesktopSidebar', () {
    testWidgets('shows library shortcuts and keeps import next to create', (
      tester,
    ) async {
      final now = DateTime(2026);
      final playlists = [
        Playlist(
          id: 'favorites',
          name: '收藏列表',
          songCount: 88,
          createdAt: now,
          updatedAt: now,
        ),
        Playlist(
          id: 'recent',
          name: '最近播放',
          songCount: 12,
          createdAt: now,
          updatedAt: now,
        ),
        Playlist(
          id: 'local',
          name: '本地音乐',
          songCount: 5,
          createdAt: now,
          updatedAt: now,
        ),
        Playlist(
          id: 'custom_1',
          name: '周杰伦精选',
          songCount: 64,
          createdAt: now,
          updatedAt: now,
        ),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            desktopVisibleChartsProvider.overrideWithValue(const []),
            playlistsProvider.overrideWithValue(playlists),
            downloadCountProvider.overrideWithValue(3),
            cloudSyncProvider.overrideWith(
              () => CloudSyncNotifier(loggedIn: () => false),
            ),
            cloudSessionProvider.overrideWith(
              () => CloudSessionNotifier(autoRefresh: false),
            ),
          ],
          child: CupertinoApp(
            home: CupertinoPageScaffold(
              child: DesktopSidebar(
                selectedBranch: 0,
                currentPath: '/',
                onSelectBranch: (_) {},
                onPushLocation: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Koyze'), findsOneWidget);
      expect(find.text('发现音乐'), findsOneWidget);
      expect(find.text('我的音乐'), findsOneWidget);
      for (final label in ['收藏列表', '猜你喜欢', '下载管理', '听歌统计', '排行榜']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('我的资料库'), findsNothing);
      expect(find.text('我的歌单'), findsOneWidget);
      final importAt = tester.getCenter(
        find.byWidgetPredicate(
          (w) => w is CupertinoTooltip && w.message == '导入歌单',
        ),
      );
      final createAt = tester.getCenter(
        find.byWidgetPredicate(
          (w) => w is CupertinoTooltip && w.message == '新建歌单',
        ),
      );
      expect(importAt.dy, createAt.dy);
      expect(createAt.dx - importAt.dx, inInclusiveRange(22, 32));
      expect(find.text('云同步'), findsOneWidget);
      expect(find.text('周杰伦精选'), findsOneWidget);
      expect(find.text('64'), findsOneWidget);
    });

    testWidgets('collapses cleanly into icon-only mode', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            desktopVisibleChartsProvider.overrideWithValue(const []),
            playlistsProvider.overrideWithValue(const []),
            downloadCountProvider.overrideWithValue(0),
            cloudSyncProvider.overrideWith(
              () => CloudSyncNotifier(loggedIn: () => false),
            ),
            cloudSessionProvider.overrideWith(
              () => CloudSessionNotifier(autoRefresh: false),
            ),
          ],
          child: CupertinoApp(
            home: CupertinoPageScaffold(
              child: SizedBox(
                width: DesktopSidebar.railWidth,
                child: DesktopSidebar(
                  selectedBranch: 0,
                  currentPath: '/',
                  collapsed: true,
                  onToggleCollapse: () {},
                  onSelectBranch: (_) {},
                  onPushLocation: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Koyze'), findsNothing);
      expect(find.text('发现音乐'), findsNothing);
      expect(find.text('云同步'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w is CupertinoTooltip && w.message == '展开侧边栏',
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (w) => w is CupertinoTooltip && w.message.startsWith('云同步'),
        ),
        findsOneWidget,
      );
      double buttonX(String label) => tester
          .getCenter(
            find.byWidgetPredicate(
              (w) => w is CupertinoTooltip && w.message == label,
            ),
          )
          .dx;
      expect(
        (buttonX('导入歌单') + buttonX('新建歌单')) / 2,
        tester.getCenter(find.byType(DesktopSidebar)).dx,
      );
    }, variant: TargetPlatformVariant.desktop());
  });

  group('DesktopHomeView', () {
    testWidgets(
      'orders sections as 猜你喜欢 -> 热门榜单 -> 常听歌手 -> 新歌榜 without library duplicates',
      (tester) async {
        final categories = [
          const LeaderboardCategory(
            id: 'srcA:hot',
            name: '热歌榜',
            platform: 'srcA',
          ),
          const LeaderboardCategory(
            id: 'srcA:new',
            name: '新歌榜',
            platform: 'srcA',
          ),
          const LeaderboardCategory(
            id: 'srcB:hot',
            name: '飙升榜',
            platform: 'srcB',
          ),
        ];
        final hotSongs = [_song('1', '以父之名', '周杰伦'), _song('2', '晴天', '周杰伦')];
        final newSongs = [
          _song('3', '高楼', 'Jony J'),
          _song('4', '富士山下', '陈奕迅'),
        ];
        final recs = [
          RecommendedSong(
            song: _song('5', '夜曲', '周杰伦'),
            score: 10,
            reasons: const ['相似编曲'],
          ),
        ];

        await tester.binding.setSurfaceSize(const Size(1200, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              leaderboardCategoriesProvider.overrideWith(
                () => _FixedLeaderboardCategoriesNotifier(categories),
              ),
              platformDisplayNamesProvider.overrideWithValue({
                'srcA': '源A',
                'srcB': '源B',
              }),
              leaderboardUnavailableProvider.overrideWith(
                LeaderboardUnavailableNotifier.new,
              ),
              leaderboardLayoutProvider.overrideWith(
                () => LeaderboardLayoutNotifier(
                  storage: () async => throw UnimplementedError(),
                ),
              ),
              leaderboardSongsProvider(
                'srcA:hot',
              ).overrideWith((_) async => hotSongs),
              leaderboardSongsProvider(
                'srcA:new',
              ).overrideWith((_) async => newSongs),
              leaderboardSongsProvider(
                'srcB:hot',
              ).overrideWith((_) async => hotSongs),
              recommendationProvider.overrideWith(
                () => _FixedRecommendationNotifier(recs),
              ),
              favoriteSongsProvider.overrideWith((_) async => const []),
              playHistoryRevisionProvider.overrideWith(
                (_) => const Stream.empty(),
              ),
              playHistoryStoreProvider.overrideWithValue(
                _InMemoryPlayHistoryStore(const [
                  RankedItem(
                    id: 'artist:周杰伦',
                    title: '周杰伦',
                    subtitle: '12 首',
                    playCount: 48,
                    totalSec: 9600,
                  ),
                ]),
              ),
            ],
            child: const CupertinoApp(
              home: CupertinoPageScaffold(child: DesktopHomeView()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 四个区块全部出现且按既定纵向顺序排布（猜你喜欢 -> 热门榜单 -> 常听歌手 -> 新歌速递）
        final recY = tester.getTopLeft(find.text('猜你喜欢')).dy;
        final hotY = tester.getTopLeft(find.text('热门榜单')).dy;
        final artistY = tester.getTopLeft(find.text('常听歌手')).dy;
        final newY = tester.getTopLeft(find.text('新歌速递')).dy;

        expect(recY, lessThan(hotY));
        expect(hotY, lessThan(artistY));
        expect(artistY, lessThan(newY));

        // 热门榜单不做聚合，直接展示平台分签
        expect(find.text('聚合'), findsNothing);
        expect(find.text('每日推荐'), findsOneWidget);
        Finder chip(String name) => find.widgetWithText(ChartChip, name).first;
        expect(chip('源A'), findsOneWidget);
        expect(chip('源B'), findsOneWidget);
        expect(
          tester
              .widget<DesktopChartGroup>(find.byType(DesktopChartGroup))
              .charts,
          hasLength(3),
        );
        await tester.tap(chip('源B'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<DesktopChartGroup>(find.byType(DesktopChartGroup))
              .charts
              .single
              .id,
          'srcB:hot',
        );

        // 首页不重复出现「库」中条目
        expect(find.text('收藏列表'), findsNothing);
        expect(find.text('最近播放'), findsNothing);
        expect(find.text('本地音乐'), findsNothing);
        expect(find.text('下载管理'), findsNothing);
      },
    );

    testWidgets('hides 新歌榜 section when no imported platform provides one', (
      tester,
    ) async {
      final categories = [
        const LeaderboardCategory(
          id: 'srcA:hot',
          name: '热歌榜',
          platform: 'srcA',
        ),
      ];

      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            leaderboardCategoriesProvider.overrideWith(
              () => _FixedLeaderboardCategoriesNotifier(categories),
            ),
            platformDisplayNamesProvider.overrideWithValue({'srcA': '源A'}),
            leaderboardUnavailableProvider.overrideWith(
              LeaderboardUnavailableNotifier.new,
            ),
            leaderboardLayoutProvider.overrideWith(
              () => LeaderboardLayoutNotifier(
                storage: () async => throw UnimplementedError(),
              ),
            ),
            leaderboardSongsProvider(
              'srcA:hot',
            ).overrideWith((_) async => [_song('1', '以父之名', '周杰伦')]),
            recommendationProvider.overrideWith(
              () => _FixedRecommendationNotifier(const []),
            ),
            favoriteSongsProvider.overrideWith(
              (_) async => [_song('f1', '晴天', '周杰伦')],
            ),
            playHistoryRevisionProvider.overrideWith(
              (_) => const Stream.empty(),
            ),
            playHistoryStoreProvider.overrideWithValue(
              _InMemoryPlayHistoryStore(const []),
            ),
          ],
          child: const CupertinoApp(
            home: CupertinoPageScaffold(child: DesktopHomeView()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('热门榜单'), findsOneWidget);
      expect(find.text('新歌榜'), findsNothing);
      expect(find.text('猜你喜欢'), findsOneWidget);
      expect(find.text('常听歌手'), findsOneWidget);
      expect(find.text('周杰伦'), findsWidgets);
    });
  });

  testWidgets('歌词和队列可在同一个鼠标位置连续切换', (tester) async {
    var current = DesktopRightDrawerTab.lyrics;
    await tester.pumpWidget(
      CupertinoApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: StatefulBuilder(
          builder: (context, update) => DesktopPanelSwitch(
            selected: current,
            count: 1234,
            onToggle: () => update(
              () => current = current == DesktopRightDrawerTab.lyrics
                  ? DesktopRightDrawerTab.queue
                  : DesktopRightDrawerTab.lyrics,
            ),
          ),
        ),
      ),
    );
    final point = tester.getCenter(find.text('队列 1234'));
    await tester.tapAt(point);
    await tester.pumpAndSettle();
    expect(current, DesktopRightDrawerTab.queue);
    await tester.tapAt(point);
    await tester.pumpAndSettle();
    expect(current, DesktopRightDrawerTab.lyrics);
  });

  testWidgets('多平台榜单概览大小错落，按平台能找到其余榜单并搜索', (tester) async {
    final charts = [
      for (final platform in ['A', 'B'])
        for (var i = 1; i <= 5; i++)
          LeaderboardCategory(
            id: '$platform:$i',
            name: '$platform 第 $i 榜',
            platform: platform,
          ),
    ];
    await tester.binding.setSurfaceSize(const Size(900, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          for (final c in charts)
            leaderboardSongsProvider(c.id).overrideWith(
              (_) async => [
                for (var i = 0; i < 3; i++) _song('$i', '一首歌的名字 $i', '歌手'),
              ],
            ),
        ],
        child: CupertinoApp(
          home: CupertinoPageScaffold(
            child: DesktopLeaderboardView(
              platforms: const ['A', 'B'],
              names: const {'A': '平台A', 'B': '平台B'},
              icons: const {},
              fullNames: const {},
              charts: charts,
              onOpenSettings: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DesktopChartGroup), findsNWidgets(2));
    expect(find.text('A 第 5 榜'), findsNothing);
    expect(
      tester.getTopLeft(find.text('A 第 1 榜')).dx,
      lessThan(tester.getTopLeft(find.text('A 第 2 榜')).dx),
    );
    expect(
      tester.getTopLeft(find.text('A 第 2 榜')).dy,
      lessThan(tester.getTopLeft(find.text('A 第 3 榜')).dy),
    );
    await tester.tap(find.widgetWithText(ChartChip, '平台A'));
    await tester.pumpAndSettle();
    expect(find.text('A 第 5 榜'), findsOneWidget);
    expect(find.text('B 第 1 榜'), findsNothing);
    await tester.enterText(find.byType(CupertinoSearchTextField), '第 4');
    await tester.pumpAndSettle();
    expect(find.text('A 第 4 榜'), findsOneWidget);
    expect(find.text('A 第 1 榜'), findsNothing);
    await tester.tap(find.widgetWithText(ChartChip, '全部平台'));
    await tester.pumpAndSettle();
    for (final width in [638.0, 480.0, 380.0]) {
      await tester.binding.setSurfaceSize(Size(width, 800));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('榜单歌手列左对齐，悬停不显示收藏按钮也不挤动两列', (tester) async {
    final songs = [
      _song('1', '非常非常长的歌名需要在预览里截断的版本', '歌手甲和歌手乙的乐队'),
      _song('2', '短标题', '歌手丙'),
      _song('3', '纯音乐', ''),
    ];
    await tester.binding.setSurfaceSize(const Size(560, 480));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          leaderboardSongsProvider('a:1').overrideWith((_) async => songs),
          favoriteSongsProvider.overrideWith((_) async => [songs.first]),
        ],
        child: CupertinoApp(
          home: CupertinoPageScaffold(
            child: DesktopChartGroup(
              charts: const [
                LeaderboardCategory(id: 'a:1', name: '新歌榜', platform: 'a'),
              ],
              names: const {'a': '甲'},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final title = find.text(songs.first.name);
    final singer = find.text(songs.first.singer);
    final titleRect = tester.getRect(title);
    final singerRect = tester.getRect(singer);
    expect(titleRect.right, lessThan(singerRect.left));
    expect(titleRect.left, tester.getTopLeft(find.text('短标题')).dx);
    expect(singerRect.left, tester.getTopLeft(find.text('歌手丙')).dx);
    expect(find.byType(FavoriteButton), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(titleRect.center);
    await tester.pumpAndSettle();
    expect(find.byType(FavoriteButton), findsNothing);
    expect(tester.getRect(title), titleRect);
    expect(tester.getRect(singer), singerRect);
  }, variant: const TargetPlatformVariant({
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  }));

  testWidgets('窄卡从横排封面切回排行列表，单曲和双曲榜也能显示', (tester) async {
    final charts = [
      for (var i = 1; i <= 3; i++)
        LeaderboardCategory(id: 'a:$i', name: '独立音乐发现榜 $i', platform: 'a'),
    ];
    await tester.binding.setSurfaceSize(const Size(960, 560));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          for (var i = 1; i <= 3; i++)
            leaderboardSongsProvider('a:$i').overrideWith(
              (_) async => [
                for (var j = 0; j < i; j++)
                  _song('$i-$j', '歌曲 $i-$j', '歌手 $i-$j'),
              ],
            ),
        ],
        child: CupertinoApp(
          home: CupertinoPageScaffold(
            child: DesktopChartGroup(charts: charts, names: const {'a': '甲'}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Offset position(int n) => tester.getTopLeft(find.text('歌曲 3-$n'));
    expect(position(0).dy, position(2).dy);
    expect(position(0).dx, lessThan(position(2).dx));
    for (final width in [550.0, 320.0]) {
      await tester.binding.setSurfaceSize(Size(width, 560));
      await tester.pumpAndSettle();
      expect(position(0).dx, position(2).dx);
      expect(position(0).dy, lessThan(position(2).dy));
      expect(find.text('歌手 3-0'), findsOneWidget);
      expect(find.text('歌曲 1-0'), findsOneWidget);
      expect(find.text('歌曲 2-1'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  group('DesktopSettingsView', () {
    testWidgets(
      'shows all sections in multi-column layout and filters inline',
      (tester) async {
        var toggled = false;
        final sections = [
          SettingsSectionSpec(
            title: '账号与同步',
            entries: [
              SettingsEntry(title: '云同步', subtitle: '同步歌单与收藏', onTap: () {}),
            ],
          ),
          SettingsSectionSpec(
            title: '播放与音效',
            entries: [
              SettingsEntry(
                title: '淡入淡出',
                subtitle: '切歌柔和过渡',
                toggleValue: toggled,
                onToggle: (v) => toggled = v,
              ),
            ],
          ),
        ];

        await tester.binding.setSurfaceSize(const Size(1000, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          CupertinoApp(
            home: CupertinoPageScaffold(
              child: DesktopSettingsView(sections: sections),
            ),
          ),
        );
        await tester.pump();

        // 无二级侧栏：所有分组直接同屏多列呈现
        expect(find.text('云同步'), findsOneWidget);
        expect(find.text('淡入淡出'), findsOneWidget);

        // 内联搜索跨分组筛选
        await tester.enterText(find.byType(CupertinoTextField), '云同步');
        await tester.pump();
        expect(find.text('筛选结果（1）'), findsOneWidget);
        expect(find.text('同步歌单与收藏'), findsOneWidget);
        expect(find.text('淡入淡出'), findsNothing);
      },
    );
  });
}
