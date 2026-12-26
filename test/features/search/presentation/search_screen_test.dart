import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koyze/core/music_source/platform/imported_platform_store.dart';
import 'package:koyze/core/music_source/platform/platform_api_import.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/theme/glass_config.dart';
import 'package:koyze/core/widgets/koyze_song_tile.dart';
import 'package:koyze/core/widgets/liquid_glass.dart';
import 'package:koyze/core/widgets/platform_icon.dart';
import 'package:koyze/core/widgets/song_artwork.dart';
import 'package:koyze/features/home/presentation/widgets/mini_bar.dart';
import 'package:koyze/features/nas/presentation/nas_provider.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/playlist/presentation/playlist_provider.dart';
import 'package:koyze/features/search/presentation/search_chrome.dart';
import 'package:koyze/features/search/presentation/search_controls.dart';
import 'package:koyze/features/search/presentation/search_playlist_provider.dart';
import 'package:koyze/features/search/presentation/search_provider.dart';
import 'package:koyze/features/search/presentation/search_screen.dart';
import 'package:koyze/features/settings/presentation/settings_provider.dart';

import '../../../test_helpers/icon_finder.dart';
void main() {
  test('pagination keeps a stable result list key', () {
    final source = File(
      'lib/features/search/presentation/search_screen.dart',
    ).readAsStringSync();

    expect(source, contains("ValueKey('results-\${searchState.generation}')"));
    expect(source, isNot(contains('searchState.isLoading}')));
  });

  test('search results use clamping scroll physics', () {
    final source = File(
      'lib/features/search/presentation/search_screen.dart',
    ).readAsStringSync();

    expect(source, contains('physics: const ClampingScrollPhysics()'));
  });

  test('副标题不再是可点击的第二个跳转入口', () {
    final source = File(
      'lib/features/search/presentation/search_screen.dart',
    ).readAsStringSync();

    expect(source, isNot(contains('onArtistTap')));
    expect(source, isNot(contains('_openArtist(')));
  });

  test('正文画到屏幕下缘，安全区高度只作为尾部留白', () {
    final source = File(
      'lib/features/search/presentation/search_screen.dart',
    ).readAsStringSync();

    expect(source, contains('bottom: false'));
    expect(source, contains('12 + _bottomInset'));
    expect(source, contains('bottom: _bottomInset'));
    expect(source, contains('16 + _bottomInset'));
  });

  testWidgets('搜索下拉随 NAS 连接状态更新，断开后无法选中旧菜单项', (tester) async {
    final connected = StateProvider<bool>((ref) => false);
    final container = ProviderContainer(
      overrides: [
        anyNasConnectedProvider.overrideWith((ref) => ref.watch(connected)),
        hotSearchProvider.overrideWith((ref) async => const []),
        searchStateProvider.overrideWith(
          () => SearchNotifier((query, sourceId, page) async => const []),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const CupertinoApp(home: CupertinoPageScaffold(child: SearchScreen())),
      ),
    );
    await tester.pumpAndSettle();
    final select = find.byType(SearchSourceSelectButton);
    await tester.tap(select);
    await tester.pumpAndSettle();
    expect(find.text('本地'), findsOneWidget);
    expect(find.text('NAS'), findsNothing);
    await tester.tap(find.text('本地'));
    await tester.pumpAndSettle();
    container.read(connected.notifier).state = true;
    await tester.pumpAndSettle();
    await tester.tap(select);
    await tester.pumpAndSettle();
    expect(find.text('NAS'), findsOneWidget);
    container.read(connected.notifier).state = false;
    await tester.pumpAndSettle();
    await tester.tap(find.text('NAS'));
    await tester.pumpAndSettle();
    expect(container.read(selectedSourceIdProvider), 'local');
    await tester.tap(select);
    await tester.pumpAndSettle();
    expect(find.text('NAS'), findsNothing);
  });

  testWidgets('search screen renders history and hot list', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchStateProvider.overrideWith(
            () => SearchNotifier(
              (query, sourceId, page) async => const [],
              () => 'tx',
            ),
          ),
          hotSearchProvider.overrideWith((ref) async => const ['热歌1']),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
          allSearchSourcesProvider.overrideWith(
            (ref) => [
              SearchSourceItem(id: 'all', name: '全网'),
              SearchSourceItem(id: 'tx', name: 'QQ'),
            ],
          ),
        ],
        child: const CupertinoApp(home: CupertinoPageScaffold(child: SearchScreen())),
      ),
    );
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Trending'), findsOneWidget);
    expect(find.text('热歌1'), findsOneWidget);
    expect(find.byType(CupertinoTextField), findsOneWidget);
    expect(find.text('全网'), findsOneWidget);
  });

  testWidgets('音源留在标题栏，玻璃搜索框保留原尺寸，底边与迷你栏对齐并避让键盘', (tester) async {
    const screen = Size(360, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = screen;
    tester.view.viewPadding = const FakeViewPadding(bottom: 34);
    tester.view.padding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchStateProvider.overrideWith(
            () => SearchNotifier(
              (query, sourceId, page) async => const [],
              () => 'tx',
            ),
          ),
          hotSearchProvider.overrideWith((ref) async => const []),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
          allSearchSourcesProvider.overrideWith(
            (ref) => [SearchSourceItem(id: 'tx', name: 'QQ')],
          ),
        ],
        child: CupertinoApp(
          home: CupertinoPageScaffold(child: Builder(
              builder: (context) => CupertinoButton(
                onPressed: () => Navigator.of(
                  context,
                ).push(CupertinoPageRoute(builder: (_) => const SearchScreen())),
                child: const Text('open search'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open search'));
    await tester.pumpAndSettle();

    expect(find.byType(CupertinoTextField), findsOneWidget);

    // 标题贴着返回键；音源下拉在同一行最右，和标题之间自然拉开。
    final select = find.byType(SearchSourceSelectButton);
    expect(select, findsOneWidget);
    expect(
      find.ancestor(of: select, matching: find.byType(CupertinoNavigationBar)),
      findsOneWidget,
    );
    final backButton = find.byType(CupertinoNavigationBarBackButton);
    expect(backButton, findsOneWidget);
    final titleBounds = tester.getRect(find.text('Search'));
    final backBounds = tester.getRect(backButton);
    expect(titleBounds.left, greaterThanOrEqualTo(backBounds.right));
    expect(
      titleBounds.center.dy,
      closeTo(backBounds.center.dy, 1),
      reason: '标题和返回键同一行',
    );
    final pillBounds = tester.getRect(select);
    final appBarBounds = tester.getRect(find.byType(CupertinoNavigationBar));
    expect(
      pillBounds.left,
      greaterThan(titleBounds.right),
      reason: '标题和音源下拉分开',
    );
    expect(appBarBounds.right - pillBounds.right, 20);

    final field = find.byType(SearchFieldBar);
    final fieldBounds = tester.getRect(field);
    final miniBar = KoyzeMiniBarMetrics(screen: screen, bottomInset: 34);
    expect(fieldBounds.bottom, miniBar.barRect.bottom);
    expect(fieldBounds.left, 20);
    expect(fieldBounds.size, const Size(262, 48));
    final glass = tester.widget<LiquidGlassSurface>(
      find.ancestor(of: field, matching: find.byType(LiquidGlassSurface)),
    );
    expect(glass.blur, GlassEffectConfig.controlBarBlur);
    expect(glass.saturation, GlassEffectConfig.controlBarSaturation);
    expect(glass.keepBlurWhileScrolling, isTrue);

    // 提交键在输入行右侧、行外，空输入时也占位。
    final goButton = find.byType(SearchGoButton);
    expect(goButton, findsOneWidget);
    final goBounds = tester.getRect(goButton);
    expect(goBounds.left - fieldBounds.right, 10);
    expect(goBounds.center.dy, closeTo(fieldBounds.center.dy, 1));

    tester.view.padding = FakeViewPadding.zero;
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(field).bottom,
      screen.height - 300 - kMiniBarBottomGap,
    );
    expect(tester.getRect(goButton).bottom, tester.getRect(field).bottom);
    expect(tester.getRect(field).size, fieldBounds.size);

    tester.view.viewInsets = FakeViewPadding.zero;
    tester.view.viewPadding = FakeViewPadding.zero;
    tester.view.physicalSize = const Size(800, 360);
    await tester.pumpAndSettle();
    expect(tester.getRect(field).height, 42);
    expect(tester.getRect(field).bottom, 360 - kMiniBarBottomGap);
  });

  testWidgets('search error exposes retry action', (tester) async {
    var attempts = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchStateProvider.overrideWith(
            () => SearchNotifier((query, sourceId, page) async {
              attempts++;
              throw StateError('offline');
            }, () => 'tx'),
          ),
          hotSearchProvider.overrideWith((ref) async => const []),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
          allSearchSourcesProvider.overrideWith(
            (ref) => [SearchSourceItem(id: 'tx', name: 'QQ')],
          ),
        ],
        child: const CupertinoApp(home: CupertinoPageScaffold(child: SearchScreen())),
      ),
    );
    await tester.enterText(find.byType(CupertinoTextField), 'test');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('Retry'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
  });

  testWidgets('song results show a favorite button that toggles favorite', (
    tester,
  ) async {
    final song = MusicItem(
      id: 's1',
      name: '稻香',
      singer: '周杰伦',
      album: '魔杰座',
      duration: const Duration(seconds: 240),
      source: 'tx',
      platform: 'tx',
    );
    var toggled = 0;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchStateProvider.overrideWith(
            () => SearchNotifier(
              (query, sourceId, page) async => [song],
              () => 'tx',
            ),
          ),
          hotSearchProvider.overrideWith((ref) async => const []),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
          allSearchSourcesProvider.overrideWith(
            (ref) => [SearchSourceItem(id: 'tx', name: 'QQ')],
          ),
          isSongFavoriteProvider.overrideWith((ref, id) async => false),
          toggleFavoriteProvider.overrideWith(
            (ref) =>
                (MusicItem item) async => toggled++,
          ),
        ],
        child: const CupertinoApp(home: CupertinoPageScaffold(child: SearchScreen())),
      ),
    );
    await tester.enterText(find.byType(CupertinoTextField), '稻香');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('稻香'), findsNWidgets(2));
    expect(find.byTooltip('Favorite'), findsOneWidget);
    expect(find.byTooltip('More'), findsOneWidget);

    final coverCenter = tester
        .getRect(find.byType(SongArtwork).first)
        .center
        .dy;
    final textCenter = tester
        .getRect(find.byType(KoyzeCoverAlignedText).first)
        .center
        .dy;
    expect(
      textCenter,
      closeTo(coverCenter, 4),
      reason: '横屏搜索结果的歌名与歌手文字块应与封面垂直居中',
    );

    await tester.tap(find.byTooltip('Favorite'));
    await tester.pumpAndSettle();
    expect(toggled, 1);
  });

  testWidgets('竖屏搜索结果列表歌名与封面垂直居中', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);

    final song = MusicItem(
      id: 's-portrait',
      name: '晴天',
      singer: '周杰伦',
      album: '叶惠美',
      duration: const Duration(seconds: 269),
      source: 'tx',
      platform: 'tx',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchStateProvider.overrideWith(
            () => SearchNotifier(
              (query, sourceId, page) async => [song],
              () => 'tx',
            ),
          ),
          hotSearchProvider.overrideWith((ref) async => const []),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
          allSearchSourcesProvider.overrideWith(
            (ref) => [SearchSourceItem(id: 'tx', name: 'QQ')],
          ),
          isSongFavoriteProvider.overrideWith((ref, id) async => false),
        ],
        child: const CupertinoApp(home: CupertinoPageScaffold(child: SearchScreen())),
      ),
    );
    await tester.enterText(find.byType(CupertinoTextField), '晴天');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    final resultTile = find.byType(CupertinoListTile).first;
    final coverCenter = tester
        .getRect(
          find.descendant(of: resultTile, matching: find.byType(SongArtwork)),
        )
        .center
        .dy;
    final textCenter = tester
        .getRect(find.byType(KoyzeCoverAlignedText).first)
        .center
        .dy;
    expect(
      textCenter,
      closeTo(coverCenter, 4),
      reason: '竖屏搜索结果的歌名与歌手文字块应与封面垂直居中',
    );
  });

  testWidgets('独立搜索页在入场动效期间照常构建结果区', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchStateProvider.overrideWith(
            () => SearchNotifier(
              (query, sourceId, page) async => const [],
              () => 'tx',
            ),
          ),
          hotSearchProvider.overrideWith((ref) async => const ['热歌1']),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
          allSearchSourcesProvider.overrideWith(
            (ref) => [SearchSourceItem(id: 'tx', name: 'QQ')],
          ),
        ],
        child: CupertinoApp(
          navigatorKey: navigator,
          home: Builder(
            builder: (context) => CupertinoPageScaffold(child: Center(
                child: CupertinoButton(
                  onPressed: () => Navigator.of(context).push(
                    CupertinoPageRoute<void>(
                      builder: (_) => const CupertinoPageScaffold(child: SearchScreen()),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    expect(find.text('Trending'), findsOneWidget, reason: '只押后封面，结果区本身不等动效');

    await tester.pumpAndSettle();
    expect(find.text('Trending'), findsOneWidget);
    expect(find.text('热歌1'), findsOneWidget);
  });

  // 独立搜索页和其他子页共用同一块玻璃标题栏：视口必须从屏幕最顶开始，
  // 只把内容起点下移一个栏高。以前它是 `SafeArea` + 固定头部，列表从栏下
  // 才开始画，上滚时没有任何内容经过栏后，虚化和折射都无从采样。
  testWidgets('独立搜索页让出标题栏，热搜可以滚到栏后', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    tester.view.padding = const FakeViewPadding(top: 59);
    tester.view.viewPadding = const FakeViewPadding(top: 59);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchStateProvider.overrideWith(
            () => SearchNotifier(
              (query, sourceId, page) async => const [],
              () => 'tx',
            ),
          ),
          hotSearchProvider.overrideWith(
            (ref) async => [for (var i = 1; i <= 20; i++) '热歌$i'],
          ),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
          allSearchSourcesProvider.overrideWith(
            (ref) => [SearchSourceItem(id: 'tx', name: 'QQ')],
          ),
        ],
        child: const CupertinoApp(home: SearchScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // 标题栏只占一行，搜索框悬浮在滚动内容上。
    final appBar = tester.getRect(find.byType(CupertinoNavigationBar));
    expect(appBar.top, 0, reason: '背板要盖住状态栏');
    expect(
      find.ancestor(of: find.byType(CupertinoTextField), matching: find.byType(CupertinoNavigationBar)),
      findsNothing,
    );

    // 首屏：第一个分组标题落在栏下，不被栏压住。
    final trending = tester.getRect(find.text('Trending'));
    expect(trending.top, greaterThanOrEqualTo(appBar.bottom));
    expect(
      trending.top - appBar.bottom,
      lessThan(12),
      reason: '让位只留栏高，不要额外空出一大块',
    );

    // 上滚后同一行必须能跑到栏后——视口起点是屏幕顶，不是栏底。
    await tester.dragFrom(
      tester.getCenter(find.text('热歌2')),
      const Offset(0, -260),
    );
    await tester.pumpAndSettle();
    final scrolled = tester.getRect(find.text('Trending'));
    expect(
      scrolled.top,
      lessThan(appBar.bottom),
      reason: '滚动内容要穿过标题栏，玻璃才有东西可采',
    );
    final list = tester.state<ScrollableState>(
      find.ancestor(of: find.text('热歌20'), matching: find.byType(Scrollable)),
    );
    list.position.jumpTo(list.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.text('热歌20')).bottom,
      lessThan(tester.getRect(find.byType(SearchFieldBar)).top),
    );
  });

  // 空态不该只留一句「无结果」：当前平台搜不到时，换到全网是唯一有效的出路。
  testWidgets('无结果时提供换到全网音源的动作', (tester) async {
    final searchedSources = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          // 不传 readSelectedSource：让 notifier 自己读 provider，
          // 这样切源后的第二次搜索才真的会换到 all。
          searchStateProvider.overrideWith(
            () => SearchNotifier((query, sourceId, page) async {
              searchedSources.add(sourceId);
              return const [];
            }),
          ),
          hotSearchProvider.overrideWith((ref) async => const []),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
          allSearchSourcesProvider.overrideWith(
            (ref) => [
              SearchSourceItem(id: 'all', name: '全网'),
              SearchSourceItem(id: 'tx', name: 'QQ'),
            ],
          ),
          selectedSourceIdProvider.overrideWith((ref) => 'tx'),
        ],
        child: const CupertinoApp(home: CupertinoPageScaffold(child: SearchScreen())),
      ),
    );

    await tester.enterText(find.byType(CupertinoTextField), '不存在的歌');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(searchedSources, ['tx']);
    expect(find.text('Search all sources'), findsOneWidget);

    await tester.tap(find.text('Search all sources'));
    await tester.pumpAndSettle();

    expect(searchedSources, ['tx', 'all']);
  });

  // 「新增的平台」指的是从文件或链接导入的平台：它们只有运行期配置，没有
  // 编译期名单，所以搜索页的音源下拉必须跟注册表走，能选中也能按它搜索。
  testWidgets('导入的平台出现在音源下拉里，选中后按该平台搜索', (tester) async {
    ImportedPlatformRegistry.clearForTesting();
    addTearDown(ImportedPlatformRegistry.clearForTesting);
    ImportedPlatformRegistry.upsert(
      ImportedPlatform(
        api: parsePlatformApiMap({
          'platform': 'migu',
          'name': '咪咕音乐',
          'shortName': '咪咕',
          'baseUrl': 'https://api.example.com',
          'calls': [
            {
              'id': 'search',
              'label': '搜索',
              'method': 'GET',
              'url': 'https://api.example.com/search',
              'query': {'q': '{keyword}'},
              'response': {
                'listPath': 'data.songs',
                'fields': {'id': 'id', 'name': 'name'},
              },
            },
          ],
        }),
        importedAt: DateTime(2026, 1, 1),
      ),
    );

    final searchedSources = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchStateProvider.overrideWith(
            () => SearchNotifier((query, sourceId, page) async {
              searchedSources.add(sourceId);
              return const [];
            }),
          ),
          hotSearchProvider.overrideWith((ref) async => const []),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
        ],
        child: const CupertinoApp(home: CupertinoPageScaffold(child: SearchScreen())),
      ),
    );
    await tester.pumpAndSettle();

    // 导入的平台收在下拉里，选中前不出现在标题栏上。
    await tester.tap(find.byType(SearchSourceSelectButton));
    await tester.pumpAndSettle();
    expect(find.text('咪咕'), findsOneWidget);

    await tester.tap(find.text('咪咕'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(CupertinoTextField), '周杰伦');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(searchedSources, ['migu']);
  });

  // 提交键搬到输入行外面之后，它自己也得能把关键词发出去。
  testWidgets('点行外的提交键发起搜索', (tester) async {
    final searches = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchStateProvider.overrideWith(
            () => SearchNotifier((query, sourceId, page) async {
              searches.add(query);
              return const [];
            }, () => 'tx'),
          ),
          hotSearchProvider.overrideWith((ref) async => const []),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
          allSearchSourcesProvider.overrideWith(
            (ref) => [SearchSourceItem(id: 'tx', name: 'QQ')],
          ),
        ],
        child: const CupertinoApp(home: CupertinoPageScaffold(child: SearchScreen())),
      ),
    );

    void checkGlass() {
      final button = find.byType(SearchGoButton);
      LiquidGlassSurface glass(Finder control) => tester.widget(
        find.ancestor(of: control, matching: find.byType(LiquidGlassSurface)),
      );
      final field = glass(find.byType(SearchFieldBar));
      final submit = glass(button);
      expect(submit.blur, field.blur);
      expect(submit.tint, field.tint);
      expect(submit.keepBlurWhileScrolling, field.keepBlurWhileScrolling);
    }

    // 空输入时按钮只是把焦点交回输入行，不发请求。
    checkGlass();
    await tester.tap(find.byType(SearchGoButton));
    await tester.pumpAndSettle();
    expect(searches, isEmpty);
    expect(
      tester.widget<CupertinoTextField>(find.byType(CupertinoTextField)).focusNode?.hasFocus,
      isTrue,
    );

    await tester.enterText(find.byType(CupertinoTextField), '晴天');
    await tester.pump();
    checkGlass();
    await tester.tap(find.byType(SearchGoButton));
    await tester.pumpAndSettle();
    expect(searches, ['晴天']);
  });

  // 头部现在是「输入行 + 分节快速导航」，窄屏上最容易挤爆的就是这排 chips。
  testWidgets('窄屏下头部不溢出', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);

    final song = MusicItem(
      id: 's1',
      name: '晴天',
      singer: '周杰伦',
      album: '叶惠美',
      duration: const Duration(seconds: 269),
      source: 'tx',
      platform: 'tx',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchStateProvider.overrideWith(
            () => SearchNotifier(
              (query, sourceId, page) async => [song],
              () => 'tx',
            ),
          ),
          hotSearchProvider.overrideWith((ref) async => const []),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
          currentMusicProvider.overrideWithValue(null),
          allSearchSourcesProvider.overrideWith(
            (ref) => [
              SearchSourceItem(id: 'all', name: '全网'),
              SearchSourceItem(id: 'tx', name: 'QQ'),
            ],
          ),
        ],
        child: const CupertinoApp(home: CupertinoPageScaffold(child: SearchScreen())),
      ),
    );
    await tester.enterText(find.byType(CupertinoTextField), '晴天');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // 标签行已经去掉，结果态只剩标题和输入行。
    expect(find.text('Songs'), findsOneWidget);
  });

  test('时长按 m:ss 显示，超过一小时才带小时', () {
    expect(formatTrackDuration(const Duration(seconds: 269)), '4:29');
    expect(formatTrackDuration(const Duration(seconds: 65)), '1:05');
    expect(formatTrackDuration(const Duration(seconds: 3725)), '1:02:05');
  });

  // 聚合流把同一批结果铺成一条：歌曲、艺术家、专辑三节都在，标签行换成
  // 带计数的快速导航；歌手 / 专辑从结果里归组得出，而不是再要一份接口。
  testWidgets('聚合流把歌曲、艺术家、专辑铺在同一条流里', (tester) async {
    // 拉高视口，让三节一屏放下，省得靠滚动定位断言。
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 1200);
    tester.view.padding = const FakeViewPadding(top: 59);
    tester.view.viewPadding = const FakeViewPadding(top: 59);
    addTearDown(tester.view.reset);

    final songs = [
      MusicItem(
        id: 's1',
        name: '晴天',
        singer: '周杰伦',
        album: '叶惠美',
        duration: const Duration(seconds: 269),
        source: 'tx',
        platform: 'tx',
      ),
      MusicItem(
        id: 's2',
        name: '七里香',
        singer: '周杰伦',
        album: '七里香',
        duration: const Duration(seconds: 299),
        source: 'tx',
        platform: 'tx',
      ),
      MusicItem(
        id: 's3',
        name: '起风了',
        singer: '买辣椒也用券',
        duration: const Duration(seconds: 325),
        source: 'tx',
        platform: 'tx',
      ),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchStateProvider.overrideWith(
            () => SearchNotifier(
              (query, sourceId, page) async => songs,
              () => 'tx',
            ),
          ),
          hotSearchProvider.overrideWith((ref) async => const []),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
          // 结果行要标出正在播放的那一首，这里不启动播放器。
          currentMusicProvider.overrideWithValue(null),
          allSearchSourcesProvider.overrideWith(
            (ref) => [SearchSourceItem(id: 'tx', name: 'QQ')],
          ),
        ],
        child: const CupertinoApp(home: CupertinoPageScaffold(child: SearchScreen())),
      ),
    );
    await tester.enterText(find.byType(CupertinoTextField), '周杰伦');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    // 序号与时长
    expect(find.text('1'), findsOneWidget);
    expect(find.text('4:29'), findsOneWidget);

    // 三节都在同一条流里，歌单因来源不支持而缺席。
    expect(find.text('Songs'), findsOneWidget);
    expect(find.text('Artists'), findsOneWidget);
    expect(find.text('Albums'), findsOneWidget);
    expect(find.text('Playlists'), findsNothing);

    // 三首歌都在歌曲节里。
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('起风了'), findsOneWidget);

    // 艺术家 / 专辑各自由结果归组；无专辑的「起风了」只以歌曲出现。
    // 按轨道节点断言，避免和歌曲副题里的歌手名混淆。
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('search-artists-rail')),
        matching: find.text('周杰伦'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('search-artists-rail')),
        matching: find.text('买辣椒也用券'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('search-albums-rail')),
        matching: find.text('叶惠美'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('search-albums-rail')),
        matching: find.text('七里香'),
      ),
      findsOneWidget,
    );

    // 到底提示：3 首歌 + 2 位歌手 + 2 张专辑 = 7 条。
    expect(find.textContaining('7 results'), findsOneWidget);
  });

  // 下拉只负责阅读；翻页必须显式点「加载更多」，一次一页（20 条）。
  testWidgets('歌名过滤覆盖本地与在线歌曲，整页隐藏后仍能翻页，清空无需重新搜索', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final pages = <int>[];
    MusicItem song(String title, {String source = 'tx'}) => MusicItem(
      id: title,
      name: title,
      singer: 'Live Band',
      album: 'Remix',
      source: source,
    );
    final container = ProviderContainer(
      overrides: [
        searchHiddenKeywordsProvider.overrideWith(
          () => SearchHiddenKeywordsNotifier(storage: () async => storage),
        ),
        searchStateProvider.overrideWith(
          () => SearchNotifier(
            (query, source, page) async {
              pages.add(page);
              if (page == 1) {
                return List.generate(20, (i) => song('Song $i (LIVE)'));
              }
              return [song('Original'), song('Song (Remix)')];
            },
            () => 'tx',
            (query, limit) async => [song('Song 伴奏', source: 'local')],
          ),
        ),
        hotSearchProvider.overrideWith((ref) async => const []),
        currentMusicProvider.overrideWithValue(null),
        allSearchSourcesProvider.overrideWith(
          (ref) => [SearchSourceItem(id: 'tx', name: 'QQ')],
        ),
      ],
    );
    addTearDown(container.dispose);
    final filter = container.read(searchHiddenKeywordsProvider.notifier);
    await filter.save('live，伴奏,remix');
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const CupertinoApp(home: CupertinoPageScaffold(child: SearchScreen())),
      ),
    );
    await tester.enterText(find.byType(CupertinoTextField), 'Song');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(
      find.text('21 songs hidden by your search preferences'),
      findsOneWidget,
    );
    expect(find.byType(KoyzeSongTile), findsNothing);
    expect(pages, [1]);
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.text('Original'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);
    expect(
      container.read(visibleSearchSongsProvider).items.single.name,
      'Original',
    );
    await filter.save('');
    await tester.pumpAndSettle();
    expect(container.read(visibleSearchSongsProvider).items, hasLength(22));
    expect(
      container.read(visibleSearchSongsProvider).localMatches.single.name,
      'Song 伴奏',
    );
    expect(pages, [1, 2]);
  });

  testWidgets('下滑不加载更多，点按钮才翻下一页', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    tester.view.padding = const FakeViewPadding(top: 59);
    tester.view.viewPadding = const FakeViewPadding(top: 59);
    addTearDown(tester.view.reset);

    final requestedPages = <int>[];
    Future<List<MusicItem>> load(
      String query,
      String sourceId,
      int page,
    ) async {
      requestedPages.add(page);
      final start = (page - 1) * 20;
      return [
        for (var i = 1; i <= 20; i++)
          MusicItem(
            id: 's${start + i}',
            name: '曲目${start + i}',
            singer: '周杰伦',
            album: '叶惠美',
            duration: const Duration(seconds: 200),
            source: 'tx',
            platform: 'tx',
          ),
      ];
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchStateProvider.overrideWith(
            () => SearchNotifier(load, () => 'tx'),
          ),
          hotSearchProvider.overrideWith((ref) async => const []),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
          currentMusicProvider.overrideWithValue(null),
          allSearchSourcesProvider.overrideWith(
            (ref) => [SearchSourceItem(id: 'tx', name: 'QQ')],
          ),
        ],
        child: const CupertinoApp(home: CupertinoPageScaffold(child: SearchScreen())),
      ),
    );
    await tester.enterText(find.byType(CupertinoTextField), '周杰伦');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(requestedPages, [1]);

    // 一路滑到底，不该自己翻页；「加载更多」这时才进入视口。
    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, -3000),
      3000,
    );
    await tester.pumpAndSettle();
    expect(requestedPages, [1], reason: '下滑只阅读，不自动加载');
    expect(find.text('Load more'), findsOneWidget);

    // 点一次只取下一页。
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(requestedPages, [1, 2]);
  });

  // 歌单检索是另一条接口：只有在来源声明了 songListSearch 时才有这一节。
  // 聚合流里歌单和单曲同屏，搜索时就一起请求，不再等切标签。
  testWidgets('声明了歌单检索的来源才有歌单节，搜索即请求', (tester) async {
    ImportedPlatformRegistry.clearForTesting();
    addTearDown(ImportedPlatformRegistry.clearForTesting);
    ImportedPlatformRegistry.upsert(
      ImportedPlatform(
        api: parsePlatformApiMap({
          'platform': 'migu',
          'name': '咪咕音乐',
          'shortName': '咪咕',
          'baseUrl': 'https://api.example.com',
          'calls': [
            {
              'id': 'search',
              'label': '搜索',
              'method': 'GET',
              'url': 'https://api.example.com/search',
              'query': {'q': '{keyword}'},
              'response': {
                'listPath': 'data.songs',
                'fields': {'id': 'id', 'name': 'name'},
              },
            },
            {
              'id': 'songListSearch',
              'label': '歌单搜索',
              'method': 'GET',
              'url': 'https://api.example.com/playlists',
              'query': {'q': '{keyword}'},
              'response': {
                'listPath': 'data.playlists',
                'fields': {'id': 'id', 'name': 'name'},
              },
            },
          ],
        }),
        importedAt: DateTime(2026, 1, 1),
      ),
    );

    final playlist = MusicItem(
      id: 'p1',
      name: '周杰伦精选',
      singer: '网友歌单',
      source: 'migu',
      platform: 'migu',
      isPlayable: false,
    );
    final requested = <String>[];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchStateProvider.overrideWith(
            () => SearchNotifier(
              (query, sourceId, page) async => const [],
              () => 'migu',
            ),
          ),
          searchPlaylistProvider.overrideWith(
            () => SearchPlaylistNotifier((query, sourceId, page) async {
              requested.add(query);
              return [playlist];
            }),
          ),
          selectedSourceIdProvider.overrideWith((ref) => 'migu'),
          hotSearchProvider.overrideWith((ref) async => const []),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
          currentMusicProvider.overrideWithValue(null),
        ],
        child: const CupertinoApp(home: CupertinoPageScaffold(child: SearchScreen())),
      ),
    );
    await tester.enterText(find.byType(CupertinoTextField), '周杰伦');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    // 聚合流里歌单和单曲同屏，搜索时就顺手把歌单查了，不再等切标签。
    expect(requested, ['周杰伦']);
    // 来源声明了歌单检索，流里就有「歌单」这一节。
    expect(find.text('Playlists'), findsOneWidget);
    expect(find.text('周杰伦精选'), findsOneWidget);
  });

  testWidgets('音源选择下拉菜单保持紧凑宽度，并为内置源和外部导入源展示对应图标', (tester) async {
    ImportedPlatformRegistry.clearForTesting();
    addTearDown(ImportedPlatformRegistry.clearForTesting);
    const iconUrl = 'https://img.example.com/migu.png';
    ImportedPlatformRegistry.upsert(
      ImportedPlatform(
        api: parsePlatformApiMap({
          'platform': 'migu',
          'name': '咪咕音乐',
          'shortName': '咪咕',
          'iconUrl': iconUrl,
          'baseUrl': 'https://api.example.com',
          'calls': [
            {
              'id': 'search',
              'label': '搜索',
              'method': 'GET',
              'url': 'https://api.example.com/search',
              'query': {'q': '{keyword}'},
              'response': {
                'listPath': 'data.songs',
                'fields': {'id': 'id', 'name': 'name'},
              },
            },
          ],
        }),
        importedAt: DateTime(2026, 1, 1),
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          searchStateProvider.overrideWith(
            () => SearchNotifier((query, sourceId, page) async => const []),
          ),
          hotSearchProvider.overrideWith((ref) async => const []),
          searchHistoryProvider.overrideWith(SearchHistoryNotifier.new),
        ],
        child: const CupertinoApp(home: CupertinoPageScaffold(child: SearchScreen())),
      ),
    );
    await tester.pumpAndSettle();

    final trigger = find.byType(SearchSourceSelectButton);
    expect(trigger, findsOneWidget);
    // 触发胶囊紧凑，不占据过宽的标题栏空间。
    expect(tester.getSize(trigger).width, lessThanOrEqualTo(140));
    // 默认「全网」带地球图标。
    expect(
      find.descendant(of: trigger, matching: findKoyzeIcon(CupertinoIcons.globe)),
      findsOneWidget,
    );

    await tester.tap(trigger);
    await tester.pumpAndSettle();

    // 下拉菜单按实际文字+图标紧致定宽，不再大片留空（短名列表应 <= 160dp，远窄于旧的 200+dp）。
    final menuSurface = find.byKey(const ValueKey('koyze-menu-morph-surface'));
    expect(menuSurface, findsOneWidget);
    expect(tester.getSize(menuSurface).width, lessThanOrEqualTo(160));

    // 外部导入平台按平台 JSON 声明的 iconUrl 渲染 PlatformIcon。
    final menuPlatformIcon = find.descendant(
      of: menuSurface,
      matching: find.byType(PlatformIcon),
    );
    expect(menuPlatformIcon, findsOneWidget);
    expect(tester.widget<PlatformIcon>(menuPlatformIcon).url, iconUrl);

    // 内置源（本地、收藏）同样带有清晰矢量图标。
    expect(
      find.descendant(
        of: menuSurface,
        matching: findKoyzeIcon(CupertinoIcons.folder_fill),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: menuSurface,
        matching: findKoyzeIcon(CupertinoIcons.heart_fill),
      ),
      findsOneWidget,
    );

    // 选中导入平台后，触发胶囊也显示同一张 PlatformIcon。
    await tester.tap(find.text('咪咕'));
    await tester.pumpAndSettle();
    final triggerPlatformIcon = find.descendant(
      of: trigger,
      matching: find.byType(PlatformIcon),
    );
    expect(triggerPlatformIcon, findsOneWidget);
    expect(tester.widget<PlatformIcon>(triggerPlatformIcon).url, iconUrl);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
