import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../core/logging/app_log.dart';
import '../../lyric/domain/lyric.dart';
import '../../player/domain/music_item.dart';
import '../../search/domain/artist_albums.dart';
import 'download_tag_writer.dart';

const maxDownloadCoverBytes = 8 * 1024 * 1024;

/// 只携带歌曲标签，不能把平台原始响应或临时播放地址写入文件/任务索引。
Map<String, String> downloadTagFields(MusicItem song) {
  final meta = song.meta ?? const {};
  final album = switch (meta['album'] ?? meta['al']) {
    Map data => data,
    _ => const {},
  };
  final fields = <String, String>{};
  String? text(Object? value) {
    if (value is Map) value = value['name'];
    if (value is List) {
      value = value
          .map((e) => e is Map ? e['name'] : e)
          .whereType<String>()
          .join(' / ');
    }
    if (value is! String && value is! num) return null;
    final s = value.toString().replaceAll('\x00', '').trim();
    if (s.isEmpty || s.length > 1024 || s.contains('://') || s == 'null') {
      return null;
    }
    return s;
  }

  const keys = {
    'ALBUMARTIST': [
      'albumArtist',
      'albumArtists',
      'album_artist',
      'albumartist',
    ],
    'GENRE': ['genre', 'genres', 'styleName'],
    'COMPOSER': ['composer', 'composers'],
    'LYRICIST': ['lyricist', 'lyricists', 'textWriter'],
    'ARRANGER': ['arranger'],
    'COPYRIGHT': ['copyrightText', 'copyright'],
    'LABEL': ['label', 'publisher', 'company'],
    'LANGUAGE': ['language', 'lang'],
    'TRACKNUMBER': ['trackNumber', 'trackNo', 'track', 'no', 'index_album'],
    'TRACKTOTAL': ['trackTotal', 'totalTracks'],
    'DISCNUMBER': ['discNumber', 'discNo', 'disc', 'cd', 'index_cd'],
    'DISCTOTAL': ['discTotal', 'totalDiscs'],
    'BPM': ['bpm', 'tempo'],
    'ISRC': ['isrc', 'ISRC'],
  };
  for (final entry in keys.entries) {
    // 嵌套专辑只提供专辑级字段，不能把专辑的序号、版权 ID 等当成歌曲标签。
    final candidates = [
      for (final key in entry.value) meta[key],
      if (entry.key == 'ALBUMARTIST') ...[album['artists'], album['artist']],
      if (entry.key == 'TRACKTOTAL') album['size'],
      if (const {
        'GENRE',
        'LABEL',
        'TRACKTOTAL',
        'DISCTOTAL',
        'LANGUAGE',
      }.contains(entry.key))
        for (final key in entry.value) album[key],
    ];
    for (final candidate in candidates) {
      final value = text(candidate);
      if (value == null) continue;
      if (entry.key.startsWith('TRACK') ||
          entry.key.startsWith('DISC') ||
          entry.key == 'BPM') {
        final pieces = value.split('/');
        final n = int.tryParse(pieces.first);
        if (n == null || n <= 0 || n > 65535) continue;
        fields[entry.key] = '$n';
        final total = pieces.length == 2 ? int.tryParse(pieces.last) : null;
        if (total != null &&
            total >= n &&
            total <= 65535 &&
            entry.key.endsWith('NUMBER')) {
          fields[entry.key.replaceFirst('NUMBER', 'TOTAL')] = '$total';
        }
      } else {
        if (entry.key == 'COPYRIGHT' && num.tryParse(value) != null) continue;
        fields[entry.key] = value;
      }
      break;
    }
  }
  const dateKeys = [
    'albumReleaseDate',
    'releaseDate',
    'publishTime',
    'publishDate',
    'time_public',
    'year',
  ];
  for (final candidate in [
    for (final key in dateKeys) meta[key],
    for (final key in dateKeys) album[key],
  ]) {
    final value = text(candidate);
    if (value == null || value.length > 32) continue;
    if (num.tryParse(value) != null && !RegExp(r'^\d{4,13}$').hasMatch(value)) {
      continue;
    }
    final date = parseAlbumTime(
      value.length == 8 && int.tryParse(value) != null
          ? '${value.substring(0, 4)}-${value.substring(4, 6)}-${value.substring(6)}'
          : value,
    );
    if (date == null || date.year < 1000 || date.year > 2100) continue;
    fields['DATE'] = value.length == 4
        ? value
        : date.toIso8601String().split('T').first;
    break;
  }
  return fields;
}

String _time(Duration time) {
  final ms = time.isNegative ? 0 : time.inMilliseconds;
  String pad(int n, int width) => n.toString().padLeft(width, '0');
  return '${pad(ms ~/ 60000, 2)}:${pad(ms ~/ 1000 % 60, 2)}.${pad(ms % 1000, 3)}';
}

