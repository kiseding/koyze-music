import 'dart:async';
import 'dart:math' as math;

import 'package:mpv_audio_kit/mpv_audio_kit.dart' as mpv;

import 'audio_spectrum.dart';
import 'mpv_engine.dart';
import 'playback_engine.dart';

/// 原生侧的工厂。
///
/// 只有引擎真的是 mpv 才有 FFT 管线可订阅。just_audio 没有任何等价的
/// 频谱能力（它的 `audio_session` 不暴露采样），因此返回空实现让播放页
/// 整块不渲染，而不是显示一条永远不动的空条。
AudioSpectrumSource buildAudioSpectrumSource(PlaybackEngine? engine) {
  if (engine is MpvEngine && engine.supportsPcmTap) {
    return MpvAudioSpectrumSource(engine.rawPlayer);
  }
  return const NoopAudioSpectrumSource();
}

/// 播放页频谱条该用的 FFT 参数。
///
/// 2048 点 FFT 在 48 kHz 下约 43 ms。保留 32 个对数频段，但提早到
/// 14 kHz 收尾，减少空气频段的占比。较低的采集底限保留微弱的泛音，
/// 最终显示范围由 [mapPlayerSpectrumBands] 按频段决定。
const mpv.SpectrumSettings kSpectrumSettings = mpv.SpectrumSettings(
  fftSize: 2048,
  bandCount: 32,
  bandLowHz: 30,
  bandHighHz: 14000,
  emitInterval: Duration(milliseconds: 33),
  // The strip shapes the unsmoothed bins once, after frequency weighting.
  attackSmoothing: 1,
  releaseSmoothing: 1,
  minDb: -80,
  maxDb: -10,
  overlapFactor: 4,
);

/// 心理声学 Mel 拐点（Hz）：相比纯等比对数分频，减少 30–120 Hz 重复命中
/// 同一 FFT bin 的冗余段，把更多柱子分配给 250 Hz – 4 kHz 人声共振峰区。
const double _kMelPivotHz = 60.0;

double _hzToMelWarp(double hz) => math.log(1 + hz / _kMelPivotHz);

double _melWarpToHz(double warped) => _kMelPivotHz * (math.exp(warped) - 1);

/// 结合粉红噪声斜率（+3.3 dB/oct）与人声临场感钟形加权（中心 ~1.6 kHz），
/// 让 250 Hz – 4 kHz 人声基频、共振峰与咬字细节与低频鼓点达到听感平衡。
double _perceptualGainDb(double centerHz) {
  final octavesFrom250 = math.log(centerHz / 250.0) / math.ln2;
  final pinkTiltDb = octavesFrom250 * 3.3;
  final vocalOctaveOffset = math.log(centerHz / 1600.0) / math.ln2;
  final vocalPresenceDb =
      4.5 * math.exp(-0.5 * vocalOctaveOffset * vocalOctaveOffset / 1.45);
  return pinkTiltDb + vocalPresenceDb;
}

