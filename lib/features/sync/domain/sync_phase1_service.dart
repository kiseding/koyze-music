import 'package:uuid/uuid.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'dart:convert';

import '../../../core/logging/app_log.dart';
import '../../../core/music_source/platform/imported_platform_store.dart';
import '../../cloud/domain/cloud_api_client.dart';
import '../data/sync_cursor_store.dart';
import '../data/sync_identity_store.dart';
import '../data/sync_outbox_repository.dart';
import 'sync_account.dart';
import 'sync_event.dart';
import 'syncable_settings.dart';
import '../../playlist/domain/playlist_service.dart';
import '../../playlist/domain/playlist.dart';
import '../../player/domain/music_item.dart';
import '../presentation/cloud_playlist_merge.dart';
import '../domain/rating_store.dart';
import '../../custom_source/domain/custom_source.dart';
import '../../custom_source/domain/custom_source_service.dart';

final class SyncReport {
  const SyncReport({
    required this.deviceId,
    required this.completedAt,
    required this.counts,
  });
  final String deviceId;
  final DateTime completedAt;
  final Map<String, int> counts;

  static Future<SyncReport> fromCurrentState({
    required String deviceId,
    required PlaylistService playlists,
    required RatingStore? ratings,
    required CustomSourceService? sources,
    required DateTime completedAt,
    List<ImportedPlatform> platforms = const [],
  }) async {
    // 分页歌单的元数据已包含总数，增量上传后不必加载所有歌曲。
    final allPlaylists = playlists.playlists;
    final favoriteCount = playlists.favorites?.songCount ?? 0;
    return SyncReport(
      deviceId: deviceId,
      completedAt: completedAt,
      counts: {
        '收藏歌曲': favoriteCount,
        '普通歌单': allPlaylists
            .where(
              (item) => !{'favorites', 'recent', 'local'}.contains(item.id),
            )
            .length,
        if (ratings != null) '评分': (await ratings.load()).length,
        '设置': kSyncableSettingKeys.length,
        if (sources != null) '自定义音源': sources.sources.length,
        if (platforms.isNotEmpty) '导入平台': platforms.length,
      },
    );
  }

  factory SyncReport.fromEvents({
    required String deviceId,
    required List<SyncEvent> uploaded,
    required List<Map<String, dynamic>> downloaded,
    required DateTime completedAt,
  }) {
    final counts = <String, int>{};
    for (final event in [...uploaded, ...downloaded.map(_eventFromRemote)]) {
      final key = _resourceName(event.eventType);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return SyncReport(
      deviceId: deviceId,
      completedAt: completedAt,
      counts: counts,
    );
  }
}

String _resourceName(String type) => switch (type) {
  'favorite.add' || 'favorite.remove' => '收藏',
  'playlist.create' ||
  'playlist.rename' ||
  'playlist.delete' ||
  'playlist_item.add' ||
  'playlist_item.remove' ||
  'playlist_item.move' => '歌单',
  'rating.set' || 'rating.remove' => '评分',
  'setting.set' => '设置',
  'custom_source.upsert' || 'custom_source.remove' => '自定义音源',
  'platform_api.upsert' || 'platform_api.remove' => '导入平台',
  _ => '其他',
};

SyncEvent _eventFromRemote(Map<String, dynamic> raw) => SyncEvent(
  eventId: raw['eventId']?.toString() ?? '',
  localUserId: raw['localUserId']?.toString() ?? '',
  deviceId: raw['deviceId']?.toString() ?? '',
  accountId: null,
  eventType: raw['eventType']?.toString() ?? '',
  entityId: raw['entityId']?.toString() ?? '',
  payload: raw['payload'] is Map
      ? Map<String, dynamic>.from(raw['payload'])
      : const {},
  createdAt: DateTime.fromMillisecondsSinceEpoch(
    (raw['createdAt'] as num?)?.toInt() ?? 0,
    isUtc: true,
  ),
);

final class SyncPhase1Service {
  SyncPhase1Service({
    required this.api,
    SyncIdentityStore? identity,
    SyncOutboxRepository? outbox,
    SyncCursorStore? cursor,
  }) : identity = identity ?? SyncIdentityStore(),
       outbox = outbox ?? SyncOutboxRepository(),
       cursor = cursor ?? SyncCursorStore();

  final CloudApiClient api;
  final SyncIdentityStore identity;
  final SyncOutboxRepository outbox;
  final SyncCursorStore cursor;
  PlaylistService? _playlists;
  RatingStore? _ratings;
  Future<void> Function(String key, String value)? _settingApplier;
  CustomSourceService? _sources;
  ImportedPlatformStore? _platforms;
  void Function(bool applying)? onApplyingRemote;
  void Function(String message)? onProgress;
  void Function(SyncEvent event)? onLocalEventRecorded;

  void attachPlaylists(PlaylistService service) {
    _playlists = service;
  }

  void attachRatings(RatingStore store) => _ratings = store;
  void attachSettingApplier(
    Future<void> Function(String key, String value) applier,
  ) => _settingApplier = applier;
  void attachSources(CustomSourceService service) => _sources = service;
  void attachPlatforms(ImportedPlatformStore store) => _platforms = store;

  List<CustomSource> get sources => _sources?.sources ?? const [];
  List<ImportedPlatform> get platforms =>
      _platforms == null ? const [] : ImportedPlatformRegistry.platforms;

  final Uuid _uuid = const Uuid();
  static const _batchLimit = 180;

  Future<SyncAccount> account() => identity.load();

  Future<SyncEvent> enqueue({
    required String eventType,
    required String entityId,
    Map<String, dynamic> payload = const {},
  }) async {
    final account = await identity.load();
    final event = SyncEvent(
      eventId: 'evt_${_uuid.v4()}',
      localUserId: account.localUserId,
      deviceId: account.deviceId,
      accountId: account.accountId,
      eventType: eventType,
      entityId: entityId,
      payload: payload,
      createdAt: DateTime.now().toUtc(),
    );
    await outbox.append(event);
    onLocalEventRecorded?.call(event);
    return event;
  }

