import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/music_source/platform/music_platform.dart';
import 'package:koyze/core/widgets/cupertino_kit.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';
import 'package:koyze/features/cloud/presentation/cloud_provider.dart';
import 'package:koyze/features/download/presentation/download_provider.dart';
import 'package:koyze/features/home/presentation/desktop/desktop_home_view.dart';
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
  _InMemoryPlayHistoryStore(this._items) : super(() => throw UnimplementedError());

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
        isDesktopRightDrawerOpen(windowWidth: 1100, userOverride: null),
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

    test('DesktopNavHistory supports back, forward, dedupe, and player skip', () {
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
    });

    test('isNewSongsLeaderboardCategory matches platform-agnostic names', () {
      expect(
        isNewSongsLeaderboardCategory(
          const LeaderboardCategory(id: 'a:1', name: '新歌榜', platform: 'a'),
        ),
        isTrue,
      );
      expect(
        isNewSongsLeaderboardCategory(
          const LeaderboardCategory(id: 'b:2', name: 'New Releases', platform: 'b'),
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
    testWidgets('uses 库 section label and lists custom playlists directly', (
      tester,
    ) async {
      final now = DateTime(2026);
      final playlists = [
        Playlist(id: 'favorites', name: '收藏列表', songCount: 88, createdAt: now, updatedAt: now),
        Playlist(id: 'recent', name: '最近播放', songCount: 12, createdAt: now, updatedAt: now),
        Playlist(id: 'local', name: '本地音乐', songCount: 5, createdAt: now, updatedAt: now),
        Playlist(id: 'custom_1', name: '周杰伦精选', songCount: 64, createdAt: now, updatedAt: now),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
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

      expect(find.text('发现'), findsOneWidget);
      expect(find.text('搜索'), findsOneWidget);
      expect(find.text('库'), findsOneWidget);
      expect(find.text('我的资料库'), findsNothing);
      expect(find.text('自建歌单'), findsOneWidget);
      expect(find.text('导入'), findsOneWidget);
      expect(find.text('云同步'), findsOneWidget);
      expect(find.text('周杰伦精选'), findsOneWidget);
      expect(find.text('64'), findsOneWidget);
    });

    testWidgets('collapses cleanly into icon-only mode', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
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
                width: DesktopSidebar.collapsedWidth,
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
      expect(find.text('发现'), findsNothing);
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
      expect(
        find.byWidgetPredicate(
          (w) => w is CupertinoTooltip && w.message == '搜索',
        ),
        findsOneWidget,
      );
    });
  });

  group('DesktopHomeView', () {
    testWidgets(
      'orders sections as 猜你喜欢 -> 热门榜单 -> 常听歌手 -> 新歌榜 without library duplicates',
      (tester) async {
        final categories = [
          const LeaderboardCategory(id: 'srcA:hot', name: '热歌榜', platform: 'srcA'),
          const LeaderboardCategory(id: 'srcA:new', name: '新歌榜', platform: 'srcA'),
          const LeaderboardCategory(id: 'srcB:hot', name: '飙升榜', platform: 'srcB'),
        ];
        final hotSongs = [_song('1', '以父之名', '周杰伦'), _song('2', '晴天', '周杰伦')];
        final newSongs = [_song('3', '高楼', 'Jony J'), _song('4', '富士山下', '陈奕迅')];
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
                () => LeaderboardLayoutNotifier(storage: () async => throw UnimplementedError()),
              ),
              leaderboardSongsProvider('srcA:hot').overrideWith((_) async => hotSongs),
              leaderboardSongsProvider('srcA:new').overrideWith((_) async => newSongs),
              leaderboardSongsProvider('srcB:hot').overrideWith((_) async => hotSongs),
              recommendationProvider.overrideWith(
                () => _FixedRecommendationNotifier(recs),
              ),
              favoriteSongsProvider.overrideWith((_) async => const []),
              playHistoryRevisionProvider.overrideWith((_) => const Stream.empty()),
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
              home: CupertinoPageScaffold(
                child: DesktopHomeView(),
              ),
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
        expect(find.text('源A'), findsOneWidget);
        expect(find.text('源B'), findsOneWidget);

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
        const LeaderboardCategory(id: 'srcA:hot', name: '热歌榜', platform: 'srcA'),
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
              () => LeaderboardLayoutNotifier(storage: () async => throw UnimplementedError()),
            ),
            leaderboardSongsProvider('srcA:hot').overrideWith(
              (_) async => [_song('1', '以父之名', '周杰伦')],
            ),
            recommendationProvider.overrideWith(
              () => _FixedRecommendationNotifier(const []),
            ),
            favoriteSongsProvider.overrideWith(
              (_) async => [_song('f1', '晴天', '周杰伦')],
            ),
            playHistoryRevisionProvider.overrideWith((_) => const Stream.empty()),
            playHistoryStoreProvider.overrideWithValue(
              _InMemoryPlayHistoryStore(const []),
            ),
          ],
          child: const CupertinoApp(
            home: CupertinoPageScaffold(
              child: DesktopHomeView(),
            ),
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

  group('DesktopSettingsView', () {
    testWidgets('shows all sections in multi-column layout and filters inline', (
      tester,
    ) async {
      var toggled = false;
      final sections = [
        SettingsSectionSpec(
          title: '账号与同步',
          entries: [
            SettingsEntry(
              title: '云同步',
              subtitle: '同步歌单与收藏',
              onTap: () {},
            ),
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
    });
  });
}
