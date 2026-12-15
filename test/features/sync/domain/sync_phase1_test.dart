import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koyze/core/logging/app_log.dart';
import 'package:koyze/features/cloud/domain/cloud_api_client.dart';
import 'package:koyze/features/sync/data/sync_cursor_store.dart';
import 'package:koyze/features/sync/data/sync_identity_store.dart';
import 'package:koyze/features/sync/data/sync_outbox_repository.dart';
import 'package:koyze/features/sync/domain/sync_account.dart';
import 'package:koyze/features/sync/domain/sync_event.dart';
import 'package:koyze/features/sync/domain/sync_phase1_service.dart';
import 'package:koyze/features/sync/domain/sync_state_machine.dart';
import 'package:koyze/features/sync/presentation/cloud_sync_provider.dart';
import 'package:koyze/features/custom_source/domain/custom_source.dart';
import 'package:koyze/features/custom_source/domain/custom_source_service.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/playlist/data/playlist_repository.dart';
import 'package:koyze/features/playlist/domain/playlist.dart';
import 'package:koyze/features/playlist/domain/playlist_service.dart';
import 'package:koyze/features/sync/domain/rating_store.dart';
import 'package:koyze/core/storage/storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'first sync bootstraps from a snapshot instead of replaying history',
    () {
      final source = File(
        'lib/features/sync/domain/sync_phase1_service.dart',
      ).readAsStringSync();
      expect(source, contains('_bootstrapFromSnapshot()'));
      expect(source, contains('_snapshotSong'));
      expect(source, contains('snapshotFavoriteCount == 0 &&'));
      expect(source, contains('localFavoriteCount > 0'));
      expect(source, contains('_clearLocalFavorites'));
      expect(source, contains('preserveLocalFavoritesIfCloudEmpty'));
      expect(
        source,
        isNot(contains('cloudFavoriteCount < localFavoriteCount')),
      );
      expect(source, isNot(contains('if (firstSync) await cursor.clear();')));
      expect(
        source,
        contains('New devices should land on the compacted cloud state first'),
      );
    },
  );

  test(
    'identity store creates stable anonymous and device identities',
    () async {
      final store = SyncIdentityStore(
        preferences: SharedPreferences.getInstance,
      );
      final first = await store.load();
      final second = await store.load();

      expect(first.localUserId, startsWith('local_'));
      expect(first.deviceId, startsWith('device_'));
      expect(second.localUserId, first.localUserId);
      expect(second.deviceId, first.deviceId);
      expect(first.state, SyncAccountState.anonymous);
    },
  );

  test('first login completion is remembered per account', () async {
    final store = SyncIdentityStore(preferences: SharedPreferences.getInstance);
    expect(await store.hasCompletedFirstLogin('acct_1'), isFalse);
    await store.markFirstLoginCompleted('acct_1');
    expect(await store.hasCompletedFirstLogin('acct_1'), isTrue);
    expect(await store.hasCompletedFirstLogin('acct_2'), isFalse);

    final account = await store.load();
    await store.returnToAnonymous(account);
    expect(await store.hasCompletedFirstLogin('acct_1'), isTrue);
    expect(await store.hasUsedFirstLogin(), isFalse);
    await store.markFirstLoginUsed();
    expect(await store.hasUsedFirstLogin(), isTrue);
  });

  test('event round trip preserves payload and identity fields', () {
    final event = SyncEvent(
      eventId: 'evt_1',
      localUserId: 'local_1',
      deviceId: 'device_1',
      eventType: 'favorite.add',
      entityId: 'song_1',
      payload: {'source': 'tx'},
      createdAt: DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true),
    );

    final decoded = SyncEvent.fromJson(event.toJson());
    expect(decoded.eventId, event.eventId);
    expect(decoded.deviceId, event.deviceId);
    expect(decoded.accountId, event.accountId);
    expect(decoded.payload, event.payload);
    expect(decoded.createdAt, event.createdAt);
  });

  syncSourceEnablementTests();

  test(
    'outbox append is idempotent and removes accepted events only',
    () async {
      final repo = SyncOutboxRepository(
        preferences: SharedPreferences.getInstance,
      );
      SyncEvent event(String id) => SyncEvent(
        eventId: id,
        localUserId: 'local_1',
        deviceId: 'device_1',
        eventType: 'favorite.add',
        entityId: id,
        payload: const {},
        createdAt: DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true),
      );

      await repo.append(event('evt_1'));
      await repo.append(event('evt_1'));
      await repo.append(event('evt_2'));
      expect((await repo.load()).map((item) => item.eventId), [
        'evt_1',
        'evt_2',
      ]);

      await repo.removeProcessed(['evt_1']);
      expect((await repo.load()).map((item) => item.eventId), ['evt_2']);
    },
  );

  test('cursor store persists non-negative cursor', () async {
    final store = SyncCursorStore(preferences: SharedPreferences.getInstance);
    expect(await store.read(), 0);
    await store.write(12);
    expect(await store.read(), 12);
    expect(() => store.write(-1), throwsArgumentError);
  });

  test(
    'pushLocalEventsOnly uploads queued favorite events without full sync',
    () async {
      final api = _PushOnlyCloudApi();
      final outbox = SyncOutboxRepository(
        preferences: SharedPreferences.getInstance,
      );
      final service = SyncPhase1Service(api: api, outbox: outbox);
      final recorded = <SyncEvent>[];
      service.onLocalEventRecorded = recorded.add;

      await service.enqueue(
        eventType: 'favorite.add',
        entityId: 'tx:tx:song_1',
        payload: const {'playlistId': 'favorites'},
      );

      expect(recorded.single.eventType, 'favorite.add');
      final report = await service.pushLocalEventsOnly();

      expect(api.fetchAccountStatusCalls, 0);
      expect(api.pullCalls, 0);
      expect(api.pushedEvents.single['eventType'], 'favorite.add');
      expect(api.pushedEvents.single['entityId'], 'tx:tx:song_1');
      expect(await outbox.load(), isEmpty);
      expect(report?.counts, {'收藏': 1});
    },
  );

  test(
    'oversized event is quarantined instead of stalling the queue',
    () async {
      final api = _PushOnlyCloudApi();
      final outbox = SyncOutboxRepository(
        preferences: SharedPreferences.getInstance,
      );
      final service = SyncPhase1Service(api: api, outbox: outbox);
      final log = AppLog.instance..start(installHooks: false);
      addTearDown(() {
        log.stop();
        log.clear();
      });

      await service.enqueue(
        eventType: 'favorite.add',
        entityId: 'tx:tx:song_1',
        payload: const {'playlistId': 'favorites'},
      );
      // 单条事件上限 1.5 MiB，而音源脚本的导入上限是 2 MiB，所以超限是
      // 真实可达的状态。修复前这里会抛 StateError，排在它后面的收藏一条
      // 都传不上去，而且每轮重试都卡在同一条。
      await outbox.append(
        SyncEvent(
          eventId: 'evt_huge',
          localUserId: 'local_1',
          deviceId: 'device_1',
          eventType: 'custom_source.upsert',
          entityId: 'src_huge',
          payload: {
            'source': {
              'id': 'src_huge',
              'name': 'Huge',
              'description': '',
              'version': '1.0.0',
              'author': 'local',
              'script': 'a' * (1700 * 1024),
              'createdAt': '2026-01-01T00:00:00.000Z',
              'updatedAt': '2026-01-01T00:00:00.000Z',
            },
          },
          createdAt: DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true),
        ),
      );
      await service.enqueue(
        eventType: 'favorite.add',
        entityId: 'tx:tx:song_2',
        payload: const {'playlistId': 'favorites'},
      );

      final report = await service.pushLocalEventsOnly();

      // 超限事件前后的小事件都必须照常上传。
      expect(api.pushedEvents.map((event) => event['entityId']), [
        'tx:tx:song_1',
        'tx:tx:song_2',
      ]);
      expect(report?.counts, {'收藏': 2});
      // 超限事件被移出队列：留着只会在每次重试时重新失败，而它永远不会变小。
      expect(await outbox.load(), isEmpty);
      expect(
        log.entries.value.map((entry) => entry.message).join('\n'),
        contains('跳过 1 条超大事件'),
      );
    },
  );

  test(
    'server-rejected event is quarantined and the rest of its batch still uploads',
    () async {
      final api = _RejectingCloudApi(rejectEntityId: 'bad_setting');
      final outbox = SyncOutboxRepository(
        preferences: SharedPreferences.getInstance,
      );
      final service = SyncPhase1Service(api: api, outbox: outbox);

      // 一条会被服务端判为 payload 非法的事件，夹在两条正常事件中间。
      await service.enqueue(
        eventType: 'favorite.add',
        entityId: 'tx:tx:song_1',
        payload: const {'playlistId': 'favorites'},
      );
      await service.enqueue(
        eventType: 'setting.set',
        entityId: 'bad_setting',
        payload: const {'value': 'x'},
      );
      await service.enqueue(
        eventType: 'favorite.add',
        entityId: 'tx:tx:song_2',
        payload: const {'playlistId': 'favorites'},
      );

      final report = await service.pushLocalEventsOnly();

      // 坏事件被摘掉，两条正常事件照常落库，队列清空。
      expect(
        api.pushedEntityIds,
        containsAll(['tx:tx:song_1', 'tx:tx:song_2']),
      );
      expect(api.pushedEntityIds, isNot(contains('bad_setting')));
      expect(report?.counts, {'收藏': 2});
      expect(await outbox.load(), isEmpty);
    },
  );

  test(
    'first login with cloud favorites replaces local favorites and skips upload',
    () async {
      final local = _song('local-1', 'Local Song');
      final cloud = _song('cloud-1', 'Cloud Song');
      final harness = await _FirstLoginHarness.create(
        localFavorites: [local],
        status: const {'hasCloudData': true, 'favoriteCount': 1},
        snapshot: _favoriteSnapshot([cloud], cursor: 12),
      );
      await harness.phase1.enqueue(
        eventType: 'favorite.add',
        entityId: local.identityKey,
        payload: {'playlistId': 'favorites', 'song': local.toJson()},
      );

      await harness.phase1.sync();

      expect(
        (await harness.playlists.getAllSongs(
          'favorites',
        )).map((song) => song.id),
        ['cloud-1'],
      );
      expect(
        harness.api.pushedEvents.where(
          (event) => event['eventType'] == 'favorite.add',
        ),
        isEmpty,
      );
      expect(harness.api.snapshotCalls, 1);
      expect(await harness.outbox.load(), isEmpty);
      expect(await harness.identity.hasFavoriteBaseline('acct_1'), isTrue);
    },
  );

  test(
    'first login with empty cloud favorites uploads local favorites',
    () async {
      final local = _song('local-2', 'Keep Local');
      final harness = await _FirstLoginHarness.create(
        localFavorites: [local],
        status: const {'hasCloudData': true, 'favoriteCount': 0},
        snapshot: _favoriteSnapshot(const [], cursor: 3),
      );

      await harness.phase1.sync();

      expect(
        (await harness.playlists.getAllSongs(
          'favorites',
        )).map((song) => song.id),
        ['local-2'],
      );
      expect(
        harness.api.pushedEvents.map((event) => event['eventType']),
        contains('favorite.add'),
      );
      expect(
        harness.api.pushedEvents.map((event) => event['entityId']),
        contains(local.identityKey),
      );
      expect(harness.api.snapshotCalls, 1);
    },
  );

  test(
    'later incremental sync does not clear local favorites when cloud has some',
    () async {
      final cloud = _song('cloud-3', 'Cloud Keep');
      final later = _song('local-3', 'Added After Login');
      final harness = await _FirstLoginHarness.create(
        localFavorites: [_song('stale-local', 'Stale')],
        status: const {'hasCloudData': true, 'favoriteCount': 1},
        snapshot: _favoriteSnapshot([cloud], cursor: 20),
      );

      await harness.phase1.sync();
      expect(
        (await harness.playlists.getAllSongs(
          'favorites',
        )).map((song) => song.id),
        ['cloud-3'],
      );

      harness.api.snapshotCalls = 0;
      harness.api.pushedEvents.clear();
      await harness.playlists.addSongToPlaylist('favorites', later);
      await harness.phase1.enqueue(
        eventType: 'favorite.add',
        entityId: later.identityKey,
        payload: {'playlistId': 'favorites', 'song': later.toJson()},
      );

      await harness.phase1.sync();

      expect(
        (await harness.playlists.getAllSongs(
          'favorites',
        )).map((song) => song.id),
        ['local-3', 'cloud-3'],
      );
      expect(harness.api.snapshotCalls, 0);
      expect(
        harness.api.pushedEvents.map((event) => event['entityId']),
        contains(later.identityKey),
      );
    },
  );

  test('超大链接音源保留原脚本，新设备可持久化待下载链接', () async {
    final h = await _FirstLoginHarness.create(
      localFavorites: const [],
      status: const {},
      snapshot: const {},
    );
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final service = CustomSourceService(storage: storage);
    addTearDown(service.dispose);
    h.phase1.attachSources(service);
    const link = 'https://example.org/large.js';
    final script = '/* @name Large */\n//${'a' * (1700 * 1024)}';
    await service.importLxMusicScriptWithResult(script, sourceUrl: link);
    await h.phase1.recordSource(service.sources.single);
    await h.phase1.sync();
    final event = h.api.pushedEvents.single;
    expect(event['payload']['source']['script'], isEmpty);
    expect(await h.outbox.load(), isEmpty);
    await h.phase1.applyPulledEvents([event]);
    expect(service.sources.single.script, script);
    await service.replaceAllSources([]);
    await h.phase1.applyPulledEvents([event]);
    final restored = CustomSourceService(storage: storage);
    addTearDown(restored.dispose);
    await restored.init();
    expect(restored.sources.single.sourceUrl, link);
    expect(restored.sources.single.needsDownload, isTrue);
    expect(await restored.toggleSource(restored.sources.single.id), isFalse);
    await restored.applySourceScript(restored.sources.single, script);
    expect(restored.sources.single.needsDownload, isFalse);
    expect(restored.sources.single.isEnabled, isFalse);
  });

  test('首次同步保留本机链接音源，补传一次并在新设备上恢复链接', () async {
    final h = await _FirstLoginHarness.create(
      localFavorites: const [],
      status: const {'hasCloudData': true, 'favoriteCount': 0},
      snapshot: _favoriteSnapshot(const [], cursor: 1),
    );
    final service = CustomSourceService(
      storage: StorageService.forTesting(await SharedPreferences.getInstance()),
    );
    await service.init();
    addTearDown(service.dispose);
    h.phase1.attachSources(service);
    const link = 'https://example.org/music.js';
    await service.importLxMusicScriptWithResult(
      '/* @name Test */\nvar i=1;',
      sourceUrl: link,
    );
    expect(service.sources.single.isEnabled, isTrue);
    await h.phase1.sync();
    await h.phase1.sync();
    expect(service.sources.single.sourceUrl, link);
    expect(service.sources.single.isEnabled, isTrue);
    final event = h.api.pushedEvents.single;
    expect(event['eventType'], 'custom_source.upsert');
    expect(event['payload']['source']['sourceUrl'], link);
    expect(event['payload']['source']['isEnabled'], isFalse);
    await service.replaceAllSources([]);
    await h.phase1.applyPulledEvents([event]);
    expect(service.sources.single.sourceUrl, link);
    expect(service.sources.single.isEnabled, isFalse);
  });

  test('增量上传收藏和取消收藏后，同步页保留各项总数', () async {
    final h = await _FirstLoginHarness.create(
      localFavorites: [_song('a', 'A'), _song('b', 'B')],
      status: const {'hasCloudData': false, 'favoriteCount': 0},
      snapshot: const {},
    );
    await h.playlists.createPlaylist(name: '旅行');
    final notifier = CloudSyncNotifier(phase1: h.phase1, loggedIn: () => true);
    addTearDown(notifier.dispose);
    h.phase1.onLocalEventRecorded = notifier.localEventRecorded;
    h.phase1.onProgress = notifier.onProgress;
    await notifier.sync();
    final totals = notifier.value.report!.counts;
    expect(totals['收藏歌曲'], 2);
    expect(totals['普通歌单'], 1);
    h.api.pushedEvents.clear();

    final song = _song('c', 'C');
    await h.playlists.addSongToPlaylist('favorites', song);
    await h.phase1.enqueue(
      eventType: 'favorite.add',
      entityId: song.identityKey,
      payload: {'playlistId': 'favorites', 'song': song.toJson()},
    );
    await notifier.sync();
    expect(notifier.value.report?.counts, {...totals, '收藏歌曲': 3});
    expect(h.api.pushedEvents.single['eventType'], 'favorite.add');

    await h.playlists.removeSongFromPlaylist('favorites', song.identityKey);
    await h.phase1.enqueue(
      eventType: 'favorite.remove',
      entityId: song.identityKey,
      payload: {'playlistId': 'favorites', 'songId': song.identityKey},
    );
    await notifier.sync();
    expect(notifier.value.report?.counts, totals);
    expect(h.api.pushedEvents.last['eventType'], 'favorite.remove');
    expect(h.api.pushedEvents, hasLength(2));
    expect(h.api.snapshotCalls, 0);
  });

  test(
    'starring one song after login uploads only that favorite event',
    () async {
      final cloudA = _song('cloud-a', 'Cloud A');
      final cloudB = _song('cloud-b', 'Cloud B');
      final starred = _song('starred-1', 'Just Starred');
      final harness = await _FirstLoginHarness.create(
        localFavorites: [_song('stale-local', 'Stale')],
        status: const {'hasCloudData': true, 'favoriteCount': 2},
        snapshot: _favoriteSnapshot([cloudA, cloudB], cursor: 20),
      );

      await harness.phase1.sync();
      expect(
        (await harness.playlists.getAllSongs(
          'favorites',
        )).map((song) => song.id),
        ['cloud-a', 'cloud-b'],
      );

      harness.api.snapshotCalls = 0;
      harness.api.pushedEvents.clear();
      await harness.playlists.addSongToPlaylist('favorites', starred);
      await harness.phase1.enqueue(
        eventType: 'favorite.add',
        entityId: starred.identityKey,
        payload: {'playlistId': 'favorites', 'song': starred.toJson()},
      );

      await harness.phase1.sync();

      final favoriteAdds = harness.api.pushedEvents
          .where((event) => event['eventType'] == 'favorite.add')
          .toList(growable: false);
      expect(harness.api.snapshotCalls, 0);
      expect(favoriteAdds, hasLength(1));
      expect(favoriteAdds.single['entityId'], starred.identityKey);
      expect(
        favoriteAdds.single['eventId']?.toString(),
        isNot(startsWith('evt_favbase_')),
      );
      expect(
        (await harness.playlists.getAllSongs(
          'favorites',
        )).map((song) => song.id),
        ['starred-1', 'cloud-a', 'cloud-b'],
      );
    },
  );

  test(
    'completed first login does not re-bootstrap after anonymous reset',
    () async {
      final cloud = _song('cloud-keep', 'Cloud Keep');
      final later = _song('local-keep', 'Keep Local');
      final harness = await _FirstLoginHarness.create(
        localFavorites: [_song('stale-local', 'Stale')],
        status: const {'hasCloudData': true, 'favoriteCount': 1},
        snapshot: _favoriteSnapshot([cloud], cursor: 12),
      );

      await harness.phase1.sync();
      expect(await harness.identity.hasCompletedFirstLogin('acct_1'), isTrue);
      expect(
        (await harness.playlists.getAllSongs(
          'favorites',
        )).map((song) => song.id),
        ['cloud-keep'],
      );

      await harness.phase1.logout();
      expect((await harness.identity.load()).state, SyncAccountState.anonymous);
      expect(await harness.identity.hasCompletedFirstLogin('acct_1'), isTrue);

      await harness.playlists.addSongToPlaylist('favorites', later);
      harness.api.snapshotCalls = 0;
      harness.api.pushedEvents.clear();
      await harness.phase1.sync();

      expect(harness.api.snapshotCalls, 0);
      expect(
        (await harness.playlists.getAllSongs(
          'favorites',
        )).map((song) => song.id),
        containsAll(['cloud-keep', 'local-keep']),
      );
    },
  );

  test(
    'switching account isolates local favorites and bootstraps new account cleanly',
    () async {
      final cloud = _song('cloud-keep', 'Cloud Keep');
      final later = _song('local-keep', 'Keep Local');
      final harness = await _FirstLoginHarness.create(
        localFavorites: [_song('stale-local', 'Stale')],
        status: const {'hasCloudData': true, 'favoriteCount': 1},
        snapshot: _favoriteSnapshot([cloud], cursor: 12),
      );

      await harness.phase1.sync();
      expect(await harness.identity.hasUsedFirstLogin(), isTrue);
      await harness.phase1.logout();
      await harness.playlists.addSongToPlaylist('favorites', later);

      final acct2Cloud = _song('acct2-cloud', 'Account 2 Cloud');
      harness.api.resolvedAccountId = 'acct_2';
      harness.api.snapshot = _favoriteSnapshot([acct2Cloud], cursor: 30);
      harness.api.snapshotCalls = 0;
      harness.api.pushedEvents.clear();
      await harness.phase1.sync();

      expect(harness.api.snapshotCalls, 1);
      expect(
        harness.api.pushedEvents.where(
          (event) =>
              event['eventType'] == 'favorite.add' &&
              (event['entityId'] == cloud.identityKey ||
                  event['entityId'] == later.identityKey),
        ),
        isEmpty,
      );
      expect(
        (await harness.playlists.getAllSongs(
          'favorites',
        )).map((song) => song.id),
        ['acct2-cloud'],
      );
    },
  );

  test('sync without account id does not treat as first login', () async {
    final local = _song('keep-local', 'Keep Local');
    final harness = await _FirstLoginHarness.create(
      localFavorites: [local],
      status: const {'hasCloudData': true, 'favoriteCount': 1},
      snapshot: _favoriteSnapshot([_song('cloud-x', 'Cloud')], cursor: 4),
      accountId: null,
      username: null,
    );

    await harness.phase1.sync();

    expect(harness.api.snapshotCalls, 0);
    expect(
      (await harness.playlists.getAllSongs('favorites')).map((song) => song.id),
      ['keep-local'],
    );
  });

  test('首次快照下载失败或收藏缺失时保留本机收藏和待上传记录，重试后再替换', () async {
    final local = _song('keep', 'Keep');
    final h = await _FirstLoginHarness.create(
      localFavorites: [local],
      status: const {'hasCloudData': true, 'favoriteCount': 1},
      snapshot: _favoriteSnapshot([], cursor: 5),
    );
    final event = await h.phase1.enqueue(
      eventType: 'favorite.add',
      entityId: local.identityKey,
    );
    h.api.failDownload = true;
    await expectLater(h.phase1.sync(), throwsA(isA<SocketException>()));
    h.api.failDownload = false;
    await expectLater(h.phase1.sync(), throwsStateError);
    expect(h.playlists.favorites!.songs.single.id, 'keep');
    expect((await h.outbox.load()).single.eventId, event.eventId);
    expect(await h.phase1.cursor.read(scope: 'acct_1'), 0);
    h.api.snapshot = _favoriteSnapshot([_song('remote', 'Remote')], cursor: 6);
    await h.phase1.sync();
    expect(h.playlists.favorites!.songs.single.id, 'remote');
    expect(h.api.pushedEvents, isEmpty);
    expect(await h.outbox.load(), isEmpty);
  });

  test('首次云端收藏同步和全量重同步都保留最近播放与本地音乐', () async {
    final h = await _FirstLoginHarness.create(
      localFavorites: [],
      status: const {'hasCloudData': true, 'favoriteCount': 1},
      snapshot: _favoriteSnapshot([_song('cloud', 'Cloud')], cursor: 4),
    );
    await h.playlists.replaceLocalSongs([_song('device', 'Device')]);
    await h.playlists.addToRecent(_song('recent', 'Recent'));
    await h.phase1.sync();
    await h.phase1.fullResync();
    expect((await h.playlists.getAllSongs('local')).single.id, 'device');
    expect((await h.playlists.getAllSongs('recent')).single.id, 'recent');
  });

  test('首次上传只确认一首后重试，不用部分云端收藏覆盖本地列表', () async {
    final songs = [_song('a', 'A'), _song('b', 'B')];
    final status = <String, dynamic>{'hasCloudData': false, 'favoriteCount': 0};
    final h = await _FirstLoginHarness.create(
      localFavorites: songs,
      status: status,
      snapshot: _favoriteSnapshot([songs.first], cursor: 1),
    );
    h.api.confirmFirstOnly = true;
    await expectLater(h.phase1.sync(), throwsStateError);
    final pending = (await h.outbox.load()).single.eventId;
    status.addAll({'hasCloudData': true, 'favoriteCount': 1});
    final restarted = await _FirstLoginHarness.create(
      localFavorites: await h.playlists.getAllSongs('favorites'),
      status: status,
      snapshot: h.api.snapshot,
    );
    await restarted.phase1.sync();
    expect(restarted.playlists.favorites!.songCount, 2);
    expect(restarted.api.pushedEvents.single['eventId'], pending);
    expect(await restarted.outbox.load(), isEmpty);
  });

  test('首次上传 3601 首：第六批断网，重启只补传未确认的收藏，保留顺序与统计', () async {
    final songs = List.generate(
      3601,
      (i) => _song('id$i', '歌曲$i').copyWith(songmid: 'mid$i'),
    );
    final h = await _FirstLoginHarness.create(
      localFavorites: songs,
      status: const {'hasCloudData': false, 'favoriteCount': 0},
      snapshot: const {},
    );
    await h.phase1.enqueue(
      eventType: 'favorite.add',
      entityId: songs.last.identityKey,
      payload: {'song': songs.last.toJson()},
    );
    await h.phase1.enqueue(eventType: 'favorite.remove', entityId: 'old');
    h.api.failBatch = 6;
    await expectLater(h.phase1.sync(), throwsA(isA<SocketException>()));
    final sent = h.api.pushedEvents;
    expect(sent, hasLength(900));
    final restarted = await _FirstLoginHarness.create(
      localFavorites: songs,
      status: {'hasCloudData': true, 'favoriteCount': sent.length},
      snapshot: _favoriteSnapshot(
        songs.take(sent.length).toList(),
        cursor: sent.length,
      ),
    );
    final pending = await restarted.outbox.load();
    expect(
      pending.map((e) => e.entityId),
      songs.skip(sent.length).map((s) => s.identityKey),
    );
    restarted.api.echo = sent;
    final report = await restarted.phase1.sync();
    expect(restarted.api.snapshotCalls, 0);
    expect(restarted.api.batchSizes.last, 1);
    expect(restarted.api.batchSizes, everyElement(lessThanOrEqualTo(180)));
    expect(
      restarted.api.pushedEvents.map((e) => e['eventId']),
      pending.map((e) => e.eventId),
    );
    final all = [...sent, ...restarted.api.pushedEvents];
    expect(all.map((e) => e['entityId']), songs.map((s) => s.identityKey));
    expect(all.map((e) => e['eventId']).toSet(), hasLength(songs.length));
    expect(await restarted.outbox.load(), isEmpty);
    expect(report!.counts['收藏歌曲'], songs.length);
    expect(await restarted.playlists.getAllSongs('favorites'), songs);
    expect(await restarted.phase1.cursor.read(scope: 'acct_1'), songs.length);
  });

  test('增量触发首次上传时合并本机列表，准备期间的新收藏跟在基线之后', () async {
    final first = _song('first', '歌曲一');
    final second = _song('second', '歌曲二');
    final extra = _song('extra', '新收藏');
    final h = await _FirstLoginHarness.create(
      localFavorites: [first, second],
      status: const {'hasCloudData': false, 'favoriteCount': 0},
      snapshot: const {},
    );
    await h.phase1.enqueue(
      eventType: 'favorite.add',
      entityId: second.identityKey,
      payload: {'song': second.toJson()},
    );
    await h.phase1.recordSetting('audio_quality', 'high');
    Future<void> addFavorite() async {
      await h.playlists.addSongToPlaylist('favorites', extra);
      await h.phase1.enqueue(
        eventType: 'favorite.add',
        entityId: extra.identityKey,
        payload: {'song': extra.toJson()},
      );
    }

    Future<void>? edit;
    h.phase1.onProgress = (message) {
      if (message.startsWith('准备上传收藏')) edit ??= addFavorite();
    };
    final report = await h.phase1.pushLocalEventsOnly();
    await edit;
    expect(h.api.pushedEvents.map((e) => e['entityId']), [
      first.identityKey,
      second.identityKey,
      'audio_quality',
      extra.identityKey,
    ]);
    expect(report!.counts['收藏歌曲'], 3);
    expect(await h.outbox.load(), isEmpty);
  });

  test('已确认前缀后追加新事件，乱序确认和重启都不会丢失未确认条目', () async {
    final h = await _FirstLoginHarness.create(
      localFavorites: [],
      status: const {},
      snapshot: const {},
    );
    for (final id in ['a', 'b', 'c', 'd']) {
      await h.phase1.enqueue(eventType: 'favorite.add', entityId: id);
    }
    final events = await h.outbox.load();
    await h.outbox.removeProcessed([events.first.eventId]);
    await h.phase1.enqueue(eventType: 'favorite.add', entityId: 'new');
    await h.outbox.removeProcessed([events[2].eventId]);
    final restarted = SyncOutboxRepository();
    expect((await restarted.load()).map((e) => e.entityId), ['b', 'd', 'new']);
  });

  test('首次收藏按实际 UTF-8 字节分批，长标识不会阻塞整批', () async {
    final songs = List.generate(
      4,
      (i) =>
          _song('${'歌' * 40}$i', '歌曲$i').copyWith(meta: {'text': '文' * 190000}),
    );
    final h = await _FirstLoginHarness.create(
      localFavorites: songs,
      status: const {'favoriteCount': 0},
      snapshot: const {},
    );
    await h.phase1.sync();
    expect(h.api.batchSizes, [2, 2]);
    expect(h.api.batchBytes, everyElement(lessThanOrEqualTo(1536 * 1024)));
    final keys = h.api.pushedEvents.map((e) => e['entityId'] as String).toSet();
    expect(keys, hasLength(4));
    expect(keys.every((key) => key.length <= 256), isTrue);
    expect(
      h.api.pushedEvents.map((e) => e['payload']['song']['id']),
      songs.map((s) => s.id),
    );
  });

  test('部分确认只移除本批已确认的事件，重试仅发送剩余事件', () async {
    final h = await _FirstLoginHarness.create(
      localFavorites: [],
      status: const {},
      snapshot: const {},
    );
    final a = await h.phase1.enqueue(eventType: 'setting.set', entityId: 'a');
    final b = await h.phase1.enqueue(eventType: 'setting.set', entityId: 'b');
    h.api.confirmed = [a.eventId, 'unknown'];
    await expectLater(h.phase1.push(), throwsStateError);
    expect((await h.outbox.load()).single.eventId, b.eventId);
    h.api.confirmed = null;
    h.api.pushedEvents.clear();
    await h.phase1.push();
    expect(h.api.pushedEvents.single['eventId'], b.eventId);
    expect(await h.outbox.load(), isEmpty);
  });

  test('分页没有前进或进度倒退时保留断点', () async {
    final h = await _FirstLoginHarness.create(
      localFavorites: [],
      status: const {},
      snapshot: const {},
    );
    await h.phase1.cursor.write(8, scope: 'test');
    for (final invalid in [
      {'cursor': 8, 'events': [], 'hasMore': true},
      {'cursor': 7, 'events': [], 'hasMore': false},
      {'cursor': 9, 'events': [], 'hasMore': false},
    ]) {
      h.api.page = invalid;
      await expectLater(
        h.phase1.pull(cursorScope: 'test'),
        throwsFormatException,
      );
      expect(await h.phase1.cursor.read(scope: 'test'), 8);
    }
  });

  test('unloaded session change does not wipe synced identity', () async {
    final harness = await _FirstLoginHarness.create(
      localFavorites: const [],
      status: const {'hasCloudData': false, 'favoriteCount': 0},
      snapshot: _favoriteSnapshot(const [], cursor: 0),
    );
    await harness.phase1.sync();
    expect((await harness.identity.load()).state, SyncAccountState.synced);

    final notifier = CloudSyncNotifier(
      phase1: harness.phase1,
      loggedIn: () => false,
    );
    notifier.sessionChanged(false, loaded: false);
    await pumpEventQueue();
    expect((await harness.identity.load()).state, SyncAccountState.synced);
    expect((await harness.identity.load()).accountId, 'acct_1');

    notifier.sessionChanged(false, loaded: true);
    await pumpEventQueue();
    expect((await harness.identity.load()).state, SyncAccountState.anonymous);
    expect(await harness.identity.hasCompletedFirstLogin('acct_1'), isTrue);
    notifier.dispose();
  });

  test('startup session listen ignores unloaded logout', () {
    final source = File(
      'lib/features/sync/presentation/cloud_sync_provider.dart',
    ).readAsStringSync();
    expect(source, contains('if (!next.loaded) return'));
    expect(source, contains('sessionChanged(next.loggedIn)'));
    expect(source, contains('sourceService.init().then'));
    expect(source, contains('if (!_sourcesReady)'));
  });

  test('state machine rejects skipping merge and sync phases', () {
    final machine = SyncStateMachine();
    const account = SyncAccount(
      localUserId: 'local_1',
      deviceId: 'device_1',
      state: SyncAccountState.anonymous,
    );

    expect(
      () => machine.transition(account, SyncAccountState.synced),
      throwsStateError,
    );
    expect(
      machine.transition(account, SyncAccountState.authenticated).state,
      SyncAccountState.authenticated,
    );
  });
}