  Future<void> recordSetting(String key, String value) async {
    await enqueue(
      eventType: 'setting.set',
      entityId: key,
      payload: {'value': value},
    );
  }

  Future<void> recordSource(CustomSource source) async {
    // 启用状态是本设备偏好，不上传到云端（避免 A 设备的启用状态
    // 被同步到 B 设备导致"同时启用多个音源"）。
    final definition = source.copyWith(isEnabled: false).toJson();
    await enqueue(
      eventType: 'custom_source.upsert',
      entityId: source.id,
      payload: {'source': definition},
    );
  }

  Future<void> recordSourceRemoval(String id) async {
    await enqueue(eventType: 'custom_source.remove', entityId: id);
  }

  /// 上传一份导入的平台配置。
  ///
  /// 整份 [PlatformApi.toJson] 一起走：它是「这个平台怎么发请求」的完整描述，
  /// 拆成字段逐条同步只会让两端拼出一个谁都不认识的半成品。
  Future<void> recordPlatform(ImportedPlatform platform) async {
    await enqueue(
      eventType: 'platform_api.upsert',
      entityId: platform.id,
      payload: _platformPayload(platform),
    );
  }

  // 只同步更新所需的链接和主机名，不上传本地文件名。
  Map<String, dynamic> _platformPayload(ImportedPlatform platform) => {
    'importedAt': platform.importedAt.toUtc().toIso8601String(),
    'api': platform.api.toJson(),
    'source': platform.source,
    if (platform.url.isNotEmpty) 'url': platform.url,
    if (platform.importUrl != platform.url) 'importUrl': platform.importUrl,
    if (platform.source == 'link')
      'origin': Uri.tryParse(platform.importUrl)?.host ?? '',
  };

  Future<void> recordPlatformRemoval(String id) async {
    await enqueue(eventType: 'platform_api.remove', entityId: id);
  }

  Future<int> pendingCount() async => (await outbox.load()).length;

  Future<SyncReport?> pushLocalEventsOnly() async {
    if (!api.isLoggedIn) return null;
    final account = await identity.load();
    // A local change can trigger upload before the first sync (or its retry).
    // Don't seed an empty cloud with just that change and then import it as
    // the complete collection on the next sync.
    if (_playlists != null && account.state != SyncAccountState.synced) {
      return sync();
    }
    final uploaded = await push();
    // 同步页显示当前总数。仅未接入曲库的独立上传调用返回事件统计。
    final playlists = _playlists;
    if (playlists != null) return _currentReport(account, playlists);
    return SyncReport.fromEvents(
      deviceId: account.deviceId,
      uploaded: uploaded,
      downloaded: const [],
      completedAt: DateTime.now().toUtc(),
    );
  }

  Future<SyncReport> _currentReport(
    SyncAccount account,
    PlaylistService playlists,
  ) => SyncReport.fromCurrentState(
    deviceId: account.deviceId,
    playlists: playlists,
    ratings: _ratings,
    sources: _sources,
    platforms: platforms,
    completedAt: DateTime.now().toUtc(),
  );

