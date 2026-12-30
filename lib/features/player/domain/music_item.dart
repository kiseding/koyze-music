import '../../../core/network/outbound_url.dart';
import '../../nas/domain/nas_url.dart';
import '../../subsonic/domain/subsonic_url.dart';

class MusicItem {
  final String id;
  final String name;
  final String singer;
  final String album;
  final Duration duration;
  final String source; // 脚本 ID
  final String platform;
  final String? albumId;
  final String? artwork;
  final String? url;
  final String? lyricsUrl;
  final bool isPlayable;
  final String? songmid;
  final String? hash;
  final Map<String, dynamic>? meta; // 保存原始元数据，供自定义脚本使用
  final String? playlistItemId;

  MusicItem({
    required this.id,
    required this.name,
    required this.singer,
    this.album = '',
    this.duration = Duration.zero,
    required this.source,
    String? platform,
    this.albumId,
    String? artwork,
    this.url,
    this.lyricsUrl,
    this.isPlayable = true,
    this.songmid,
    this.hash,
    this.meta,
    this.playlistItemId,
  }) : platform = platform ?? source,
       artwork = _normalizeArtwork(source, platform ?? source, artwork);

  /// Stable identity for collection membership and playback queues.
  /// 有效时长：优先取 [duration]，若为 0 则尝试从 [meta]（如云同步留存的
  /// `interval` / `duration` / `dt`）自动兜底解析。
  Duration get effectiveDuration {
    if (duration > Duration.zero) return duration;
    return parseDurationFromMeta(meta);
  }

  String get identityKey =>
      musicIdentityKey(id: id, source: source, platform: platform);

  String get _canonicalSongId {
    final mid = songmid?.trim() ?? '';
    return mid.isNotEmpty ? mid : id;
  }

  /// True when [token] refers to this song as a favorite/playlist member.
  /// Accepts the canonical identity, a unique raw id, or a playlist item id.
  bool matchesCollectionId(
    String token, {
    int Function(String id)? rawIdCount,
  }) {
    if (token.isEmpty) return false;
    if (token == identityKey || token == playlistItemId) return true;
    if (token != id && token != _canonicalSongId) return false;
    return rawIdCount == null || rawIdCount(token) == 1;
  }

  /// Same catalog track, even if source/platform metadata drifted.
  bool isSameCatalogTrack(MusicItem other) {
    if (identityKey == other.identityKey) return true;
    if (playlistItemId != null && playlistItemId == other.playlistItemId) {
      return true;
    }
    final left = _canonicalSongId;
    final right = other._canonicalSongId;
    if (left.isEmpty || right.isEmpty || left != right) return false;
    final sameSource =
        source.trim().toLowerCase() == other.source.trim().toLowerCase();
    final samePlatform =
        platform.trim().toLowerCase() == other.platform.trim().toLowerCase();
    return sameSource || samePlatform;
  }