final class _PushOnlyCloudApi extends CloudApiClient {
  final pushedEvents = <Map<String, dynamic>>[];
  int fetchAccountStatusCalls = 0;
  int pullCalls = 0;

  @override
  bool get isLoggedIn => true;

  @override
  String? get accountId => 'acct_1';

  @override
  String? get username => 'user';

  @override
  Future<Map<String, dynamic>> pushSyncEvents({
    required String deviceId,
    required List<Map<String, dynamic>> events,
  }) async {
    pushedEvents.addAll(events.map(Map<String, dynamic>.from));
    return {
      'acceptedEventIds': [for (final event in events) event['eventId']],
    };
  }

  @override
  Future<Map<String, dynamic>> fetchSyncAccountStatus() async {
    fetchAccountStatusCalls++;
    return const {};
  }

  @override
  Future<Map<String, dynamic>> pullSyncEvents({required int cursor}) async {
    pullCalls++;
    return const {'events': [], 'hasMore': false, 'cursor': 0};
  }
}

/// 模拟服务端对某条 entityId 的事件返回 400 sync_event_payload_invalid，
/// 其余事件正常接收。用来验证客户端会隔离坏事件、重发同批剩余正常事件。
final class _RejectingCloudApi extends CloudApiClient {
  _RejectingCloudApi({required this.rejectEntityId});

