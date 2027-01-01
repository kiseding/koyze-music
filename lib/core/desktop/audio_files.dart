import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../features/local_music/domain/local_music_scanner.dart';
import '../../features/player/domain/music_item.dart';

const audioFilesChannel = MethodChannel('koyze/audio_files');

const audioMimeTypes = {
  'mp3': 'audio/mpeg',
  'flac': 'audio/flac',
  'm4a': 'audio/mp4',
  'aac': 'audio/aac',
  'wav': 'audio/x-wav',
  'ogg': 'audio/ogg',
  'opus': 'audio/x-opus+ogg',
  'wma': 'audio/x-ms-wma',
  'ape': 'audio/x-ape',
  'aiff': 'audio/x-aiff',
  'alac': 'audio/x-alac',
};

Future<List<MusicItem>> localAudioItems(Iterable<String> paths) async {
  final items = <MusicItem>[];
  for (final path in paths.toSet()) {
    if (path.isEmpty || path.contains('\x00')) continue;
    final file = File(path);
    if (!file.isAbsolute || (Platform.isWindows && path.startsWith(r'\\'))) {
      continue;
    }
    final name = file.uri.pathSegments.last;
    final dot = name.lastIndexOf('.');
    if (dot <= 0 ||
        !kLocalAudioExtensions.contains(
          name.substring(dot + 1).toLowerCase(),
        )) {
      continue;
    }
    if (!await file.exists()) continue;
    items.add(
      MusicItem(
        id: 'local:${sha1.convert(utf8.encode(path))}',
        name: titleFromFileName(name),
        singer: '',
        album: '',
        source: 'local',
        platform: 'local',
        url: file.uri.toString(),
        isPlayable: true,
      ),
    );
  }
  return items;
}

String _desktopCommand(String executable) {
  if (executable.contains(RegExp(r'[\r\n]'))) {
    throw ArgumentError.value(executable);
  }
  final escaped = executable
      .replaceAll('%', '%%')
      .replaceAllMapped(RegExp(r'[\\"$`]'), (m) => '\\${m[0]}')
      .replaceAll('\\', r'\\');
  return '"$escaped"';
}

String audioDesktopEntry(String executable) {
  return '''[Desktop Entry]
Type=Application
Name=Koyze
NoDisplay=true
Terminal=false
Exec=${_desktopCommand(executable)} %F
MimeType=${audioMimeTypes.values.join(';')};
''';
}

const _managedLauncher = 'X-Koyze-Generated=true';

String linuxLauncherEntry(String executable, String icon) {
  final command = _desktopCommand(executable);
  if (icon.contains(RegExp(r'[\r\n]'))) throw ArgumentError.value(icon);
  final entry = StringBuffer('''[Desktop Entry]
Type=Application
Name=Koyze
$_managedLauncher
Icon=${icon.replaceAll('\\', r'\\')}
StartupWMClass=com.koyze.app
Categories=AudioVideo;Audio;Player;
Exec=$command %F
Actions=Previous;PlayPause;Next;
''');
  for (final (action, label, zh, symbol) in const [
    ('Previous', 'Previous', '上一首', 'media-skip-backward'),
    ('PlayPause', 'Play / Pause', '播放 / 暂停', 'media-playback-start'),
    ('Next', 'Next', '下一首', 'media-skip-forward'),
  ]) {
    entry.write('''
[Desktop Action $action]
Name=$label
Name[zh]=$zh
Icon=$symbol
Exec=$command --media-action $action
''');
  }
  return entry.toString();
}

/// The portable Linux archive has no installer. Leave user-owned launchers alone.
Future<void> ensureLinuxLauncher() async {
  if (!Platform.isLinux) return;
  final env = Platform.environment;
  final home = env['HOME'];
  if (home == null) return;
  final data = env['XDG_DATA_HOME'];
  final base = data != null && data.startsWith('/') ? data : '$home/.local/share';
  final file = File('$base/applications/com.koyze.app.desktop');
  try {
    final executable = env['APPIMAGE'] ?? Platform.resolvedExecutable;
    final icon = env.containsKey('APPIMAGE')
        ? 'com.koyze.app'
        : '${File(executable).parent.path}/data/app_icon.png';
    final entry = linuxLauncherEntry(executable, icon);
    if (await file.exists()) {
      final old = await file.readAsString();
      if (!old.split('\n').contains(_managedLauncher) || old == entry) return;
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(entry);
  } on FileSystemException {
    // Read-only home directories still support MPRIS.
  }
}

Future<void> associateAudio([String? extension]) async {
  if (Platform.isWindows) {
    await audioFilesChannel.invokeMethod<void>(
      'register',
      kLocalAudioExtensions.toList(),
    );
    return;
  }
  final mime = audioMimeTypes[extension];
  if (mime == null) throw ArgumentError.value(extension);
  if (Platform.isMacOS) {
    await audioFilesChannel.invokeMethod<void>('associate', extension);
    return;
  }
  if (!Platform.isLinux) throw UnsupportedError('desktop only');
  final env = Platform.environment;
  final data = env['XDG_DATA_HOME'];
  final base = data != null && data.startsWith('/')
      ? data
      : '${env['HOME']!}/.local/share';
  final dir = await Directory('$base/applications').create(recursive: true);
  const id = 'koyze-audio.desktop';
  final executable = env['APPIMAGE'] ?? Platform.resolvedExecutable;
  await File('${dir.path}/$id').writeAsString(audioDesktopEntry(executable));
  final result = await Process.run('xdg-mime', ['default', id, mime]);
  final check = await Process.run('xdg-mime', ['query', 'default', mime]);
  if (result.exitCode != 0 || check.stdout.toString().trim() != id) {
    throw StateError('xdg-mime: $mime');
  }
}

class AudioFileInbox {
  final _pending = <String>[];
  Future<void> Function(List<MusicItem>)? _play;

  void listen(List<String> args) {
    _pending.addAll(args);
    audioFilesChannel.setMethodCallHandler((call) async {
      if (call.method != 'open') throw MissingPluginException();
      _pending.addAll((call.arguments as List).cast<String>());
      if (_play != null) await _drain();
    });
  }

  Future<bool> attach(Future<void> Function(List<MusicItem>) play) async {
    _play = play;
    return _drain();
  }

  Future<bool> _drain() async {
    if (_pending.isEmpty) return false;
    final paths = List.of(_pending);
    _pending.clear();
    try {
      final songs = await localAudioItems(paths);
      if (songs.isEmpty) return false;
      await _play!(songs);
      return true;
    } on Object catch (error) {
      debugPrint('Local audio open failed: $error');
      return false;
    }
  }
}
