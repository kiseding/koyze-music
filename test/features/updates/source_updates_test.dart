import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/music_source/platform/imported_platform_store.dart';
import 'package:koyze/core/music_source/platform/platform_api_import_source.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/widgets/koyze_modal.dart';
import 'package:koyze/features/custom_source/domain/custom_source.dart';
import 'package:koyze/features/custom_source/domain/custom_source_service.dart';
import 'package:koyze/features/updates/domain/source_updates.dart';
import 'package:koyze/features/updates/domain/update_service.dart';
import 'package:koyze/features/updates/presentation/update_sheet.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Scripts extends CustomSourceService {
  _Scripts(StorageService storage) : super(storage: storage);
  String? response;
  @override
  Future<String?> fetchSourceScript(CustomSource original) async => response;
}

class _Bundle extends PlatformApiImportSource {
  final requested = <String>[];
  String data = '';
  @override
  Future<String> fetch(String rawUrl) async {
    requested.add(rawUrl);
    return data;
  }
}

Map<String, dynamic> _api(String id, String name) => {
  'platform': id,
  'name': name,
  'shortName': id,
  'baseUrl': 'https://example.com',
  'calls': [
    {
      'id': 'search',
      'label': 'Search',
      'method': 'GET',
      'url': 'https://example.com/search',
      'query': {'q': '{keyword}'},
      'response': {
        'listPath': 'songs',
        'fields': {'id': 'id', 'name': 'name'},
      },
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Scripts scripts;
  late _Bundle bundle;
  late ImportedPlatformStore store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    scripts = _Scripts(storage);
    await scripts.init();
    bundle = _Bundle();
    store = ImportedPlatformStore(storage: () async => storage);
  });
  tearDown(() {
    scripts.dispose();
    ImportedPlatformRegistry.clearForTesting();
  });

  test('同版本脚本变更先预览，跳过低版本，过期的确认不能覆盖新编辑', () async {
    const original = '/* @name Demo\n * @version 2.0 */\nlet a = 1;';
    await scripts.importLxMusicScriptWithResult(
      original,
      sourceUrl: 'https://example.org/test.js',
      forceDisable: true,
    );
    scripts.response = original.replaceAll('\n', '\r\n');
    expect(await checkSourceUpdates(scripts, store, bundle), isEmpty);
    scripts.response = original.replaceFirst('2.0', '1.0');
    expect(await checkSourceUpdates(scripts, store, bundle), isEmpty);
    scripts.response = original.replaceFirst('1;', '2;');
    final changes = await checkSourceUpdates(scripts, store, bundle);
    expect(scripts.sources.single.script, original);
    await changes.single.apply();
    expect(scripts.sources.single.script, scripts.response);
    expect(scripts.sources.single.isEnabled, isFalse);
    await expectLater(changes.single.apply(), throwsStateError);
  });

  test('同一平台合集仅取一次，确认后只更新已安装的变更项', () async {
    const url = 'https://example.com/package.json';
    for (final id in ['demo', 'extra']) {
      await store.importJson(
        jsonEncode(_api(id, id)),
        source: 'link',
        url: url,
      );
    }
    bundle.data = jsonEncode([
      _api('demo', 'New'),
      _api('extra', 'extra'),
      _api('other', 'other'),
    ]);
    final changes = await checkSourceUpdates(scripts, store, bundle);
    expect(bundle.requested, [url]);
    expect(changes.single.fields, ['name']);
    expect(ImportedPlatformRegistry.fullName('demo'), 'demo');
    await changes.single.apply();
    expect(ImportedPlatformRegistry.fullName('demo'), 'New');
    expect(ImportedPlatformRegistry.contains('other'), isFalse);
    expect(await checkSourceUpdates(scripts, store, bundle), isEmpty);
  });

  testWidgets('居中展示发行说明，取消音源更新不会写数据', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: CupertinoApp(home: CupertinoPageScaffold(child: Text('home'))),
      ),
    );
    final context = tester.element(find.text('home'));
    final s = S.of(context);
    final release = showUpdateSheet(
      context,
      update: const AppUpdate(
        version: '2.0.0',
        tag: 'v2.0.0',
        notes: 'Release notes',
        downloadUrl: null,
        sizeBytes: 0,
        publishedAt: null,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(KoyzeDialog), findsOneWidget);
    expect(find.text('Release notes'), findsOneWidget);
    await tester.tap(find.text(s.close));
    await tester.pumpAndSettle();
    await release;
    var applied = false;
    if (!context.mounted) fail('Missing page');
    final dialog = showSourceUpdates(context, [
      SourceUpdate('Demo', () async {
        applied = true;
      }, notes: 'v1 → v2'),
    ]);
    await tester.pumpAndSettle();
    expect(find.textContaining('v1 → v2'), findsOneWidget);
    await tester.tap(find.text(s.cancel));
    await tester.pumpAndSettle();
    await dialog;
    expect(applied, isFalse);
  });
}