  final String rejectEntityId;
  final pushedEntityIds = <String>[];

  @override
  bool get isLoggedIn => true;

  @override
  String? get accountId => 'acct_1';

  @override
  String? get username => 'user';

  @override
  Future<Map<String, dynamic>> pushSyncEvents({
    required String deviceId,
    required List<Map<String, dynamic>> events,
  }) async {
    for (final event in events) {
      final entityId = event['entityId']?.toString() ?? '';
      if (entityId == rejectEntityId) {
        throw DioException(
          requestOptions: RequestOptions(path: '/api/sync/push'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/sync/push'),
            statusCode: 400,
            data: {
              'error': 'sync_event_payload_invalid',
              'eventType': event['eventType'],
              'eventId': event['eventId'],
              'entityId': entityId,
            },
          ),
        );
      }
    }
    pushedEntityIds.addAll(events.map((event) => event['entityId'].toString()));
    return {
      'acceptedEventIds': [for (final event in events) event['eventId']],
    };
  }

  @override
  Future<Map<String, dynamic>> fetchSyncAccountStatus() async => const {};

  @override
  Future<Map<String, dynamic>> pullSyncEvents({required int cursor}) async =>
      const {'events': [], 'hasMore': false, 'cursor': 0};
}

// 自定义源同步回归：启用状态是设备本地偏好，同步不改变它。
void syncSourceEnablementTests() {
  test(
    'remote upsert keeps local enablement and new sources default disabled',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final sourcesService = CustomSourceService(
        storageLoader: () async => StorageService.instance,
      );
      final phase1 =
          SyncPhase1Service(
              api: CloudApiClient(dio: Dio(), preferences: () async => prefs),
              identity: SyncIdentityStore(preferences: () async => prefs),
              cursor: SyncCursorStore(preferences: () async => prefs),
              outbox: SyncOutboxRepository(preferences: () async => prefs),
            )
            ..attachSources(sourcesService)
            ..attachPlaylists(
              PlaylistService(
                repository: _FakePlaylistRepository(),
                syncRecorder:
                    ({
                      required String eventType,
                      required String entityId,
                      Map<String, dynamic>? payload,
                    }) async {},
              ),
            )
            ..attachRatings(RatingStore(preferences: () async => prefs))
            ..attachSettingApplier((key, value) async {});

      await sourcesService.init();
      final now = DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true);
      // 用 addSource 直接构造源，避免 importLxMusicScript 触发
      // flutter_js runtime 初始化（CI 上慢/超时，与本测试目标无关）。
      await sourcesService.addSource(
        CustomSource(
          id: 'src_a',
          name: 'A',
          description: '',
          version: '1.0.0',
          author: 'local',
          script: _sourceScript('A'),
          createdAt: now,
          updatedAt: now,
          isEnabled: true,
        ),
      );
      await sourcesService.addSource(
        CustomSource(
          id: 'src_b',
          name: 'B',
          description: '',
          version: '1.0.0',
          author: 'local',
          script: _sourceScript('B'),
          createdAt: now,
          updatedAt: now,
          isEnabled: true,
        ),
      );
      final localA = sourcesService.sources.firstWhere((s) => s.name == 'A');
      final localB = sourcesService.sources.firstWhere((s) => s.name == 'B');
      await sourcesService.toggleSource(localB.id);
      expect(sourcesService.enabledSources.length, 1);

      // 远端推送 A（isEnabled=true 的脏数据）与全新源 C。
      final applied = await phase1.applyPulledEvents([
        {
          'eventId': 'evt_a',
          'eventType': 'custom_source.upsert',
          'entityId': localA.id,
          'payload': {'source': localA.copyWith(isEnabled: true).toJson()},
          'createdAt': now.toIso8601String(),
        },
        {
          'eventId': 'evt_c',
          'eventType': 'custom_source.upsert',
          'entityId': 'remote_c',
          'payload': {'source': _remoteSourceJson('remote_c', 'C')},
          'createdAt': now.toIso8601String(),
        },
      ]);
      expect(applied, isTrue);

      // A 保持启用、B 保持禁用、C 默认禁用 → 仍只有 1 个启用。
      expect(sourcesService.sources.where((s) => s.isEnabled).length, 1);
      // 云端推送与本地"同名不同 id"的源（C 复制品 D）也必须保留，
      // 不能被 name|author 去重折叠掉。
      await phase1.applyPulledEvents([
        {
          'eventId': 'evt_d',
          'eventType': 'custom_source.upsert',
          'entityId': 'remote_d',
          'payload': {'source': _remoteSourceJson('remote_d', 'C')},
          'createdAt': now.toIso8601String(),
        },
      ]);
      expect(
        sourcesService.sources.any((s) => s.id == 'remote_d'),
        isTrue,
        reason: '同名不同 id 的云端音源被去重丢弃',
      );
      expect(
        sourcesService.sources.firstWhere((s) => s.id == localA.id).isEnabled,
        isTrue,
      );
      expect(
        sourcesService.sources.firstWhere((s) => s.id == localB.id).isEnabled,
        isFalse,
      );
      expect(
        sourcesService.sources.firstWhere((s) => s.id == 'remote_c').isEnabled,
        isFalse,
      );
    },
  );
}

