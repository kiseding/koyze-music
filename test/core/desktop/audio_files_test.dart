import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/desktop/audio_files.dart';
import 'package:koyze/features/local_music/domain/local_music_scanner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late File song;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('koyze files ');
    song = await File('${dir.path}/测试 #1.FLAC').create();
  });
  tearDown(() async {
    audioFilesChannel.setMethodCallHandler(null);
    await dir.delete(recursive: true);
  });

  test('只接受存在的本地音频，保留路径和顺序', () async {
    final other = await File('${dir.path}/B.mp3').create();
    final txt = await File('${dir.path}/other.txt').create();
    final items = await localAudioItems([
      'https://example.org/audio.mp3',
      'a.mp3',
      txt.path,
      '${dir.path}/missing.wav',
      song.path,
      other.path,
      song.path,
    ]);
    expect(items.map((s) => s.name), ['测试 #1', 'B']);
    expect(items.first.url, song.uri.toString());
    expect(items.first.source, 'local');
  });
  test('冷启动文件优先，运行中接收新文件', () async {
    final queue = <String>[];
    final inbox = AudioFileInbox()..listen([song.path]);
    expect(
      await inbox.attach((songs) async {
        queue.add(songs.first.name);
      }),
      isTrue,
    );
    final other = await File('${dir.path}/B.mp3').create();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          audioFilesChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('open', [other.path]),
          ),
          (_) {},
        );
    expect(queue, ['测试 #1', 'B']);
  });
  test('无有效启动文件时允许恢复原队列', () async {
    final inbox = AudioFileInbox()..listen(['--flag']);
    expect(
      await inbox.attach((_) async {
        fail('unexpected playback');
      }),
      isFalse,
    );
  });
  test('Linux 启动器提供三个独立 MPRIS 操作，正确引用程序路径', () {
    final entry = linuxLauncherEntry('/opt/100% Music/koyze', '/opt/icon.png');
    expect(entry, contains('StartupWMClass=com.koyze.app'));
    expect(entry, contains('Actions=Previous;PlayPause;Next;'));
    for (final action in ['Previous', 'PlayPause', 'Next']) {
      expect(entry, contains('[Desktop Action $action]'));
      expect(entry, contains('Exec="/opt/100%% Music/koyze" --media-action $action'));
    }
    expect(() => linuxLauncherEntry('/opt/Koyze', 'icon\nExec=other'), throwsArgumentError);
  });

  test('Linux 入口引用可执行文件并接受多选，格式与扫描器一致', () {
    expect(audioMimeTypes.keys.toSet(), kLocalAudioExtensions);
    final entry = audioDesktopEntry('/opt/My 100% Player/koyze');
    expect(entry, contains('Exec="/opt/My 100%% Player/koyze" %F'));
    expect(entry, contains('audio/flac;'));
    expect(
      () => audioDesktopEntry('/tmp/foo\nExec=other'),
      throwsArgumentError,
    );
  });
}
