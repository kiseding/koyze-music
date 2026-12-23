import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import '../../features/lyric/domain/lyric.dart';
import '../../features/lyric/data/lyric_parser.dart';
import '../../features/player/domain/music_item.dart';
import '../../features/custom_source/domain/custom_source_service.dart';
import '../../features/source_check/domain/source_check_policy.dart';
import '../../features/nas/domain/nas_kind.dart';
import '../../features/nas/domain/nas_service.dart';
import '../../features/nas/domain/nas_url.dart';
import '../../features/subsonic/domain/subsonic_service.dart';
import '../../features/subsonic/domain/subsonic_url.dart';
import '../music_source/platform/platform_manager.dart';
import 'play_url_result.dart';
import 'outbound_url.dart';

typedef QualityResolver =
    Future<PlayUrlResult?> Function(
      MusicItem music,
      String quality,
      CancelToken? cancelToken,
    );
typedef CustomSourceQualityResolver =
    Future<PlayUrlResult?> Function(
      String sourceId,
      MusicItem music,
      String quality,
      CancelToken? cancelToken,
    );

class MusicSourceService {
  /// 可跨平台换源的候选：运行时从已注册平台里取，不预设任何具体平台。
  List<String> get fallbackPlatforms => _platforms.allIds;
  static const _customFailureCooldown = Duration(seconds: 5);
  final Duration lyricSourceTimeout;

  final CustomSourceService _customSourceService;

  /// 音源检测结论，用来决定选源顺序；为空时按脚本启用顺序尝试。
  final SourceCheckPolicy? sourceCheckPolicy;
  final PlatformManager _platforms;
  final bool Function()? _hasEnabledCustomSources;
  final List<String> Function()? _enabledCustomSourceIds;
  final QualityResolver? _customQualityResolver;
  final CustomSourceQualityResolver? _customSourceQualityResolver;
  final SubsonicService? _subsonicService;
  final Map<NasKind, NasService> _nasServices;
  final Duration playUrlResolutionTimeout;
  final Duration sourceAttemptTimeout;
  final Map<String, Future<({String url, String? type})?>> _customUrlRequests =
      {};
  final Map<String, DateTime> _customFailureUntil = {};
  StreamSubscription<int>? _customSourceRevisionSub;

  MusicSourceService(
    this._customSourceService, {
    this.sourceCheckPolicy,
    this._hasEnabledCustomSources,
    this._enabledCustomSourceIds,
    this._customQualityResolver,
    this._customSourceQualityResolver,
    PlatformManager? platformManager,
    this._subsonicService,
    Map<NasKind, NasService>? nasServices,
    this.playUrlResolutionTimeout = const Duration(seconds: 30),
    this.sourceAttemptTimeout = const Duration(seconds: 8),
    this.lyricSourceTimeout = const Duration(seconds: 18),
  }) : _platforms = platformManager ?? PlatformManager(),
       _nasServices = nasServices ?? const {} {
    // 增删、切换或更新自定义音源时立即清掉失败冷却与在途去重记录，
    // 避免用户刚换好音源重试播放仍被旧源的 5 秒冷却或陈旧请求拦住。
    _customSourceRevisionSub = _customSourceService.revisionStream.listen((_) {
      clearTransientState();
    });
  }

  void clearTransientState() {
    _customFailureUntil.clear();
    _customUrlRequests.clear();
  }

  PlatformManager get platformManager => _platforms;

  /// 是否有用户启用的音源。
  ///
  /// 本项目不内置任何音频地址解析，这里为 false 时所有在线歌曲都无法播放。
  bool get hasEnabledCustomSource =>
      _hasEnabledCustomSources?.call() ??
      _customSourceService.enabledSources.isNotEmpty;

  /// 从高到低的音质降级链。优先 preferred，再依次更低档。
  static const qualityRank = [
    'hires',
    'flac24bit',
    'flac',
    '320k',
    '192k',
    '128k',
  ];

  static const _fallbackQualityRank = [
    'hires',
    'flac24bit',
    'flac',
    '320k',
    '128k',
  ];

