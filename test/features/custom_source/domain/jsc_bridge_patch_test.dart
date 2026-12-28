import 'dart:io';

import 'package:flutter_js/flutter_js.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/features/custom_source/domain/custom_source.dart';
import 'package:koyze/features/custom_source/domain/custom_source_engine.dart';
import 'package:koyze/features/custom_source/domain/jsc_bridge_patch.dart';
import 'package:koyze/features/player/domain/music_item.dart';

CustomSource _scriptSource(String id, String url) => CustomSource(
  id: id,
  name: 'Source $id',
  description: '',
  version: '1.0.0',
  author: 'test',
  script:
      '''/*
 * @name Source $id
 * @version 1.0.0
 * @author test
 */
globalThis.lx.on(globalThis.lx.EVENT_NAMES.request, function(req) {
  return Promise.resolve('$url');
});
globalThis.lx.send(globalThis.lx.EVENT_NAMES.inited, {
  status: true,
  sources: {
    demo: {
      name: 'Demo',
      type: 'music',
      actions: ['musicUrl'],
      qualitys: ['320k'],
    },
  },
});
''',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  isEnabled: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'JSC context-aware sendMessage isolates multiple runtimes and survives peer retirement',
    () {
      if (!(Platform.isMacOS || Platform.isIOS)) return;

      final runtimeA = getJavascriptRuntime();
      installContextAwareJscBridge(runtimeA);
      final receivedA = <dynamic>[];
      runtimeA.onMessage('ping', (dynamic args) {
        receivedA.add(args);
        return 'from-A';
      });

      final runtimeB = getJavascriptRuntime();
      installContextAwareJscBridge(runtimeB);
      final receivedB = <dynamic>[];
      runtimeB.onMessage('ping', (dynamic args) {
        receivedB.add(args);
        return 'from-B';
      });

      // Creating runtimeB must not hijack runtimeA's sendMessage bridge.
      final resA1 = runtimeA.evaluate(
        'sendMessage("ping", JSON.stringify({"who": "a1"}));',
      );
      final resB1 = runtimeB.evaluate(
        'sendMessage("ping", JSON.stringify({"who": "b1"}));',
      );
      expect(resA1.stringResult, 'from-A');
      expect(resB1.stringResult, 'from-B');
      expect(receivedA, [
        {'who': 'a1'},
      ]);
      expect(receivedB, [
        {'who': 'b1'},
      ]);

      // Retiring runtimeB (like CustomSourceEngine._retireRuntime) must not
      // break runtimeA with a null-check crash on channelFunctionsRegistered.
      detachContextAwareJscBridge(runtimeB);
      JavascriptRuntime.channelFunctionsRegistered.remove(
        runtimeB.getEngineInstanceId(),
      );

      final resA2 = runtimeA.evaluate(
        'sendMessage("ping", JSON.stringify({"who": "a2"}));',
      );
      expect(resA2.stringResult, 'from-A');
      expect(receivedA, [
        {'who': 'a1'},
        {'who': 'a2'},
      ]);

      detachContextAwareJscBridge(runtimeA);
      JavascriptRuntime.channelFunctionsRegistered.remove(
        runtimeA.getEngineInstanceId(),
      );
    },
  );

  test(
    'CustomSourceEngine A keeps working after engine B loads and disposes',
    () async {
      if (!(Platform.isMacOS || Platform.isIOS)) return;

      final engineA = CustomSourceEngine();
      final engineB = CustomSourceEngine();
      addTearDown(engineA.dispose);
      addTearDown(engineB.dispose);

      expect(
        await engineA.loadSource(_scriptSource('a', 'https://a.example/1.mp3')),
        isTrue,
      );
      expect(
        await engineB.loadSource(_scriptSource('b', 'https://b.example/2.mp3')),
        isTrue,
      );
      engineB.dispose();

      final track = MusicItem(
        id: '1',
        name: 'Song',
        singer: 'Singer',
        source: 'demo',
        platform: 'demo',
        songmid: 'mid-1',
      );
      final resolved = await engineA.getMusicUrlDetailed(
        track,
        quality: '320k',
      );
      expect(resolved?.url, 'https://a.example/1.mp3');
    },
  );
}
