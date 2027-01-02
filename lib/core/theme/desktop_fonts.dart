import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../features/lyric/domain/lyric_font.dart';
import '../../features/lyric/presentation/lyric_font_provider.dart';
import '../io/bounded_input.dart';
import '../logging/app_log.dart';
import '../storage/portable_mode.dart';
import '../storage/storage_service.dart';
import 'desktop_type.dart';
import 'font_family.dart';

enum DesktopFontMode { koyze, system, custom }

class DesktopFont {
  const DesktopFont.system() : directory = null, custom = null;
  const DesktopFont.bundled(this.directory, {this.custom});

  final String? directory;
  final LyricFontFile? custom;

  DesktopFontMode get mode => custom != null
      ? DesktopFontMode.custom
      : directory != null
      ? DesktopFontMode.koyze
      : DesktopFontMode.system;

  List<String> get families => [
    if (custom != null) custom!.family,
    if (directory != null) ...[DesktopType.latin, DesktopType.chinese],
  ];
}

typedef NativeLyricFont = ({String directory, String path, String family});

final nativeLyricFontProvider = Provider<NativeLyricFont>((ref) {
  final ui = ref.watch(desktopFontProvider).valueOrNull;
  final font = ref.watch(lyricFontProvider).font ?? ui?.custom;
  return (
    directory: ui?.directory ?? '',
    path: font?.path ?? '',
    family: font?.nativeFamily ?? '',
  );
});

final desktopFontProvider =
    AsyncNotifierProvider<DesktopFontNotifier, DesktopFont>(
      DesktopFontNotifier.new,
    );

final _registered = <String>{};

Future<void> _register(String family, Uint8List bytes) async {
  if (_registered.contains(family)) return;
  await registerLyricFontFamily(family, bytes);
  _registered.add(family);
}

String _digest(Uint8List bytes) => sha256.convert(bytes).toString();

class DesktopFontNotifier extends AsyncNotifier<DesktopFont> {
  DesktopFontNotifier({this.bundleDirectory, this.customDirectory});

  static const storageKey = 'desktop_font_v1';
  final Directory? bundleDirectory;
  final Directory? customDirectory;
  Future<void> _selectQueue = Future<void>.value();

  Future<void> _pruneUnusedCustomFonts({String? keepPath}) async {
    try {
      final dir = await _customDirectory();
      if (!await dir.exists()) return;
      final keepName = keepPath == null
          ? null
          : File(keepPath).uri.pathSegments.last;
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.last;
        if (name == keepName) continue;
        try {
          await entity.delete();
        } on FileSystemException {
          // Windows may still hold a handle on a previously loaded font.
        }
      }
    } on Object {
      // Best-effort cleanup only.
    }
  }

  Future<Directory> _customDirectory() async {
    if (customDirectory != null) return customDirectory!;
    final root =
        PortableMode.root ?? (await getApplicationSupportDirectory()).path;
    return Directory('$root/desktop_fonts');
  }

  Future<String> _loadBundle() async {
    final dir =
        bundleDirectory ??
        Directory(
          '${File(Platform.resolvedExecutable).parent.path}/data/fonts',
        );
    for (final entry in const {
      DesktopType.latin: 'Inter-VF.ttf',
      DesktopType.chinese: 'SourceHanSansCN-VF.ttf',
    }.entries) {
      if (_registered.contains(entry.key)) continue;
      final bytes = await File('${dir.path}/${entry.value}').readAsBytes();
      if (nativeFontFamily(bytes) == null) {
        throw const FormatException('Invalid font');
      }
      await _register(entry.key, bytes);
    }
    return dir.path;
  }

  @override
  Future<DesktopFont> build() async {
    if (!DesktopType.supported) return const DesktopFont.system();
    try {
      final storage = await StorageService.instance;
      final saved = storage.getJson(storageKey);
      if (saved?['mode'] == 'system') {
        await _pruneUnusedCustomFonts();
        return const DesktopFont.system();
      }
      final directory = await _loadBundle();
      if (saved?['mode'] == 'custom') {
        try {
          final key = saved!['file'] as String;
          if (!RegExp(r'^[0-9a-f]{64}\.(ttf|otf)$').hasMatch(key)) {
            throw const FormatException('Invalid custom font key');
          }
          final file = File('${(await _customDirectory()).path}/$key');
          final font = await _loadCustom(
            file,
            saved['name'] as String,
            restoring: true,
          );
          await _pruneUnusedCustomFonts(keepPath: font.path);
          return DesktopFont.bundled(directory, custom: font);
        } on Object catch (e) {
          AppLog.instance.record(
            'desktop.font',
            'Custom font unavailable: $e',
            level: AppLogLevel.warning,
          );
        }
      }
      await _pruneUnusedCustomFonts();
      return DesktopFont.bundled(directory);
    } on Object catch (e) {
      AppLog.instance.record(
        'desktop.font',
        'Using system fonts: $e',
        level: AppLogLevel.warning,
      );
      return const DesktopFont.system();
    }
  }

  Future<LyricFontFile> _loadCustom(
    File file,
    String name, {
    bool restoring = false,
  }) async {
    final bytes = await readFileBytesBounded(
      file,
      maximumBytes: kLyricFontMaxBytes,
    );
    validateLyricFont(fileName: name, bytes: bytes);
    final native = nativeFontFamily(bytes);
    if (native == null) {
      throw const LyricFontException(LyricFontIssue.invalidData);
    }
    final id = await compute(_digest, bytes);
    final alias = 'KoyzeUI-$id';
    final key = '$id.${lyricFontExtensionOf(name)}';
    final dir = await _customDirectory();
    final copy = File('${dir.path}/$key');
    if (restoring && copy.path != file.path) {
      throw const FormatException('Font changed');
    }
    await _register(alias, bytes);
    if (!restoring &&
        (state.valueOrNull?.custom?.path != copy.path ||
            !await copy.exists() ||
            await copy.length() != bytes.length)) {
      await dir.create(recursive: true);
      await copy.writeAsBytes(bytes, flush: true);
    }
    return LyricFontFile(
      path: copy.path,
      family: alias,
      displayName: name,
      nativeFamily: native,
    );
  }

  Future<void> select(DesktopFontMode mode, {File? file}) {
    final op = _selectQueue.then((_) => _selectSerialized(mode, file: file));
    _selectQueue = op.then<void>((_) {}, onError: (Object _) {});
    return op;
  }

  Future<void> _selectSerialized(DesktopFontMode mode, {File? file}) async {
    if (mode == DesktopFontMode.custom && file == null) {
      throw const LyricFontException(LyricFontIssue.unavailablePath);
    }
    try {
      await future;
    } on Object {
      // Proceed even if initial restore fell back.
    }
    final storage = await StorageService.instance;
    final previous = state.valueOrNull?.custom;
    final custom = mode == DesktopFontMode.custom
        ? await _loadCustom(file!, file.uri.pathSegments.last)
        : null;
    final next = mode == DesktopFontMode.system
        ? const DesktopFont.system()
        : DesktopFont.bundled(await _loadBundle(), custom: custom);
    await storage.setJson(storageKey, {
      'mode': mode.name,
      if (custom != null) ...{
        'file': File(custom.path).uri.pathSegments.last,
        'name': custom.displayName,
      },
    });
    state = AsyncData(next);
    if (previous != null && previous.path != custom?.path) {
      try {
        await File(previous.path).delete();
      } on FileSystemException {
        // Windows may still be releasing the native lyric font; pruned on next boot.
      }
    }
  }
}