String _sourceScript(String name) => '/*! @name $name */\nconst api = () => 1;';

Map<String, dynamic> _remoteSourceJson(String id, String name) {
  final now = DateTime.fromMillisecondsSinceEpoch(2000, isUtc: true);
  return {
    'id': id,
    'name': name,
    'description': '',
    'version': '1.0.0',
    'author': 'sync',
    'script': _sourceScript(name),
    'createdAt': now.toIso8601String(),
    'updatedAt': now.toIso8601String(),
  };
}

class _FakePlaylistRepository implements PlaylistRepository {
  @override
  Future<PlaylistSnapshot> load() async =>
      PlaylistSnapshot(schemaVersion: 1, playlists: []);

  @override
  Future<void> save(PlaylistSnapshot snapshot) async {}
}

MusicItem _song(String id, String name) => MusicItem(
  id: id,
  name: name,
  singer: 'Artist',
  source: 'test',
  platform: 'kw',
);

Map<String, dynamic> _favoriteSnapshot(
  List<MusicItem> songs, {
  int cursor = 0,
}) {
  return {
    'cursor': cursor,
    'playlists': [
      {
        'id': 'favorites',
        'name': '收藏列表',
        'songs': [for (final song in songs) song.toJson()],
      },
    ],
    'settings': <String, dynamic>{},
    'sources': <dynamic>[],
    'ratings': <String, dynamic>{},
  };
}

