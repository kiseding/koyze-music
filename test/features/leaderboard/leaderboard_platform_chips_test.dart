// 榜单页平台胶囊的端到端行为。
//
// 为什么不能只做源码字符串断言：胶囊有几颗、进页面停在哪个平台、切平台
// 之后还剩几段、滚动时胶囊会不会跟着跑掉，这些都只有真渲染一次才看得见。
// 本文件钉七件事：
//   1. 胶囊只有四个平台，没有「全部」；
//   2. 进页面就停在第一个平台，四个平台不会一起铺开；
//   3. 点另一颗胶囊只换那一个平台的内容；
//   4. 胶囊吸顶，滚到底也还在（随时能切）；
//   5. 选中那颗是品牌色的玻璃面：浓度跟着「界面不透明度」，未选中的没有底；
//   6. 行数均分撑满（五家 → 3+2），单平台不画药丸条、两家一行对分；
//   7. 图标加载失败或部分平台未配置图标时用音符补位；按每颗胶囊的宽度选用长短名。
//
// 静态榜单通过测试平台和导入配置提供，不发网络请求。
import 'dart:convert';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:koyze/core/theme/app_colors.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/music_source/platform/built_in_source_manager.dart';
import 'package:koyze/core/music_source/platform/configured_platform.dart';
import 'package:koyze/core/music_source/platform/imported_platform_store.dart';
import 'package:koyze/core/music_source/platform/music_platform.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/theme/glass_config.dart';
import 'package:koyze/core/theme/platform_colors.dart';
import 'package:koyze/core/widgets/frosted_tab_header.dart';
import 'package:koyze/core/widgets/gradient_bar_backgrounds.dart';
import 'package:koyze/core/widgets/platform_icon.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';
import 'package:koyze/features/leaderboard/presentation/leaderboard_provider.dart';
import 'package:koyze/features/leaderboard/presentation/leaderboard_screen.dart';
import 'package:koyze/features/player/domain/player_service.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/settings/presentation/imported_platform_provider.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StaticLeaderboardPlatform extends MusicPlatform {
  _StaticLeaderboardPlatform(
    this.id,
    this.displayName,
    this.categories, {
    this.abbreviation,
    this.iconUrl = '',
  });

  @override
  final String id;

  /// 平台名来自它自己的配置，不来自应用里的任何编译期名单。
  final String displayName;

  @override
  String get name => displayName;

  final String? abbreviation;

  @override
  String get shortName => abbreviation ?? name;

  @override
  final String iconUrl;

  final List<LeaderboardCategory> categories;

  @override
  Future<List<LeaderboardCategory>> getLeaderboardCategories() async =>
      categories;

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