  static List<String> qualityChain(String preferred) {
    final p = preferred.isEmpty ? '320k' : preferred;
    if (p == '192k') return ['192k', '128k'];
    final start = _fallbackQualityRank.indexOf(p);
    if (start < 0) {
      return [p, ..._fallbackQualityRank.where((q) => q != p)];
    }
    return _fallbackQualityRank.sublist(start);
  }

  static int qualityRankIndex(String q) {
    final i = qualityRank.indexOf(q);
    return i < 0 ? qualityRank.length : i;
  }

  static List<String> uniqueQualityCandidates(
    String preferred, {
    required String? Function(String quality) attemptKey,
    List<String>? candidates,
  }) {
    final seen = <String>{};
    return (candidates ?? qualityChain(preferred)).where((quality) {
      final key = attemptKey(quality);
      return key != null && seen.add(key);
    }).toList();
  }

  /// actual 是否明显低于 requested（用于拒绝“假成功”低码率 URL）
  static bool isQualityBelow(String actual, String requested) {
    return qualityRankIndex(actual) > qualityRankIndex(requested);
  }

  /// 专辑曲目：直接走内置平台的专辑接口。
  ///
  /// 自定义源没有专辑接口（只有搜索/取址），所以这里不通自定义源；
  /// 平台不支持或请求失败时返回空列表，由调用方回退。
  Future<List<MusicItem>> getAlbumSongs(
    String albumId, {
    String? sourceId,
    int limit = 300,
  }) async {
    final id = albumId.trim();
    if (id.isEmpty) return const [];
    final platformId = (sourceId ?? '').trim();
    if (platformId.isEmpty || platformId == 'all') return const [];
    try {
      return await _platforms
          .getAlbumSongs(platformId, id, limit: limit)
          .timeout(const Duration(seconds: 15));
    } catch (_) {
      return const [];
    }
  }

  Future<List<MusicItem>> search(
    String keyword, {
    String? customSourceId,
    int page = 1,
    int limit = 20,
    String type = 'music',
  }) async {
    final requested = customSourceId?.trim() ?? '';
    return _searchPlatforms(
      requested.isEmpty || requested == 'all' ? _platforms.allIds : [requested],
      keyword,
      page: page,
      limit: limit,
      songLists: type == 'songlist',
    );
  }

  Future<List<MusicItem>> _searchPlatforms(
    List<String> platforms,
    String keyword, {
    required int page,
    required int limit,
    required bool songLists,
  }) async {
    Future<List<MusicItem>> searchOne(String id) => songLists
        ? _platforms.searchSongLists(id, keyword, page: page, limit: limit)
        : _platforms.search(id, keyword, page: page, limit: limit);

    if (platforms.length == 1) return searchOne(platforms.single);
    final results = await Future.wait(
      platforms.map(
        (id) => searchOne(
          id,
        ).timeout(const Duration(seconds: 10)).catchError((_) => <MusicItem>[]),
      ),
    );

    final List<MusicItem> combined = [];
    int maxLen = results
        .map((r) => r.length)
        .fold(0, (max, len) => len > max ? len : max);
    for (int i = 0; i < maxLen; i++) {
      for (var list in results) {
        if (i < list.length) {
          combined.add(list[i]);
        }
      }
    }
    return combined;
  }

  String resolvePlatform(MusicItem music) {
    var platform = music.platform;
    if (!_isScriptPlatform(platform)) {
      final metaSrc = music.meta?['source']?.toString();
      if (_isScriptPlatform(metaSrc)) {
        platform = metaSrc!;
      } else if (_isScriptPlatform(music.source)) {
        platform = music.source;
      } else {
        platform = '';
      }
    }
    return platform;
  }

  /// 能否把 id 交给音源脚本解析。
  ///
  /// 不认识任何具体平台名：只要这个 id 当前注册在平台管理器里（注册表的
  /// 唯一来源就是用户导入的配置），或是本地歌曲，就把 id 交给脚本决定。
  bool _isScriptPlatform(String? platform) =>
      platform == 'local' ||
      (platform != null && _platforms.contains(platform));

  Future<String?> getPlayUrl(MusicItem music, {String quality = '320k'}) async {
    final result = await resolvePlayableUrl(music, preferredQuality: quality);
    return result?.url;
  }

