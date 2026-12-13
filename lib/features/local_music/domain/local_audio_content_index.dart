import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;

import 'local_music_debug_log.dart';

/// 按文件大小筛选候选，再用完整文件的 SHA-256 确认副本。标题、歌手和时长
/// 都可能相同，不能用来判断两份录音是否完全一样。
class LocalAudioContentIndex {
  LocalAudioContentIndex(this._entries) {
    for (final entry in _entries.entries) {
      final size = entry.value['size'];
      if (size is int && !entry.key.startsWith('content://')) {
        add(entry.key, size);
      }
    }
  }

  static const digestKey = 'contentSha256';
  final Map<String, Map<String, dynamic>> _entries;
  final _pathsBySize = <int, Set<String>>{};
  final _batchDigests = <String, String>{};

  void add(String path, int size) {
    if (size > 0) (_pathsBySize[size] ??= {}).add(path);
  }

  /// 只为存在同大小候选的文件补摘要。索引保留全部路径，移除某个来源后
  /// 其余副本仍可接替。未变更的文件重扫时沿用摘要。
  Future<bool> fillMissingDigests() async {
    var changed = false;
    for (final paths in _pathsBySize.values) {
      if (paths.length < 2) continue;
      for (final path in paths) {
        final entry = _entries[path];
        if (entry == null || entry[digestKey] != null) continue;
        final digest = await _readDigest(path);
        if (digest == null || !identical(entry, _entries[path])) continue;
        entry[digestKey] = digest;
        changed = true;
      }
    }
    return changed;
  }

  /// 选择器每次都可能返回新的临时路径。复制前同时检查曲库、导入目录中
  /// 尚未入库的文件和本批刚复制的文件。文件已被替换时不能沿用旧摘要。
  Future<String?> findCopy(File source, int size) async {
    final paths = _pathsBySize[size];
    if (paths == null) return null;
    final digest = await _readDigest(source.path);
    if (digest == null) return null;
    for (final path in paths) {
      final stat = await File(path).stat();
      if (stat.type != FileSystemEntityType.file || stat.size != size) continue;
      final entry = _entries[path];
      final cached =
          entry != null &&
              entry['size'] == size &&
              entry['modifiedAt'] == stat.modified.toIso8601String()
          ? entry[digestKey]?.toString()
          : null;
      final candidate =
          cached ?? _batchDigests[path] ?? await _readDigest(path);
      if (candidate == null) continue;
      _batchDigests[path] = candidate;
      if (candidate == digest) return path;
    }
    return null;
  }

  static Future<String?> _readDigest(String path) async {
    try {
      return await compute(_hashFile, path);
    } on FileSystemException catch (error) {
      // 授权失效、文件被移走等情况都不能当作命中，也不能中断其他来源。
      LocalMusicDebugLog.warning('library.content_digest.failed', error);
      return null;
    }
  }

  static Future<String> _hashFile(String path) async =>
      (await sha256.bind(File(path).openRead()).first).toString();
}