  Future<List<SyncEvent>> push() async {
    final account = await identity.load();
    if (!api.isLoggedIn) return const [];
    final activeAccountId = account.accountId ?? api.accountId ?? api.username;
    final activeScope = _accountScope(activeAccountId);
    final previousScope = await identity.lastSyncedAccount();
    final allowAnonymous =
        previousScope == null ||
        activeScope == null ||
        previousScope == activeScope;
    final events = await outbox.load();
    final eligible = events
        .where((event) {
          if (event.accountId == account.accountId) return true;
          // Anonymous events are the only local events eligible for the first
          // merge into a newly authenticated account, never across account switches.
          return allowAnonymous && event.accountId == null;
        })
        .toList(growable: false);
    if (eligible.isEmpty) return const [];
    // 合并 outbox 中同一实体的重复覆盖类事件（setting.set / custom_source / platform_api），
    // 只保留最新一条并移除被覆盖的旧事件，减少对服务端 KV 的重复写入。
    final supersededIds = <String>{};
    final latestBySlot = <String, int>{};
    for (var i = 0; i < eligible.length; i++) {
      final slot = _coalesceSlot(eligible[i]);
      if (slot == null) continue;
      final prev = latestBySlot[slot];
      if (prev != null) {
        supersededIds.add(eligible[prev].eventId);
      }
      latestBySlot[slot] = i;
    }
    final compacted = supersededIds.isEmpty
        ? eligible
        : [
            for (final event in eligible)
              if (!supersededIds.contains(event.eventId)) event,
          ];
    if (supersededIds.isNotEmpty) {
      await outbox.removeProcessed(supersededIds);
    }
    final uploaded = <SyncEvent>[];
    final oversized = <String>{};
    final batches = await _byteBoundedEventBatches(
      deviceId: account.deviceId,
      events: compacted,
      oversized: oversized,
    );
    final skipped = compacted
        .where((event) => oversized.contains(event.eventId))
        .toList(growable: false);
    if (skipped.isNotEmpty) {
      // 超过单条上限的事件会被永久隔离：留在 outbox 里只会在每轮同步重试时
      // 反复失败，而它永远不会变小。移出队列并留下可诊断的记录。
      await outbox.removeProcessed(oversized);
      AppLog.instance.record(
        'cloud.sync',
        '跳过 ${skipped.length} 条超大事件（上限 1.5 MiB）：'
            '${skipped.map((event) => event.eventType).toSet().join('、')}',
        level: AppLogLevel.warning,
      );
    }
    var completedEvents = 0;
    for (var index = 0; index < batches.length; index++) {
      final batch = batches[index];
      final favoriteCount = batch
          .where((event) => event.eventType == 'favorite.add')
          .length;
      onProgress?.call(
        favoriteCount > 0
            ? '上传收藏：第 ${index + 1}/${batches.length} 批，已处理 $completedEvents/${eligible.length} 条，当前批 $favoriteCount 首'
            : '上传变更：第 ${index + 1}/${batches.length} 批',
      );
      // 服务端整体拒绝（400 sync_event_payload_invalid）时会指出是哪一条事件
      // 不合法。那条无论重试多少次都过不去，留着只会让整轮同步永久失败、把
      // 同批及后续正常事件一起卡死。这里把它从批次与队列里摘掉后重发本批，
      // 直到这批能过或只剩被拒事件为止。其它错误照常抛出，交给上层重试。
      var remaining = batch;
      while (remaining.isNotEmpty) {
        final Map<String, dynamic> result;
        try {
          result = await api.pushSyncEvents(
            deviceId: account.deviceId,
            events: [for (final event in remaining) event.toJson()],
          );
        } on DioException catch (error) {
          final rejected = _rejectingEvent(error);
          if (rejected != null &&
              remaining.any((event) => event.eventId == rejected.eventId)) {
            await outbox.removeProcessed({rejected.eventId});
            AppLog.instance.record(
              'cloud.sync',
              '跳过被服务端拒绝的事件 ${rejected.eventType} '
                  '(${rejected.entityId})：${error.response?.data}',
              level: AppLogLevel.warning,
            );
            remaining = [
              for (final event in remaining)
                if (event.eventId != rejected.eventId) event,
            ];
            continue;
          }
          // 旧版服务端在同一批次内连续写 KV（1 次/秒限流）或单条事件触发异常时
          // 会返回 500。拆成逐条发送并在 KV 类事件间短暂停顿，避免整批永久卡死。
          if (error.response?.statusCode == 500 && remaining.length > 1) {
            AppLog.instance.record(
              'cloud.sync',
              '批量上传返回 500（${remaining.length} 条），降级为逐条上传',
              level: AppLogLevel.warning,
            );
            String? lastKvGroup;
            for (final single in remaining) {
              final kvGroup = _kvWriteGroup(single.eventType);
              if (kvGroup != null && kvGroup == lastKvGroup) {
                await Future<void>.delayed(const Duration(milliseconds: 1100));
              }
              final singleRes = await api.pushSyncEvents(
                deviceId: account.deviceId,
                events: [single.toJson()],
              );
              final singleIds = singleRes['acceptedEventIds'];
              if (singleIds is! List || !singleIds.contains(single.eventId)) {
                throw const FormatException('缺少同步上传确认');
              }
              await outbox.removeProcessed({single.eventId});
              uploaded.add(single);
              completedEvents++;
              if (kvGroup != null) lastKvGroup = kvGroup;
            }
            break;
          }
          rethrow;
        }
        final ids = result['acceptedEventIds'];
        if (ids is! List) throw const FormatException('缺少同步上传确认');
        final accepted = remaining.map((e) => e.eventId).toSet()
          ..retainAll(ids.whereType<String>());
        await outbox.removeProcessed(accepted);
        uploaded.addAll(
          remaining.where((event) => accepted.contains(event.eventId)),
        );
        completedEvents += accepted.length;
        if (accepted.length != remaining.length) {
          throw StateError(
            '云端未确认全部变更，待重试 ${remaining.length - accepted.length} 条',
          );
        }
        break;
      }
    }
    // Do not advance the pull cursor from a push response. Pull must start at
    // the previous cursor so remote-device events are not skipped; only a
    // successful pull may advance the cursor.
    return uploaded;
  }

  String? _coalesceSlot(SyncEvent event) {
    final group = _kvWriteGroup(event.eventType);
    if (group == null) return null;
    return '$group:${event.entityId}';
  }

  String? _kvWriteGroup(String eventType) => switch (eventType) {
    'setting.set' => 'settings',
    'custom_source.upsert' || 'custom_source.remove' => 'sources',
    'platform_api.upsert' || 'platform_api.remove' => 'platforms',
    _ => null,
  };

  Future<List<List<SyncEvent>>> _byteBoundedEventBatches({
    required String deviceId,
    required List<SyncEvent> events,
    Set<String>? oversized,
  }) async {
    // 单条事件会落进 D1 的 sync_events.payload，而 D1 单行上限是 2 MB，
    // 所以单条预算不能超过它。这里取 1.5 MiB，留出 JSON wrapper 和编码差异
    // 的余量；服务端对应放宽到 2 MiB。
    //
    // 音源脚本可以到 2 MiB（custom_source_service 的导入上限），远超原来的
    // 220 KiB——那个数字是给收藏/歌单这类小事件定的，套到整份脚本上必然失败。
    const maximumBytes = 1536 * 1024;
    final envelope = utf8
        .encode(jsonEncode({'deviceId': deviceId, 'events': []}))
        .length;
    final batches = <List<SyncEvent>>[];
    var batch = <SyncEvent>[];
    var bytes = envelope;
    var processed = 0;
    for (var event in events) {
      if (++processed % _batchLimit == 0) {
        await Future<void>.delayed(Duration.zero);
      }
      // URI-encoded identities can exceed the API's 256-character field limit.
      // Keep the original song and event ID; use the same short key on removal.
      if (event.entityId.length > 256 &&
          event.eventType.startsWith('favorite.') &&
          event.payload['song'] is Map) {
        event = SyncEvent.fromJson({
          ...event.toJson(),
          'entityId': 'fav_${sha256.convert(utf8.encode(event.entityId))}',
        });
      }
      var size = utf8.encode(event.encode()).length;
      // 在发送时转换，也覆盖升级前已经排队的超大链接音源。保留原事件 ID，
      // 使确认和重试依然针对原始 outbox 条目。
      if (event.eventType == 'custom_source.upsert' &&
          envelope + size > maximumBytes) {
        final source = event.payload['source'];
        if (source is Map &&
            source['sourceUrl'] is String &&
            (source['sourceUrl'] as String).isNotEmpty) {
          event = SyncEvent.fromJson({
            ...event.toJson(),
            'payload': {
              'source': {
                ...source,
                'script': '',
                'description': '',
                'isEnabled': false,
              },
            },
          });
          size = utf8.encode(event.encode()).length;
        }
      }
      if (envelope + size > maximumBytes) {
        // 单条就超限：隔离它，别连累队列里的其它事件。
        oversized?.add(event.eventId);
        continue;
      }
      // Each extra element adds one comma. Never re-encode the existing batch.
      if (batch.length == _batchLimit ||
          (batch.isNotEmpty && bytes + 1 + size > maximumBytes)) {
        batches.add(batch);
        batch = [];
        bytes = envelope;
      }
      bytes += size + (batch.isEmpty ? 0 : 1);
      batch.add(event);
    }
    if (batch.isNotEmpty) batches.add(batch);
    return batches;
  }