  Future<PlayUrlResult?> getPlayUrlDetailed(
    MusicItem music, {
    String quality = '320k',
  }) {
    return resolvePlayableUrl(music, preferredQuality: quality);
  }

  Future<PlayUrlResult?> resolvePlayableUrl(
    MusicItem music, {
    required String preferredQuality,
    CancelToken? cancelToken,
    bool allowCrossPlatformFallback = true,
    bool allowSamePlatformRefresh = true,
    bool allowQualityFallback = true,
  }) {
    final resolutionToken = cancelToken ?? CancelToken();
    return _resolvePlayableUrl(
      music,
      preferredQuality: preferredQuality,
      cancelToken: resolutionToken,
      allowCrossPlatformFallback: allowCrossPlatformFallback,
      allowSamePlatformRefresh: allowSamePlatformRefresh,
      allowQualityFallback: allowQualityFallback,
    ).timeout(
      playUrlResolutionTimeout,
      onTimeout: () {
        if (!resolutionToken.isCancelled) {
          resolutionToken.cancel('Playback URL resolution timed out');
        }
        debugPrint('[getPlayUrl] 解析超时: $playUrlResolutionTimeout');
        return null;
      },
    );
  }

  Future<PlayUrlResult?> _resolvePlayableUrl(
    MusicItem music, {
    required String preferredQuality,
    required CancelToken cancelToken,
    required bool allowCrossPlatformFallback,
    required bool allowSamePlatformRefresh,
    required bool allowQualityFallback,
  }) async {
    await for (final candidate in playbackCandidates(
      music,
      preferredQuality: preferredQuality,
      cancelToken: cancelToken,
      allowQualityFallback: allowQualityFallback,
      allowSamePlatformRefresh: allowSamePlatformRefresh,
    )) {
      return candidate;
    }
    if (!allowCrossPlatformFallback ||
        !_platforms.contains(resolvePlatform(music)) ||
        !_hasCustomResolver) {
      return null;
    }
    return _resolveCrossPlatformFallback(music, preferredQuality, cancelToken);
  }

  bool get _hasCustomResolver =>
      _enabledCustomSourceIds != null ||
      _customSourceQualityResolver != null ||
      hasEnabledCustomSource;

  /// 按需给出同平台的候选地址。调用方验证成功就停止迭代，失效才请求下一源。
  /// 播放管线自己负责降档和跨平台匹配；单次取址的调用方可在这里降档。
  Stream<PlayUrlResult> playbackCandidates(
    MusicItem music, {
    required String preferredQuality,
    CancelToken? cancelToken,
    bool allowSamePlatformRefresh = true,
    bool allowQualityFallback = false,
  }) async* {
    _throwIfCancelled(cancelToken);
    final resolvedQuality = preferredQuality.isEmpty
        ? '320k'
        : preferredQuality;
    if (isSubsonicMusic(music.source, music.platform)) {
      final result = await _resolveSubsonicUrl(music, resolvedQuality);
      if (result != null) yield result;
      return;
    }
    final nasKind = nasKindOf(music.source, music.platform);
    if (nasKind != null) {
      final result = await _resolveNasUrl(nasKind, music, resolvedQuality);
      if (result != null) yield result;
      return;
    }
    final songId = songIdOf(music);
    final platform = resolvePlatform(music);
    debugPrint(
      '[getPlayUrl] 开始解析: platform=$platform, songId=$songId, quality=$resolvedQuality, source=${music.source}',
    );

    if (!_hasCustomResolver) {
      // 本项目不内置任何音频地址解析。没有用户启用的音源时，这里必须
      // 直接失败，而不是回落到任何内置通道。
      debugPrint('[getPlayUrl] 未启用任何音源，无法解析音频地址');
      return;
    }

    final customAttemptKeys = <String>{};
    final qualities = allowQualityFallback
        ? qualityChain(resolvedQuality)
        : [resolvedQuality];
    var found = false;
    for (final quality in qualities) {
      await for (final result in _customCandidates(
        music,
        quality,
        cancelToken,
        requestedQuality: resolvedQuality,
        attemptKeys: customAttemptKeys,
      )) {
        found = true;
        yield result;
      }
    }

    // 只在完全取不到地址时补 songmid / hash，避免坏链接反复请求同一批脚本。
    if (!found && allowSamePlatformRefresh && _platforms.contains(platform)) {
      _throwIfCancelled(cancelToken);
      final matches = await _platforms
          .search(platform, music.name, page: 1, limit: 10)
          .timeout(const Duration(seconds: 4))
          .catchError((_) => <MusicItem>[]);
      _throwIfCancelled(cancelToken);
      final candidate = _bestSongMatch(music, matches);
      if (candidate != null && !identical(candidate, music)) {
        debugPrint('[getPlayUrl] 使用同平台搜索结果补全播放元数据: $platform');
        yield* playbackCandidates(
          candidate,
          preferredQuality: resolvedQuality,
          cancelToken: cancelToken,
          allowSamePlatformRefresh: false,
          allowQualityFallback: allowQualityFallback,
        );
      }
    }
  }

