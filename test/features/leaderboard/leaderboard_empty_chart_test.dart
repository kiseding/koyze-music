// 拿不到歌曲的榜单不该占着榜单页。
//
// 榜单卡片只有标题、点进去还是「暂无歌曲」时，多半是配置写错或接口下线。
// 这里钉三件事：
//   1. 请求成功但返回空列表的榜单从页面和平台胶囊里消失；
//   2. 同一平台里其它有歌的榜单照常显示，计数只算剩下的；
//   3. 一个平台的榜全空时，平台胶囊也跟着消失，页面落到别的平台。
import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/music_source/platform/built_in_source_manager.dart';
import 'package:koyze/core/music_source/platform/music_platform.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';
import 'package:koyze/core/widgets/song_artwork.dart';
import 'package:koyze/features/leaderboard/presentation/leaderboard_provider.dart';
import 'package:koyze/features/leaderboard/presentation/leaderboard_screen.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/player/domain/player_service.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StaticLeaderboardPlatform extends MusicPlatform {
  _StaticLeaderboardPlatform(this.id, this.displayName, this.categories);

  @override
  final String id;

  final String displayName;

  @override
  String get name => displayName;

  final List<LeaderboardCategory> categories;

  @override
  Future<List<LeaderboardCategory>> getLeaderboardCategories() async =>
      categories;

  /// `null` 代表这个榜拿不到歌；其余按榜单 id 返回固定歌曲。
  @override
  Future<List<MusicItem>> getLeaderboardSongs(
    String leaderboardId, {
    int page = 1,
    int limit = 100,
  }) async {
    final bare = leaderboardId.startsWith('$id:')
        ? leaderboardId.substring(id.length + 1)
        : leaderboardId;
    final matches = categories.any(
      (board) => board.id == leaderboardId || board.id == '$id:$bare',
    );
    if (!matches) return const [];
    if (bare == 'empty') return const [];
    return [
      MusicItem(
        id: '$id:$bare-1',
        name: '$bare 的歌',
        singer: '歌手',
        source: id,
        platform: id,
      ),
    ];
  }

  @override
  Future<List<MusicItem>> search(
    String keyword, {
    int page = 1,
    int limit = 20,
  }) async => const [];

  @override
  Future<String?> getLyric(MusicItem music) async => null;

  @override
  MusicItem parseItem(Map<String, dynamic> raw, String source) =>
      throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StorageService.resetInstanceForTesting();
  });

  Future<void> pumpLeaderboard(
    WidgetTester tester,
    List<_StaticLeaderboardPlatform> platforms,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformManagerProvider.overrideWith(
            (ref) => BuiltInSourceManager(platforms: platforms),
          ),
          artworkFillProvider.overrideWithValue(
            ArtworkFill((song) async => null),
          ),
          playerServiceProvider.overrideWithValue(PlayerService()),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream<MediaItem?>.value(null),
          ),
        ],
        child: const RootShellLayout(
          usesSideNavigation: false,
          child: CupertinoApp(
            locale: Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: LeaderboardScreen(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('拿不到歌曲的榜从列表消失，同平台有歌的榜照常显示', (tester) async {
    await pumpLeaderboard(tester, [
      _StaticLeaderboardPlatform('tx', '音乐甲', const [
        LeaderboardCategory(id: 'tx:hot', name: '热歌榜', platform: 'tx'),
        LeaderboardCategory(id: 'tx:empty', name: '空榜', platform: 'tx'),
        LeaderboardCategory(id: 'tx:also', name: '也有歌', platform: 'tx'),
      ]),
      // 两家平台才画胶囊，顺带断言计数只算拿得到歌的榜。
      _StaticLeaderboardPlatform('kw', '音乐乙', const [
        LeaderboardCategory(id: 'kw:ok', name: '酷我测试榜', platform: 'kw'),
      ]),
    ]);

    expect(find.text('热歌榜'), findsOneWidget);
    expect(find.text('也有歌'), findsOneWidget);
    expect(find.text('空榜'), findsNothing, reason: '拿不到歌曲的榜不该占版面');
    // 胶囊计数只算仍然拿得到歌的榜。
    expect(find.text('(2)'), findsOneWidget);
  });

  testWidgets('一个平台的榜全空时，平台胶囊也消失并落到别的平台', (tester) async {
    await pumpLeaderboard(tester, [
      _StaticLeaderboardPlatform('tx', '音乐甲', const [
        LeaderboardCategory(id: 'tx:empty', name: '空榜', platform: 'tx'),
      ]),
      _StaticLeaderboardPlatform('kw', '音乐乙', const [
        LeaderboardCategory(id: 'kw:ok', name: '酷我测试榜', platform: 'kw'),
      ]),
      _StaticLeaderboardPlatform('wy', '音乐丙', const [
        LeaderboardCategory(id: 'wy:ok', name: '网易测试榜', platform: 'wy'),
      ]),
    ]);

    // 音乐甲的榜都拿不到歌 → 胶囊里只剩音乐乙、音乐丙。
    expect(find.text('音乐甲'), findsNothing);
    expect(find.text('音乐乙'), findsOneWidget);
    expect(find.text('音乐丙'), findsOneWidget);
    expect(find.text('酷我测试榜'), findsOneWidget);
    expect(find.text('空榜'), findsNothing);
  });

  test('歌曲为空会登记成不可用，有歌时不会误伤', () async {
    final container = ProviderContainer(
      overrides: [
        platformManagerProvider.overrideWith(
          (ref) => BuiltInSourceManager(
            platforms: [
              _StaticLeaderboardPlatform('tx', '音乐甲', const [
                LeaderboardCategory(id: 'tx:hot', name: '热歌榜', platform: 'tx'),
                LeaderboardCategory(id: 'tx:empty', name: '空榜', platform: 'tx'),
              ]),
            ],
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await container.read(leaderboardSongsProvider('tx:hot').future);
    expect(
      container.read(leaderboardUnavailableProvider),
      isNot(contains('tx:hot')),
    );

    await container.read(leaderboardSongsProvider('tx:empty').future);
    expect(container.read(leaderboardUnavailableProvider), {'tx:empty'});
  });
}