  /// 从服务端的拒绝响应里解析出「哪一条事件不合法」。
  ///
  /// worker 在 `sync_event_payload_invalid` 时会把 `eventType` / `eventId` /
  /// `entityId` 一并返回；拿到就可以精准隔离那条事件。其它 400（请求级
  /// 问题）或没带 eventId 的响应返回 null，交给调用方按普通错误处理。
  ({String eventId, String eventType, String entityId})? _rejectingEvent(
    DioException error,
  ) {
    final response = error.response;
    if (response?.statusCode != 400) return null;
    final data = response?.data;
    if (data is! Map || data['error'] != 'sync_event_payload_invalid') {
      return null;
    }
    final eventId = data['eventId']?.toString() ?? '';
    if (eventId.isEmpty) return null;
    return (
      eventId: eventId,
      eventType: data['eventType']?.toString() ?? '',
      entityId: data['entityId']?.toString() ?? '',
    );
  }

  String? _accountScope(String? accountId) {
    if (accountId == null || accountId.isEmpty) return null;
    final rawBase = (api.baseUrl ?? '').trim();
    if (rawBase.isEmpty) return accountId;
    var origin = rawBase.toLowerCase();
    try {
      final parsed = Uri.parse(rawBase);
      if (parsed.hasScheme && parsed.host.isNotEmpty) {
        origin = parsed.origin.toLowerCase();
      }
    } catch (_) {}
    final originHash = sha256
        .convert(utf8.encode(origin))
        .toString()
        .substring(0, 16);
    return '${originHash}_$accountId';
  }

  Future<SyncReport?> sync() async {
    if (!api.isLoggedIn) return null;
    var account = await identity.load();
    final accountId = account.accountId ?? api.accountId ?? api.username;
    final accountScope = _accountScope(accountId);
    final previousAccountScope = await identity.lastSyncedAccount();
    final accountSwitched =
        accountScope != null &&
        previousAccountScope != null &&
        previousAccountScope != accountScope;
    var firstLoginCompleted =
        !accountSwitched &&
        accountId != null &&
        await identity.hasCompletedFirstLogin(accountId);
    if (!firstLoginCompleted &&
        !accountSwitched &&
        accountId != null &&
        (account.state == SyncAccountState.synced ||
            account.lastSyncAt != null)) {
      // Existing installs already finished first login before this flag existed.
      await identity.markFirstLoginCompleted(accountId);
      firstLoginCompleted = true;
    }
    if (accountId == null) {
      // A logged-in session without a stable identity must not bootstrap as a
      // first login; that path can replace local favorites/sources.
      firstLoginCompleted = true;
    }
    final firstSync = !firstLoginCompleted;
    if (accountId != null &&
        (account.accountId != accountId ||
            account.state == SyncAccountState.anonymous)) {
      account = await identity.setState(
        account,
        account.state == SyncAccountState.anonymous
            ? SyncAccountState.authenticated
            : account.state,
        accountId: accountId,
      );
    }
    await identity.setState(account, SyncAccountState.merging);
    try {
      if (accountSwitched) {
        // Switching accounts on the same device must not leak the previous
        // account's local favorites, playlists, ratings, or pending outbox.
        final pending = await outbox.load();
        final foreignIds = [
          for (final event in pending)
            if (event.accountId != accountId) event.eventId,
        ];
        if (foreignIds.isNotEmpty) {
          await outbox.removeProcessed(foreignIds);
        }
        await _playlists?.withoutSyncRecording(
          () => _playlists!.clearSyncableData(),
        );
        await _clearLocalFavorites();
        await _ratings?.clear();
        await cursor.clear(scope: accountScope);
      }
      final status = await api.fetchSyncAccountStatus();
      await _sources?.init();
      final cloudFavoriteCount =
          (status['favoriteCount'] as num?)?.toInt() ?? 0;
      final cloudHasFavorites = cloudFavoriteCount > 0;
      onProgress?.call('检查云端数据');
      final useCloudFavorites = firstSync && cloudHasFavorites;
      // 只在快照应用成功后移除旧收藏事件，下载期间新增的操作仍需上传。
      final superseded = useCloudFavorites
          ? await _pendingFavoriteUploads(account)
          : const <String>[];
      // Seed the full local list only when this account has never established a
      // favorite baseline (first login, empty cloud). Never re-queue every
      // favorite just because localCount > cloudCount — starring one song
      // would otherwise upload the entire list and stall the device.
      if (!useCloudFavorites) {
        await _ensureFavoriteBaseline(
          account,
          compactHistory: firstSync && status['favoriteCount'] == 0,
        );
      }
      if (firstSync && (status['hasCloudData'] == true || cloudHasFavorites)) {
        // New devices should land on the compacted cloud state first. Replaying
        // the full favorite.add/remove history makes the list grow then shrink.
        onProgress?.call('下载云端数据');
        await _bootstrapFromSnapshot(
          mergeLinks: !accountSwitched,
          account: account,
          preserveLocalFavoritesIfCloudEmpty: !cloudHasFavorites,
          requireFavorites: cloudHasFavorites,
          cursorScope: accountScope,
        );
        if (useCloudFavorites) {
          await outbox.removeProcessed(superseded);
        }
      } else if (firstSync && !accountSwitched) {
        await _queueLinks(account, sources, platforms);
      }
      if (firstSync && accountScope != null) {
        await identity.markLinkBaseline(accountScope);
      }
      // 首次合并已完成，待上传事件已持久化。必须在发出第一批前记录，
      // 否则重试时会把刚上传的部分收藏当成完整的云端快照。
      if (firstSync && accountId != null) {
        if (useCloudFavorites) await identity.markFavoriteBaseline(accountId);
        await identity.markFirstLoginCompleted(accountId);
        if (accountScope != null) {
          await identity.markLastSyncedAccount(accountScope);
        }
      }
      await identity.setState(account, SyncAccountState.syncing);
      onProgress?.call('上传本地变更');
      await push();
      onProgress?.call('应用其他设备变更');
      await _pullAll(cursorScope: accountScope);
      // 升级前已登录的设备先拉取删除和修改，再补传一次现有链接。
      if (accountScope != null &&
          !await identity.hasLinkBaseline(accountScope)) {
        if (await _queueLinks(account, sources, platforms)) await push();
        await identity.markLinkBaseline(accountScope);
      }
      await identity.markSynced(account);
      if (!firstSync && accountScope != null) {
        await identity.markLastSyncedAccount(accountScope);
      }
      await identity.markFirstLoginUsed();
      return await _currentReport(account, _playlists!);
    } catch (_) {
      await identity.setState(account, SyncAccountState.syncError);
      rethrow;
    }
  }