/// 从原始歌词生成增强 LRC。写入真实字级时间，不把界面的估算值或偏移固化。
String _lyricText(Lyrics lyrics) {
  if (!lyrics.lines.any((l) => l.hasWordTiming || l.translation != null) &&
      lyrics.raw.trim().isNotEmpty) {
    return lyrics.raw.trim();
  }
  final buffer = StringBuffer();
  for (final line in lyrics.lines) {
    final stamp = '[${_time(line.time)}]';
    buffer.write(stamp);
    if (line.hasWordTiming) {
      for (final word in line.words!) {
        final duration = word.duration?.inMilliseconds;
        buffer.write(
          '<${_time(word.time)}${duration == null ? '' : ',$duration'}>${word.text}',
        );
      }
    } else {
      buffer.write(line.text);
    }
    buffer.writeln();
    if (line.translation?.trim().isNotEmpty == true) {
      buffer.writeln('$stamp${line.translation}');
    }
  }
  return buffer.toString().trim();
}

class DownloadMetadataWriter {
  const DownloadMetadataWriter({this.loadCover, this.loadLyrics});
  final Future<Uint8List?> Function(MusicItem)? loadCover;
  final Future<Lyrics> Function(MusicItem)? loadLyrics;

  Future<Uint8List?> _cover(MusicItem song, String extension) async {
    final bytes = await loadCover?.call(song);
    if (bytes == null || bytes.length > maxDownloadCoverBytes) return null;
    // M4A 的 covr 使用 JPEG 或 PNG；遇到 WebP / GIF 取首帧，避免漏掉封面。
    if (extension != '.m4a' || isMp4Cover(bytes)) return bytes;
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 1200,
      allowUpscaling: false,
    );
    try {
      final image = (await codec.getNextFrame()).image;
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        return png == null ? null : Uint8List.sublistView(png);
      } finally {
        image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  Future<T?> _optional<T>(Future<T?> Function() load) async {
    try {
      // 歌词服务会并发比较各平台的结果，内部单源预算为 18 秒。
      return await load().timeout(const Duration(seconds: 20));
    } catch (_) {
      return null;
    }
  }

  Future<void> embed(
    File part,
    String extension,
    MusicItem song,
    Map<String, String> fields, {
    required CancelToken cancelToken,
    required int maxBytes,
  }) async {
    Directory? scratch;
    try {
      if (cancelToken.isCancelled || !downloadTagFormats.contains(extension)) {
        return;
      }
      final cover = _optional<Uint8List>(() => _cover(song, extension));
      final lyrics = _optional<Lyrics>(() async => loadLyrics?.call(song));
      await Future.any([
        Future.wait<Object?>([cover, lyrics]),
        cancelToken.whenCancel,
      ]);
      if (cancelToken.isCancelled) return;
      final art = await cover;
      final original = await lyrics;
      final local = song.meta?['localLyrics'];
      final text =
          original == null || (original.raw.isEmpty && original.isEmpty)
          ? (local is String ? local : '')
          : _lyricText(original);
      final tags = {
        ...fields,
        'TITLE': song.name.trim(),
        if (song.singer != '未知歌手') 'ARTIST': song.singer.trim(),
        'ALBUM': song.album.trim(),
        if (text.length <= 512 * 1024 && !text.trimLeft().startsWith('<html'))
          'LYRICS': text,
      }..removeWhere((_, value) => value.isEmpty || value.contains('\x00'));
      // 作词/作曲等署名往往只在歌词头中，播放器解析时会过滤这些行。
      final credits = RegExp(
        r'^(?:\[[^\]\n]+\])*\s*(作曲|作词|编曲|词|曲)\s*[:：]\s*([^\r\n]{1,160})$',
        multiLine: true,
      );
      final raw = original?.raw ?? text;
      for (final match in credits.allMatches(
        raw.substring(0, raw.length.clamp(0, 8192)),
      )) {
        final key = switch (match[1]) {
          '作词' || '词' => 'LYRICIST',
          '编曲' => 'ARRANGER',
          _ => 'COMPOSER',
        };
        final value = match[2]!.trim();
        if (value.isNotEmpty &&
            !value.contains('://') &&
            !value.contains('\x00')) {
          tags.putIfAbsent(key, () => value);
        }
      }
      scratch = await part.parent.createTemp('.koyze-tags-');
      final target = File('${scratch.path}/tagged$extension');
      final written = await compute(writeDownloadTags, (
        source: part.path,
        target: target.path,
        extension: extension,
        fields: tags,
        cover: art != null && art.length <= maxDownloadCoverBytes ? art : null,
      ));
      if (!written ||
          cancelToken.isCancelled ||
          await target.length() > maxBytes) {
        return;
      }
      if (!cancelToken.isCancelled) await target.rename(part.path);
    } catch (error) {
      AppLog.instance.record(
        'download.tags',
        '保留原音频：${error.runtimeType}',
        level: AppLogLevel.warning,
      );
    } finally {
      try {
        await scratch?.delete(recursive: true);
      } on FileSystemException {
        AppLog.instance.record(
          'download.tags',
          '临时标签目录清理失败',
          level: AppLogLevel.warning,
        );
      }
    }
  }
}
