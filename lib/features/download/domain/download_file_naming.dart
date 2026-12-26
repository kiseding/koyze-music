import 'dart:io';

/// 下载歌曲的文件命名规则。
enum DownloadFileNamingRule {
  /// 歌手 - 歌曲名（最通用的音乐库命名格式）
  singerDashSong('singer_song'),

  /// 歌曲名 - 歌手
  songDashSinger('song_singer'),

  /// 仅歌曲名
  songOnly('song_only'),

  /// 歌手 - 专辑 - 歌曲名（缺失专辑时自动回退为「歌手 - 歌曲名」）
  singerAlbumSong('singer_album_song');

  const DownloadFileNamingRule(this.storageKey);

  final String storageKey;

  static DownloadFileNamingRule fromStorage(String? raw) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return DownloadFileNamingRule.singerDashSong;
    }
    for (final value in values) {
      if (value.storageKey == trimmed || value.name == trimmed) {
        return value;
      }
    }
    return DownloadFileNamingRule.singerDashSong;
  }
}

final RegExp _illegalFileNameChars = RegExp(r'[\\/:*?"<>|\x00-\x1F]+');
final RegExp _multiSpaces = RegExp(r'\s+');
final RegExp _edgeDotsAndSpaces = RegExp(r'^[\s.]+|[\s.]+$');
final RegExp _windowsReservedDevice = RegExp(
  r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$',
  caseSensitive: false,
);

String _sanitizeFileSegment(String? raw) {
  if (raw == null) return '';
  final cleaned = raw
      .replaceAll(_illegalFileNameChars, ' ')
      .replaceAll(_multiSpaces, ' ')
      .replaceAll(_edgeDotsAndSpaces, '');
  return cleaned;
}

/// 按命名规则生成安全且可读的无扩展名文件名（stem）。
String formatDownloadFileStem({
  required DownloadFileNamingRule rule,
  required String songName,
  String? singer,
  String? album,
}) {
  final title = _sanitizeFileSegment(songName);
  final artist = _sanitizeFileSegment(singer);
  final albumName = _sanitizeFileSegment(album);
  final effectiveTitle = title.isEmpty ? 'track' : title;

  final parts = switch (rule) {
    DownloadFileNamingRule.singerDashSong => <String>[
      if (artist.isNotEmpty) artist,
      effectiveTitle,
    ],
    DownloadFileNamingRule.songDashSinger => <String>[
      effectiveTitle,
      if (artist.isNotEmpty) artist,
    ],
    DownloadFileNamingRule.songOnly => <String>[effectiveTitle],
    DownloadFileNamingRule.singerAlbumSong => <String>[
      if (artist.isNotEmpty) artist,
      if (albumName.isNotEmpty) albumName,
      effectiveTitle,
    ],
  };

  var stem = parts.join(' - ').replaceAll(_edgeDotsAndSpaces, '');
  if (stem.isEmpty) stem = 'track';
  if (stem.length > 120) {
    stem = stem.substring(0, 120).replaceAll(_edgeDotsAndSpaces, '');
    if (stem.isEmpty) stem = 'track';
  }
  if (_windowsReservedDevice.hasMatch(stem)) {
    stem = '${stem}_track';
  }
  return stem;
}

/// 在 [directory] 下解析不与已有文件或并发保留路径冲突的最终文件路径。
///
/// 同名文件已存在时依次顺延为 `stem (2).ext`、`stem (3).ext`……
String resolveUniqueDownloadPath({
  required String directory,
  required String stem,
  required String extension,
  Set<String> occupiedPaths = const <String>{},
}) {
  final first = '$directory/$stem$extension';
  if (!occupiedPaths.contains(first) && !File(first).existsSync()) {
    return first;
  }
  for (var suffix = 2; suffix < 10000; suffix++) {
    final candidate = '$directory/$stem ($suffix)$extension';
    if (!occupiedPaths.contains(candidate) && !File(candidate).existsSync()) {
      return candidate;
    }
  }
  return '$directory/$stem-${DateTime.now().microsecondsSinceEpoch}$extension';
}
