import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/features/custom_source/domain/custom_source.dart';
import 'package:koyze/features/custom_source/domain/custom_source_engine.dart';
import 'package:koyze/features/player/domain/music_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'QuickJS bridge contract: every sendMessage sends JSON string and handlers accept pre-decoded values',
    () {
      final engineSource = File(
        'lib/features/custom_source/domain/custom_source_engine.dart',
      ).readAsStringSync();

      // QuickJS 的 sendMessage 仅接受 String，传裸数字会触发 Dart TypeError 并抛回 JS。
      expect(engineSource, isNot(contains("sendMessage('clear_timeout', id)")));
      expect(
        engineSource,
        isNot(contains("sendMessage('lx_secure_random', size)")),
      );
      expect(
        engineSource,
        contains("sendMessage('clear_timeout', JSON.stringify(id))"),
      );
      expect(
        engineSource,
        contains("sendMessage('lx_secure_random', JSON.stringify(size))"),
      );
      // set_timeout 回调必须兼容 QuickJS/JSC 预先 jsonDecode 后的 Map。
      expect(
        engineSource,
        contains('data = args is String ? json.decode(args) : args;'),
      );
      // 深层混淆脚本（如 876KB fish_music）放宽 QuickJS 调用栈到 4 MiB。
      expect(engineSource, contains("'stackSize': 4 * 1024 * 1024"));

      // 鸿蒙 vendored QuickJS 也需兼容非 String 消息和退役后空表防护。
      final ohosQuickJs = File(
        'third_party/flutter_js/lib/quickjs/quickjs_runtime2.dart',
      ).readAsStringSync();
      expect(ohosQuickJs, contains('(String channelName, dynamic message)'));
      expect(
        ohosQuickJs,
        contains('message is String ? jsonDecode(message) : message'),
      );
      expect(ohosQuickJs, contains('if (channelFunctions == null) return null;'));
    },
  );

  test(
    'post-init setTimeout, clearTimeout, and randomBytes work inside musicUrl handler',
    () async {
      final engine = CustomSourceEngine();
      addTearDown(engine.dispose);

      const script = r'''
/*
 * @name timer_bridge_test
 * @description verify post-init setTimeout/clearTimeout/randomBytes
 * @version 1.0.0
 * @author test
 */
const { EVENT_NAMES, on, send, utils } = globalThis.lx;

on(EVENT_NAMES.request, async ({ source, action, info }) => {
  if (action !== 'musicUrl') return null;

  // 1) clearTimeout(undefined) must be a safe no-op.
  clearTimeout(undefined);

  // 2) Cancel a scheduled timer via clearTimeout(id) without throwing.
  let cancelledFired = false;
  const cancelledId = setTimeout(() => {
    cancelledFired = true;
  }, 20);
  clearTimeout(cancelledId);

  // 3) Actually await a post-init setTimeout(fn, ms, extraArg).
  const suffix = await new Promise((resolve) => {
    setTimeout((tag) => resolve(tag), 35, 'ok');
  });

  // 4) Trigger lx_secure_random pool refill (> 64 KiB total requested).
  const a = utils.crypto.randomBytes(40000);
  const b = utils.crypto.randomBytes(40000);
  if (a.length !== 40000 || b.length !== 40000) {
    throw new Error('randomBytes length mismatch');
  }

  if (cancelledFired) {
    throw new Error('cancelled timer should not fire');
  }

  return 'https://example.com/' + source + '/' + info.musicInfo.songmid + '-' + suffix + '.mp3';
});

send(EVENT_NAMES.inited, {
  sources: {
    wy: {
      name: 'wy',
      type: 'music',
      actions: ['musicUrl'],
      qualitys: ['128k', '320k'],
    },
  },
});
''';

      final now = DateTime.now();
      final source = CustomSource(
        id: 'timer_bridge_test',
        name: 'timer_bridge_test',
        description: 'test',
        version: '1.0.0',
        author: 'test',
        script: script,
        createdAt: now,
        updatedAt: now,
        isEnabled: true,
      );

      final loaded = await engine.loadSource(source);
      expect(loaded, isTrue);

      final result = await engine.getMusicUrlDetailed(
        MusicItem(
          id: '1901371647',
          name: 'Test Song',
          singer: 'Tester',
          source: 'wy',
          songmid: '1901371647',
        ),
        quality: '320k',
      );
      expect(result, isNotNull);
      expect(result!.url, 'https://example.com/wy/1901371647-ok.mp3');
    },
  );
}