  Future<PlayUrlResult?> _resolveCrossPlatformFallback(
    MusicItem music,
    String quality,
    CancelToken cancelToken,
  ) async {
    final sourcePlatform = resolvePlatform(music);
    final platforms = fallbackPlatforms
        .where(
          (platform) =>
              platform != sourcePlatform && _platforms.get(platform) != null,
        )
        .toList(growable: false);
    for (final platform in platforms) {
      _throwIfCancelled(cancelToken);
      final candidate = await matchPlaybackFallback(
        music,
        platform,
        cancelToken,
      );
      if (candidate == null) continue;
      final result = await _resolvePlayableUrl(
        candidate,
        preferredQuality: quality,
        cancelToken: cancelToken,
        allowCrossPlatformFallback: false,
        allowSamePlatformRefresh: false,
        allowQualityFallback: false,
      );
      if (result != null) return result;
    }
    return null;
  }

  Future<MusicItem?> matchPlaybackFallback(
    MusicItem original,
    String platform,
    CancelToken? cancelToken,
  ) async {
    _throwIfCancelled(cancelToken);
    final title = _normalizeMatchText(original.name);
    final singer = _normalizeMatchText(original.singer);
    if (title.isEmpty ||
        singer.isEmpty ||
        original.duration <= Duration.zero ||
        platform == resolvePlatform(original) ||
        _platforms.get(platform) == null) {
      return null;
    }
    final search = _platforms
        .search(platform, original.name, page: 1, limit: 10)
        .timeout(const Duration(seconds: 4))
        .catchError((_) => <MusicItem>[]);
    final matches = cancelToken == null
        ? await search
        : await Future.any<List<MusicItem>>([
            search,
            cancelToken.whenCancel.then((_) => <MusicItem>[]),
          ]);
    _throwIfCancelled(cancelToken);
    final album = _normalizeMatchText(original.album);
    final candidates = <String, MusicItem>{};
    for (final match in matches) {
      final id = songIdOf(match);
      final targetAlbum = _normalizeMatchText(match.album);
      if (id.isEmpty ||
          resolvePlatform(match) != platform ||
          _normalizeMatchText(match.name) != title ||
          _normalizeMatchText(match.singer) != singer ||
          match.duration <= Duration.zero ||
          (match.duration - original.duration).inMilliseconds.abs() > 2000 ||
          (album.isNotEmpty &&
              targetAlbum.isNotEmpty &&
              album != targetAlbum)) {
        continue;
      }
      candidates[id] = match;
    }
    if (candidates.length != 1) return null;
    final candidate = candidates.values.single;
    debugPrint(
      '[getPlayUrl] 跨平台同曲: ${resolvePlatform(original)} -> '
      '$platform ${candidate.name} / ${candidate.singer} id=${songIdOf(candidate)}',
    );
    return candidate;
  }

  MusicItem? _bestSongMatch(MusicItem original, List<MusicItem> matches) {
    final name = _normalizeMatchText(original.name);
    final singer = _normalizeMatchText(original.singer);
    MusicItem? best;
    var bestScore = 0;
    for (final candidate in matches) {
      final candidateName = _normalizeMatchText(candidate.name);
      final candidateSinger = _normalizeMatchText(candidate.singer);
      var score = 0;
      if (candidateName == name) score += 2;
      if (singer.isNotEmpty && candidateSinger.contains(singer)) score += 2;
      if (score > bestScore) {
        best = candidate;
        bestScore = score;
      }
    }
    return bestScore >= 4 ? best : null;
  }