final class _MemoryPlaylistRepository implements PlaylistRepository {
  _MemoryPlaylistRepository(this.snapshot);

  PlaylistSnapshot snapshot;

  @override
  Future<PlaylistSnapshot> load() async => snapshot;

  @override
  Future<void> save(PlaylistSnapshot value) async {
    snapshot = value;
  }
}

final class _FirstLoginHarness {
  _FirstLoginHarness({
    required this.api,
    required this.phase1,
    required this.playlists,
    required this.outbox,
    required this.identity,
  });

  final _FirstLoginCloudApi api;
  final SyncPhase1Service phase1;
  final PlaylistService playlists;
  final SyncOutboxRepository outbox;
  final SyncIdentityStore identity;

  static Future<_FirstLoginHarness> create({
    required List<MusicItem> localFavorites,
    required Map<String, dynamic> status,
    required Map<String, dynamic> snapshot,
    String? accountId = 'acct_1',
    String? username = 'user',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.fromMillisecondsSinceEpoch(1000, isUtc: true);
    final playlists = PlaylistService(
      repository: _MemoryPlaylistRepository(
        PlaylistSnapshot(
          schemaVersion: 1,
          playlists: [
            Playlist(
              id: 'favorites',
              name: '收藏列表',
              songs: localFavorites,
              createdAt: now,
              updatedAt: now,
            ),
            Playlist(
              id: 'recent',
              name: '最近播放',
              createdAt: now,
              updatedAt: now,
            ),
            Playlist(id: 'local', name: '本地音乐', createdAt: now, updatedAt: now),
          ],
        ),
      ),
    );
    await playlists.init();
    final identity = SyncIdentityStore(preferences: () async => prefs);
    final outbox = SyncOutboxRepository(preferences: () async => prefs);
    final api = _FirstLoginCloudApi(
      status: status,
      snapshot: snapshot,
      resolvedAccountId: accountId,
      resolvedUsername: username,
    );
    final sources = CustomSourceService(
      storageLoader: () async => StorageService.forTesting(prefs),
    );
    await sources.init();
    final phase1 =
        SyncPhase1Service(
            api: api,
            identity: identity,
            outbox: outbox,
            cursor: SyncCursorStore(preferences: () async => prefs),
          )
          ..attachPlaylists(playlists)
          ..attachRatings(RatingStore(preferences: () async => prefs))
          ..attachSettingApplier((key, value) async {})
          ..attachSources(sources);
    return _FirstLoginHarness(
      api: api,
      phase1: phase1,
      playlists: playlists,
      outbox: outbox,
      identity: identity,
    );
  }
}

final class _FirstLoginCloudApi extends CloudApiClient {
  _FirstLoginCloudApi({
    required this.status,
    required this.snapshot,
    this.resolvedAccountId = 'acct_1',
    this.resolvedUsername = 'user',
  });