  Future<bool> _queueLinks(
    SyncAccount account,
    Iterable<CustomSource> scripts,
    Iterable<ImportedPlatform> entries,
  ) async {
    if (scripts.isEmpty && entries.isEmpty) return false;
    final pending = await outbox.load();
    final events = <SyncEvent>[];
    void add(String resource, String id, Map<String, dynamic> payload) {
      if (pending.any(
        (e) =>
            (e.accountId == null || e.accountId == account.accountId) &&
            e.entityId == id &&
            e.eventType.startsWith('$resource.'),
      )) {
        return;
      }
      final key = sha256.convert(
        utf8.encode('${account.accountId}|${account.deviceId}|$resource|$id'),
      );
      events.add(
        SyncEvent(
          eventId: 'evt_link_$key',
          localUserId: account.localUserId,
          deviceId: account.deviceId,
          accountId: account.accountId,
          eventType: '$resource.upsert',
          entityId: id,
          payload: payload,
          createdAt: DateTime.now().toUtc(),
        ),
      );
    }

    for (final item in scripts) {
      if (item.sourceUrl?.isNotEmpty == true) {
        add('custom_source', item.id, {
          'source': item.copyWith(isEnabled: false).toJson(),
        });
      }
    }
    for (final item in entries) {
      if (item.url.isNotEmpty) {
        add('platform_api', item.id, _platformPayload(item));
      }
    }
    await outbox.appendAll(events);
    return events.isNotEmpty;
  }

  Future<void> _ensureFavoriteBaseline(
    SyncAccount account, {
    required bool compactHistory,
  }) async {
    final accountId = account.accountId;
    final service = _playlists;
    if (accountId == null || service == null) return;
    if (await identity.hasFavoriteBaseline(accountId)) return;
    await service.init();
    // An empty cloud needs the current list in playlist order, not the entire
    // anonymous add/remove history followed by a second copy of that list.
    final superseded = compactHistory
        ? (await _pendingFavoriteUploads(account)).toSet()
        : const <String>{};
    final favorites = await service.getAllSongs('favorites');
    final baseline = <SyncEvent>[];
    for (final song in favorites) {
      if (baseline.length % _batchLimit == 0) {
        onProgress?.call('准备上传收藏：${baseline.length}/${favorites.length} 首');
        await Future<void>.delayed(Duration.zero);
      }
      final key = song.identityKey;
      final digest = sha256
          .convert(utf8.encode('$accountId|$key'))
          .toString()
          .substring(0, 32);
      baseline.add(
        SyncEvent(
          eventId: 'evt_favbase_$digest',
          localUserId: account.localUserId,
          deviceId: account.deviceId,
          accountId: accountId,
          eventType: 'favorite.add',
          entityId: key,
          payload: {'playlistId': 'favorites', 'song': song.toJson()},
          createdAt: DateTime.now().toUtc(),
        ),
      );
    }
    if (compactHistory) {
      await outbox.prependBaseline(baseline, superseded: superseded);
    } else {
      await outbox.appendAll(baseline);
    }
    await identity.markFavoriteBaseline(accountId);
  }

  Future<List<String>> _pendingFavoriteUploads(SyncAccount account) async {
    final events = await outbox.load();
    return [
      for (final event in events)
        if ((event.accountId == account.accountId || event.accountId == null) &&
            (event.eventType == 'favorite.add' ||
                event.eventType == 'favorite.remove'))
          event.eventId,
    ];
  }

  Future<void> _clearLocalFavorites() async {
    final service = _playlists;
    if (service == null) return;
    await service.withoutSyncRecording(() async {
      final playlists = [
        for (final playlist in await service.getAllPlaylists())
          playlist.id == 'favorites'
              ? playlist.copyWith(songs: const [])
              : playlist,
      ];
      await service.replaceAll(playlists, syncable: false);
    });
  }

  Future<void> fullResync() async {
    if (!api.isLoggedIn) return;
    await _bootstrapFromSnapshot();
    await _pullAll();
    await identity.markSynced(await identity.load());
  }