  String _normalizeMatchText(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'\s+'), '')
      .replaceAll(RegExp(r'[()（）\[\]【】]'), '');

  Stream<PlayUrlResult> _customCandidates(
    MusicItem music,
    String quality,
    CancelToken? cancelToken, {
    required String requestedQuality,
    required Set<String> attemptKeys,
  }) async* {
    _throwIfCancelled(cancelToken);
    final platform = resolvePlatform(music);
    PlayUrlResult normalized(PlayUrlResult result) => PlayUrlResult(
      url: result.url,
      requestedQuality: requestedQuality,
      actualQuality: result.actualQuality,
      platform: platform,
      songId: result.songId.isEmpty ? songIdOf(music) : result.songId,
      fromCustomSource: true,
      headers: result.headers,
      validUntil:
          result.validUntil ?? DateTime.now().add(const Duration(hours: 3)),
    );
    if (_customSourceQualityResolver == null &&
        _customQualityResolver != null) {
      final result = await _customQualityResolver(music, quality, cancelToken);
      _throwIfCancelled(cancelToken);
      if (result != null && isPlayableMediaUrl(result.url)) {
        yield normalized(result);
      }
      return;
    }
    final musicForScript = music.copyWith(platform: platform);
    final candidateSourceIds =
        _enabledCustomSourceIds?.call() ??
        _customSourceService.enabledSources.map((source) => source.id).toList();
    // 音源检测结论：这个平台上明确取不到链的脚本直接跳过，只有超时的排到最后。
    final sourceIds =
        sourceCheckPolicy?.order(candidateSourceIds, platform) ??
        candidateSourceIds;
    // 低于请求音质的链接先保留，等所有足质候选都失败，再按实际音质和源顺序尝试。
    final lower = <int, List<PlayUrlResult>>{};
    for (final sourceId in sourceIds) {
      _throwIfCancelled(cancelToken);
      try {
        final request = _loadSource(
          sourceId,
          musicForScript,
          quality,
          cancelToken,
          attemptKeys,
        );
        // 单源失联不能耗尽整首歌的取址预算，也不能取消后续脚本共用的 token。
        final result = await (sourceIds.length > 1
            ? request.timeout(sourceAttemptTimeout)
            : request);
        _throwIfCancelled(cancelToken);
        if (result == null || !isPlayableMediaUrl(result.url)) continue;
        if (isQualityBelow(result.actualQuality, quality)) {
          final rank = qualityRankIndex(result.actualQuality);
          (lower[rank] ??= []).add(normalized(result));
        } else {
          yield normalized(result);
        }
      } catch (error) {
        if (error is DioException && CancelToken.isCancel(error)) rethrow;
        debugPrint('[getPlayUrl] 自定义源 $sourceId q=$quality 失败: $error');
      }
    }
    _throwIfCancelled(cancelToken);
    for (final rank in lower.keys.toList()..sort()) {
      for (final result in lower[rank]!) {
        _throwIfCancelled(cancelToken);
        yield result;
      }
    }
  }

  Future<PlayUrlResult?> _loadSource(
    String sourceId,
    MusicItem music,
    String quality,
    CancelToken? cancelToken,
    Set<String> attemptKeys,
  ) async {
    if (_customSourceQualityResolver != null) {
      return _customSourceQualityResolver(
        sourceId,
        music,
        quality,
        cancelToken,
      );
    }
    final effectiveQuality = await _customSourceService.effectiveMusicQuality(
      sourceId,
      music.platform,
      quality,
    );
    _throwIfCancelled(cancelToken);
    if (effectiveQuality == null ||
        !attemptKeys.add('$sourceId|$effectiveQuality')) {
      return null;
    }
    final detailed = await _getCustomUrlOnce(sourceId, music, quality);
    if (detailed == null) return null;
    final url = normalizeMediaUrl(detailed.url);
    return PlayUrlResult(
      url: url,
      requestedQuality: quality,
      actualQuality:
          normalizeScriptQuality(detailed.type) ??
          correctQualityFromUrl(url, effectiveQuality),
      platform: music.platform,
      fromCustomSource: true,
    );
  }

  Future<({String url, String? type})?> _getCustomUrlOnce(
    String sourceId,
    MusicItem music,
    String quality,
  ) async {
    if (!_customSourceService.enabledSources.any((s) => s.id == sourceId)) {
      return null;
    }
    final songId = music.songmid?.isNotEmpty == true
        ? music.songmid!
        : (music.hash?.isNotEmpty == true ? music.hash! : music.id);
    final platform = resolvePlatform(music);
    final key = '$sourceId|$platform|$songId|$quality';
    final now = DateTime.now();
    final failureUntil = _customFailureUntil[key];
    if (failureUntil != null && failureUntil.isAfter(now)) return null;
    if (failureUntil != null) _customFailureUntil.remove(key);

    final existing = _customUrlRequests[key];
    if (existing != null) return existing;

    final request = _customSourceService
        .getMusicUrlDetailed(sourceId, music, quality: quality)
        .timeout(const Duration(seconds: 20));
    _customUrlRequests[key] = request;
    try {
      final result = await request;
      if (result == null) {
        _customFailureUntil[key] = DateTime.now().add(_customFailureCooldown);
      }
      return result;
    } catch (_) {
      _customFailureUntil[key] = DateTime.now().add(_customFailureCooldown);
      rethrow;
    } finally {
      if (identical(_customUrlRequests[key], request)) {
        _customUrlRequests.removeWhere((requestKey, _) => requestKey == key);
      }
    }
  }

  String songIdOf(MusicItem music) {
    if (music.songmid?.isNotEmpty == true) return music.songmid!;
    if (music.hash?.isNotEmpty == true) return music.hash!;
    return music.id;
  }

  void _throwIfCancelled(CancelToken? cancelToken) {
    final error = cancelToken?.cancelError;
    if (error != null) throw error;
  }

  Future<PlayUrlResult?> _resolveSubsonicUrl(
    MusicItem music,
    String quality,
  ) async {
    final service = _subsonicService;
    if (service == null) {
      debugPrint('[getPlayUrl] Subsonic 服务未注入');
      return null;
    }
    await service.init();
    if (!service.isConnected) {
      debugPrint('[getPlayUrl] 尚未连接 NAS 音乐服务器');
      return null;
    }
    final url = await service.getPlayUrl(music, quality: quality);
    if (url == null || !isPlayableMediaUrl(url)) return null;
    return PlayUrlResult(
      url: normalizeMediaUrl(url),
      requestedQuality: quality,
      actualQuality: nasActualQuality(
        requested: quality,
        bitRate: music.meta?['bitRate'],
        suffix: music.meta?['suffix'],
        contentType: music.meta?['contentType'],
        container: music.meta?['container'],
        codec: music.meta?['codec'],
      ),
      platform: 'subsonic',
      songId: music.songmid ?? music.id,
      trustedNetwork: _sameOrigin(service.config.baseUrl, url),
    );
  }

  bool _sameOrigin(String configuredUrl, String mediaUrl) {
    final configured = Uri.tryParse(configuredUrl);
    final media = Uri.tryParse(mediaUrl);
    if (configured == null || media == null || media.userInfo.isNotEmpty) {
      return false;
    }
    return configured.scheme.toLowerCase() == media.scheme.toLowerCase() &&
        configured.host.toLowerCase() == media.host.toLowerCase() &&
        configured.port == media.port;
  }

  Future<PlayUrlResult?> _resolveNasUrl(
    NasKind kind,
    MusicItem music,
    String quality,
  ) async {
    final service = _nasServices[kind];
    if (service == null) {
      debugPrint('[getPlayUrl] ${kind.title} 服务未注入');
      return null;
    }
    await service.init();
    if (!service.isConnected) {
      debugPrint('[getPlayUrl] 尚未连接 ${kind.title}');
      return null;
    }
    final resolved = await service.getPlayUrlResult(music, quality: quality);
    if (resolved == null || !isPlayableMediaUrl(resolved.url)) return null;
    return PlayUrlResult(
      url: normalizeMediaUrl(resolved.url),
      requestedQuality: quality,
      actualQuality: nasActualQuality(
        requested: quality,
        bitRate: music.meta?['bitRate'],
        suffix: music.meta?['suffix'],
        contentType: music.meta?['contentType'],
        container: music.meta?['container'],
        codec: music.meta?['codec'],
      ),
      platform: kind.id,
      songId: music.songmid ?? music.id,
      headers: resolved.headers,
      trustedNetwork: resolved.trustedNetwork,
    );
  }

  Future<String?> getLyric(MusicItem music) async {
    final payload = await getLyricPayload(music);
    return payload?.main;
  }

  /// 补齐封面。
  ///
  /// 搜索接口不一定给封面：网易只返回 `album.picId`，酷狗给的是带 `{size}`
  /// 占位符的模板地址，榜单里的字段又常常比搜索结果更少。歌曲本身已经有
  /// 可用封面时直接返回，缺了才按平台配置去补。
  Future<String?> resolveArtwork(MusicItem music) async {
    final existing = music.artwork;
    if (existing != null && existing.isNotEmpty) {
      // 占位符没被替换掉的地址算"没有封面"，交给平台规则重算。
      if (!existing.contains('{')) return existing;
    }
    final platform = music.platform.isNotEmpty ? music.platform : music.source;
    if (!_platforms.contains(platform)) return existing;
    try {
      final resolved = await _platforms
          .getArtwork(platform, music)
          .timeout(lyricSourceTimeout);
      if (resolved != null && resolved.isNotEmpty && !resolved.contains('{')) {
        return resolved;
      }
    } catch (error) {
      debugPrint('[MusicSourceService] 补封面失败: $error');
    }
    return existing;
  }

  /// 取歌词，保留翻译 / 音译。
  ///
  /// NAS 与 Subsonic 仍优先直接返回；在线来源并行采集后，优先选择
  /// 逐字时间完整的候选，再比较行数和附加翻译。同分时保持来源配置顺序。
  Future<LyricPayload?> getLyricPayload(MusicItem music) async {
    debugPrint(
      '[MusicSourceService] getLyric: platform=${music.platform}, source=${music.source}, songmid=${music.songmid}',
    );

    final subsonic = _subsonicService;
    if (isSubsonicMusic(music.source, music.platform)) {
      if (subsonic != null) {
        try {
          final payload = await (() async {
            await subsonic.init();
            final lyric = await subsonic.getLyric(music);
            return lyric == null || lyric.isEmpty
                ? null
                : LyricPayload(main: lyric);
          })().timeout(lyricSourceTimeout);
          if (payload != null) return payload;
        } catch (error) {
          debugPrint('[MusicSourceService] Subsonic 歌词失败: $error');
        }
      }
    } else {
      final nasKind = nasKindOf(music.source, music.platform);
      if (nasKind != null) {
        final nas = _nasServices[nasKind];
        if (nas != null) {
          try {
            final payload = await (() async {
              await nas.init();
              final lyric = await nas.getLyric(music);
              return lyric == null || lyric.isEmpty
                  ? null
                  : LyricPayload(main: lyric);
            })().timeout(lyricSourceTimeout);
            if (payload != null) return payload;
          } catch (error) {
            debugPrint('[MusicSourceService] ${nasKind.title} 歌词失败: $error');
          }
        }
      }
    }

    final platform = music.platform.isNotEmpty ? music.platform : music.source;
    final tasks = <Future<LyricPayload?>>[];
    if (_platforms.contains(platform)) {
      tasks.add(
        _tryLyricSource(
          '平台 $platform',
          () => _platforms.getLyricPayload(platform, music),
        ),
      );
    }

    if (_isUsableSongMatchInput(music)) {
      for (final pid in fallbackPlatforms) {
        if (pid == platform || _platforms.get(pid) == null) continue;
        tasks.add(
          _tryLyricSource('跨平台源 $pid', () async {
            final matches = await _platforms
                .search(pid, music.name, page: 1, limit: 10)
                .timeout(const Duration(seconds: 4));
            final candidate = _bestSongMatch(music, matches);
            if (candidate == null) return null;
            return _platforms.getLyricPayload(pid, candidate);
          }),
        );
      }
    }

    final result = _bestLyricPayload(await Future.wait(tasks));
    if (result != null) return result;

    debugPrint('[MusicSourceService] 所有源均未返回歌词');
    return null;
  }

  Future<LyricPayload?> _tryLyricSource(
    String source,
    Future<LyricPayload?> Function() load,
  ) async {
    try {
      final payload = await load().timeout(lyricSourceTimeout);
      if (payload == null || payload.main.trim().isEmpty) return null;
      return payload;
    } catch (error) {
      debugPrint('[MusicSourceService] $source 歌词失败: $error');
      return null;
    }
  }

  LyricPayload? _bestLyricPayload(List<LyricPayload?> candidates) {
    LyricPayload? best;
    for (final candidate in candidates) {
      if (candidate == null || _parseLyricPayload(candidate).isEmpty) continue;
      if (best == null || _compareLyricPayloads(candidate, best) > 0) {
        best = candidate;
      }
    }
    return best;
  }

  bool _isUsableSongMatchInput(MusicItem music) =>
      _normalizeMatchText(music.name).isNotEmpty &&
      _normalizeMatchText(music.singer).isNotEmpty &&
      music.duration > Duration.zero;

  int _compareLyricPayloads(LyricPayload left, LyricPayload right) {
    final leftLyrics = _parseLyricPayload(left);
    final rightLyrics = _parseLyricPayload(right);
    final leftWords = leftLyrics.lines
        .where((line) => line.hasWordTiming)
        .length;
    final rightWords = rightLyrics.lines
        .where((line) => line.hasWordTiming)
        .length;
    final leftTranslated = leftLyrics.lines
        .where((line) => line.translation?.trim().isNotEmpty == true)
        .length;
    final rightTranslated = rightLyrics.lines
        .where((line) => line.translation?.trim().isNotEmpty == true)
        .length;

    var result = (leftWords > 0 ? 1 : 0).compareTo(rightWords > 0 ? 1 : 0);
    if (result != 0) return result;
    result = leftWords.compareTo(rightWords);
    if (result != 0) return result;
    result = leftLyrics.lines.length.compareTo(rightLyrics.lines.length);
    if (result != 0) return result;
    return leftTranslated.compareTo(rightTranslated);
  }

  Lyrics _parseLyricPayload(LyricPayload payload) {
    // 逐字格式的几种行首形态：`[start,dur]`、`<mm:ss.xx>`、或干脆没有行时间。
    final isRangeWordTimed = RegExp(
      r'^\s*\[\d+\s*,\s*\d+\]',
      multiLine: true,
    ).hasMatch(payload.main);
    final hasLrcLineTime = RegExp(
      r'^\s*\[(?:\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?|\d+)\]',
      multiLine: true,
    ).hasMatch(payload.main);
    final isClockWordTimed = RegExp(
      r'^\[\d{2}:\d{2}\.\d{2,3}\]\s*<\d{2}:\d{2}\.\d{2,3}',
      multiLine: true,
    ).hasMatch(payload.main);
    // 网易 YRC：`[start,dur](s,d,0)字`，括号字标签在字前面。这类也走逐字解析器，
    // 否则会被当成普通 LRC，`hasWordTiming` 的判定与实际解析器不一致。
    final isYrcWordTimed = RegExp(
      r'^\s*\[\d+\s*,\s*\d+\]\s*\(\d+,\d+',
      multiLine: true,
    ).hasMatch(payload.main);
    final lyrics =
        isRangeWordTimed ||
            isClockWordTimed ||
            isYrcWordTimed ||
            !hasLrcLineTime
        ? LyricParser.parseQrc(payload.main)
        : LyricParser.parseLrc(payload.main);
    if (!payload.hasExtras) return lyrics;
    return LyricParser.attachParallelText(
      lyrics,
      translation: payload.translation,
    );
  }

  Future<List<MusicItem>> getSongListDetail(
    String platformId,
    String songListId, {
    int page = 1,
    int limit = 50,
  }) {
    return _platforms.getSongListDetail(
      platformId,
      songListId,
      page: page,
      limit: limit,
    );
  }

  void dispose() {
    unawaited(_customSourceRevisionSub?.cancel());
    _customSourceRevisionSub = null;
    clearTransientState();
    _platforms.dispose();
  }
}
