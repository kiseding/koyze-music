// Copyright 2024 Koyze Contributors
// Licensed under the Apache License, Version 2.0

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/desktop/desktop_lyric_window_channel.dart';
import 'package:koyze/core/desktop/desktop_lyric_window_controller.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/features/lyric/domain/lyric.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeChannel implements DesktopLyricWindowChannel {
  final List<({String method, Object? arguments})> calls = [];
  DesktopLyricWindowEventHandler? handler;

  @override
  Future<void> invoke(String method, [Object? arguments]) async {
    calls.add((method: method, arguments: arguments));
  }

  @override
  void setEventHandler(DesktopLyricWindowEventHandler? handler) {
    this.handler = handler;
  }

  List<Object?> argumentsOf(String method) => calls
      .where((call) => call.method == method)
      .map((call) => call.arguments)
      .toList();

  int countOf(String method) =>
      calls.where((call) => call.method == method).length;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences preferences;
  late StorageService storage;
  late _FakeChannel channel;
  late Lyrics lyrics;
  late Duration position;
  late bool showWords;
  late double playbackRate;
  late List<bool> enabledChanges;
  late List<int> fontSizeChanges;
  late List<bool> lockChanges;
  late DesktopLyricWindowController controller;

  DesktopLyricWindowController createController() =>
      DesktopLyricWindowController(
        channel: channel,
        storage: () async => storage,
        lyrics: () => lyrics,
        position: () => position,
        showWords: () => showWords,
        playbackRate: () => playbackRate,
        onEnabledChanged: (enabled) async {
          enabledChanges.add(enabled);
        },
        onLockedChanged: lockChanges.add,
        onFontSizeChanged: (fontSize) async {
          fontSizeChanges.add(fontSize);
        },
        refreshInterval: const Duration(days: 1),
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    storage = StorageService.forTesting(preferences);
    channel = _FakeChannel();
    lyrics = const Lyrics(
      raw: '',
      lines: [
        LyricLine(time: Duration.zero, text: '第一句'),
        LyricLine(time: Duration(seconds: 5), text: '第二句'),
        LyricLine(time: Duration(seconds: 10), text: '第三句'),
      ],
    );
    position = Duration.zero;
    showWords = true;
    playbackRate = 0;
    enabledChanges = [];
    fontSizeChanges = [];
    lockChanges = [];
    controller = createController();
  });

  tearDown(() async {
    await controller.dispose();
  });

  test('启动恢复窗口位置并推送初始样式和歌词', () async {
    await preferences.setInt('desktop_lyric_x', 240);
    await preferences.setInt('desktop_lyric_y', 680);

    await controller.init(enabled: true, locked: true, fontSize: 34);

    expect(channel.argumentsOf('show').single, {'x': 240, 'y': 680});
    expect(channel.argumentsOf('setStyle').single, {
      'fontSize': 34,
      'opacity': 0.9,
      'locked': true,
    });
    expect(channel.argumentsOf('update').single, {
      'current': '第一句',
      'next': '第二句',
    });
  });

  test('异步恢复位置期间的启用变更按队列顺序处理', () async {
    final storageReady = Completer<StorageService>();
    controller = DesktopLyricWindowController(
      channel: channel,
      storage: () => storageReady.future,
      lyrics: () => lyrics,
      position: () => position,
      onEnabledChanged: (enabled) async {
        enabledChanges.add(enabled);
      },
      onLockedChanged: lockChanges.add,
      onFontSizeChanged: (fontSize) async {
        fontSizeChanges.add(fontSize);
      },
      refreshInterval: const Duration(days: 1),
    );
    final initialized = controller.init(
      enabled: true,
      locked: false,
      fontSize: 28,
    );
    final disabled = controller.setEnabled(false);

    await preferences.setInt('desktop_lyric_x', 150);
    await preferences.setInt('desktop_lyric_y', 620);
    storageReady.complete(storage);
    await initialized;
    await disabled;

    expect(channel.argumentsOf('show').single, {'x': 150, 'y': 620});
    expect(channel.countOf('hide'), 1);
  });

  test('样式设置会钳制字号并抑制重复原生调用', () async {
    await controller.init(enabled: true, locked: false, fontSize: 28);

    await controller.updateStyle(locked: true, fontSize: 90);
    await controller.updateStyle(locked: true, fontSize: 90);

    expect(channel.argumentsOf('setStyle').length, 2);
    expect(channel.argumentsOf('setStyle').last, {
      'fontSize': 72,
      'opacity': 0.9,
      'locked': true,
    });
  });

  test('只在当前句或下一句变化时推送歌词', () async {
    await controller.init(enabled: true, locked: false, fontSize: 28);
    await controller.refresh();
    expect(channel.countOf('update'), 1);

    position = const Duration(seconds: 5);
    await controller.refresh();
    expect(channel.argumentsOf('update').last, {
      'current': '第二句',
      'next': '第三句',
    });
    expect(channel.countOf('update'), 2);
  });

  test('首句前只预告第一句，普通歌词不会提前跳到下一句', () async {
    position = const Duration(milliseconds: -300);
    await controller.init(enabled: true, locked: false, fontSize: 28);
    expect(channel.argumentsOf('update').last, {'current': '', 'next': '第一句'});
    position = const Duration(milliseconds: 4999);
    await controller.refresh();
    expect(channel.argumentsOf('update').last, {
      'current': '第一句',
      'next': '第二句',
    });
  });

  test('逐字高亮使用 UTF-16 边界，暂停去重、回拖重算、关闭时清除', () async {
    lyrics = const Lyrics(
      raw: '',
      lines: [
        LyricLine(
          time: Duration.zero,
          text: '🌙夜色',
          words: [
            LyricWord(time: Duration.zero, text: '🌙'),
            LyricWord(
              time: Duration(seconds: 1),
              text: '夜色',
              duration: Duration(seconds: 2),
            ),
          ],
        ),
        LyricLine(time: Duration(seconds: 4), text: '下一行'),
      ],
    );
    position = const Duration(milliseconds: 1500);
    await controller.init(enabled: true, locked: false, fontSize: 28);
    const base = {'current': '🌙夜色', 'next': '下一行'};
    expect(channel.argumentsOf('update').last, {
      ...base,
      'wordStart': 2,
      'wordEnd': 4,
      'fill': 250,
    });
    await controller.refresh();
    expect(channel.countOf('update'), 1);
    position = const Duration(milliseconds: 500);
    await controller.refresh();
    expect(channel.argumentsOf('update').last, {
      ...base,
      'wordStart': 0,
      'wordEnd': 2,
      'fill': 500,
    });
    showWords = false;
    await controller.refresh();
    expect(channel.argumentsOf('update').last, base);
    position = const Duration(seconds: 2);
    await controller.refresh();
    expect(channel.countOf('update'), 3);
    showWords = true;
    await controller.refresh();
    expect((channel.argumentsOf('update').last as Map)['fill'], 500);
    position = const Duration(seconds: 4);
    await controller.refresh();
    expect(channel.argumentsOf('update').last, {'current': '下一行', 'next': ''});
  });

  testWidgets('播放逐字行时主动刷新，暂停后停止高频采样', (tester) async {
    lyrics = const Lyrics(
      raw: '',
      lines: [
        LyricLine(
          time: Duration.zero,
          text: '光',
          words: [
            LyricWord(
              time: Duration.zero,
              text: '光',
              duration: Duration(seconds: 2),
            ),
          ],
        ),
      ],
    );
    // 队列中的首个 Future 也需要在测试时钟内创建。
    controller = createController();
    playbackRate = 1;
    await controller.init(enabled: true, locked: false, fontSize: 28);
    position = const Duration(seconds: 1);
    await tester.pump(const Duration(milliseconds: 34));
    expect(
      (channel.argumentsOf('update').last as Map)['fill'],
      closeTo(500, 2),
    );
    playbackRate = 0;
    await controller.refresh();
    final paused = channel.countOf('update');
    position = const Duration(milliseconds: 1300);
    await tester.pump(const Duration(milliseconds: 100));
    expect(channel.countOf('update'), paused);
    await controller.dispose();
  });

  test('重复句子进入新时间段后重置高亮，首字前保持未唱状态', () async {
    lyrics = const Lyrics(
      raw: '',
      lines: [
        LyricLine(
          time: Duration.zero,
          text: '风',
          words: [
            LyricWord(
              time: Duration.zero,
              text: '风',
              duration: Duration(seconds: 1),
            ),
          ],
        ),
        LyricLine(
          time: Duration(seconds: 2),
          text: '风',
          words: [LyricWord(time: Duration(milliseconds: 2300), text: '风')],
        ),
        LyricLine(time: Duration(seconds: 4), text: '风'),
      ],
    );
    position = const Duration(seconds: 1);
    await controller.init(enabled: true, locked: false, fontSize: 28);
    expect((channel.argumentsOf('update').last as Map)['fill'], 1000);
    position = const Duration(seconds: 2);
    await controller.refresh();
    expect(channel.argumentsOf('update').last, {
      'current': '风',
      'next': '风',
      'wordStart': 0,
      'wordEnd': 0,
      'fill': 0,
    });
  });

  test('禁用时隐藏并停止推送，重开时重新应用样式', () async {
    await controller.init(enabled: true, locked: true, fontSize: 36);
    await controller.setEnabled(false);
    final updates = channel.countOf('update');

    position = const Duration(seconds: 5);
    await controller.refresh();
    await controller.setEnabled(true);

    expect(channel.countOf('hide'), 1);
    expect(channel.countOf('update'), updates + 1);
    expect(channel.argumentsOf('setStyle').length, 2);
    expect((channel.argumentsOf('setStyle').last as Map)['fontSize'], 36);
    expect((channel.argumentsOf('setStyle').last as Map)['locked'], isTrue);
  });

  test('位置事件持久化，字号事件限制范围并回写设置', () async {
    await controller.init(enabled: true, locked: false, fontSize: 28);

    channel.handler!('position', {'x': 512, 'y': 384});
    channel.handler!('style', {'fontSize': 200});
    await pumpEventQueue();

    expect(preferences.getInt('desktop_lyric_x'), 512);
    expect(preferences.getInt('desktop_lyric_y'), 384);
    expect(fontSizeChanges, [72]);
  });

  test('悬浮窗请求锁定，主窗口解锁，隐藏时忽略迟到请求', () async {
    await controller.init(enabled: true, locked: false, fontSize: 32);
    channel.handler!('lock', {});
    expect(lockChanges, [true]);
    await controller.updateStyle(locked: lockChanges.single, fontSize: 32);
    expect((channel.argumentsOf('setStyle').last as Map)['locked'], isTrue);
    channel.handler!('lock', {});
    await controller.updateStyle(locked: false, fontSize: 32);
    expect(channel.argumentsOf('setStyle').last, {
      'fontSize': 32,
      'locked': false,
      'opacity': 0.9,
    });
    await controller.setEnabled(false);
    channel.handler!('lock', {});
    expect(lockChanges, [true]);
  });

  test('原生关闭事件通知设置层关闭歌词窗', () async {
    await controller.init(enabled: true, locked: false, fontSize: 28);

    channel.handler!('closed', const {});
    await pumpEventQueue();

    expect(enabledChanges, [false]);
  });

  test('dispose 注销事件处理器、隐藏窗口并忽略迟到事件', () async {
    await controller.init(enabled: true, locked: false, fontSize: 28);
    final lateHandler = channel.handler!;
    await controller.dispose();
    lateHandler('closed', const {});

    expect(channel.handler, isNull);
    expect(channel.countOf('hide'), 1);
    expect(enabledChanges, isEmpty);
  });
}
