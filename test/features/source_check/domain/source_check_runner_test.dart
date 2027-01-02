import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/features/custom_source/domain/custom_source.dart';
import 'package:koyze/features/custom_source/domain/custom_source_service.dart';
import 'package:koyze/features/custom_source/domain/lx_source_capabilities.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/source_check/domain/media_probe.dart';
import 'package:koyze/features/source_check/domain/source_check_report.dart';
import 'package:koyze/features/source_check/domain/source_check_runner.dart';
import 'package:koyze/features/source_check/domain/source_check_samples.dart';

void main() {
  final source = _source('s1');

  test('a reachable URL of the right size passes', () async {
    final service = _FakeService(
      capabilities: _capabilities({'tx': ['flac', '320k']}),
      respond: (_, _) async => (url: 'https://cdn/tx.flac', type: null),
    );
    final probe = _FakeProbe(
      (_, _) async => const MediaProbeResult(
        ok: true,
        message: '',
        sizeBytes: 5 * 1024 * 1024,
        extension: '.flac',
      ),
    );

    final report = await _runner(
      service: service,
      probe: probe,
    ).runScript(source);

    expect(report, isNotNull);
    final platform = report!.forPlatform('tx')!;
    expect(platform.anyOk, isTrue);
    expect(platform.allHardFail, isFalse);
    expect(platform.qualities['flac']!.verdict, SourceCheckVerdict.ok);
    expect(platform.qualities['flac']!.extension, equals('.flac'));
  });

  test('QQ 高音质超时后继续测低档，VIP 使用普通曲已通过的音质', () async {
    final calls = <String>[];
    final service = _FakeService(
      capabilities: _capabilities({
        'tx': ['128k', 'flac', '320k', 'flac24bit', '192k'],
      }),
      respond: (_, quality) async {
        calls.add(quality);
        if (quality == 'flac24bit') {
          throw Exception('TimeoutException after 0:00:06.000000: Future not completed');
        }
        if (quality == 'flac') return null;
        return (url: 'https://cdn/sample.mp3', type: quality);
      },
    );
    final report = await SourceCheckRunner(
      service: service,
      samples: _samples,
      vipSamples: _samples,
      probe: _okProbe(),
    ).runScript(source);
    final tx = report!.forPlatform('tx')!;
    expect(calls, ['flac24bit', 'flac24bit', 'flac', '320k', '192k', '128k', '320k']);
    expect(tx.qualities['flac24bit']!.verdict, SourceCheckVerdict.softFail);
    expect(tx.qualities['flac']!.verdict, SourceCheckVerdict.hardFail);
    expect(tx.qualities['320k']!.ok, isTrue);
    expect(tx.partiallyAvailable, isTrue);
    expect(tx.allHardFail, isFalse);
    expect(tx.vipOk, isTrue);
    expect(report.okPlatformCount, 1);
  });

  test('普通样本缺失时仍可独立检测 VIP', () async {
    final service = _FakeService(
      capabilities: _capabilities({'tx': ['flac', '320k']}),
      respond: (_, quality) async => (url: 'https://cdn/vip.mp3', type: quality),
    );
    final report = await SourceCheckRunner(
      service: service,
      vipSamples: _samples,
      probe: _okProbe(),
    ).runScript(source);
    final tx = report!.forPlatform('tx')!;
    expect(tx.qualities, isEmpty);
    expect(tx.vipResult!.quality, '320k');
    expect(tx.vipOk, isTrue);
    expect(report.skippedPlatforms, isEmpty);
  });

  test('脚本错误保留原因但不保存地址或令牌', () async {
    final service = _FakeService(
      capabilities: _capabilities({'tx': null}),
      respond: (_, _) async => throw Exception(
        '拒绝访问 https://cdn/secret?sig=abc token=private',
      ),
    );
    final report = await _runner(service: service).runScript(source);
    final message = report!.forPlatform('tx')!.qualities['']!.message;
    expect(message, '拒绝访问 [URL] token=***');
  });

  test('同平台换曲复测成功保留首轮错误，跳过重复样本和跨平台曲目', () async {
    final first = _samples['tx']!;
    final song = first.toMusicItem('tx').copyWith(
      id: 'chart-id', songmid: 'chart-mid', name: 'Alternate',
      albumId: 'album', artwork: 'https://example.com/cover',
    );
    final calls = <String>[];
    final service = _FakeService(
      capabilities: _capabilities({'tx': ['flac', '320k', '128k']}),
      respond: (_, _) async => null,
      respondWithMusic: (music, quality) async {
        calls.add('${music.id}/$quality');
        if (music.id != song.id) return null;
        expect(music.albumId, 'album');
        expect(music.artwork, 'https://example.com/cover');
        return (url: 'https://cdn/sample.mp3', type: quality);
      },
    );
    final report = await SourceCheckRunner(
      service: service,
      samples: _samples,
      probe: _okProbe(),
      findAlternates: (_) async => [
        first, _samples['wy']!, SourceCheckSample.fromMusicItem(song),
        SourceCheckSample.fromMusicItem(song.copyWith(name: 'More', songmid: 'more')),
      ],
    ).runScript(source);
    expect(calls.length, 4);
    expect(calls.last, 'chart-id/320k');
    final tx = SourceCheckReport.fromJson(report!.toJson()).forPlatform('tx')!;
    expect(tx.qualities['320k']!.ok, isFalse);
    expect(tx.alternates.single.ok, isTrue);
    expect(tx.partiallyAvailable, isTrue);
    expect(tx.allHardFail, isFalse);
    expect(tx.bestLatencyMs, isNotNull);
  });

  test('限流中止本平台剩余探测，不把频率限制记为音源故障', () async {
    var calls = 0;
    final service = _FakeService(
      capabilities: _capabilities({'demo': ['flac', '320k', '128k']}),
      respond: (_, _) async {
        calls++;
        throw Exception('HTTP 429 请求过速，请稍后再试');
      },
    );
    const sample = SourceCheckSample(
      platform: 'demo', name: 'A', singer: 'B', songmid: 'C',
    );
    final report = await SourceCheckRunner(
      service: service,
      samples: const {'demo': sample},
      vipSamples: const {'demo': sample},
      findAlternates: (_) async => [sample],
    ).runScript(source);
    final platform = SourceCheckReport.fromJson(report!.toJson()).forPlatform('demo')!;
    expect(calls, 1);
    expect(platform.rateLimited, isTrue);
    expect(platform.hasSoftFail, isTrue);
    expect(platform.allHardFail, isFalse);
    expect(platform.vipTested, isFalse);
  });

  test('all declared qualities are probed in descending order', () async {
    final probed = <String>[];
    final service = _FakeService(
      capabilities: _capabilities({
        'tx': ['128k', 'flac', '320k', 'hires'],
      }),
      respond: (_, quality) async {
        probed.add(quality);
        return (url: 'https://cdn/tx.mp3', type: null);
      },
    );

    await _runner(
      service: service,
      probe: _okProbe(),
    ).runScript(source);

    // 声明顺序被打乱也必须按高→低检测全部音质。
    expect(probed, equals(['hires', 'flac', '320k', '128k']));
  });

  test('a platform without a sample is reported as skipped', () async {
    final service = _FakeService(
      capabilities: _capabilities({'tx': null, 'local': null}),
      respond: (_, _) async => (url: 'https://cdn/tx.mp3', type: null),
    );

    final report = await _runner(
      service: service,
      probe: _okProbe(),
    ).runScript(source);

    expect(report!.skippedPlatforms, contains('local'));
    expect(report.perPlatform.keys, equals(['tx']));
  });

  test('no returned URL is a hard failure', () async {
    final service = _FakeService(
      capabilities: _capabilities({'tx': null}),
      respond: (_, _) async => null,
    );

    final report = await _runner(
      service: service,
      probe: _okProbe(),
    ).runScript(source);

    final result = report!.forPlatform('tx')!.qualities['']!;
    expect(result.verdict, SourceCheckVerdict.hardFail);
    expect(result.message, contains('没有返回播放地址'));
    expect(report.forPlatform('tx')!.allHardFail, isTrue);
  });

  test('a script error is a hard failure and keeps the message', () async {
    final service = _FakeService(
      capabilities: _capabilities({'tx': null}),
      respond: (_, _) async => throw Exception('token 已失效'),
    );

    final report = await _runner(
      service: service,
      probe: _okProbe(),
    ).runScript(source);

    final result = report!.forPlatform('tx')!.qualities['']!;
    expect(result.verdict, SourceCheckVerdict.hardFail);
    expect(result.message, equals('token 已失效'));
  });

  test('timing out twice is a soft failure, not a hard one', () async {
    final service = _FakeService(
      capabilities: _capabilities({'tx': null}),
      respond: (_, _) => Completer<({String url, String? type})?>().future,
    );

    final report = await _runner(
      service: service,
      probe: _okProbe(),
      firstTimeout: const Duration(milliseconds: 10),
      retryTimeout: const Duration(milliseconds: 10),
    ).runScript(source);

    final platform = report!.forPlatform('tx')!;
    expect(platform.qualities['']!.verdict, SourceCheckVerdict.softFail);
    expect(platform.hasSoftFail, isTrue);
    expect(platform.allHardFail, isFalse);
  });

  test('a slow first call that succeeds on retry is marked cold start', () async {
    var calls = 0;
    final service = _FakeService(
      capabilities: _capabilities({'tx': null}),
      respond: (_, _) async {
        calls++;
        if (calls == 1) {
          await Future<void>.delayed(const Duration(milliseconds: 60));
        }
        return (url: 'https://cdn/tx.mp3', type: null);
      },
    );

    final report = await _runner(
      service: service,
      probe: _okProbe(),
      firstTimeout: const Duration(milliseconds: 20),
      retryTimeout: const Duration(seconds: 2),
    ).runScript(source);

    final result = report!.forPlatform('tx')!.qualities['']!;
    expect(calls, equals(2));
    expect(result.verdict, SourceCheckVerdict.ok);
    expect(result.coldStart, isTrue);
    expect(result.message, contains('冷启动'));
  });

  test('a probe timeout downgrades to a soft failure', () async {
    final service = _FakeService(
      capabilities: _capabilities({'tx': null}),
      respond: (_, _) async => (url: 'https://cdn/tx.mp3', type: null),
    );

    final report = await _runner(
      service: service,
      probe: _FakeProbe(
        (_, _) async =>
            const MediaProbeResult.failed('探测超时', timedOut: true),
      ),
    ).runScript(source);

    expect(
      report!.forPlatform('tx')!.qualities['']!.verdict,
      SourceCheckVerdict.softFail,
    );
  });

  test('a listener page instead of audio is a hard failure', () async {
    final service = _FakeService(
      capabilities: _capabilities({'tx': null}),
      respond: (_, _) async => (url: 'https://cdn/play', type: null),
    );

    final report = await _runner(
      service: service,
      probe: _FakeProbe(
        (_, _) async => const MediaProbeResult.failed('返回内容不是音频'),
      ),
    ).runScript(source);

    expect(
      report!.forPlatform('tx')!.qualities['']!.verdict,
      SourceCheckVerdict.hardFail,
    );
  });

  test('a clip far shorter than the sample track is rejected', () async {
    final service = _FakeService(
      capabilities: _capabilities({'tx': null}),
      respond: (_, _) async => (url: 'https://cdn/tx.mp3', type: null),
    );

    final report = await _runner(
      service: service,
      probe: _FakeProbe(
        // 样本曲 4:29，64 kbps 下限约 2.05 MB；300 KB 只可能是试听片段。
        (_, _) async => const MediaProbeResult(
          ok: true,
          message: '',
          sizeBytes: 300 * 1024,
          extension: '.mp3',
        ),
      ),
    ).runScript(source);

    final result = report!.forPlatform('tx')!.qualities['']!;
    expect(result.verdict, SourceCheckVerdict.hardFail);
    expect(result.message, contains('疑似试听片段'));
  });

  test('disabled sources are still tested', () async {
    final service = _FakeService(
      capabilities: _capabilities({'tx': null}),
      respond: (_, _) async => (url: 'https://cdn/tx.mp3', type: null),
    );

    await _runner(service: service, probe: _okProbe()).runScript(
      source,
    );

    // 检测意义在于「能不能用」，与被测试者当前有没有勾选启用无关。
    expect(service.requireEnabledFlags, equals([false]));
  });

  test('a script that fails to load still yields a report', () async {
    // 以前这里返回 null，界面于是停在「未检测」：用户点了按钮、等了一会儿，
    // 看到的状态和没点一样，只能认为检测没用。失败本身也要落进报告。
    final service = _FakeService(
      capabilities: null,
      respond: (_, _) async => null,
    );

    final report = await _runner(
      service: service,
      probe: _okProbe(),
    ).runScript(source);

    expect(report, isNotNull);
    expect(report!.scriptFailed, isTrue);
    expect(report.perPlatform, isEmpty);
  });

  test('cancelling stops before the next platform', () async {
    var calls = 0;
    final service = _FakeService(
      capabilities: _capabilities({'tx': null, 'kw': null, 'wy': null}),
      respond: (_, _) async {
        calls++;
        return (url: 'https://cdn/x.mp3', type: null);
      },
    );

    final report = await _runner(
      service: service,
      probe: _okProbe(),
    ).runScript(source, isCancelled: () => calls >= 1);

    expect(calls, equals(1));
    expect(report!.perPlatform.keys, equals(['tx']));
  });

  test('runAll keeps going when one script cannot be loaded', () async {
    final service = _FakeService(
      capabilities: _capabilities({'tx': null}),
      respond: (_, _) async => (url: 'https://cdn/tx.mp3', type: null),
      missing: {'broken'},
    );
    final progress = <SourceCheckProgress>[];

    final reports = await _runner(
      service: service,
      probe: _okProbe(),
    ).runAll([_source('ok'), _source('broken')], onProgress: progress.add);

    // 加载不起来的脚本也要留一份报告（标记 scriptFailed），否则它的卡片会
    // 永远停在「未检测」，用户不知道是没测还是脚本坏了。
    expect(
      reports.map((report) => report.sourceId),
      equals(['ok', 'broken']),
    );
    final broken = reports.singleWhere((report) => report.sourceId == 'broken');
    expect(broken.scriptFailed, isTrue);
    expect(progress, isNotEmpty);
    expect(progress.last.total, equals(1));
  });

  test('runAll keeps going when one script throws', () async {
    final service = _FakeService(
      capabilities: _capabilities({'tx': null}),
      respond: (_, _) async => (url: 'https://cdn/tx.mp3', type: null),
      throwing: {'boom'},
    );

    final reports = await _runner(
      service: service,
      probe: _okProbe(),
    ).runAll([_source('ok'), _source('boom'), _source('after')]);

    // 抛异常的脚本要被跳过，但不能中断它后面的脚本。
    expect(
      reports.map((report) => report.sourceId),
      equals(['ok', 'after']),
    );
  });

  test('cancelSignal aborts an in-flight fetch', () async {
    final service = _FakeService(
      capabilities: _capabilities({'tx': null}),
      respond: (_, _) => Completer<({String url, String? type})?>().future,
    );
    final cancelSignal = Completer<void>();
    unawaited(
      Future<void>.delayed(
        const Duration(milliseconds: 50),
        cancelSignal.complete,
      ),
    );

    final stopwatch = Stopwatch()..start();
    final report = await _runner(
      service: service,
      probe: _okProbe(),
    ).runScript(source, cancelSignal: cancelSignal.future);
    stopwatch.stop();

    // 不中止的话要等满 firstTimeout(8s)+retry(25s)；中止后立即收工。
    expect(report, isNull);
    expect(stopwatch.elapsedMilliseconds, lessThan(2000));
  });

  test('cancelSignal aborts an in-flight sample lookup', () async {
    final cancelSignal = Completer<void>();
    unawaited(
      Future<void>.delayed(
        const Duration(milliseconds: 50),
        cancelSignal.complete,
      ),
    );

    final report = await SourceCheckRunner(
      service: _FakeService(
        capabilities: _capabilities({'tx': null}),
        respond: (_, _) async => null,
      ),
      probe: _okProbe(),
      findSample: (platform) => Completer<SourceCheckSample?>().future,
    ).runScript(source, cancelSignal: cancelSignal.future);

    expect(report, isNull);
  });

  test('the sampling phase reports progress', () async {
    final progress = <SourceCheckProgress>[];

    await SourceCheckRunner(
      service: _FakeService(
        capabilities: _capabilities({'tx': null, 'kw': null}),
        respond: (_, _) async => (url: 'https://cdn/tx.mp3', type: null),
      ),
      probe: _okProbe(),
      findSample: (platform) async => _samples[platform],
    ).runScript(source, onProgress: progress.add);

    final sampling = progress
        .where((item) => item.stage == SourceCheckStage.sampling)
        .toList();
    expect(sampling.length, equals(2));
    expect(sampling.first.total, equals(2));
    expect(sampling.first.done, equals(0));
    expect(sampling.last.done, equals(1));
    // 取样结束后进入测试阶段。
    expect(progress.last.stage, SourceCheckStage.testing);
  });
  test('VIP sample check distinguishes full audio from trial clips and forwards timeout', () async {
    final probe = _FakeProbe((url, platform) async {
      // tx: regular & VIP both return 5 MB; wy: VIP returns 400 KB trial clip.
      final isWyVip = platform == 'wy' && url.contains('vip');
      return MediaProbeResult(
        ok: true,
        message: '',
        sizeBytes: isWyVip ? 400 * 1024 : 5 * 1024 * 1024,
        extension: '.mp3',
      );
    });
    final service = _FakeService(
      capabilities: _capabilities({'tx': ['flac', '320k'], 'wy': ['320k']}),
      respond: (platform, quality) async => (
        url: 'https://cdn/$platform-$quality.mp3',
        type: null,
      ),
      respondWithMusic: (music, quality) async => (
        url: 'https://cdn/${music.platform}-${music.songmid}-$quality.mp3',
        type: null,
      ),
    );
    final report = await SourceCheckRunner(
      service: service,
      probe: probe,
      samples: {
        'tx': const SourceCheckSample(
          platform: 'tx',
          name: 'Normal',
          singer: 'A',
          songmid: 'norm-tx',
          duration: Duration(minutes: 4),
        ),
        'wy': const SourceCheckSample(
          platform: 'wy',
          name: 'Normal',
          singer: 'B',
          songmid: 'norm-wy',
          duration: Duration(minutes: 4),
        ),
      },
      vipSamples: {
        'tx': const SourceCheckSample(
          platform: 'tx',
          name: 'VIP Full',
          singer: 'A',
          songmid: 'vip-tx',
          duration: Duration(minutes: 4),
        ),
        'wy': const SourceCheckSample(
          platform: 'wy',
          name: 'VIP Trial',
          singer: 'B',
          songmid: 'vip-wy',
          duration: Duration(minutes: 4),
        ),
      },
      firstTimeout: const Duration(milliseconds: 200),
      retryTimeout: const Duration(milliseconds: 400),
    ).runScript(source);

    expect(report, isNotNull);
    expect(report!.forPlatform('tx')!.vipOk, isTrue);
    expect(report.forPlatform('wy')!.anyOk, isTrue);
    expect(report.forPlatform('wy')!.vipOk, isFalse);
    expect(report.forPlatform('wy')!.vipResult!.message, contains('试听'));
    expect(report.vipOkPlatformCount, 1);
    expect(report.vipTestedPlatformCount, 2);
    expect(service.rethrowTimeoutFlags, everyElement(isTrue));

    final roundTrip = SourceCheckReport.fromJson(report.toJson());
    expect(roundTrip.forPlatform('tx')!.vipOk, isTrue);
    expect(roundTrip.forPlatform('wy')!.vipOk, isFalse);
    expect(roundTrip.vipOkPlatformCount, 1);
  });

  test('仅 VIP 成功时 partiallyAvailable 为 true，普通数字 429 不误判限流', () {
    final vipOnly = SourceCheckPlatformReport(
      platform: 'tx',
      qualities: const {},
      testedAt: DateTime.utc(2026),
      vipResult: const SourceCheckResult(
        platform: 'tx',
        quality: '320k',
        verdict: SourceCheckVerdict.ok,
        latencyMs: 120,
      ),
    );
    expect(vipOnly.anyOk, isTrue);
    expect(vipOnly.partiallyAvailable, isTrue);

    expect(SourceCheckResult.isRateLimit('HTTP 429 · Too Many Requests'), isTrue);
    expect(SourceCheckResult.isRateLimit('status=429'), isTrue);
    expect(SourceCheckResult.isRateLimit('429'), isTrue);
    expect(SourceCheckResult.isRateLimit('song 429 failed at line 429'), isFalse);
  });

  test('请求间隙取消检测时返回 null，不落盘残缺报告', () async {
    final source = _source('s-cancel-between');
    var calls = 0;
    var cancelled = false;
    final service = _FakeService(
      capabilities: _capabilities({
        'tx': ['flac', '320k'],
      }),
      respond: (_, _) async {
        calls++;
        // 第一档完成后、第二档开始前触发取消
        cancelled = true;
        return (url: 'https://example.com/ok.flac', type: 'flac');
      },
    );

    final report = await _runner(
      service: service,
      probe: _okProbe(),
    ).runScript(source, isCancelled: () => cancelled);

    expect(calls, 1);
    expect(report, isNull);
  });
}