  MusicItem copyWith({
    String? id,
    String? name,
    String? singer,
    String? album,
    String? albumId,
    Duration? duration,
    String? source,
    String? platform,
    String? artwork,
    String? url,
    String? lyricsUrl,
    bool? isPlayable,
    String? songmid,
    String? hash,
    Map<String, dynamic>? meta,
    String? playlistItemId,
  }) {
    return MusicItem(
      id: id ?? this.id,
      name: name ?? this.name,
      singer: singer ?? this.singer,
      album: album ?? this.album,
      albumId: albumId ?? this.albumId,
      duration: duration ?? this.duration,
      source: source ?? this.source,
      platform: platform ?? this.platform,
      artwork: artwork ?? this.artwork,
      url: url ?? this.url,
      lyricsUrl: lyricsUrl ?? this.lyricsUrl,
      isPlayable: isPlayable ?? this.isPlayable,
      songmid: songmid ?? this.songmid,
      hash: hash ?? this.hash,
      meta: meta ?? this.meta,
      playlistItemId: playlistItemId ?? this.playlistItemId,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MusicItem && other.identityKey == identityKey;
  }

  @override
  int get hashCode => identityKey.hashCode;

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'singer': singer,
      'album': album,
      if (albumId != null) 'albumId': albumId,
      'duration': duration.inSeconds,
      'source': source,
      'platform': platform,
      'artwork': artwork,
      'url': url,
      'lyricsUrl': lyricsUrl,
      'isPlayable': isPlayable,
      'songmid': songmid,
      'hash': hash,
      'meta': meta,
      'playlistItemId': playlistItemId,
    };
  }

  factory MusicItem.fromJson(Map<String, dynamic> json) {
    final source = json['source']?.toString() ?? '';
    final platform = json['platform']?.toString() ?? source;
    final meta = json['meta'] != null
        ? Map<String, dynamic>.from(json['meta'])
        : null;
    final directDuration = parseFlexibleDuration(json['duration']);
    final resolvedDuration = directDuration > Duration.zero
        ? directDuration
        : parseFlexibleDuration(json['interval']) > Duration.zero
        ? parseFlexibleDuration(json['interval'])
        : parseDurationFromMeta(meta);
    return MusicItem(
      id: json['id'] ?? '',
      name: json['name'] ?? '',
      singer: json['singer'] ?? '',
      album: json['album'] ?? '',
      albumId: json['albumId']?.toString(),
      duration: resolvedDuration,
      source: source,
      platform: platform,
      artwork: json['artwork']?.toString(),
      url: json['url'],
      lyricsUrl: json['lyricsUrl'],
      isPlayable: json['isPlayable'] ?? true,
      songmid: json['songmid'],
      hash: json['hash'],
      meta: meta,
      playlistItemId: json['playlistItemId']?.toString(),
    );
  }

  static String? _normalizeArtwork(
    String source,
    String platform,
    String? artwork,
  ) {
    if (artwork == null) return null;
    if (isSubsonicMusic(source, platform) || isNasMusic(source, platform)) {
      return normalizeMediaUrl(artwork);
    }
    return normalizeOutboundUrl(artwork);
  }
}

String musicIdentityKey({
  required String id,
  required String source,
  required String platform,
}) {
  String part(String value) => Uri.encodeComponent(value.trim().toLowerCase());
  return '${part(source)}:${part(platform)}:${Uri.encodeComponent(id)}';
}

/// 容错解析各种来源的歌曲时长：支持 `Duration`、秒数 `int`/`num`、纯数字串（如
/// `'245'`）以及 `mm:ss` / `hh:mm:ss`（如 `'03:45'`）。毫秒字段请设
/// [milliseconds] 为 true。
Duration parseFlexibleDuration(Object? raw, {bool milliseconds = false}) {
  if (raw == null) return Duration.zero;
  if (raw is Duration) return raw > Duration.zero ? raw : Duration.zero;
  if (raw is num) {
    if (!raw.isFinite || raw <= 0) return Duration.zero;
    return milliseconds
        ? Duration(milliseconds: raw.round())
        : Duration(seconds: raw.round());
  }
  final text = raw.toString().trim();
  if (text.isEmpty) return Duration.zero;
  if (text.contains(':')) {
    final parts = text.split(':');
    if (parts.length == 2 || parts.length == 3) {
      final nums = [for (final p in parts) int.tryParse(p.trim())];
      if (nums.every((n) => n != null && n >= 0)) {
        final seconds = parts.length == 2
            ? nums[0]! * 60 + nums[1]!
            : nums[0]! * 3600 + nums[1]! * 60 + nums[2]!;
        return seconds > 0 ? Duration(seconds: seconds) : Duration.zero;
      }
    }
    return Duration.zero;
  }
  final parsed = num.tryParse(text);
  if (parsed == null || !parsed.isFinite || parsed <= 0) return Duration.zero;
  return milliseconds
      ? Duration(milliseconds: parsed.round())
      : Duration(seconds: parsed.round());
}

/// 从 `MusicItem.meta` 中尝试提取时长（兼容云同步 `interval`、`duration` 与毫秒 `dt`）。
Duration parseDurationFromMeta(Map<String, dynamic>? meta) {
  if (meta == null || meta.isEmpty) return Duration.zero;
  for (final key in const ['duration', 'interval']) {
    final d = parseFlexibleDuration(meta[key]);
    if (d > Duration.zero) return d;
  }
  for (final key in const ['durationMs', 'dt']) {
    final d = parseFlexibleDuration(meta[key], milliseconds: true);
    if (d > Duration.zero) return d;
  }
  return Duration.zero;
}
