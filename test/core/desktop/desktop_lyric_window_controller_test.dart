// Copyright 2024 Koyze Contributors
// Licensed under the Apache License, Version 2.0

import 'dart:async';
import 'dart:ui' show Color, Locale;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/desktop/desktop_lyric_visuals.dart';
import 'package:koyze/core/theme/cover_palette.dart';
import 'package:koyze/core/theme/cover_palette_provider.dart';
import 'package:koyze/features/lyric/presentation/lyric_effects.dart';
import 'package:koyze/features/settings/presentation/settings_provider.dart'
    show
        LyricWordEffect,
        coverThemedAccentProvider,
        CoverThemedAccentNotifier,
        accentColorProvider,
        AccentColorNotifier;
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
  late int settingsRequests;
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
        onSettings: () => settingsRequests++,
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
    settingsRequests = 0;
    controller = createController();
  });

  tearDown(() async {
    await controller.dispose();
  });

  test('字体选择随窗口重开恢复，重复更新不重发或改变锁定和字号', () async {
    Future<void> apply() => controller.updateFont(
      directory: '/data/fonts',
      path: '/fonts/test.otf',
      family: 'Test',
    );
    await apply();
    await controller.init(enabled: true, locked: true, fontSize: 34);
    await apply();
    expect(channel.argumentsOf('setStyle').single, {
      'fontSize': 34,
      'opacity': 0.9,
      'locked': true,
      'fontDirectory': '/data/fonts',
      'fontPath': '/fonts/test.otf',
      'fontFamily': 'Test',
    });
    await controller.setEnabled(false);
    await controller.updateFont(directory: '', path: '', family: '');
    expect(channel.countOf('setStyle'), 1);
    await controller.setEnabled(true);
    expect(channel.countOf('setStyle'), 2);
    expect((channel.argumentsOf('setStyle').last as Map)['fontPath'], '');
    await apply();
    expect((channel.argumentsOf('setStyle').last as Map)['fontFamily'], 'Test');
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

  test('应用和桌面歌词在封面色、手选色和缺图回退之间同步切换', () async {
    const manual = Color(0xff1278cc);
    const cover = Color(0xffde7f5e);
    CoverPalette? palette = const CoverPalette(
      accent: cover,
      secondary: cover,
      background: cover,
    );
    final container = ProviderContainer(
      overrides: [
        coverThemedAccentProvider.overrideWith(
          () => CoverThemedAccentNotifier(storage: () async => storage),
        ),
        accentColorProvider.overrideWith(
          () => AccentColorNotifier(storage: () async => storage),
        ),
        coverPaletteProvider.overrideWith((ref) async => palette),
      ],
    );
    addTearDown(container.dispose);
    final follow = container.read(coverThemedAccentProvider.notifier);
    await container.read(accentColorProvider.notifier).setAccentColor(manual);
    expect(container.read(desktopLyricVisualsProvider).accent, manual);
    follow.setEnabled(true);
    await container.read(coverPaletteProvider.future);
    expect(container.read(desktopLyricVisualsProvider).accent, cover);
    palette = null;
    container.invalidate(coverPaletteProvider);
    await container.read(coverPaletteProvider.future);
    expect(container.read(desktopLyricVisualsProvider).accent, manual);
  });

  test('锁定暂停时也即时更新强调色和逐字效果，重复通知不重绘', () async {
    lyrics = const Lyrics(
      raw: '',
      lines: [
        LyricLine(
          time: Duration.zero,
          text: '字',
          words: [
            LyricWord(
              time: Duration.zero,
              text: '字',
              duration: Duration(seconds: 1),
            ),
          ],
        ),
      ],
    );
    position = const Duration(milliseconds: 500);
    const initial = (
      accent: Color(0xffde7f5e),
      effect: LyricWordEffect.softSweep,
      entrance: LyricEntranceStyle.fade,
      reduced: false,
    );
    const changed = (
      accent: Color(0xff1278cc),
      effect: LyricWordEffect.waveBounce,
      entrance: LyricEntranceStyle.zoom,
      reduced: false,
    );
    await controller.updateVisuals(initial);
    await controller.init(enabled: true, locked: true, fontSize: 28);
    expect((channel.argumentsOf('update').single as Map)['accent'], 0xde7f5e);
    await controller.updateVisuals(changed);
    await controller.updateVisuals(changed);
    final frame = channel.argumentsOf('update').last as Map;
    expect(channel.countOf('update'), 2);
    expect(frame['accent'], 0x1278cc);
    expect(frame['fill'], 500);
    expect(frame['lift'], greaterThan(0));
    expect(frame['scale'], greaterThan(1000));
    expect(frame['lineScale'], 1000);
    expect(channel.countOf('setStyle'), 1);
  });

  test('五种逐字效果和四种入场在终点恢复，精简动效不抬升', () {
    for (final entrance in LyricEntranceStyle.values) {
      final frames = <String>{};
      for (final effect in LyricWordEffect.values) {
        LyricVisuals style(bool reduced) => (
          accent: const Color(0xff1278cc),
          effect: effect,
          entrance: entrance,
          reduced: reduced,
        );
        final start = lyricVisualFrame(style(false), 500, 0);
        frames.add(start.toString());
        expect(start['lineAlpha'], lessThan(1000));
        final end = lyricVisualFrame(style(false), 1000, 1);
        expect(end['lineAlpha'], 1000);
        expect(end['lineOffset'], 0);
        expect(end['lineScale'], 1000);
        expect(end['lineBlur'], 0);
        expect(end['glow'], 0);
        expect(lyricVisualFrame(style(true), 500, 1)['lift'], 0);
      }
      expect(frames.length, 5);
    }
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

  test('右键菜单随语言切换，锁定或隐藏后忽略设置事件', () async {
    await controller.updateMenuLanguage(const Locale('zh'));
    await controller.init(enabled: true, locked: false, fontSize: 28);
    Map style() => channel.argumentsOf('setStyle').last as Map;
    expect(style()['settingsLabel'], '歌词设置');
    await controller.updateMenuLanguage(const Locale('en'));
    expect(style()['settingsLabel'], 'Lyrics settings');
    expect(style()['increaseLabel'], 'Increase font size');
    expect(style()['decreaseLabel'], 'Decrease font size');
    expect(style()['lockLabel'], 'Lock desktop lyrics');
    expect(style()['closeLabel'], 'Close desktop lyrics');
    expect(channel.countOf('show'), 1);
    channel.handler!('settings', {});
    expect(settingsRequests, 1);
    await controller.updateStyle(locked: true, fontSize: 30);
    channel.handler!('settings', {});
    await controller.setEnabled(false);
    await controller.updateStyle(locked: false, fontSize: 30);
    channel.handler!('settings', {});
    expect(settingsRequests, 1);
    await controller.updateMenuLanguage(const Locale('zh'));
    await controller.setEnabled(true);
    expect(style()['settingsLabel'], '歌词设置');
    expect(style()['fontSize'], 30);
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