  Future<void> _bootstrapFromSnapshot({
    bool mergeLinks = false,
    SyncAccount? account,
    bool preserveLocalFavoritesIfCloudEmpty = false,
    bool requireFavorites = false,
    String? cursorScope,
  }) async {
    final scope =
        cursorScope ??
        _accountScope(
          (await identity.load()).accountId ?? api.accountId ?? api.username,
        );
    final snapshot = await api.fetchSyncSnapshot();
    final snapshotCursor = snapshot['cursor'];
    if (snapshotCursor is! int || snapshotCursor < 0) {
      throw const FormatException('云端快照缺少有效同步进度');
    }
    final merged = Map<String, dynamic>.of(snapshot);
    if (mergeLinks && account != null) {
      final remoteSources = (snapshot['sources'] as List?) ?? const [];
      final remotePlatforms = (snapshot['platforms'] as List?) ?? const [];
      final localScripts = sources
          .where(
            (s) =>
                s.sourceUrl?.isNotEmpty == true &&
                !remoteSources.whereType<Map>().any(
                  (r) => r['id'] == s.id || r['sourceUrl'] == s.sourceUrl,
                ),
          )
          .toList();
      final localPlatforms = platforms
          .where(
            (p) =>
                p.url.isNotEmpty &&
                !remotePlatforms.whereType<Map>().any(
                  (r) => r['api'] is Map && r['api']['platform'] == p.id,
                ),
          )
          .toList();
      await _queueLinks(account, localScripts, localPlatforms);
      if (snapshot['sources'] is List && localScripts.isNotEmpty) {
        merged['sources'] = [
          ...remoteSources,
          for (final s in localScripts) s.toJson(),
        ];
      }
      if (snapshot['platforms'] is List && localPlatforms.isNotEmpty) {
        merged['platforms'] = [
          ...remotePlatforms,
          for (final p in localPlatforms) p.toJson(),
        ];
      }
    }
    await _applySnapshot(
      merged,
      requireFavorites: requireFavorites,
      preserveLocalFavoritesIfCloudEmpty: preserveLocalFavoritesIfCloudEmpty,
    );
    await cursor.write(snapshotCursor, scope: scope);
  }

  CustomSource _mergeSource(CustomSource remote, CustomSource? local) {
    if (local == null) return remote.copyWith(isEnabled: false);
    if (remote.needsDownload) {
      return local.copyWith(sourceUrl: remote.sourceUrl);
    }
    return remote.copyWith(isEnabled: local.isEnabled);
  }

  Future<void> _applySnapshot(
    Map<String, dynamic> snapshot, {
    required bool requireFavorites,
    bool preserveLocalFavoritesIfCloudEmpty = false,
  }) async {
    final service = _playlists;
    if (service == null ||
        _ratings == null ||
        _sources == null ||
        _settingApplier == null) {
      throw StateError('同步目标尚未初始化');
    }
    final rawPlaylists = snapshot['playlists'];
    if (rawPlaylists is! List) {
      throw const FormatException('sync snapshot playlists invalid');
    }
    final playlists = <Playlist>[];
    for (final raw in rawPlaylists) {
      if (raw is! Map || raw['songs'] is! List) {
        throw const FormatException('云端歌单快照不完整');
      }
      final map = Map<String, dynamic>.from(raw);
      final songs = [
        for (final rawSong in map['songs'] as List)
          _snapshotSong(rawSong) ?? (throw const FormatException('云端歌单歌曲无效')),
      ];
      final id = map['id']?.toString() ?? '';
      if (id.isEmpty) throw const FormatException('云端歌单缺少 ID');
      playlists.add(
        Playlist(
          id: id == 'love' ? 'favorites' : id,
          name: map['name']?.toString() ?? id,
          songs: songs,
          createdAt: DateTime.now().toUtc(),
          updatedAt: DateTime.now().toUtc(),
        ),
      );
    }
    final snapshotFavorites = playlists.where(
      (playlist) => playlist.id == 'favorites',
    );
    final snapshotFavoriteCount = snapshotFavorites.fold<int>(
      0,
      (count, playlist) => count + playlist.songs.length,
    );
    if (requireFavorites && snapshotFavoriteCount == 0) {
      throw StateError('云端收藏与快照不一致，已保留本机收藏');
    }
    final localFavoriteCount = service.favorites?.songCount ?? 0;
    if (preserveLocalFavoritesIfCloudEmpty &&
        snapshotFavoriteCount == 0 &&
        localFavoriteCount > 0) {
      // replaceAll rebuilds missing system playlists as empty, so omitting
      // favorites would wipe the local list we still need to upload.
      playlists.removeWhere((playlist) => playlist.id == 'favorites');
      final localFavorites = service.favorites;
      if (localFavorites != null) {
        playlists.add(
          localFavorites.copyWith(
            songs: await service.getAllSongs('favorites'),
          ),
        );
      }
    }
    await service.replaceFromCloud(playlists);
    onApplyingRemote?.call(true);
    try {
      final settings = snapshot['settings'];
      if (settings is Map) {
        for (final entry in settings.entries) {
          final key = entry.key.toString();
          // 仅本地的键（主题深浅色、音量、桌面歌词、自建服务地址、均衡器）
          // 即使被更老的客户端写进云端，也不回灌到这台设备。
          if (kLocalOnlySettingKeys.contains(key)) continue;
          await _settingApplier!(key, entry.value.toString());
        }
      }
      final sources = snapshot['sources'];
      if (sources is List) {
        // 快照同步也只同步"源定义"：本地已存在的源保留本地启用状态，
        // 新增源默认禁用（启用状态是设备本地偏好）。
        final existingById = {for (final s in _sources!.sources) s.id: s};
        await _sources!.replaceAllSources([
          for (final raw in sources)
            if (raw is Map)
              () {
                final remote = CustomSource.fromJson(
                  Map<String, dynamic>.from(raw),
                );
                return _mergeSource(remote, existingById[remote.id]);
              }(),
        ]);
      }
      final platforms = snapshot['platforms'];
      if (platforms is List && _platforms != null) {
        // 快照里带了平台列表就以它为准；空列表同样有效——那意味着用户在其
        // 他设备上把所有导入平台都删了，这边也该跟着清空。字段不全的记录
        // 由 ImportedPlatform.fromJson 跳过，不让一条坏数据拖垮整份配置。
        await _platforms!.applyRemoteSnapshot(
          platforms
              .map(ImportedPlatform.fromJson)
              .whereType<ImportedPlatform>()
              .toList(growable: false),
        );
      }
    } finally {
      onApplyingRemote?.call(false);
    }
    final ratings = snapshot['ratings'];
    if (ratings is Map) {
      for (final entry in ratings.entries) {
        await _ratings!.applyRemote(
          entry.key.toString(),
          (entry.value as num).toInt(),
        );
      }
    }
  }

