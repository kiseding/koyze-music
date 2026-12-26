import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:koyze/core/audio/audio_handler.dart';
import 'package:koyze/core/audio/playback_cache_service.dart';

MediaItem _track(String id, {String? cachedUrl}) => MediaItem(
  id: id,
  title: 'Track $id',
  extras: {
    if (cachedUrl != null) 'url': cachedUrl,
    if (cachedUrl != null) 'requestedQuality': '320k',
    if (cachedUrl != null) 'actualQuality': '320k',
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void acceptPreload(LxAudioHandler handler, String id, Map<String, dynamic>? extras, String url) {
    final token = extras?['_preloadRequestToken'];
    if (token is int) {
      handler.acceptPreloadedPlayback(
        mediaId: id,
        requestToken: token,
        resolution: StreamingPlayback(url, {
          'url': url,
          'requestedQuality': handler.preferredQuality,
          'actualQuality': handler.preferredQuality,
        }),
      );
    }
  }

  Future<void> waitForPreload(LxAudioHandler handler) async {
    for (var i = 0; i < 40; i++) {
      await pumpEventQueue();
      final idx = handler.debugPreparedShuffleNextIndex;
      if (idx != null &&
          idx >= 0 &&
          idx < handler.queueItems.length &&
          (handler.queueItems[idx].extras?['url']?.toString().isNotEmpty ??
              false)) {
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('shuffle preloads upcoming random tracks and skipToNext reuses them', () async {
    final player = _StubShuffleAudioPlayer();
    final handler = LxAudioHandler(player: player);
    addTearDown(player.dispose);

    final preloadedIds = <String>[];
    final foregroundResolvedIds = <String>[];
    handler.urlResolver = (id, [extras]) async {
      final url = 'file:///tmp/cache/$id.mp3';
      final isPreload = extras?['_preloadRequestToken'] is int;
      if (isPreload) {
        preloadedIds.add(id);
        acceptPreload(handler, id, extras, url);
      } else {
        foregroundResolvedIds.add(id);
      }
      return url;
    };

    final tracks = [
      _track('0', cachedUrl: 'file:///tmp/cache/0.mp3'),
      for (var i = 1; i <= 10; i++) _track('$i'),
    ];
    await handler.setPlaylist(tracks);
    await handler.setShuffleMode(AudioServiceShuffleMode.all);
    await waitForPreload(handler);

    final firstPrepared = handler.debugPreparedShuffleNextIndex;
    expect(firstPrepared, isNotNull);
    expect(firstPrepared, inInclusiveRange(1, 10));
    final firstId = tracks[firstPrepared!].id;
    expect(preloadedIds, contains(firstId));
    expect(
      handler.queueItems[firstPrepared].extras?['url'],
      'file:///tmp/cache/$firstId.mp3',
    );

    // Next track should land on the exact preloaded shuffle target with zero
    // extra foreground URL resolution.
    foregroundResolvedIds.clear();
    await handler.skipToNext();
    await waitForPreload(handler);

    expect(handler.mediaItem.value?.id, firstId);
    expect(foregroundResolvedIds, isEmpty);

    // And the following prepared shuffle track should already be ready and preloaded.
    final secondPrepared = handler.debugPreparedShuffleNextIndex;
    expect(secondPrepared, isNotNull);
    expect(secondPrepared, isNot(firstPrepared));
    final secondId = handler.queueItems[secondPrepared!].id;
    expect(
      handler.queueItems[secondPrepared].extras?['url'],
      'file:///tmp/cache/$secondId.mp3',
    );
  });

  test('shuffle auto-next on completion lands on preloaded shuffle target', () async {
    final player = _StubShuffleAudioPlayer();
    final handler = LxAudioHandler(player: player);
    addTearDown(player.dispose);

    final foregroundResolvedIds = <String>[];
    handler.urlResolver = (id, [extras]) async {
      final url = 'file:///tmp/cache/$id.mp3';
      if (extras?['_preloadRequestToken'] is int) {
        acceptPreload(handler, id, extras, url);
      } else {
        foregroundResolvedIds.add(id);
      }
      return url;
    };

    final tracks = [
      _track('0', cachedUrl: 'file:///tmp/cache/0.mp3'),
      for (var i = 1; i <= 8; i++) _track('$i'),
    ];
    await handler.setPlaylist(tracks);
    await handler.setShuffleMode(AudioServiceShuffleMode.all);
    await waitForPreload(handler);

    final prepared = handler.debugPreparedShuffleNextIndex;
    expect(prepared, isNotNull);
    final preparedId = handler.queueItems[prepared!].id;
    expect(
      handler.queueItems[prepared].extras?['url'],
      'file:///tmp/cache/$preparedId.mp3',
    );

    foregroundResolvedIds.clear();
    player.emitCompleted();
    await pumpEventQueue();

    expect(handler.mediaItem.value?.id, preparedId);
    expect(foregroundResolvedIds, isEmpty);
  });

  test('prioritizeNext in shuffle mode preloads and plays the prioritized track first', () async {
    final player = _StubShuffleAudioPlayer();
    final handler = LxAudioHandler(player: player);
    addTearDown(player.dispose);

    final preloadedIds = <String>[];
    handler.urlResolver = (id, [extras]) async {
      final url = 'file:///tmp/cache/$id.mp3';
      if (extras?['_preloadRequestToken'] is int) {
        preloadedIds.add(id);
        acceptPreload(handler, id, extras, url);
      }
      return url;
    };

    final tracks = [
      _track('0', cachedUrl: 'file:///tmp/cache/0.mp3'),
      for (var i = 1; i <= 6; i++) _track('$i'),
    ];
    await handler.setPlaylist(tracks);
    await handler.setShuffleMode(AudioServiceShuffleMode.all);
    await waitForPreload(handler);

    handler.prioritizeNext(handler.queueItems[1]);
    for (var i = 0; i < 40; i++) {
      await pumpEventQueue();
      if (handler.queueItems[1].extras?['url'] == 'file:///tmp/cache/1.mp3') {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }

    expect(preloadedIds, contains('1'));
    expect(handler.queueItems[1].extras?['url'], 'file:///tmp/cache/1.mp3');

    await handler.skipToNext();
    await pumpEventQueue();
    expect(handler.mediaItem.value?.id, '1');
  });

  test('removing a track before prepared shuffle target keeps index synced', () async {
    final player = _StubShuffleAudioPlayer();
    final handler = LxAudioHandler(player: player);
    addTearDown(player.dispose);

    handler.urlResolver = (id, [extras]) async {
      final url = 'file:///tmp/cache/$id.mp3';
      acceptPreload(handler, id, extras, url);
      return url;
    };

    final tracks = [
      _track('0', cachedUrl: 'file:///tmp/cache/0.mp3'),
      for (var i = 1; i <= 6; i++) _track('$i'),
    ];
    await handler.setPlaylist(tracks);
    await handler.setShuffleMode(AudioServiceShuffleMode.all);
    await waitForPreload(handler);

    final preparedIndex = handler.debugPreparedShuffleNextIndex!;
    final preparedId = handler.queueItems[preparedIndex].id;

    // Remove a non-current, non-prepared item so indices shift.
    final toRemove = handler.queueItems.firstWhere(
      (item) => item.id != '0' && item.id != preparedId,
    );
    await handler.removeQueueItem(toRemove);
    await pumpEventQueue();

    final updatedIndex = handler.debugPreparedShuffleNextIndex!;
    expect(handler.queueItems[updatedIndex].id, preparedId);

    await handler.skipToNext();
    await pumpEventQueue();
    expect(handler.mediaItem.value?.id, preparedId);
  });
}

class _StubShuffleAudioPlayer extends AudioPlayer {
  final _events = StreamController<PlaybackEvent>.broadcast();
  final _processing = StreamController<ProcessingState>.broadcast();
  final _durations = StreamController<Duration?>.broadcast();

  PlaybackEvent _event = PlaybackEvent();
  bool _playing = false;
  bool _shuffle = false;
  LoopMode _loop = LoopMode.off;

  @override
  Stream<PlaybackEvent> get playbackEventStream => _events.stream;

  @override
  Stream<ProcessingState> get processingStateStream => _processing.stream;

  @override
  Stream<Duration?> get durationStream => _durations.stream;

  @override
  PlaybackEvent get playbackEvent => _event;

  @override
  ProcessingState get processingState => _event.processingState;

  @override
  bool get playing => _playing;

  @override
  bool get shuffleModeEnabled => _shuffle;

  @override
  LoopMode get loopMode => _loop;

  @override
  Duration get position => _event.updatePosition;

  @override
  Duration get bufferedPosition => _event.bufferedPosition;

  @override
  Duration? get duration => _event.duration;

  @override
  double get speed => 1.0;

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    _event = PlaybackEvent(
      processingState: ProcessingState.ready,
      updatePosition: initialPosition ?? Duration.zero,
      duration: const Duration(minutes: 3),
    );
    _events.add(_event);
    _processing.add(ProcessingState.ready);
    _durations.add(_event.duration);
    return _event.duration;
  }

  @override
  Future<void> play() async {
    _playing = true;
    _events.add(_event);
  }

  @override
  Future<void> pause() async {
    _playing = false;
    _events.add(_event);
  }

  @override
  Future<void> stop() async {
    _playing = false;
    _event = PlaybackEvent(processingState: ProcessingState.idle);
    _events.add(_event);
    _processing.add(ProcessingState.idle);
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    _event = PlaybackEvent(
      processingState: _event.processingState,
      updatePosition: position ?? Duration.zero,
      duration: _event.duration,
    );
    _events.add(_event);
  }

  @override
  Future<void> setShuffleModeEnabled(bool enabled) async {
    _shuffle = enabled;
  }

  @override
  Future<void> setLoopMode(LoopMode mode) async {
    _loop = mode;
  }

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<void> setVolume(double volume) async {}

  void emitCompleted() {
    _event = PlaybackEvent(
      processingState: ProcessingState.completed,
      updatePosition: _event.duration ?? const Duration(minutes: 3),
      duration: _event.duration ?? const Duration(minutes: 3),
    );
    _events.add(_event);
    _processing.add(ProcessingState.completed);
  }

  @override
  Future<void> dispose() async {
    await _events.close();
    await _processing.close();
    await _durations.close();
  }
}