  final Map<String, dynamic> status;
  Map<String, dynamic> snapshot;
  String? resolvedAccountId;
  String? resolvedUsername;
  final pushedEvents = <Map<String, dynamic>>[];
  int snapshotCalls = 0;
  bool failDownload = false;
  bool confirmFirstOnly = false;
  int? failBatch;
  final batchSizes = <int>[];
  final batchBytes = <int>[];
  List<Map<String, dynamic>>? echo;
  List<String>? confirmed;
  Map<String, dynamic>? page;

  @override
  bool get isLoggedIn => true;

  @override
  String? get accountId => resolvedAccountId;

  @override
  String? get username => resolvedUsername;

  @override
  Future<Map<String, dynamic>> pushSyncEvents({
    required String deviceId,
    required List<Map<String, dynamic>> events,
  }) async {
    batchSizes.add(events.length);
    if (batchSizes.length == failBatch) throw const SocketException('offline');
    batchBytes.add(
      utf8.encode(jsonEncode({'deviceId': deviceId, 'events': events})).length,
    );
    pushedEvents.addAll(events.map(Map<String, dynamic>.from));
    return {
      'acceptedEventIds':
          confirmed ??
          [
            for (final event in confirmFirstOnly ? events.take(1) : events)
              event['eventId'],
          ],
    };
  }

  @override
  Future<Map<String, dynamic>> fetchSyncAccountStatus() async => status;

  @override
  Future<Map<String, dynamic>> fetchSyncSnapshot() async {
    snapshotCalls++;
    if (failDownload) throw const SocketException('offline');
    return snapshot;
  }

  @override
  Future<Map<String, dynamic>> pullSyncEvents({required int cursor}) async {
    if (echo != null) {
      final all = [...echo!, ...pushedEvents];
      final events = all.skip(cursor).take(200).toList();
      final next = cursor + events.length;
      return {'events': events, 'cursor': next, 'hasMore': next < all.length};
    }
    return page ?? {'events': const [], 'hasMore': false, 'cursor': cursor};
  }
}
