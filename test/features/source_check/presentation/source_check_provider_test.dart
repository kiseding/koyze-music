import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/music_source/platform/imported_platform_store.dart';
import 'package:koyze/core/music_source/platform/platform_api_config.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/features/custom_source/domain/custom_source_service.dart';
import 'package:koyze/features/custom_source/presentation/custom_source_provider.dart';
import 'package:koyze/features/source_check/data/source_check_store.dart';
import 'package:koyze/features/source_check/domain/source_check_report.dart';
import 'package:koyze/features/source_check/presentation/source_check_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

PlatformApi _api({
  String id = 'demo',
  String name = 'Demo',
  String checkQuery = '',
}) => PlatformApi(
  platformId: id,
  name: name,
  shortName: 'D',
  baseUrl: 'https://example.com',
  userAgent: 'UA',
  referer: '',
  calls: const [],
  checkQuery: checkQuery,
);

SourceCheckReport _hardFailReport(
  String sourceId,
  List<String> platforms,
) {
  final now = DateTime.now();
  return SourceCheckReport(
    sourceId: sourceId,
    sourceName: 'Source $sourceId',
    testedAt: now,
    perPlatform: {
      for (final platform in platforms)
        platform: SourceCheckPlatformReport(
          platform: platform,
          testedAt: now,
          qualities: {
            '320k': SourceCheckResult(
              platform: platform,
              quality: '320k',
              verdict: SourceCheckVerdict.hardFail,
              latencyMs: 120,
              message: 'old broken response',
            ),
          },
        ),
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 曾经的实现要求平台配置里手写 `checkQuery`，没写就直接放弃取样。五个内置
  // 平台都没写，于是检测跑完一个平台也没测，界面回到「未检测」——看起来像
  // 这个功能根本没生效。
  test('平台没写取样关键词时用兜底关键词', () {
    final queries = sourceCheckQueriesFor(_api());
    expect(queries, sourceCheckFallbackQueries);
    expect(queries, isNotEmpty);
  });

  test('平台写明的关键词排在最前，兜底仍作为后备', () {
    final queries = sourceCheckQueriesFor(_api(checkQuery: '自定义关键词'));
    expect(queries.first, '自定义关键词');
    expect(queries.length, sourceCheckFallbackQueries.length + 1);
    expect(queries.toSet().length, queries.length, reason: '不应有重复关键词');
  });

  test('更新音源脚本后自动清掉该音源的旧 hardFail 结论，保留其他音源结论', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final checkStore = SourceCheckStore(storage: () async => storage);
    final sourceService = CustomSourceService(storage: storage);
    await sourceService.init();
    await sourceService.importLxMusicScriptWithResult(
      '/* @name S1\n * @version 1.0 */\nconst v = 1;',
      forceDisable: true,
    );
    await sourceService.importLxMusicScriptWithResult(
      '/* @name S2\n * @version 1.0 */\nconst v = 1;',
      forceDisable: true,
    );
    final s1 = sourceService.sources.firstWhere((s) => s.name == 'S1');
    final s2 = sourceService.sources.firstWhere((s) => s.name == 'S2');
    await checkStore.save(
      SourceCheckBook(
        bySource: {
          s1.id: _hardFailReport(s1.id, ['demo']),
          s2.id: _hardFailReport(s2.id, ['demo']),
        },
      ),
    );

    final container = ProviderContainer(
      overrides: [
        customSourceServiceProvider.overrideWithValue(sourceService),
        sourceCheckStoreProvider.overrideWithValue(checkStore),
      ],
    );
    addTearDown(() {
      container.dispose();
      sourceService.dispose();
      ImportedPlatformRegistry.clearForTesting();
    });

    final policy = container.read(sourceCheckPolicyProvider);
    await Future<void>.delayed(Duration.zero);
    expect(policy.isHardFail(s1.id, 'demo'), isTrue);
    expect(policy.isHardFail(s2.id, 'demo'), isTrue);

    await sourceService.applySourceScript(
      s1,
      '/* @name S1\n * @version 2.0 */\nconst v = 2;',
    );
    await Future<void>.delayed(Duration.zero);

    expect(policy.isHardFail(s1.id, 'demo'), isFalse);
    expect(policy.isHardFail(s2.id, 'demo'), isTrue);
    final persisted = await checkStore.load();
    expect(persisted.forSource(s1.id), isNull);
    expect(persisted.forSource(s2.id), isNotNull);
  });

  test('更新平台配置后仅清掉该平台的旧检测结论，保留其他平台结论', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final checkStore = SourceCheckStore(storage: () async => storage);
    final platformStore = ImportedPlatformStore(storage: () async => storage);
    final sourceService = CustomSourceService(storage: storage);
    await sourceService.init();
    await platformStore.importApi(_api(id: 'p1', name: 'P1 v1'), source: 'link');
    await platformStore.importApi(_api(id: 'p2', name: 'P2 v1'), source: 'link');
    await checkStore.save(
      SourceCheckBook(
        bySource: {'src1': _hardFailReport('src1', ['p1', 'p2'])},
      ),
    );

    final container = ProviderContainer(
      overrides: [
        customSourceServiceProvider.overrideWithValue(sourceService),
        sourceCheckStoreProvider.overrideWithValue(checkStore),
      ],
    );
    addTearDown(() {
      container.dispose();
      sourceService.dispose();
      ImportedPlatformRegistry.clearForTesting();
    });

    final policy = container.read(sourceCheckPolicyProvider);
    await Future<void>.delayed(Duration.zero);
    expect(policy.isHardFail('src1', 'p1'), isTrue);
    expect(policy.isHardFail('src1', 'p2'), isTrue);

    final p1 = ImportedPlatformRegistry.get('p1')!;
    await platformStore.update(p1, _api(id: 'p1', name: 'P1 v2'));
    await Future<void>.delayed(Duration.zero);

    expect(policy.isHardFail('src1', 'p1'), isFalse);
    expect(policy.isHardFail('src1', 'p2'), isTrue);
    final persisted = await checkStore.load();
    expect(persisted.forSource('src1')?.forPlatform('p1'), isNull);
    expect(persisted.forSource('src1')?.forPlatform('p2'), isNotNull);
  });
}
