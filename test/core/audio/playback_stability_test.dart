import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/audio/playback_cache_service.dart';
import 'package:koyze/core/network/play_url_result.dart';

void main() {
  group('PlaybackUrlResolver cached playback stability', () {
    test('reuses exact cached quality before calling network candidates', () async {
      var loadCandidatesCalls = 0;
      var released = false;
      final lease = PlaybackCacheLease.test(
        '/cache/tx_1_320k.mp3',
        'file:///cache/tx_1_320k.mp3',
        () async => released = true,
      );

      final resolver = PlaybackUrlResolver<({String platform, String id})>(
        loadCandidates: (music, {fallbackPlatform, required preferredQuality, cancelToken}) {
          loadCandidatesCalls++;
          return const Stream<PlayUrlResult>.empty();
        },
        acquireOrDownload: ({required remoteUrl, required platform, required songId, required quality}) async => null,
        acquireExistingForTrack: ({required platform, required songId, required qualities, excludedUrl}) async {
          expect(platform, 'tx');
          expect(songId, 'song-1');
          expect(qualities.first, '320k');
          return (lease: lease, quality: '320k');
        },
        songIdFor: (m) => m.id,
        platformFor: (m) => m.platform,
      );

      final result = await resolver.resolve(
        (platform: 'tx', id: 'song-1'),
        preferredQuality: '320k',
      );

      expect(result, isA<CachedPlayback>());
      expect(result?.playableUrl, 'file:///cache/tx_1_320k.mp3');
      expect(result?.qualityExtras['actualQuality'], '320k');
      expect(loadCandidatesCalls, 0);
      expect(released, isFalse);
    });

    test('falls back to lower cached quality when online resolution fails', () async {
      var loadCandidatesCalls = 0;
      final lease = PlaybackCacheLease.test(
        '/cache/wy_2_128k.mp3',
        'file:///cache/wy_2_128k.mp3',
        () async {},
      );

      final resolver = PlaybackUrlResolver<({String platform, String id})>(
        loadCandidates: (music, {fallbackPlatform, required preferredQuality, cancelToken}) {
          loadCandidatesCalls++;
          return const Stream<PlayUrlResult>.empty();
        },
        acquireOrDownload: ({required remoteUrl, required platform, required songId, required quality}) async => null,
        acquireExistingForTrack: ({required platform, required songId, required qualities, excludedUrl}) async {
          if (qualities.contains('128k')) {
            return (lease: lease, quality: '128k');
          }
          return null;
        },
        songIdFor: (m) => m.id,
        platformFor: (m) => m.platform,
      );

      final result = await resolver.resolve(
        (platform: 'wy', id: 'song-2'),
        preferredQuality: 'flac',
      );

      expect(loadCandidatesCalls, greaterThan(0));
      expect(result, isA<CachedPlayback>());
      expect(result?.playableUrl, 'file:///cache/wy_2_128k.mp3');
      expect(result?.qualityExtras['actualQuality'], '128k');
    });

    test('skips cached track when its uri matches excludedUrl', () async {
      var loadCandidatesCalls = 0;
      final resolver = PlaybackUrlResolver<({String platform, String id})>(
        loadCandidates: (music, {fallbackPlatform, required preferredQuality, cancelToken}) {
          loadCandidatesCalls++;
          return const Stream<PlayUrlResult>.empty();
        },
        acquireOrDownload: ({required remoteUrl, required platform, required songId, required quality}) async => null,
        acquireExistingForTrack: ({required platform, required songId, required qualities, excludedUrl}) async {
          if (excludedUrl == 'file:///cache/bad.mp3') return null;
          return (
            lease: PlaybackCacheLease.test('/cache/bad.mp3', 'file:///cache/bad.mp3', () async {}),
            quality: '320k',
          );
        },
        songIdFor: (m) => m.id,
        platformFor: (m) => m.platform,
      );

      final result = await resolver.resolve(
        (platform: 'tx', id: 'song-3'),
        preferredQuality: '320k',
        excludedUrl: 'file:///cache/bad.mp3',
      );

      expect(loadCandidatesCalls, greaterThan(0));
      expect(result, isNull);
    });
  });
}
