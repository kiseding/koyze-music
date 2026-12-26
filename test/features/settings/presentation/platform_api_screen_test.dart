import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:koyze/core/music_source/platform/imported_platform_store.dart';
import 'package:koyze/core/music_source/platform/platform_api_import.dart';
import 'package:koyze/core/music_source/platform/platform_api_import_source.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/widgets/app_notification.dart';
import 'package:koyze/core/widgets/koyze_page_app_bar.dart';
import 'package:koyze/core/widgets/koyze_sheet.dart';
import 'package:koyze/features/custom_source/presentation/custom_source_screen.dart';
import 'package:koyze/features/settings/presentation/imported_platform_provider.dart';
import 'package:koyze/features/settings/presentation/platform_api_screen.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../test_helpers/icon_finder.dart';
/// 链接导入的来源换成固定文本，避免测试里真的发网络请求。
class _StubImportSource extends PlatformApiImportSource {
  _StubImportSource(this.payload) : super(dio: Dio());

  String payload;
  final List<String> fetched = <String>[];

  @override
  Future<String> fetch(String rawUrl) async {
    fetched.add(rawUrl);
    return payload;
  }
}

void main() {
  setUp(() {
    ImportedPlatformRegistry.clearForTesting();
  });

  testWidgets('底部安全区不裁，列表画到屏幕下缘', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final api = parsePlatformApiMap({
      'platform': 'migu',
      'name': '咪咕音乐',
      'calls': [
        {
          'id': 'search',
          'label': '搜索',
          'method': 'GET',
          'url': 'https://api.example.com/search',
          'response': {
            'listPath': 'data.songs',
            'fields': {'id': 'id', 'name': 'name'},
          },
        },
      ],
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importedPlatformStoreProvider.overrideWithValue(
            ImportedPlatformStore(storage: () async => storage),
          ),
        ],
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(apis: [api]),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final list = find.byType(ListView);
    final box = tester.renderObject<RenderBox>(list);
    expect(
      box.localToGlobal(Offset.zero).dy + box.size.height,
      900,
      reason: '列表应覆盖到屏幕下缘，SafeArea 不裁底部',
    );
    final padding = tester.widget<ListView>(list).padding! as EdgeInsets;
    expect(padding.bottom, 74, reason: '尾部留白 = 40 + 34pt 安全区，最后一张卡不被底缘压住');
  });

  testWidgets('导入的平台会出现在列表里，并可以删除', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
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
        source: 'file',
        origin: 'migu.json',
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importedPlatformStoreProvider.overrideWithValue(
            ImportedPlatformStore(storage: () async => storage),
          ),
        ],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('咪咕'), findsOneWidget);
    await tester.tap(find.text('咪咕'));
    await tester.pumpAndSettle();

    expect(find.text('咪咕音乐'), findsOneWidget);
    expect(find.text('已导入'), findsOneWidget);
    // 说明文字全部撤掉：baseUrl、来源、备注不再占平台卡版面。
    expect(find.textContaining('api.example.com'), findsNothing);
    expect(find.text('来源：migu.json'), findsNothing);

    await tester.tap(findKoyzeIcon(CupertinoIcons.trash));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CupertinoButton, '删除'));
    await tester.pumpAndSettle();

    expect(ImportedPlatformRegistry.contains('migu'), isFalse);
    expect(find.text('咪咕'), findsNothing);
  });

  testWidgets('平台卡把五个操作排成图标下方一行', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    ImportedPlatformRegistry.upsert(
      ImportedPlatform(
        api: parsePlatformApiMap({
          'platform': 'migu',
          'name': '咪咕音乐',
          'shortName': '咪咕',
          'baseUrl': 'https://api.example.com',
          'notes': ['这是一条不该出现在平台卡上的备注'],
          'calls': [
            {
              'id': 'search',
              'label': '搜索',
              'method': 'GET',
              'url': 'https://api.example.com/search',
              'response': {
                'listPath': 'data.songs',
                'fields': {'id': 'id', 'name': 'name'},
              },
            },
          ],
        }),
        importedAt: DateTime(2026, 1, 1),
        source: 'file',
        origin: 'migu.json',
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importedPlatformStoreProvider.overrideWithValue(
            ImportedPlatformStore(storage: () async => storage),
          ),
        ],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('咪咕'));
    await tester.pumpAndSettle();

    const labels = ['更新', '换 API', '导出', '编辑', '删除'];
    final rects = [
      for (final label in labels) tester.getRect(find.text(label)),
    ];
    // 五格同一行、从左到右等宽排开，都在平台名下面。
    for (var i = 1; i < rects.length; i++) {
      expect(rects[i].left, greaterThan(rects[i - 1].left));
      expect(rects[i].top, closeTo(rects[0].top, 0.5));
    }
    expect(tester.getRect(find.text('咪咕音乐')).bottom, lessThan(rects.first.top));
    // 备注也不进平台卡（接口卡里仍按需展示）。
    expect(find.text('这是一条不该出现在平台卡上的备注'), findsNothing);
  });

  Future<void> showRefreshScreen(
    WidgetTester tester,
    ImportedPlatformStore store,
    _StubImportSource source,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importedPlatformStoreProvider.overrideWithValue(store),
          platformApiImportSourceProvider.overrideWithValue(source),
        ],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppNotificationHost(child: PlatformApiScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('标题栏按文件名选择链接，只拉取选中项，确认后才补装勾选的平台', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final store = ImportedPlatformStore(storage: () async => storage);
    const bundle = 'https://cfg.example.com/%E5%90%88%E9%9B%86.json?key=hidden';
    await store.importApi(
      parsePlatformApiMap(_platformJson('migu', '咪咕音乐', '咪咕')),
      source: 'link',
      origin: 'cfg.example.com',
      url: bundle,
    );
    await store.importApi(
      parsePlatformApiMap(_platformJson('ne', '网易云音乐', '网易')),
      source: 'link',
      origin: 'cfg.example.com',
      url: 'https://cfg.example.com/ne.json',
    );
    final source = _StubImportSource(
      jsonEncode({
        'platforms': [
          _platformJson('migu', '咪咕音乐（新）', '咪咕'),
          _platformJson('kuwo', '酷我音乐', '酷我'),
          _platformJson('kg', '酷狗音乐', '酷狗'),
        ],
      }),
    );

    await showRefreshScreen(tester, store, source);
    final refresh = find.byTooltip('从已保存的链接刷新平台');
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(source.fetched, isEmpty);
    expect(find.text('合集.json'), findsOneWidget);
    expect(find.text('ne.json'), findsOneWidget);
    expect(find.textContaining('hidden'), findsNothing);

    await tester.tap(find.text('合集.json'));
    await tester.pumpAndSettle();
    expect(source.fetched, [bundle]);
    expect(find.text('确认导入平台'), findsOneWidget);
    expect(find.text('替换现有'), findsOneWidget);
    expect(find.text('已选 2 个'), findsOneWidget);
    expect(ImportedPlatformRegistry.platforms, hasLength(2));
    await tester.tap(find.widgetWithText(CupertinoListTile, '酷狗'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('导入 1 个'));
    await tester.pumpAndSettle();
    expect(ImportedPlatformRegistry.get('migu')!.api.name, '咪咕音乐');
    expect(ImportedPlatformRegistry.get('ne')!.api.name, '网易云音乐');
    expect(ImportedPlatformRegistry.get('kuwo')!.url, bundle);
    expect(ImportedPlatformRegistry.contains('kg'), isFalse);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(find.text('合集.json'), findsOneWidget);
    await tester.tapAt(const Offset(10, 350));
    await tester.pumpAndSettle();
    expect(source.fetched, [bundle]);
  });

  testWidgets('同名链接按来源区分，单平台也弹窗，取消后不写盘', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final store = ImportedPlatformStore(storage: () async => storage);
    for (final id in ['a1', 'b2']) {
      await store.importApi(
        parsePlatformApiMap(_platformJson(id, '平台$id', id)),
        source: 'link',
        url: 'https://$id.example.com/platform.json',
      );
    }
    final before = storage.getString(ImportedPlatformStore.storageKey);
    final source = _StubImportSource(
      jsonEncode(_platformJson('b2', '新名称', 'B')),
    );
    await showRefreshScreen(tester, store, source);
    await tester.tap(findKoyzeIcon(CupertinoIcons.refresh));
    await tester.pumpAndSettle();
    expect(find.text('platform.json'), findsNWidgets(2));
    await tester.tap(find.textContaining('b2.example.com'));
    await tester.pumpAndSettle();
    expect(source.fetched, ['https://b2.example.com/platform.json']);
    expect(find.text('导入 1 个'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(storage.getString(ImportedPlatformStore.storageKey), before);
    expect(ImportedPlatformRegistry.get('b2')!.api.name, '平台b2');
    expect(find.text('前往设置'), findsNothing);
  });

  testWidgets('单平台更新保留原始合集链接，重启后共享链接只拉取一次', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final store = ImportedPlatformStore(storage: () async => storage);
    const bundle = 'https://example.com/bundle.json';
    const single = 'https://cfg.example.com/migu.json';
    await store.importBatch(
      [
        parsePlatformApiMap(
          _platformJson('migu', '咪咕音乐', '咪咕')..['configUrl'] = single,
        ),
        parsePlatformApiMap(_platformJson('ne', '网易云音乐', '网易')),
      ],
      source: 'link',
      url: bundle,
    );
    final source = _StubImportSource(
      jsonEncode(_platformJson('migu', '咪咕音乐（新）', '咪咕')),
    );
    await showRefreshScreen(tester, store, source);
    await tester.tap(find.text('更新'));
    await tester.pumpAndSettle();
    expect(source.fetched, [single]);
    ImportedPlatformRegistry.hydrate(
      decodeImportedPlatforms(
        storage.getString(ImportedPlatformStore.storageKey),
      ),
    );
    await tester.pumpAndSettle();
    expect(ImportedPlatformRegistry.get('migu')!.api.name, '咪咕音乐（新）');
    expect(ImportedPlatformRegistry.get('migu')!.url, single);
    source.payload = jsonEncode(_platformJson('kuwo', '酷我音乐', '酷我'));
    await tester.tap(findKoyzeIcon(CupertinoIcons.refresh));
    await tester.pumpAndSettle();
    expect(source.fetched, [single, bundle]);
    expect(find.widgetWithText(CupertinoListTile, '酷我'), findsOneWidget);
    await tester.tap(find.text('导入 1 个'));
    await tester.pumpAndSettle();
    expect(ImportedPlatformRegistry.get('kuwo')!.url, bundle);
  });

  testWidgets('无链接时给出提示，加入带 configUrl 的文件后可以刷新并重试', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final store = ImportedPlatformStore(storage: () async => storage);
    final api = _platformJson('migu', '咪咕音乐', '咪咕');
    await store.importApi(parsePlatformApiMap(api), source: 'file');
    final source = _StubImportSource('invalid');
    await showRefreshScreen(tester, store, source);
    final refresh = findKoyzeIcon(CupertinoIcons.refresh);
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(find.text('还没有保存的平台链接'), findsOneWidget);
    expect(source.fetched, isEmpty);
    const url = 'https://example.com/migu.json';
    await store.importApi(
      parsePlatformApiMap(api..['configUrl'] = url),
      source: 'file',
    );
    await tester.pumpAndSettle();
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(find.text('确认导入平台'), findsNothing);
    expect(ImportedPlatformRegistry.get('migu')!.api.name, '咪咕音乐');
    source.payload = jsonEncode(api..['name'] = '新名称');
    await tester.tap(refresh);
    await tester.pumpAndSettle();
    expect(source.fetched, [url, url]);
    await tester.tap(find.text('导入 1 个'));
    await tester.pumpAndSettle();
    expect(ImportedPlatformRegistry.get('migu')!.api.name, '新名称');
  });

  testWidgets('文件导入但配置声明了 configUrl 时也能一键更新', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final store = ImportedPlatformStore(storage: () async => storage);
    final api = parsePlatformApiMap(
      _platformJson('migu', '咪咕音乐', '咪咕')
        ..['configUrl'] = 'https://cfg.example.com/migu.json',
    );
    await store.importApi(api, source: 'file', origin: 'migu.json');

    final source = _StubImportSource(
      jsonEncode(
        _platformJson('migu', '咪咕音乐（新）', '咪咕')
          ..['configUrl'] = 'https://cfg.example.com/migu.json',
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importedPlatformStoreProvider.overrideWithValue(store),
          platformApiImportSourceProvider.overrideWithValue(source),
        ],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('咪咕'));
    await tester.pumpAndSettle();
    expect(find.text('更新'), findsOneWidget);

    await tester.tap(find.text('更新'));
    await tester.pumpAndSettle();

    expect(source.fetched, ['https://cfg.example.com/migu.json']);
    expect(ImportedPlatformRegistry.get('migu')!.api.name, '咪咕音乐（新）');
    expect(
      ImportedPlatformRegistry.get('migu')!.url,
      'https://cfg.example.com/migu.json',
    );
  });

  testWidgets('更新地址是平台包时只替换当前平台，不偷偷装别家', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final store = ImportedPlatformStore(storage: () async => storage);
    const bundleUrl = 'https://cfg.example.com/platforms-five-bundle.json';
    await store.importApi(
      parsePlatformApiMap(
        _platformJson('migu', '咪咕音乐', '咪咕')..['configUrl'] = bundleUrl,
      ),
      source: 'file',
      origin: 'migu.json',
    );

    final source = _StubImportSource(
      jsonEncode({
        'platforms': [
          _platformJson('migu', '咪咕音乐（新）', '咪咕'),
          _platformJson('ne', '网易云音乐', '网易'),
        ],
      }),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importedPlatformStoreProvider.overrideWithValue(store),
          platformApiImportSourceProvider.overrideWithValue(source),
        ],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('咪咕'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('更新'));
    await tester.pumpAndSettle();

    expect(source.fetched, [bundleUrl]);
    expect(ImportedPlatformRegistry.get('migu')!.api.name, '咪咕音乐（新）');
    // 包里带着没装过的网易，只确认更新咪咕时不能悄悄多装一份。
    expect(ImportedPlatformRegistry.contains('ne'), isFalse);
    expect(ImportedPlatformRegistry.platforms, hasLength(1));
  });

  testWidgets('从链接导入内置平台 id 时整份替换，不进导入表', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final source = _StubImportSource(
      jsonEncode({
        'platform': 'kg',
        'name': '酷狗（链接）',
        'shortName': '链接狗',
        'baseUrl': 'https://link.example.com',
        'calls': [
          {
            'id': 'search',
            'label': '搜索',
            'method': 'GET',
            'url': '/search',
            'query': {'kw': '{keyword}'},
            'response': {
              'listPath': 'songs',
              'fields': {'id': 'id', 'name': 'name'},
            },
          },
        ],
      }),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importedPlatformStoreProvider.overrideWithValue(
            ImportedPlatformStore(storage: () async => storage),
          ),
          platformApiImportSourceProvider.overrideWithValue(source),
        ],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(findKoyzeIcon(CupertinoIcons.add));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从链接导入'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(CupertinoTextField),
      'https://example.com/kg.json',
    );
    await tester.tap(find.text('导入'));
    await tester.pumpAndSettle();

    // 落盘前先过确认弹窗：连只有一份配置也要让用户看清装进来的是谁。
    expect(find.text('确认导入平台'), findsOneWidget);
    await tester.tap(find.text('导入 1 个'));
    await tester.pumpAndSettle();

    expect(source.fetched, ['https://example.com/kg.json']);
    // 链接读到的配置作为普通导入平台保存（不再有内置替换）。
    expect(ImportedPlatformRegistry.contains('kg'), isTrue);
    final api = ImportedPlatformRegistry.get('kg')!.api;
    expect(api.name, '酷狗（链接）');
    expect(api.shortName, '链接狗');
    expect(
      api.resolve('search', {'keyword': '周杰伦'}).uri.host,
      'link.example.com',
    );
    expect(find.text('现在前往「LX音源」设置页导入音源吗？'), findsOneWidget);
    await tester.tap(find.text('稍后'));
    await tester.pumpAndSettle();
    // 页面停在刚导入的平台。
    expect(find.text('前往设置'), findsNothing);
    expect(find.text('酷狗（链接）'), findsOneWidget);
  });

  testWidgets('导入平台有换 API 入口，可用链接重新导入同 id 配置', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    // 先导入一个平台，设置页才会列出它。
    ImportedPlatformRegistry.upsert(
      ImportedPlatform(
        api: parsePlatformApiMap({
          'platform': 'kg',
          'name': '酷狗音乐',
          'shortName': '酷狗',
          'baseUrl': 'https://old.example.com',
          'calls': [
            {
              'id': 'search',
              'label': '搜索',
              'method': 'GET',
              'url': 'https://old.example.com/search',
              'response': {
                'listPath': 'songs',
                'fields': {'id': 'id', 'name': 'name'},
              },
            },
          ],
        }),
        importedAt: DateTime(2026, 1, 1),
      ),
    );
    addTearDown(ImportedPlatformRegistry.clearForTesting);
    final source = _StubImportSource(
      jsonEncode({
        'platform': 'kg',
        'name': '酷狗（换了）',
        'shortName': '换了',
        'baseUrl': 'https://swap.example.com',
        'calls': [
          {
            'id': 'search',
            'label': '搜索',
            'method': 'GET',
            'url': 'https://swap.example.com/search',
            'response': {
              'listPath': 'songs',
              'fields': {'id': 'id', 'name': 'name'},
            },
          },
        ],
      }),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importedPlatformStoreProvider.overrideWithValue(
            ImportedPlatformStore(storage: () async => storage),
          ),
          platformApiImportSourceProvider.overrideWithValue(source),
        ],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 导入的平台有「换 API」入口。
    expect(find.text('换 API'), findsOneWidget);
    await tester.tap(find.text('换 API'));
    await tester.pumpAndSettle();
    expect(find.text('替换「酷狗音乐」的 API'), findsOneWidget);
    expect(find.text('从文件替换'), findsOneWidget);
    expect(find.text('从链接替换'), findsOneWidget);

    await tester.tap(find.text('从链接替换'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(CupertinoTextField),
      'https://example.com/kg.json',
    );
    await tester.tap(find.text('替换'));
    await tester.pumpAndSettle();

    expect(source.fetched, ['https://example.com/kg.json']);
    expect(ImportedPlatformRegistry.get('kg')!.api.name, '酷狗（换了）');
    expect(find.text('酷狗（换了）'), findsOneWidget);
    expect(find.text('前往设置'), findsNothing);
  });

  testWidgets('换 API 时选到别的平台会被拒绝', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    // 先导入 kg，再在 kg 页尝试换进一份 tx 配置，应被拒绝。
    ImportedPlatformRegistry.upsert(
      ImportedPlatform(
        api: parsePlatformApiMap({
          'platform': 'kg',
          'name': '酷狗音乐',
          'shortName': '酷狗',
          'baseUrl': 'https://old.example.com',
          'calls': [
            {
              'id': 'search',
              'label': '搜索',
              'method': 'GET',
              'url': 'https://old.example.com/search',
              'response': {
                'listPath': 'songs',
                'fields': {'id': 'id', 'name': 'name'},
              },
            },
          ],
        }),
        importedAt: DateTime(2026, 1, 1),
      ),
    );
    addTearDown(ImportedPlatformRegistry.clearForTesting);
    final source = _StubImportSource(
      jsonEncode({
        'platform': 'tx',
        'name': 'QQ 音乐',
        'shortName': 'QQ',
        'baseUrl': 'https://tx.example.com',
        'calls': [
          {
            'id': 'search',
            'label': '搜索',
            'method': 'GET',
            'url': 'https://tx.example.com/search',
            'response': {
              'listPath': 'songs',
              'fields': {'id': 'id', 'name': 'name'},
            },
          },
        ],
      }),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importedPlatformStoreProvider.overrideWithValue(
            ImportedPlatformStore(storage: () async => storage),
          ),
          platformApiImportSourceProvider.overrideWithValue(source),
        ],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('换 API'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从链接替换'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(CupertinoTextField),
      'https://example.com/tx.json',
    );
    await tester.tap(find.text('替换'));
    await tester.pumpAndSettle();

    // 弹层停在原地，kg 没被改，tx 也没被偷偷导入。
    expect(find.text('从链接替换'), findsOneWidget);
    expect(ImportedPlatformRegistry.get('kg')!.api.name, '酷狗音乐');
    expect(ImportedPlatformRegistry.contains('tx'), isFalse);
  });

  testWidgets('平台接口标题左对齐贴着返回键', (tester) async {
    final api = parsePlatformApiMap({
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
    });

    await tester.pumpWidget(
      CupertinoApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: PlatformApiScreen(apis: [api]),
      ),
    );
    await tester.pumpAndSettle();

    final appBar = tester.widget<KoyzePageAppBar>(find.byType(KoyzePageAppBar));
    expect(appBar.centerTitle, isFalse);
    expect(find.text('平台接口'), findsOneWidget);
  });

  testWidgets('多平台勾选导入成功后只问一次，确认进入LX音源设置页', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final source = _StubImportSource(
      jsonEncode({
        'platforms': [
          _platformJson('migu', '咪咕音乐', '咪咕'),
          _platformJson('ne', '网易云音乐', '网易'),
          _platformJson('kuwo', '酷我音乐', '酷我'),
        ],
      }),
    );

    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const PlatformApiScreen()),
        GoRoute(
          path: '/custom-source',
          builder: (_, _) => const CustomSourceScreen(),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importedPlatformStoreProvider.overrideWithValue(
            ImportedPlatformStore(storage: () async => storage),
          ),
          platformApiImportSourceProvider.overrideWithValue(source),
        ],
        child: CupertinoApp.router(
          routerConfig: router,
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(findKoyzeIcon(CupertinoIcons.add));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从链接导入'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(CupertinoTextField),
      'https://example.com/bundle.json',
    );
    await tester.tap(find.widgetWithText(CupertinoButton, '导入'));
    await tester.pumpAndSettle();

    // 确认弹窗逐平台列出，默认全选。标题用短名（搜索来源里显示的那个），
    // 全名落在副标题里。
    expect(find.text('确认导入平台'), findsOneWidget);
    expect(
      find.text('即将导入以下 3 个平台，请确认你的音源脚本支持对应平台。取消勾选的平台不会导入。'),
      findsOneWidget,
    );
    expect(find.text('已选 3 个'), findsOneWidget);
    expect(find.text('导入 3 个'), findsOneWidget);
    expect(find.widgetWithText(CupertinoListTile, '咪咕'), findsOneWidget);
    expect(find.widgetWithText(CupertinoListTile, '网易'), findsOneWidget);
    expect(find.widgetWithText(CupertinoListTile, '酷我'), findsOneWidget);
    // 还没落盘。
    expect(ImportedPlatformRegistry.platforms, isEmpty);

    // 取消「网易」这一项，确认按钮跟着变成 2 个。
    await tester.tap(find.widgetWithText(CupertinoListTile, '网易'));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 个'), findsOneWidget);

    await tester.tap(find.text('导入 2 个'));
    await tester.pumpAndSettle();

    expect(ImportedPlatformRegistry.contains('migu'), isTrue);
    expect(ImportedPlatformRegistry.contains('kuwo'), isTrue);
    expect(ImportedPlatformRegistry.contains('ne'), isFalse);
    expect(find.text('已导入 2 个平台'), findsOneWidget);
    await tester.tap(find.text('前往设置'));
    await tester.pumpAndSettle();
    expect(find.byType(CustomSourceScreen), findsOneWidget);
    expect(find.text('LX音源'), findsOneWidget);
    expect(find.byType(CupertinoTextField), findsNothing);
    expect(find.byType(KoyzeDragToDismiss), findsNothing);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(PlatformApiScreen), findsOneWidget);
    expect(find.text('前往设置'), findsNothing);
  });

  testWidgets('一个平台都不勾选时不能确认', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final source = _StubImportSource(
      jsonEncode({
        'platforms': [
          _platformJson('migu', '咪咕音乐', '咪咕'),
          _platformJson('ne', '网易云音乐', '网易'),
        ],
      }),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importedPlatformStoreProvider.overrideWithValue(
            ImportedPlatformStore(storage: () async => storage),
          ),
          platformApiImportSourceProvider.overrideWithValue(source),
        ],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(findKoyzeIcon(CupertinoIcons.add));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从链接导入'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(CupertinoTextField),
      'https://example.com/bundle.json',
    );
    await tester.tap(find.widgetWithText(CupertinoButton, '导入'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('全不选'));
    await tester.pumpAndSettle();

    expect(find.text('已选 0 个'), findsOneWidget);
    expect(find.text('至少勾选一个平台。'), findsOneWidget);
    final confirm = tester.widget<CupertinoButton>(
      find.widgetWithText(CupertinoButton, '导入 0 个'),
    );
    expect(confirm.onPressed, isNull);
    // 取消后什么都没落盘。
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(ImportedPlatformRegistry.platforms, isEmpty);
    expect(find.text('从链接导入'), findsNothing);
  });

  testWidgets('确认弹窗标出会替换的已有平台，取消后不写盘', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    ImportedPlatformRegistry.upsert(
      ImportedPlatform(
        api: parsePlatformApiMap(_platformJson('migu', '咪咕音乐', '咪咕')),
        importedAt: DateTime(2026, 1, 1),
      ),
    );
    addTearDown(ImportedPlatformRegistry.clearForTesting);
    final source = _StubImportSource(
      jsonEncode({
        'platforms': [
          _platformJson('migu', '咪咕音乐（新）', '咪咕'),
          _platformJson('ne', '网易云音乐', '网易'),
        ],
      }),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importedPlatformStoreProvider.overrideWithValue(
            ImportedPlatformStore(storage: () async => storage),
          ),
          platformApiImportSourceProvider.overrideWithValue(source),
        ],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(findKoyzeIcon(CupertinoIcons.add));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从链接导入'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(CupertinoTextField),
      'https://example.com/bundle.json',
    );
    await tester.tap(find.widgetWithText(CupertinoButton, '导入'));
    await tester.pumpAndSettle();

    // 已存在的那家在平台名右侧标「替换现有」。
    expect(find.text('替换现有'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    // 取消之后既没覆盖也没新增。
    expect(ImportedPlatformRegistry.get('migu')!.api.name, '咪咕音乐');
    expect(ImportedPlatformRegistry.contains('ne'), isFalse);
    expect(find.text('从链接导入'), findsNothing);
  });

  testWidgets('确认弹窗可拖动排序，导入后按拖动顺序落盘', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final source = _StubImportSource(
      jsonEncode({
        'platforms': [
          _platformJson('migu', '咪咕音乐', '咪咕'),
          _platformJson('ne', '网易云音乐', '网易'),
          _platformJson('kuwo', '酷我音乐', '酷我'),
        ],
      }),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importedPlatformStoreProvider.overrideWithValue(
            ImportedPlatformStore(storage: () async => storage),
          ),
          platformApiImportSourceProvider.overrideWithValue(source),
        ],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(findKoyzeIcon(CupertinoIcons.add));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从链接导入'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(CupertinoTextField),
      'https://example.com/bundle.json',
    );
    await tester.tap(find.widgetWithText(CupertinoButton, '导入'));
    await tester.pumpAndSettle();

    // 每个平台都有拖动手柄，把第一个（咪咕）拖到最下面。
    expect(findKoyzeIcon(CupertinoIcons.line_horizontal_3), findsNWidgets(3));
    final tile = find.byKey(const ValueKey('import-platform-migu'));
    // 把第一个（咪咕）往下拖一格：手柄触发的拖动会重排，落盘顺序跟着变。
    final tileHeight = tester.getSize(tile).height;
    final gesture = await tester.startGesture(
      tester.getCenter(findKoyzeIcon(CupertinoIcons.line_horizontal_3).first),
    );
    await tester.pump();
    await gesture.moveBy(Offset(0, tileHeight * 2.5));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    await tester.tap(find.text('导入 3 个'));
    await tester.pumpAndSettle();

    expect(ImportedPlatformRegistry.platforms.map((item) => item.id), [
      'ne',
      'migu',
      'kuwo',
    ]);
    final persisted = decodeImportedPlatforms(
      storage.getString(ImportedPlatformStore.storageKey),
    );
    expect(persisted.map((item) => item.id), ['ne', 'migu', 'kuwo']);
  });
}

/// 测试用的单平台配置。
Map<String, Object?> _platformJson(String id, String name, String shortName) =>
    {
      'platform': id,
      'name': name,
      'shortName': shortName,
      'baseUrl': 'https://api.example.com',
      'calls': [
        {
          'id': 'search',
          'label': '搜索',
          'method': 'GET',
          'url': '/search',
          'query': {'q': '{keyword}'},
          'response': {
            'listPath': 'data.songs',
            'fields': {'id': 'id', 'name': 'name'},
          },
        },
      ],
    };
