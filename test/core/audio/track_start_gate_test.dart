import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/audio/track_start_gate.dart';

void main() {
  const old = Duration(minutes: 2);
  late DateTime now;
  late TrackStartGate gate;
  setUp(() {
    now = DateTime(2026);
    gate = TrackStartGate(
      initialPosition: Duration.zero,
      previousPosition: old,
      clock: () => now,
    );
  });

  test('初次绑定已在播放的歌曲可以直接读取当前进度', () {
    final first = TrackStartGate(
      initialPosition: Duration.zero,
      previousPosition: null,
    );
    expect(first.resolve(old, sourceInstalled: true), old);
  });

  test('慢加载时不把等待时间算进起播窗口，静音占位源也不能开闸', () {
    expect(gate.resolve(Duration.zero, sourceInstalled: false), Duration.zero);
    now = now.add(const Duration(seconds: 10));
    expect(gate.resolve(old, sourceInstalled: false), Duration.zero);
    expect(gate.resolve(old, sourceInstalled: true), Duration.zero);
  });

  test('音源虽已装好，首包迟迟不到时也不放行停留在上一首的读数', () {
    expect(gate.resolve(Duration.zero, sourceInstalled: true), Duration.zero);
    now = now.add(const Duration(seconds: 5));
    expect(gate.resolve(old, sourceInstalled: true), Duration.zero);
    const start = Duration(milliseconds: 300);
    expect(gate.resolve(start, sourceInstalled: true), start);
  });

  test('保留已确认的新歌进度，过滤迟到的旧位置，正常倍速进度不受影响', () {
    expect(gate.resolve(Duration.zero, sourceInstalled: true), Duration.zero);
    now = now.add(const Duration(milliseconds: 200));
    const start = Duration(milliseconds: 400);
    expect(gate.resolve(start, sourceInstalled: true), start);
    expect(gate.resolve(old, sourceInstalled: true), start);
    now = now.add(const Duration(seconds: 1));
    const advanced = Duration(milliseconds: 2400);
    expect(gate.resolve(advanced, sourceInstalled: true), advanced);
  });

  test('首帧严重延迟时仍能跟上进度，不会一直停在 0', () {
    const late = Duration(seconds: 3);
    expect(gate.resolve(late, sourceInstalled: true), Duration.zero);
    now = now.add(const Duration(seconds: 2));
    expect(gate.resolve(late, sourceInstalled: true), late);
    expect(gate.resolve(old, sourceInstalled: true), old);
  });

  test('同曲换音质和断点续播保留请求的非零起点', () {
    const resume = Duration(seconds: 42);
    final reload = TrackStartGate(
      initialPosition: resume,
      previousPosition: old,
    );
    expect(reload.resolve(Duration.zero, sourceInstalled: false), resume);
    const next = Duration(seconds: 43);
    expect(reload.resolve(next, sourceInstalled: true), next);
  });
}