  Future<void> _pullAll({String? cursorScope}) async {
    while (true) {
      final result = await pull(cursorScope: cursorScope);
      if (result['hasMore'] != true) return;
    }
  }

  Future<void> logout({
    bool clearLocalData = false,
    bool Function()? stillCurrent,
  }) async {
    final account = await identity.load();
    final scope = _accountScope(
      account.accountId ?? api.accountId ?? api.username,
    );
    if (stillCurrent != null && !stillCurrent()) return;
    if (clearLocalData) {
      if (stillCurrent != null && !stillCurrent()) return;
      final events = await outbox.load();
      await outbox.removeProcessed(events.map((event) => event.eventId));
      if (stillCurrent != null && !stillCurrent()) return;
      await _playlists?.clearSyncableData();
      await _ratings?.clear();
    }
    if (stillCurrent != null && !stillCurrent()) return;
    await cursor.clear(scope: scope);
    await identity.returnToAnonymous(account);
  }

  Future<Map<String, dynamic>> pull({String? cursorScope}) async {
    if (!api.isLoggedIn) return const {};
    final scope =
        cursorScope ??
        _accountScope(
          (await identity.load()).accountId ?? api.accountId ?? api.username,
        );
    final previous = await cursor.read(scope: scope);
    final result = await api.pullSyncEvents(cursor: previous);
    final next = result['cursor'];
    final events = result['events'];
    if (next is! int ||
        events is! List ||
        result['hasMore'] is! bool ||
        (events.isEmpty
            ? next != previous || result['hasMore'] == true
            : next <= previous)) {
      throw const FormatException('云端同步分页异常，已保留上次进度');
    }
    final applied = await applyPulledEvents(events);
    if (!applied) throw StateError('同步数据尚未准备好，Cursor 未推进');
    if (next != previous) await cursor.write(next, scope: scope);
    return result;
  }

  Future<bool> applyPulledEvents(dynamic raw) async {
    final service = _playlists;
    if (raw is! List) return false;
    if (service == null ||
        _ratings == null ||
        _settingApplier == null ||
        _sources == null) {
      return false;
    }
    Future<void> apply() async {
      await _applyFavoriteBatch(service, raw);
      for (final item in raw) {
        if (item is! Map) continue;
        final event = Map<String, dynamic>.from(item);
        if (event['eventType'] == 'favorite.add' ||
            event['eventType'] == 'favorite.remove') {
          continue;
        }
        await _applyEvent(service, event);
      }
    }

    onApplyingRemote?.call(true);
    try {
      await service.withoutSyncRecording(apply);
    } finally {
      onApplyingRemote?.call(false);
    }
    return true;
  }

  Future<void> _applyFavoriteBatch(
    PlaylistService service,
    List<dynamic> raw,
  ) async {
    if (service.favorites == null ||
        !raw.any(
          (item) =>
              item is Map &&
              (item['eventType'] == 'favorite.add' ||
                  item['eventType'] == 'favorite.remove'),
        )) {
      return;
    }
    final songs = [...await service.getAllSongs('favorites')];
    // Most events after the first upload are echoes of songs already present.
    final keys = songs.map((song) => song.identityKey).toSet();
    var changed = false;
    for (final item in raw) {
      if (item is! Map) continue;
      final event = Map<String, dynamic>.from(item);
      final type = event['eventType']?.toString();
      if (type == 'favorite.add') {
        if (keys.contains(event['entityId'])) continue;
        final payload = event['payload'];
        final data = payload is Map
            ? Map<String, dynamic>.from(payload)
            : const <String, dynamic>{};
        final song = _song(data['song']);
        if (song != null &&
            !keys.contains(song.identityKey) &&
            !songs.any((item) => item.isSameCatalogTrack(song))) {
          changed = true;
          keys.add(song.identityKey);
          songs.insert(
            0,
            song.copyWith(
              playlistItemId:
                  song.playlistItemId ?? event['entityId']?.toString(),
            ),
          );
        }
      } else if (type == 'favorite.remove') {
        final payload = event['payload'];
        final data = payload is Map
            ? Map<String, dynamic>.from(payload)
            : const <String, dynamic>{};
        final removed = _song(data['song']);
        final entityId = event['entityId']?.toString() ?? '';
        songs.removeWhere((song) {
          final matches = removed != null
              ? song.isSameCatalogTrack(removed)
              : song.matchesCollectionId(entityId);
          if (matches) {
            changed = true;
            keys.remove(song.identityKey);
          }
          return matches;
        });
      }
    }
    if (!changed) return;
    await service.replaceAll([
      for (final playlist in await service.getAllPlaylists())
        playlist.id == 'favorites'
            ? playlist.copyWith(songs: List.unmodifiable(songs))
            : playlist,
    ], syncable: false);
  }

