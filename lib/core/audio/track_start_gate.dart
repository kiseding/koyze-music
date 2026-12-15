/// 一次装源请求的进度。请求尚未提交时，即使系统会话仍是 playing，
/// 引擎里也可能是上一首歌或临时静音源，只能显示这次请求的起点。
class TrackStartGate {
  TrackStartGate({
    required this.initialPosition,
    required Duration? previousPosition,
    DateTime Function()? clock,
  }) : _previousPosition = previousPosition,
       _guarding = previousPosition != null && initialPosition == Duration.zero,
       _clock = clock ?? DateTime.now;

  final Duration initialPosition;
  final Duration? _previousPosition;
  final DateTime Function() _clock;
  bool _guarding;
  DateTime? _installedAt;
  Duration _lastAccepted = Duration.zero;

  /// 已对当前音源发出 seek，允许播放头立即跳到任意位置。
  void allowSeek() => _guarding = false;

  Duration resolve(Duration position, {required bool sourceInstalled}) {
    if (!sourceInstalled) return initialPosition;
    if (!_guarding) return position;

    // 只从新源装好后计时。mpv 的 open 会先把镜像清零，后面还可能
    // 补发旧的 time-pos；不能因为看到了第一个 0 就解除保护。
    final now = _clock();
    final elapsed = now.difference(_installedAt ??= now);
    // 按支持的最高 2 倍速留出正常推进量，另给事件分发留半秒余量。
    final plausible =
        position <= elapsed * 2 + const Duration(milliseconds: 500);
    if (elapsed >= const Duration(seconds: 2)) {
      // 就绪后仍在等首包时，不能光凭超时就把上一首停下的读数放回来。
      // 其余迟到的首帧则正常跟上，避免跳过静音时进度卡住。
      if (!plausible && position == _previousPosition) return _lastAccepted;
      _guarding = false;
      return position;
    }
    if (plausible && position > _lastAccepted) _lastAccepted = position;
    return _lastAccepted;
  }
}
