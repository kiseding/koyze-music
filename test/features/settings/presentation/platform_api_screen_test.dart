import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/music_source/platform/imported_platform_store.dart';
import 'package:koyze/core/music_source/platform/platform_api_import.dart';
import 'package:koyze/core/music_source/platform/platform_api_import_source.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/features/settings/presentation/imported_platform_provider.dart';
import 'package:koyze/features/settings/presentation/platform_api_screen.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 链接导入的来源换成固定文本，避免测试里真的发网络请求。
class _StubImportSource extends PlatformApiImportSource {
  _StubImportSource(this.payload) : super(dio: Dio());

  final String payload;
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
        child: MaterialApp(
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
    expect(
      padding.bottom,
      74,
      reason: '尾部留白 = 40 + 34pt 安全区，最后一张卡不被底缘压住',
    );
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
        child: const MaterialApp(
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

    await tester.tap(find.byIcon(Icons.delete_outline_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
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
        child: const MaterialApp(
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

  testWidgets('标题栏刷新按更新链接逐个同步已导入平台', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final store = ImportedPlatformStore(storage: () async => storage);
    await store.importApi(
      parsePlatformApiMap(_platformJson('migu', '咪咕音乐', '咪咕')),
      source: 'link',
      origin: 'cfg.example.com',
      url: 'https://cfg.example.com/migu.json',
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
          _platformJson('ne', '网易云音乐（新）', '网易'),
        ],
      }),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          importedPlatformStoreProvider.overrideWithValue(store),
          platformApiImportSourceProvider.overrideWithValue(source),
        ],
        child: const MaterialApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('从链接更新已导入的平台'));
    await tester.pumpAndSettle();

    expect(source.fetched, [
      'https://cfg.example.com/migu.json',
      'https://cfg.example.com/ne.json',
    ]);
    expect(ImportedPlatformRegistry.get('migu')!.api.name, '咪咕音乐（新）');
    expect(ImportedPlatformRegistry.get('ne')!.api.name, '网易云音乐（新）');
    // 只同步已导入的两家，没有借整包地址多装别家。
    expect(ImportedPlatformRegistry.platforms, hasLength(2));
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
        child: const MaterialApp(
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
        child: const MaterialApp(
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
        child: const MaterialApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从链接导入'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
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
    // 页面停在刚导入的平台。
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
        child: const MaterialApp(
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
      find.byType(TextField),
      'https://example.com/kg.json',
    );
    await tester.tap(find.text('替换'));
    await tester.pumpAndSettle();

    expect(source.fetched, ['https://example.com/kg.json']);
    expect(ImportedPlatformRegistry.get('kg')!.api.name, '酷狗（换了）');
    expect(find.text('酷狗（换了）'), findsOneWidget);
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
        child: const MaterialApp(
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
      find.byType(TextField),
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
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: PlatformApiScreen(apis: [api]),
      ),
    );
    await tester.pumpAndSettle();

    final appBar = tester.widget<AppBar>(find.byType(AppBar));
    expect(appBar.centerTitle, isFalse);
    expect(appBar.titleSpacing, 0);
    expect(find.text('平台接口'), findsOneWidget);
  });

  testWidgets('导入多个平台时先弹确认弹窗，取消勾选的不导入', (tester) async {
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
        child: const MaterialApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从链接导入'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'https://example.com/bundle.json',
    );
    await tester.tap(find.widgetWithText(FilledButton, '导入'));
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
    expect(find.widgetWithText(CheckboxListTile, '咪咕'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, '网易'), findsOneWidget);
    expect(find.widgetWithText(CheckboxListTile, '酷我'), findsOneWidget);
    // 还没落盘。
    expect(ImportedPlatformRegistry.platforms, isEmpty);

    // 取消「网易」这一项，确认按钮跟着变成 2 个。
    await tester.tap(find.widgetWithText(CheckboxListTile, '网易'));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 个'), findsOneWidget);

    await tester.tap(find.text('导入 2 个'));
    await tester.pumpAndSettle();

    expect(ImportedPlatformRegistry.contains('migu'), isTrue);
    expect(ImportedPlatformRegistry.contains('kuwo'), isTrue);
    expect(ImportedPlatformRegistry.contains('ne'), isFalse);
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
        child: const MaterialApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从链接导入'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'https://example.com/bundle.json',
    );
    await tester.tap(find.widgetWithText(FilledButton, '导入'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('全不选'));
    await tester.pumpAndSettle();

    expect(find.text('已选 0 个'), findsOneWidget);
    expect(find.text('至少勾选一个平台。'), findsOneWidget);
    final confirm = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, '导入 0 个'),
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
        child: const MaterialApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从链接导入'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'https://example.com/bundle.json',
    );
    await tester.tap(find.widgetWithText(FilledButton, '导入'));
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
        child: const MaterialApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlatformApiScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('从链接导入'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'https://example.com/bundle.json',
    );
    await tester.tap(find.widgetWithText(FilledButton, '导入'));
    await tester.pumpAndSettle();

    // 每个平台都有拖动手柄，把第一个（咪咕）拖到最下面。
    expect(find.byIcon(Icons.drag_handle_rounded), findsNWidgets(3));
    final tile = find.byKey(const ValueKey('import-platform-migu'));
    // 把第一个（咪咕）往下拖一格：手柄触发的拖动会重排，落盘顺序跟着变。
    final tileHeight = tester.getSize(tile).height;
    final gesture = await tester.startGesture(
      tester.getCenter(find.byIcon(Icons.drag_handle_rounded).first),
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
