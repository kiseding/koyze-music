import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/audio/mpv_engine.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart' as mpv;

class _SingleTrackPlayer extends Fake implements mpv.Player {}

void main() {
  test('单曲 mpv 引擎切换随机状态不触发原生列表操作', () async {
    final engine = MpvEngine(_SingleTrackPlayer());
    expect(engine.shuffleModeEnabled, isFalse);
    await engine.setShuffleModeEnabled(true);
    expect(engine.shuffleModeEnabled, isTrue);
    await engine.setShuffleModeEnabled(false);
    expect(engine.shuffleModeEnabled, isFalse);
  });
}