/// 在单帧内按感知频率轴聚合真实 FFT bin。
///
/// 相比纯均值（会把单音/泛音稀释在宽高频段里）或纯单点峰值（容易被伴奏
/// 单频针尖盖过人声谐波族），只对频段内距离主峰 12 dB 以内的活跃 bin 做
/// 聚合，并对宽人声谐波簇给予温和的能量体量补偿，同时保持全频段一致的
/// 38 dB 动态窗口，不向邻段借能量。
List<double> mapPlayerSpectrumBands(mpv.FftFrame frame) {
  final bins = frame.bins;
  final count = frame.bands.length;
  final values = List<double>.filled(count, 0, growable: false);
  if (bins.isEmpty ||
      count == 0 ||
      frame.sampleRate <= 0 ||
      frame.bandLowHz <= 0 ||
      frame.bandHighHz <= frame.bandLowHz) {
    return values;
  }
  final binHz = frame.sampleRate / (2 * bins.length);
  final minWarp = _hzToMelWarp(frame.bandLowHz);
  final maxWarp = _hzToMelWarp(frame.bandHighHz);
  final warpStep = (maxWarp - minWarp) / count;
  const dbSpan = 70.0; // kSpectrumSettings.maxDb (-10) - minDb (-80)
  const windowFloorDb = -54.0;
  const windowRangeDb = 38.0; // [-54 dB, -16 dB]，全频段保持一致灵敏度

  var lowHz = frame.bandLowHz;
  for (var i = 0; i < count; i++) {
    final highHz = i == count - 1
        ? frame.bandHighHz
        : _melWarpToHz(minWarp + warpStep * (i + 1));
    final start = (lowHz / binHz).floor().clamp(1, bins.length);
    final end = (highHz / binHz).ceil().clamp(start, bins.length);
    final centerHz = math.sqrt(lowHz * highHz);
    lowHz = highHz;
    if (start == end) continue;

    final width = end - start;
    var strongest = 0.0;
    var second = 0.0;
    for (var j = start; j < end; j++) {
      final raw = bins[j];
      final value = raw.isFinite ? raw.clamp(0.0, 1.0) : 0.0;
      if (value > strongest) {
        second = strongest;
        strongest = value;
      } else if (value > second) {
        second = value;
      }
    }
    if (strongest <= 0.0001) continue;

    // 只在主峰 12 dB（~0.17）以内的活跃 bin 中计算谐波体量，避免空 bin 把
    // 纯音或细泛音拉垮，同时让人声多谐波共振峰更有厚度。
    final activeCutoff = (strongest - 0.17).clamp(0.0, 1.0);
    var activeSum = 0.0;
    var activeCount = 0;
    for (var j = start; j < end; j++) {
      final raw = bins[j];
      final value = raw.isFinite ? raw.clamp(0.0, 1.0) : 0.0;
      if (value >= activeCutoff && value > 0.0001) {
        activeSum += value;
        activeCount++;
      }
    }

    final crest = width == 1 ? strongest : strongest * 0.68 + second * 0.32;
    final activeMean = activeCount > 0 ? activeSum / activeCount : crest;
    final level = crest * 0.72 + activeMean * 0.28;
    // 多 bin 同时活跃（如人声元音共振峰）给最高 +2.5 dB 体量加成。
    final harmonicBodyDb = activeCount > 2
        ? (math.log(activeCount - 1) / math.ln2).clamp(0.0, 2.5)
        : 0.0;

    final rawDb = kSpectrumSettings.minDb + level * dbSpan;
    final weightedDb = rawDb + _perceptualGainDb(centerHz) + harmonicBodyDb;
    values[i] = ((weightedDb - windowFloorDb) / windowRangeDb).clamp(0.0, 1.0);
  }
  return values;
}

/// 面向人声与动态段落的时域频谱塑形器（方案 A 自适应 AGC + 方案 B 稳态铺底抑制）。
///
/// 1. **慢速自适应 AGC**：跟踪当前乐段的活跃响度包络，轻声清唱段自动温和抬升，
///    副歌大响度段留出余量不顶死，同时静音门限以下不放大底噪。
/// 2. **稳态背景抑制 + 起音增强**：每频段维护慢速背景铺底包络，压低持续不动的
///    Pad / 弦乐底噪，让人声咬字、换气、颤音与鼓点起音更清晰地跳出来。
class PlayerSpectrumDynamicShaper {
  List<double> _steadyBed = const [];
  double _loudnessEnvelope = 0.55;

  void reset() {
    _steadyBed = const [];
    _loudnessEnvelope = 0.55;
  }

  List<double> shape(
    List<double> rawBands, {
    double bandLowHz = 30,
    double bandHighHz = 14000,
  }) {
    final count = rawBands.length;
    if (count == 0) return const [];
    if (_steadyBed.length != count) {
      _steadyBed = List<double>.filled(count, 0.0);
    }

    var peak = 0.0;
    for (var i = 0; i < count; i++) {
      final v = rawBands[i];
      if (v > peak) peak = v;
    }

    // 静音帧直接归零并平滑衰减历史包络，避免把底噪或静音放大。
    if (peak <= 0.004) {
      _loudnessEnvelope += (0.55 - _loudnessEnvelope) * 0.04;
      for (var i = 0; i < count; i++) {
        _steadyBed[i] *= 0.85;
      }
      return List<double>.filled(count, 0.0, growable: false);
    }

    // 取非零频段中的高分位活跃度（约 85% 分位），避免单根鼓点把整条人声压扁。
    final sorted = List<double>.of(rawBands)..sort();
    final refIndex = ((count - 1) * 0.85).round().clamp(0, count - 1);
    final frameActivity = (sorted[refIndex] * 0.7 + peak * 0.3).clamp(0.0, 1.0);

    // 进副歌快收（~0.4s）防削顶，进轻声段慢放（~1.8s）防呼吸抽吸感。
    final agcAlpha = frameActivity > _loudnessEnvelope ? 0.08 : 0.018;
    _loudnessEnvelope += (frameActivity - _loudnessEnvelope) * agcAlpha;
    final agcGain = (0.68 / _loudnessEnvelope.clamp(0.24, 0.92)).clamp(
      0.82,
      2.2,
    );

    final minWarp = _hzToMelWarp(bandLowHz);
    final maxWarp = _hzToMelWarp(bandHighHz);
    final warpStep = (maxWarp - minWarp) / count;

    final out = List<double>.filled(count, 0.0, growable: false);
    for (var i = 0; i < count; i++) {
      final raw = rawBands[i].clamp(0.0, 1.0);
      if (raw <= 0.0005) {
        _steadyBed[i] *= 0.90;
        continue;
      }
      final lowHz = i == 0 ? bandLowHz : _melWarpToHz(minWarp + warpStep * i);
      final highHz = i == count - 1
          ? bandHighHz
          : _melWarpToHz(minWarp + warpStep * (i + 1));
      final centerHz = math.sqrt(lowHz * highHz);

      // 人声区（250 Hz – 4 kHz）给更高的起音对比权重，突出咬字与旋律起伏。
      final vocalDist = math.log(centerHz / 1300.0) / math.ln2;
      final vocalWeight = math.exp(-0.5 * vocalDist * vocalDist / 2.2);

      final scaled = (raw * agcGain).clamp(0.0, 1.25);
      final bed = _steadyBed[i];
      // 背景铺底上升慢、下降稍快，稳态和弦会逐渐沉成底色，瞬态起音不被吃掉。
      final bedAlpha = scaled > bed ? 0.032 : 0.075;
      final nextBed = bed + (scaled - bed) * bedAlpha;
      _steadyBed[i] = nextBed;

      final onset = (scaled - bed).clamp(0.0, 1.0);
      final combined =
          scaled * (0.64 - 0.08 * vocalWeight) +
          onset * (0.52 + 0.36 * vocalWeight);

      // 柔和膝部压缩（0.82 以上软收口），副歌大动态仍有层次不平头。
      out[i] = _softKneeClamp(combined);
    }
    return out;
  }