/// 默认的四个假平台：等价于用户导入了四家平台配置。
List<_StaticLeaderboardPlatform> _defaultStaticPlatforms() => [
  _StaticLeaderboardPlatform('tx', '音乐甲', const [
    LeaderboardCategory(id: 'tx:26', name: '热歌榜', platform: 'tx'),
  ]),
  _StaticLeaderboardPlatform('kw', '音乐乙', const [
    LeaderboardCategory(id: 'kw:test', name: '酷我测试榜', platform: 'kw'),
  ]),
  _StaticLeaderboardPlatform('wy', '音乐丙', const [
    LeaderboardCategory(id: 'wy:19723756', name: '飙升榜', platform: 'wy'),
    LeaderboardCategory(id: 'wy:3778678', name: '热歌榜', platform: 'wy'),
  ]),
  _StaticLeaderboardPlatform('kg', '音乐丁', const [
    LeaderboardCategory(id: 'kg:test', name: '酷狗测试榜', platform: 'kg'),
  ]),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // 布局与分类缓存都从空开始，让页面走 ensureDefaultLayout 的默认路径。
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    GlassEffectConfig.setSurfaceOpacity(
      GlassEffectConfig.defaultSurfaceOpacity,
    );
    GlassEffectConfig.setSurfaceBlur(GlassEffectConfig.defaultSurfaceBlur);
  });

  Future<void> pumpLeaderboard(
    WidgetTester tester, {
    Size size = const Size(1080, 2340),
    bool sideNavigation = false,
    StorageService? storage,
    List<_StaticLeaderboardPlatform>? staticPlatforms,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (storage != null) ...[
            importedPlatformStoreProvider.overrideWithValue(
              ImportedPlatformStore(storage: () async => storage),
            ),
            leaderboardCategoriesProvider.overrideWith(
              () => LeaderboardCategoriesNotifier(() async => storage),
            ),
            leaderboardLayoutProvider.overrideWith(
              () => LeaderboardLayoutNotifier(storage: () async => storage),
            ),
          ],
          // 平台集合对用户导入的配置建模：这几个假平台等价于用户导入了四家
          // 平台，测试它们带来的榜单 UI 行为，与具体平台无关。
          platformManagerProvider.overrideWith((ref) {
            final imported = ref.watch(importedPlatformsProvider);
            return BuiltInSourceManager(
              platforms: [
                ...(staticPlatforms ?? _defaultStaticPlatforms()),
                for (final platform in imported)
                  ConfiguredPlatform(api: platform.api),
              ],
            );
          }),
          // 榜单行会按需拉详情，这里全部给空，避免测试里发请求。
          leaderboardSongsProvider.overrideWith((ref, id) async => const []),
          // audioHandler 是 late 全局，测试里没有初始化。换掉这两个
          // provider，「正在播放」高亮就走空状态。
          playerServiceProvider.overrideWithValue(PlayerService()),
          currentMediaItemProvider.overrideWith(
            (ref) => Stream<MediaItem?>.value(null),
          ),
        ],
        // 横屏/桌面走的是左栏 + 三列，这一页靠 RootShellLayout 判断，
        // 不包这层的话宽阔尺寸也只会落到竖屏单列。
        child: RootShellLayout(
          usesSideNavigation: sideNavigation,
          child: const CupertinoApp(
            // 语言配置照抄 lib/app.dart：不挂 delegate 的话 MaterialApp
            // 只认 en，断言就得写成英文平台名，和产品实际文案对不上。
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

  testWidgets('胶囊只有四个平台，没有「全部」', (tester) async {
    await pumpLeaderboard(tester);

    expect(find.text('全部'), findsNothing);
    expect(find.text('All'), findsNothing);

    // 分组标题已经去掉，每个平台名只在胶囊里出现一次。
    expect(find.text('音乐甲'), findsOneWidget);
    expect(find.text('音乐乙'), findsOneWidget);
    expect(find.text('音乐丙'), findsOneWidget);
    expect(find.text('音乐丁'), findsOneWidget);
    expect(find.byType(PlatformIcon), findsNothing);
  });

  testWidgets('只有一个平台时不画药丸条', (tester) async {
    await pumpLeaderboard(
      tester,
      staticPlatforms: [
        _StaticLeaderboardPlatform('tx', '音乐甲', const [
          LeaderboardCategory(id: 'tx:26', name: '热歌榜', platform: 'tx'),
        ]),
      ],
    );

    // 单平台没有可切换的对象，药丸纯属占地：一颗都不该出现，
    // 平台名也没有别的落点（分组标题早已移除）。
    expect(find.byKey(const ValueKey('platform-tab-tx')), findsNothing);
    expect(find.text('音乐甲'), findsNothing);
    // 榜单内容照常显示。
    expect(find.text('热歌榜'), findsWidgets);
  });

  testWidgets('两个平台时一行均分撑满', (tester) async {
    await pumpLeaderboard(
      tester,
      staticPlatforms: [
        _StaticLeaderboardPlatform('tx', '音乐甲', const [
          LeaderboardCategory(id: 'tx:26', name: '热歌榜', platform: 'tx'),
        ]),
        _StaticLeaderboardPlatform('kw', '音乐乙', const [
          LeaderboardCategory(id: 'kw:test', name: '酷我测试榜', platform: 'kw'),
        ]),
      ],
    );

    final first = tester.getRect(find.byKey(const ValueKey('platform-tab-tx')));
    final second = tester.getRect(
      find.byKey(const ValueKey('platform-tab-kw')),
    );
    // 同一行、等宽；两颗合起来顶满内容区宽度（左右边距各 20）。
    expect(second.top, first.top);
    expect(first.width, second.width);
    final viewWidth =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(second.right - first.left, closeTo(viewWidth - 40, 0.01));
  });

  testWidgets('有图标时宽格显示全名，网络图失败、无地址时用相同尺寸的音符补位', (tester) async {
    addTearDown(ImportedPlatformRegistry.clearForTesting);
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    await pumpLeaderboard(tester, storage: storage);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(LeaderboardScreen)),
      listen: false,
    );
    final config = {
      'platform': 'iconic',
      'name': '有图标音乐',
      'shortName': '图标',
      'iconUrl': 'https://img.example.com/iconic.png',
      'baseUrl': 'https://api.example.com',
      'calls': [
        {
          'id': 'search',
          'method': 'GET',
          'url': '/search',
          'query': {'q': '{keyword}'},
          'response': {
            'listPath': 'data.songs',
            'fields': {'id': 'id', 'name': 'name'},
          },
        },
      ],
      'leaderboards': [
        {'id': 'daily', 'name': '图标日榜'},
      ],
    };
    await container
        .read(importedPlatformStoreProvider)
        .importJson(jsonEncode(config), source: 'file');
    await tester.pumpAndSettle();

    final pill = find.byKey(const ValueKey('platform-tab-iconic'));
    expect(pill, findsOneWidget);
    // 第二行有足够宽度，图标不应强制平台名变短。
    // 测试环境里图片请求必然失败，errorBuilder 兜底，不影响结构断言。
    expect(find.descendant(of: pill, matching: find.text('图标')), findsNothing);
    expect(
      find.descendant(of: pill, matching: find.text('有图标音乐')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: pill, matching: find.byType(Image)),
      findsOneWidget,
    );
    final missing = find.byKey(const ValueKey('platform-tab-kg'));
    for (final tab in [pill, missing]) {
      final note = find.descendant(
        of: tab,
        matching: find.byIcon(CupertinoIcons.music_note),
      );
      expect(note, findsOneWidget);
      expect(tester.getSize(note), const Size.square(16));
    }
    await tester.tap(missing);
    await tester.pumpAndSettle();
    expect(find.text('酷狗测试榜'), findsOneWidget);
  });

  testWidgets('五个平台各按图标、括号数量和左右留白选名，切换时两排等高且名称稳定', (tester) async {
    await pumpLeaderboard(
      tester,
      size: const Size(1200, 2556),
      staticPlatforms: [
        for (var i = 0; i < 5; i++)
          _StaticLeaderboardPlatform(
            'p$i',
            '音乐平台$i',
            [
              for (var n = 0; n < 12; n++)
                LeaderboardCategory(
                  id: 'p$i:$n',
                  name: '榜单$n',
                  platform: 'p$i',
                ),
            ],
            abbreviation: '台$i',
            iconUrl: 'https://img.example.com/p$i.png',
          ),
      ],
    );

    Finder tab(int i) => find.byKey(ValueKey('platform-tab-p$i'));
    void checkTabs({required bool wide}) {
      for (var i = 0; i < 5; i++) {
        final rect = tester.getRect(tab(i));
        final name = find.descendant(
          of: tab(i),
          matching: find.text(wide || i >= 3 ? '音乐平台$i' : '台$i'),
        );
        final icon = find.descendant(
          of: tab(i),
          matching: find.byType(PlatformIcon),
        );
        final count = find.descendant(of: tab(i), matching: find.text('(12)'));
        expect(rect.height, 34);
        expect(tester.getSize(icon), const Size.square(16));
        expect(
          tester.getRect(icon).left - rect.left,
          greaterThanOrEqualTo(10 - 0.01),
        );
        expect(
          rect.right - tester.getRect(count).right,
          greaterThanOrEqualTo(10 - 0.01),
        );
        for (final item in [icon, name, count]) {
          expect(tester.getCenter(item).dy, closeTo(rect.center.dy, 0.01));
        }
      }
    }

    checkTabs(wide: false);
    await tester.tap(tab(4));
    await tester.pumpAndSettle();
    checkTabs(wide: false);
    tester.view.physicalSize = const Size(1800, 2556);
    await tester.pumpAndSettle();
    checkTabs(wide: true);

    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    await tester.pumpAndSettle();
    checkTabs(wide: false);
  });

  testWidgets('窄屏四列保留图标和左右留白，三位数数量和未配置简称的名称也能显示', (tester) async {
    await pumpLeaderboard(
      tester,
      size: const Size(960, 2160),
      staticPlatforms: [
        ..._defaultStaticPlatforms().take(3),
        _StaticLeaderboardPlatform(
          'long',
          '示例音乐',
          [
            for (var n = 0; n < 100; n++)
              LeaderboardCategory(
                id: 'long:$n',
                name: '榜单$n',
                platform: 'long',
              ),
          ],
          abbreviation: '示例',
          iconUrl: 'https://img.example.com/long.png',
        ),
      ],
    );
    expect(find.text('示例'), findsOneWidget);
    expect(find.text('音乐甲'), findsOneWidget);
    expect(find.bySemanticsLabel('示例音乐 (100)'), findsOneWidget);
    const counts = {'tx': 1, 'kw': 1, 'wy': 2, 'long': 100};
    for (final entry in counts.entries) {
      final pill = find.byKey(ValueKey('platform-tab-${entry.key}'));
      final rect = tester.getRect(pill);
      final icon = find.descendant(
        of: pill,
        matching: find.byType(PlatformIcon),
      );
      final count = find.descendant(
        of: pill,
        matching: find.text('(${entry.value})'),
      );
      expect(rect.height, 34);
      expect(tester.getRect(icon).size, const Size.square(16));
      expect(tester.getTopLeft(icon).dx - rect.left, closeTo(10, 0.01));
      expect(rect.right - tester.getBottomRight(count).dx, closeTo(10, 0.01));
      expect(tester.getCenter(count).dy, closeTo(rect.center.dy, 0.01));
    }
  });

  testWidgets('导入任意配置平台后按声明显示榜单；删除后移除标签', (tester) async {
    addTearDown(ImportedPlatformRegistry.clearForTesting);
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    await pumpLeaderboard(tester, storage: storage);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(LeaderboardScreen)),
      listen: false,
    );
    const platformId = 'demo3';
    final pill = find.byKey(const ValueKey('platform-tab-$platformId'));
    expect(pill, findsNothing);

    final config = {
      'platform': platformId,
      'name': '示例音乐',
      'shortName': '示例',
      'baseUrl': 'https://api.example.com',
      'calls': [
        {
          'id': 'search',
          'method': 'GET',
          'url': '/search',
          'query': {'q': '{keyword}'},
          'response': {
            'listPath': 'data.songs',
            'fields': {'id': 'id', 'name': 'name'},
          },
        },
      ],
      'leaderboards': [
        {'id': 'daily', 'name': '示例日榜'},
        {'id': 'weekly', 'name': '示例周榜'},
      ],
    };
    final store = container.read(importedPlatformStoreProvider);
    await store.importJson(jsonEncode(config), source: 'file');
    await tester.pumpAndSettle();

    expect(pill, findsOneWidget);
    expect(
      find.descendant(of: pill, matching: find.text('示例音乐')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: pill, matching: find.text('(2)')),
      findsOneWidget,
    );

    // 五家平台 → 3+2 均分：前三颗一行、后两颗一行，每行各自撑满宽度。
    final firstRow = [
      for (final platform in ['tx', 'kw', 'wy'])
        tester.getRect(find.byKey(ValueKey('platform-tab-$platform'))),
    ];
    expect(firstRow.map((rect) => rect.top).toSet(), hasLength(1));
    final secondRow = [
      for (final platform in ['kg', 'demo3'])
        tester.getRect(find.byKey(ValueKey('platform-tab-$platform'))),
    ];
    expect(secondRow.map((rect) => rect.top).toSet(), hasLength(1));
    expect(secondRow.first.top, greaterThan(firstRow.first.bottom));
    // 两行的总宽一致（都顶到左右边距），2 颗的行格比 3 颗的行格宽。
    expect(secondRow.last.right, closeTo(firstRow.last.right, 0.01));
    expect(secondRow.first.left, closeTo(firstRow.first.left, 0.01));
    expect(secondRow.first.width, greaterThan(firstRow.first.width));

    await tester.tap(pill);
    await tester.pumpAndSettle();
    expect(find.text('示例日榜'), findsOneWidget);
    expect(find.text('示例周榜'), findsOneWidget);

    await container.read(importedPlatformsProvider.notifier).remove(platformId);
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
    expect(find.text('示例日榜'), findsNothing);
  });

  testWidgets('第五个平台自动换到第二行，并随整条筛选栏吸顶', (tester) async {
    addTearDown(ImportedPlatformRegistry.clearForTesting);
    await pumpLeaderboard(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(LeaderboardScreen)),
      listen: false,
    );
    final pill = find.byKey(const ValueKey('platform-tab-qishui'));
    final config = {
      'platform': 'qishui',
      'name': '汽水音乐',
      'shortName': '汽水',
      'baseUrl': 'https://api.example.com',
      'calls': [
        {
          'id': 'search',
          'method': 'GET',
          'url': '/search',
          'query': {'q': '{keyword}'},
          'response': {
            'listPath': 'data.songs',
            'fields': {'id': 'id', 'name': 'name'},
          },
        },
      ],
      'leaderboards': [
        {'id': 'daily', 'name': '汽水日榜'},
      ],
    };
    await container
        .read(importedPlatformStoreProvider)
        .importJson(jsonEncode(config), source: 'file');
    await tester.pumpAndSettle();

    // 五家 → 3+2 均分：前三颗一行，汽水（第五颗）和第二行的酷狗同排。
    final firstRow = [
      for (final platform in ['tx', 'kw', 'wy'])
        tester.getRect(find.byKey(ValueKey('platform-tab-$platform'))),
    ];
    var fifth = tester.getRect(pill);
    expect(pill, findsOneWidget);
    expect(firstRow.map((rect) => rect.top).toSet(), hasLength(1));
    expect(fifth.top, greaterThan(firstRow.first.bottom));
    expect(fifth.width, greaterThan(firstRow.first.width));

    final context = tester.element(find.byType(SliverPersistentHeader));
    final topInset = FrostedTabHeader.extent(context);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pumpAndSettle();

    fifth = tester.getRect(pill);
    final tabs = [
      for (final platform in ['tx', 'kw', 'wy', 'kg', 'qishui'])
        tester.getRect(find.byKey(ValueKey('platform-tab-$platform'))),
    ];
    expect(tabs.map((rect) => rect.top).toSet(), hasLength(2));
    expect(tabs.map((rect) => rect.top).toSet().last, fifth.top);
    expect(
      fifth.top + fifth.height,
      lessThanOrEqualTo(tester.getSize(find.byType(CustomScrollView)).height),
    );
    expect(pill, findsOneWidget, reason: '第二行筛选标签应与整条栏一起吸顶');
    expect(topInset, greaterThan(0));
  });

  String chartPlatformJson() => jsonEncode({
    'format': 'koyze-platform',
    'platform': {
      'platform': 'qishui',
      'name': '示例平台',
      'shortName': '汽水',
      'calls': [
        {
          'id': 'search',
          'url': 'https://example.com/search',
          'response': {
            'listPath': 'songs',
            'fields': {'id': 'id', 'name': 'name'},
          },
        },
      ],
      'leaderboards': [
        {'id': '7036274230471712007', 'name': '热歌榜'},
        {'id': '2', 'name': '新歌榜'},
        {'id': '3', 'name': '欧美榜'},
        {'id': '4', 'name': '音乐人歌曲榜'},
      ],
    },
  });

  testWidgets('已有布局时导入示例平台，显示四个榜；删除后移除标签', (tester) async {
    addTearDown(ImportedPlatformRegistry.clearForTesting);
    final oldLayout = [
      {'key': 'platform:wy', 'hidden': false},
      {'key': 'category:wy:19723756', 'hidden': true},
      {'key': 'category:wy:3778678', 'hidden': false},
      {'key': 'platform:tx', 'hidden': false},
      {'key': 'category:tx:26', 'hidden': false},
    ];
    SharedPreferences.setMockInitialValues({
      'leaderboard_layout_v1': jsonEncode(oldLayout),
      'leaderboard_layout_order_version': 2,
    });
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    await pumpLeaderboard(tester, storage: storage);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(LeaderboardScreen)),
      listen: false,
    );
    final pill = find.byKey(const ValueKey('platform-tab-qishui'));
    expect(pill, findsNothing);

    final import = container.read(importedPlatformsProvider.notifier);
    final store = container.read(importedPlatformStoreProvider);
    final raw = chartPlatformJson();
    await store.importJson(raw, source: 'file');
    await tester.pumpAndSettle();

    expect(pill, findsOneWidget);
    // 第二行空间充足，短名「汽水」让位。
    expect(
      find.descendant(of: pill, matching: find.text('示例平台')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: pill, matching: find.text('(4)')),
      findsOneWidget,
    );
    await tester.tap(pill);
    await tester.pumpAndSettle();
    for (final name in ['热歌榜', '新歌榜', '欧美榜', '音乐人歌曲榜']) {
      expect(find.text(name), findsOneWidget);
    }
    final existingKeys = {for (final item in oldLayout) item['key']};
    // 平台块顺序跟随分类（即导入平台）顺序：tx 在 wy 前面，块整体换位；
    // 用户设过的显隐（wy 的「飙升榜」隐藏）原样保留。
    expect(
      container
          .read(leaderboardLayoutProvider)
          .where((item) => existingKeys.contains(item.key))
          .map((item) => item.toJson())
          .toList(),
      [
        {'key': 'platform:tx', 'hidden': false},
        {'key': 'category:tx:26', 'hidden': false},
        {'key': 'platform:wy', 'hidden': false},
        {'key': 'category:wy:19723756', 'hidden': true},
        {'key': 'category:wy:3778678', 'hidden': false},
      ],
    );

    await import.remove('qishui');
    await tester.pumpAndSettle();
    expect(pill, findsNothing);
    expect(find.text('音乐人歌曲榜'), findsNothing);
    expect(find.text('热歌榜'), findsOneWidget);
  });

  testWidgets('冷启动补齐汽水旧布局，覆盖导入后不恢复过期榜单', (tester) async {
    addTearDown(ImportedPlatformRegistry.clearForTesting);
    SharedPreferences.setMockInitialValues({
      'leaderboard_layout_v1': jsonEncode([
        {'key': 'platform:tx', 'hidden': false},
        {'key': 'category:tx:26', 'hidden': false},
        {'key': 'platform:qishui', 'hidden': false},
      ]),
      'leaderboard_layout_order_version': 2,
      'leaderboard_categories_cache_v1': jsonEncode([
        {'id': 'tx:26', 'name': '热歌榜', 'platform': 'tx'},
        {'id': 'qishui:obsolete', 'name': '过期榜单', 'platform': 'qishui'},
      ]),
    });
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final raw = chartPlatformJson();
    await ImportedPlatformStore(
      storage: () async => storage,
    ).importJson(raw, source: 'file');
    ImportedPlatformRegistry.hydrate(
      decodeImportedPlatforms(
        storage.getString(ImportedPlatformStore.storageKey),
      ),
    );
    await pumpLeaderboard(tester, storage: storage);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(LeaderboardScreen)),
      listen: false,
    );
    final pill = find.byKey(const ValueKey('platform-tab-qishui'));
    await tester.tap(pill);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: pill, matching: find.text('(4)')),
      findsOneWidget,
    );
    expect(find.text('过期榜单'), findsNothing);

    const hiddenId = 'qishui:7036274230471712007';
    container.read(leaderboardLayoutProvider.notifier).hideCategory(hiddenId);
    final file = jsonDecode(raw) as Map<String, dynamic>;
    final platform = file['platform'] as Map<String, dynamic>;
    platform['leaderboards'] = (platform['leaderboards'] as List)
        .take(2)
        .toList();
    final store = container.read(importedPlatformStoreProvider);
    expect(
      (await store.importJson(jsonEncode(file), source: 'file')).replaced,
      isTrue,
    );
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: pill, matching: find.text('(1)')),
      findsOneWidget,
    );
    expect(find.text('新歌榜'), findsOneWidget);
    expect(find.text('热歌榜'), findsNothing, reason: '保留覆盖前的隐藏设置');
    expect(find.text('欧美榜'), findsNothing);
    expect(find.text('音乐人歌曲榜'), findsNothing);
    expect(
      container
          .read(leaderboardCategoriesProvider)
          .requireValue
          .where((category) => category.platform == 'qishui')
          .map((category) => category.id),
      orderedEquals([hiddenId, 'qishui:2']),
    );
  });

  testWidgets('进页面只显示第一个平台的榜单', (tester) async {
    await pumpLeaderboard(tester);

    expect(find.text('热歌榜'), findsWidgets);
    expect(find.text('音乐乙'), findsOneWidget);

    // 「N 个榜单」那两处重复信息已经去掉，数量只留在胶囊的括号里。
    final duplicated = tester
        .widgetList<Text>(find.byType(Text))
        .where((text) => (text.data ?? '').endsWith('个榜单'));
    expect(duplicated, isEmpty);
  });

  testWidgets('各自的榜单数量用括号标注，与平台名垂直居中', (tester) async {
    await pumpLeaderboard(tester);

    for (final platform in _defaultStaticPlatforms()) {
      final pill = find.byKey(ValueKey('platform-tab-${platform.id}'));
      final count = find.descendant(
        of: pill,
        matching: find.text('(${platform.categories.length})'),
      );
      expect(
        tester.getCenter(count).dy,
        closeTo(tester.getCenter(find.text(platform.name)).dy, 0.01),
      );
      expect(
        tester.getCenter(count).dy,
        closeTo(tester.getCenter(pill).dy, 0.01),
      );
    }
  });

  testWidgets('点另一颗胶囊只换那一个平台', (tester) async {
    await pumpLeaderboard(tester);

    await tester.tap(find.text('音乐乙'));
    await tester.pumpAndSettle();

    // 注入平台的独有榜出现了，说明真的换了内容而不是只换了高亮。
    expect(find.text('酷我测试榜'), findsWidgets);
    expect(find.text('音乐甲'), findsOneWidget);
  });

  testWidgets('平台栏在顶部使用页面底色，滚动时保持吸顶并启用磨砂，回顶后停止采样', (tester) async {
    await pumpLeaderboard(
      tester,
      staticPlatforms: [
        _StaticLeaderboardPlatform('tx', '音乐甲', [
          for (var i = 0; i < 20; i++)
            LeaderboardCategory(id: 'tx:$i', name: '测试榜 $i', platform: 'tx'),
        ]),
        ..._defaultStaticPlatforms().skip(1),
      ],
    );

    final pill = find.byKey(const ValueKey('platform-tab-tx'));
    final header = find.byType(SliverPersistentHeader);
    final context = tester.element(header);
    final tabBottom =
        tester.getTopLeft(find.byType(CustomScrollView)).dy +
        FrostedTabHeader.extent(context);
    final strip = find.byKey(const ValueKey('leaderboard-platform-strip'));
    final backdrop = find.descendant(
      of: header,
      matching: find.byType(GradientAppBarBackground),
    );
    final filters = find.descendant(
      of: strip,
      matching: find.byType(BackdropFilter),
    );
    expect(backdrop, findsNothing, reason: '首屏不应额外铺一整条染色背景');
    expect(filters, findsNothing, reason: '首屏不应采样下方正在加载的榜单卡片');
    await tester.tap(find.text('音乐乙'));
    await tester.pumpAndSettle();
    expect(filters, findsNothing);
    await tester.tap(find.text('音乐甲'));
    await tester.pumpAndSettle();
    // 整行背景与 Tab 栏底缘齐平（不再上叠 6 点，避免顶栏折射亮线横切在
    // 胶囊条上方）；行内上下留白同为 8，药丸不贴栏也不留缝。
    final stripRect = tester.getRect(strip);
    final pillRect = tester.getRect(pill);
    expect(stripRect.top, closeTo(tabBottom, 0.01));
    expect(pillRect.top - tabBottom, closeTo(8, 0.01));
    expect(stripRect.bottom - pillRect.bottom, closeTo(8, 0.01));

    final position = Scrollable.of(context).position;
    position.jumpTo(80);
    await tester.pumpAndSettle();

    expect(position.pixels, 80);
    final frost = tester.widget<GradientAppBarBackground>(backdrop);
    expect(frost.background, AppColors.scaffold(context));
    expect(frost.liquidBottomEdge, isFalse, reason: '筛选条不能再画第二条液态底缘');
    expect(tester.getRect(backdrop), tester.getRect(strip));
    expect(
      tester.getRect(find.byWidget(frost.child!)),
      stripRect,
      reason: '遮罩要覆盖整条平台栏，否则封面会影响文字对比度',
    );
    expect(filters, findsOneWidget, reason: '卡片经过平台栏下方时仍需磨砂');
    expect(pill, findsOneWidget, reason: '胶囊被滚走了');
    final pinnedStrip = tester.getRect(strip);
    final pinnedPill = tester.getRect(pill);
    expect(
      pinnedStrip.top,
      closeTo(tabBottom, 0.01),
      reason: '吸顶后整行背景仍应贴住 Tab 栏底缘',
    );
    expect(
      pinnedPill.top - tabBottom,
      closeTo(8, 0.01),
      reason: '吸顶后露出的上间距仍应为 8',
    );
    expect(
      pinnedStrip.bottom - pinnedPill.bottom,
      closeTo(8, 0.01),
      reason: '吸顶后药丸仍应在行内居中',
    );
    GlassEffectConfig.setSurfaceBlur(0);
    await tester.pumpAndSettle();
    expect(filters, findsNothing);
    final canvas = AppColors.scaffold(context);
    final backing = find.descendant(
      of: strip,
      matching: find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == canvas,
      ),
    );
    expect(tester.getRect(backing), stripRect, reason: '关闭虚化时不能让榜单文字透过平台栏');
    position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(backing, findsNothing);
    expect(backdrop, findsNothing);
    expect(filters, findsNothing);
    expect(tester.getRect(pill), pillRect);
  });

  testWidgets('顶部胶囊条不额外染色，未选中胶囊透明但保留边缘', (tester) async {
    GlassEffectConfig.setSurfaceOpacity(0.8);
    await pumpLeaderboard(tester);

    Color? tintOf(String platform) {
      final fills = tester.widgetList<ColoredBox>(
        find.descendant(
          of: find.byKey(ValueKey('platform-tab-$platform')),
          matching: find.byType(ColoredBox),
        ),
      );
      return fills.isEmpty ? null : fills.first.color;
    }

    final expected = platformBrandFill(
      'tx',
    ).withValues(alpha: GlassEffectConfig.surfaceAlpha);
    expect(tintOf('tx'), expected, reason: '染色浓度必须等于设置里的不透明度');
    for (final other in ['kw', 'wy', 'kg']) {
      final pill = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byKey(ValueKey('platform-tab-$other')),
          matching: find.byType(AnimatedContainer),
        ),
      );
      expect(tintOf(other), isNull, reason: '$other 未选中却有底色');
      expect(pill.decoration, isA<BoxDecoration>());
      expect(
        (pill.decoration as BoxDecoration).border,
        isNotNull,
        reason: '$other 未选中时缺少边缘',
      );
    }

    final strip = tester.getRect(
      find.byKey(const ValueKey('leaderboard-platform-strip')),
    );
    expect(find.byType(GradientAppBarBackground), findsNothing);
    for (final platform in ['tx', 'kw', 'wy', 'kg']) {
      final pill = tester.getRect(
        find.byKey(ValueKey('platform-tab-$platform')),
      );
      expect(pill.top - strip.top, 8, reason: '行内上留白 8，与下留白一致');
      expect(pill.height, 34);
    }
  });

  testWidgets('调低不透明度，胶囊跟着变淡', (tester) async {
    // 默认不透明度是 0，先把这一档拉满，再验证调低时胶囊确实跟着变淡。
    GlassEffectConfig.setSurfaceOpacity(1);
    addTearDown(
      () => GlassEffectConfig.setSurfaceOpacity(
        GlassEffectConfig.defaultSurfaceOpacity,
      ),
    );
    await pumpLeaderboard(tester);

    Color? tint() {
      final fills = tester.widgetList<ColoredBox>(
        find.descendant(
          of: find.byKey(const ValueKey('platform-tab-tx')),
          matching: find.byType(ColoredBox),
        ),
      );
      return fills.isEmpty ? null : fills.first.color;
    }

    final before = tint()!;
    expect(before.a, closeTo(1, 1e-9));
    GlassEffectConfig.setSurfaceOpacity(GlassEffectConfig.minSurfaceOpacity);
    await tester.pumpAndSettle();

    final after = tint()!;
    expect(after.a, lessThan(before.a));
    expect(after.a, closeTo(GlassEffectConfig.minSurfaceOpacity, 1e-9));
  });

  testWidgets('横屏默认只显示一个平台，且药丸下方不再重复显示平台名与榜单数量行', (tester) async {
    await pumpLeaderboard(
      tester,
      size: const Size(2340, 1080),
      sideNavigation: true,
    );

    for (final platform in _defaultStaticPlatforms()) {
      final pill = find.byKey(ValueKey('platform-tab-${platform.id}'));
      expect(tester.getSize(pill).height, 30);
    }
    expect(find.text('全部'), findsNothing);
    // 横屏顶部平台药丸已经标明当前平台和榜单数量，药丸下方不再多出一行
    // 「平台名 + N 个榜单」列头，因此四个平台名都只各在药丸里出现一次。
    expect(find.text('音乐甲'), findsOneWidget);
    expect(find.text('音乐乙'), findsOneWidget);
    expect(find.text('音乐丙'), findsOneWidget);
    expect(find.text('音乐丁'), findsOneWidget);
    final redundantCounts = tester
        .widgetList<Text>(find.byType(Text))
        .where((text) => (text.data ?? '').endsWith('个榜单'));
    expect(redundantCounts, isEmpty);
  });
}
