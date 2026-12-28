import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/features/custom_source/domain/custom_source.dart';
import 'package:koyze/features/custom_source/domain/custom_source_engine.dart';
import 'package:koyze/features/custom_source/domain/custom_source_service.dart';
import 'package:koyze/features/custom_source/domain/lx_source_capabilities.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeEngine extends CustomSourceEngine {
  _FakeEngine({this.onLoad});

  final Future<bool> Function(_FakeEngine engine, CustomSource source)? onLoad;
  final List<String> loadedScripts = [];
  bool disposed = false;

  final LxSourceCapabilities _fakeCaps = LxSourceCapabilities.fromInitData({
    'status': true,
    'sources': {
      'demo': {
        'name': 'Demo',
        'type': 'music',
        'actions': ['musicUrl'],
        'qualitys': ['320k'],
      },
    },
  });

  @override
  LxSourceCapabilities get capabilities => _fakeCaps;

  @override
  Future<bool> loadSource(CustomSource source) async {
    loadedScripts.add(source.script);
    if (onLoad != null) return onLoad!(this, source);
    return !disposed;
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

Future<StorageService> _storage() async {
  SharedPreferences.setMockInitialValues({});
  return StorageService.forTesting(await SharedPreferences.getInstance());
}

const _scriptV1 = '''/*
 * @name Demo Source
 * @version 1.0.0
 * @author tester
 */
const version = 1;
''';

const _scriptV2 = '''/*
 * @name Demo Source
 * @version 2.0.0
 * @author tester
 */
const version = 2;
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'applySourceScript invalidates old engine before revision event and re-warms enabled source',
    () async {
      final created = <_FakeEngine>[];
      final service = CustomSourceService(
        storage: await _storage(),
        engineFactory: () {
          final engine = _FakeEngine();
          created.add(engine);
          return engine;
        },
      );
      await service.init();
      addTearDown(service.dispose);

      await service.importLxMusicScriptWithResult(_scriptV1);
      await Future<void>.delayed(Duration.zero);
      expect(created, hasLength(1));
      final firstEngine = created.single;
      expect(
        service.initStates[service.sources.single.id]?.status,
        CustomSourceInitStatus.ready,
      );

      bool? oldEngineDisposedOnRevision;
      final sub = service.revisionStream.listen((_) {
        oldEngineDisposedOnRevision = firstEngine.disposed;
      });
      addTearDown(sub.cancel);

      await service.applySourceScript(service.sources.single, _scriptV2);
      await Future<void>.delayed(Duration.zero);

      expect(oldEngineDisposedOnRevision, isTrue);
      expect(firstEngine.disposed, isTrue);
      expect(created, hasLength(2));
      expect(created[1].loadedScripts, [_scriptV2]);
      expect(
        service.initStates[service.sources.single.id]?.status,
        CustomSourceInitStatus.ready,
      );
    },
  );

  test(
    'stale warm failure from disposed engine cannot overwrite updated source ready state',
    () async {
      final firstLoadGate = Completer<bool>();
      final created = <_FakeEngine>[];
      final service = CustomSourceService(
        storage: await _storage(),
        engineFactory: () {
          final index = created.length;
          final engine = _FakeEngine(
            onLoad: (_, _) =>
                index == 0 ? firstLoadGate.future : Future<bool>.value(true),
          );
          created.add(engine);
          return engine;
        },
      );
      await service.init();
      addTearDown(service.dispose);

      await service.importLxMusicScriptWithResult(_scriptV1);
      expect(created, hasLength(1));

      // Update while first warm is still in flight.
      await service.applySourceScript(service.sources.single, _scriptV2);
      await Future<void>.delayed(Duration.zero);
      expect(
        service.initStates[service.sources.single.id]?.status,
        CustomSourceInitStatus.ready,
      );

      // Now finish the stale first warm with a failure; state must stay ready.
      firstLoadGate.complete(false);
      await Future<void>.delayed(Duration.zero);
      expect(
        service.initStates[service.sources.single.id]?.status,
        CustomSourceInitStatus.ready,
      );
    },
  );

  test('applySourceScript does not warm disabled sources', () async {
    final created = <_FakeEngine>[];
    final service = CustomSourceService(
      storage: await _storage(),
      engineFactory: () {
        final engine = _FakeEngine();
        created.add(engine);
        return engine;
      },
    );
    await service.init();
    addTearDown(service.dispose);

    await service.importLxMusicScriptWithResult(_scriptV1, forceDisable: true);
    await service.applySourceScript(service.sources.single, _scriptV2);
    await Future<void>.delayed(Duration.zero);

    expect(created, isEmpty);
  });
}