  Future<void> _applyEvent(
    PlaylistService? service,
    Map<String, dynamic> event,
  ) async {
    final type = event['eventType']?.toString();
    final entityId = event['entityId']?.toString() ?? '';
    final payload = event['payload'];
    final data = payload is Map
        ? Map<String, dynamic>.from(payload)
        : const <String, dynamic>{};
    switch (type) {
      case 'favorite.add':
        if (service == null) return;
        final song = _song(data['song']);
        if (song != null) {
          await service.addSongToPlaylist(
            'favorites',
            song,
            playlistItemId: song.playlistItemId,
          );
        }
      case 'favorite.remove':
        if (service == null) return;
        final removed = _song(data['song']);
        await service.removeSongFromPlaylist(
          'favorites',
          removed?.identityKey ?? entityId,
        );
      case 'playlist.create':
        if (service == null) return;
        if (service.getPlaylist(entityId) == null) {
          await service.createPlaylist(
            id: entityId,
            name: data['name']?.toString() ?? entityId,
            description: data['description']?.toString(),
          );
        }
      case 'playlist.rename':
        if (service == null) return;
        if (service.getPlaylist(entityId) != null) {
          await service.updatePlaylist(
            id: entityId,
            name: data['name']?.toString(),
            description: data['description']?.toString(),
            coverUrl: data['coverUrl']?.toString(),
          );
        }
      case 'playlist.delete':
        if (service == null) return;
        if (service.getPlaylist(entityId) != null) {
          await service.deletePlaylist(entityId);
        }
      case 'playlist_item.add':
        if (service == null) return;
        final playlistId = data['playlistId']?.toString() ?? '';
        final song = _song(data['song']);
        if (playlistId.isNotEmpty &&
            song != null &&
            service.getPlaylist(playlistId) != null) {
          await service.addSongToPlaylist(
            playlistId,
            song,
            playlistItemId: song.playlistItemId,
          );
        }
      case 'playlist_item.remove':
        if (service == null) return;
        final playlistId = data['playlistId']?.toString() ?? '';
        final songId = data['songId']?.toString() ?? '';
        if (playlistId.isNotEmpty) {
          await service.removeSongFromPlaylist(playlistId, songId);
        }
      case 'playlist_item.move':
        if (service == null) return;
        final playlistId = data['playlistId']?.toString() ?? '';
        final songId = data['songId']?.toString() ?? '';
        final target = (data['index'] as num?)?.toInt();
        final playlist = service.getPlaylist(playlistId);
        if (playlist != null && target != null) {
          final old = playlist.songs.indexWhere(
            (song) => song.identityKey == songId,
          );
          if (old >= 0) {
            await service.sortSongsInPlaylist(
              playlistId,
              oldIndex: old,
              newIndex: target,
            );
          }
        }
      case 'rating.set':
        final rating = (data['rating'] as num?)?.toInt();
        if (rating != null && _ratings != null) {
          await _ratings!.applyRemote(entityId, rating);
        }
      case 'rating.remove':
        if (_ratings != null) await _ratings!.remove(entityId);
      case 'setting.set':
        final value = data['value']?.toString();
        if (value != null && !kLocalOnlySettingKeys.contains(entityId)) {
          await _settingApplier!(entityId, value);
        }
      case 'custom_source.upsert':
        final raw = data['source'];
        if (raw is Map) {
          final source = CustomSource.fromJson(Map<String, dynamic>.from(raw));
          // 启用状态是设备本地偏好：同步只同步"源定义"。
          // - 本地已有同 id 源：保留本地启用状态（避免远端 isEnabled
          //   默认值把本地已禁用的源重新启用，也避免"三个源同时启用"）；
          // - 本地没有该源：默认禁用，由用户显式启用。
          final merged = [
            for (final existing in _sources!.sources)
              if (existing.id == source.id)
                _mergeSource(source, existing)
              else
                existing,
            if (!_sources!.sources.any((item) => item.id == source.id))
              source.copyWith(isEnabled: false),
          ];
          // Preserve the server timestamp exactly. updateSource() intentionally
          // stamps DateTime.now() for user edits and would cause devices to
          // endlessly echo the same source as a new event.
          await _sources!.replaceAllSources(merged);
        }
      case 'custom_source.remove':
        await _sources!.deleteSource(entityId);
      case 'platform_api.upsert':
        if (_platforms == null) return;
        final parsed = ImportedPlatform.fromJson(data);
        if (parsed != null) await _platforms!.upsertRemote(parsed);
      case 'platform_api.remove':
        if (_platforms == null) return;
        await _platforms!.removeRemote(entityId);
    }
  }

  MusicItem? _song(dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    try {
      return decodeCloudSong(map);
    } catch (_) {
      try {
        return MusicItem.fromJson(map);
      } catch (_) {
        return null;
      }
    }
  }

  MusicItem? _snapshotSong(dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final songmid = map['songmid']?.toString() ?? '';
    final hash = map['hash']?.toString() ?? '';
    final rowId = map['id'];
    if (songmid.isNotEmpty || hash.isNotEmpty) {
      map['id'] = songmid.isNotEmpty ? songmid : hash;
    } else if (rowId != null) {
      map['id'] = rowId.toString();
    }
    if (map['platform'] == null && map['source'] != null) {
      map['platform'] = map['source'];
    }
    if (map['artwork'] == null && map['img'] != null) {
      map['artwork'] = map['img'];
    }
    if (map['album'] == null && map['albumName'] != null) {
      map['album'] = map['albumName'];
    }
    final duration = parseFlexibleDuration(map['duration']);
    final resolved = duration > Duration.zero
        ? duration
        : parseFlexibleDuration(map['interval']);
    if (resolved > Duration.zero) {
      map['duration'] = resolved.inSeconds;
    } else if (map['duration'] is String) {
      map['duration'] = int.tryParse(map['duration'] as String) ?? 0;
    }
    return _song(map);
  }
}
