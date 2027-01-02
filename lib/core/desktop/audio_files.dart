import 'dart:async';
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
    if (!file.isAbsolute ||
        (Platform.isWindows &&
            (RegExp(r'^[/\\]{2}').hasMatch(path) ||
                file.uri.host.isNotEmpty))) {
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
  if (home == null || home.isEmpty) return;
  final data = env['XDG_DATA_HOME'];
  final base = data != null && data.startsWith('/') ? data : '$home/.local/share';
  final file = File('$base/applications/com.koyze.app.desktop');
  try {
    final appImage = env['APPIMAGE'];
    final useAppImage = appImage != null && appImage.isNotEmpty;
    final executable = useAppImage ? appImage : Platform.resolvedExecutable;
    final icon = useAppImage
        ? 'com.koyze.app'
        : '${File(executable).parent.path}/data/app_icon.png';
    final entry = linuxLauncherEntry(executable, icon);
    if (await file.exists()) {
      final old = await file.readAsString();
      if (!old.split('\n').contains(_managedLauncher) || old == entry) return;
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(entry);
  } on Object catch (error) {
    // Read-only home directories or malformed launcher files still support MPRIS.
    debugPrint('Linux launcher install skipped: $error');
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
  final home = env['HOME'];
  if ((data == null || !data.startsWith('/')) &&
      (home == null || home.isEmpty)) {
    throw StateError('HOME is not set');
  }
  final base = data != null && data.startsWith('/')
      ? data
      : '$home/.local/share';
  final dir = await Directory('$base/applications').create(recursive: true);
  const id = 'koyze-audio.desktop';
  final appImage = env['APPIMAGE'];
  final executable = (appImage != null && appImage.isNotEmpty)
      ? appImage
      : Platform.resolvedExecutable;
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
  Future<bool>? _draining;
  bool _pulledNativePending = false;

  void listen(List<String> args) {
    _pending.addAll(args);
    audioFilesChannel.setMethodCallHandler((call) async {
      if (call.method != 'open') throw MissingPluginException();
      final raw = call.arguments;
      if (raw is List) {
        _pending.addAll(raw.whereType<String>());
      }
      if (_play != null) await _drain();
    });
  }

  Future<void> _pullNativePending() async {
    if (_pulledNativePending) return;
    _pulledNativePending = true;
    try {
      final nativePending = await audioFilesChannel.invokeListMethod<String>(
        'takePending',
      );
      if (nativePending != null && nativePending.isNotEmpty) {
        _pending.addAll(nativePending);
      }
    } on Object {
      // Platforms without buffered native cold-start files ignore this call.
    }
  }

  Future<bool> attach(Future<void> Function(List<MusicItem>) play) async {
    _play = play;
    await _pullNativePending();
    return _drain();
  }

  void detach() {
    _play = null;
  }

  Future<bool> _drain() {
    final active = _draining;
    if (active != null) return active;
    final run = _drainLoop();
    _draining = run;
    return run.whenComplete(() {
      if (identical(_draining, run)) _draining = null;
    });
  }

  Future<bool> _drainLoop() async {
    var playedAny = false;
    while (_pending.isNotEmpty && _play != null) {
      final paths = List.of(_pending);
      _pending.clear();
      final play = _play;
      if (play == null) break;
      try {
        final songs = await localAudioItems(paths);
        if (songs.isEmpty) continue;
        final currentPlay = _play;
        if (currentPlay == null) break;
        await currentPlay(songs);
        playedAny = true;
      } on Object catch (error) {
        debugPrint('Local audio open failed: $error');
      }
    }
    return playedAny;
  }
}