  static double _softKneeClamp(double x) {
    if (x <= 0.0) return 0.0;
    if (x <= 0.82) return x;
    final excess = x - 0.82;
    return (0.82 + 0.18 * (1.0 - math.exp(-excess / 0.22))).clamp(0.0, 1.0);
  }
}

/// 从 mpv 的 `stream.fft` 取实时频谱。
///
/// 数据在音频输出端采集，**位于效果链之后**——用户听到什么，频谱就是什么。
/// 调了均衡器、Preamp、限幅，这里的形状会立刻跟着变，正好和均衡器页的
/// 曲线互相印证。
class MpvAudioSpectrumSource implements AudioSpectrumSource {
  MpvAudioSpectrumSource(this._player);

  final mpv.Player _player;
  final PlayerSpectrumDynamicShaper _shaper = PlayerSpectrumDynamicShaper();

  /// 已投递出去的订阅。持有它是为了在 [dispose] 时明确取消——
  /// `stream.fft` 是惰性管线，最后一个订阅取消后 FFT 才会停，光靠
  /// 宿主 widget 被回收并不保证这一点（播放页在导航栈里常驻）。
  StreamSubscription<mpv.FftFrame>? _subscription;
  StreamController<SpectrumFrame>? _controller;
  bool _configured = false;
  bool _disposed = false;

  @override
  bool get available => !_disposed;

  @override
  Stream<SpectrumFrame> get frames {
    if (_disposed) return const Stream<SpectrumFrame>.empty();
    final existing = _controller;
    if (existing != null) return existing.stream;

    // 单订阅广播包一层：多个消费方（例如以后歌词页也要画）不会各自
    // 触发一条 mpv 订阅，也不会因为其中一方先取消就把另一方的流掐掉。
    final controller = StreamController<SpectrumFrame>.broadcast(
      onListen: _start,
      onCancel: _stop,
    );
    _controller = controller;
    return controller.stream;
  }

  void _start() {
    final controller = _controller;
    if (_disposed || controller == null) return;
    _shaper.reset();
    _configure();
    _subscription = _player.stream.fft.listen(
      (frame) {
        final rawBands = mapPlayerSpectrumBands(frame);
        controller.add(
          SpectrumFrame(
            bands: _shaper.shape(
              rawBands,
              bandLowHz: frame.bandLowHz,
              bandHighHz: frame.bandHighHz,
            ),
            bandLowHz: frame.bandLowHz,
            bandHighHz: frame.bandHighHz,
          ),
        );
      },
      // 引擎销毁、切到 just_audio 时流会关掉。这里不让错误冒到界面：
      // 频谱是装饰，挂了就静默停住，不该影响播放。
      onError: (_) {},
      cancelOnError: false,
    );
  }

  void _stop() {
    final subscription = _subscription;
    _subscription = null;
    unawaited(subscription?.cancel());
  }

  void _configure() {
    if (_configured) return;
    _configured = true;
    // 失败不抛：老版本 libmpv 可能没有频谱属性，那时保持默认即可。
    unawaited(_player.setSpectrum(kSpectrumSettings).catchError((_) {}));
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final subscription = _subscription;
    _subscription = null;
    final controller = _controller;
    _controller = null;
    await subscription?.cancel();
    await controller?.close();
  }
}