/// 检测样本来自平台配置的试听关键词，测试里给固定的几首即可。
const Map<String, SourceCheckSample> _samples = {
  'tx': SourceCheckSample(
    platform: 'tx',
    name: '晴天',
    singer: '周杰伦',
    songmid: 'tx-1',
    duration: Duration(minutes: 4, seconds: 29),
  ),
  'kw': SourceCheckSample(
    platform: 'kw',
    name: '晴天',
    singer: '周杰伦',
    songmid: 'kw-1',
    duration: Duration(minutes: 4, seconds: 29),
  ),
  'wy': SourceCheckSample(
    platform: 'wy',
    name: '晴天',
    singer: '周杰伦',
    songmid: 'wy-1',
    duration: Duration(minutes: 4, seconds: 29),
  ),
};

SourceCheckRunner _runner({
  required CustomSourceService service,
  MediaProbe? probe,
  Duration firstTimeout = const Duration(seconds: 8),
  Duration retryTimeout = const Duration(seconds: 25),
}) => SourceCheckRunner(
  service: service,
  probe: probe,
  samples: _samples,
  firstTimeout: firstTimeout,
  retryTimeout: retryTimeout,
);

CustomSource _source(String id) => CustomSource(
  id: id,
  name: '源 $id',
  description: '',
  version: '1.0.0',
  author: 'tester',
  script: '// script',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

LxSourceCapabilities _capabilities(Map<String, List<String>?> platforms) {
  return LxSourceCapabilities.fromInitData({
    'sources': {
      for (final entry in platforms.entries)
        entry.key: {
          'musicUrl': true,
          if (entry.value != null) 'qualitys': entry.value,
        },
    },
  });
}

MediaProbe _okProbe() => _FakeProbe(
  (_, _) async => const MediaProbeResult(
    ok: true,
    message: '',
    sizeBytes: 5 * 1024 * 1024,
    extension: '.mp3',
  ),
);

class _FakeProbe implements MediaProbe {
  _FakeProbe(this._respond);

  final Future<MediaProbeResult> Function(String url, String platform) _respond;

  @override
  Future<MediaProbeResult> probe(
    String url, {
    required String platform,
    Duration timeout = const Duration(seconds: 6),
  }) => _respond(url, platform);
}

class _FakeService extends CustomSourceService {
  _FakeService({
    required this.capabilities,
    required this.respond,
    this.respondWithMusic,
    this.missing = const <String>{},
    this.throwing = const <String>{},
  });

  final LxSourceCapabilities? capabilities;
  final Future<({String url, String? type})?> Function(
    String platform,
    String quality,
  )
  respond;
  final Future<({String url, String? type})?> Function(
    MusicItem music,
    String quality,
  )?
  respondWithMusic;

  /// 这些 id 模拟「脚本加载失败」。
  final Set<String> missing;

  /// 这些 id 模拟「capabilitiesOf 直接抛异常」。
  final Set<String> throwing;

  final List<bool> requireEnabledFlags = <bool>[];
  final List<bool> rethrowTimeoutFlags = <bool>[];

  @override
  Future<LxSourceCapabilities?> capabilitiesOf(String sourceId) async {
    if (throwing.contains(sourceId)) throw Exception('engine boom');
    return missing.contains(sourceId) ? null : capabilities;
  }

  @override
  Future<({String url, String? type})?> getMusicUrlDetailed(
    String sourceId,
    MusicItem music, {
    String quality = '320k',
    bool requireEnabled = true,
    Duration? timeout,
    bool rethrowTimeout = false,
  }) {
    requireEnabledFlags.add(requireEnabled);
    rethrowTimeoutFlags.add(rethrowTimeout);
    if (respondWithMusic != null) return respondWithMusic!(music, quality);
    return respond(music.platform, quality);
  }
}
