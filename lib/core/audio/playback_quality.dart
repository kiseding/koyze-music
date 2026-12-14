/// 与设置页 AudioQualityOption 对齐的音质 token（避免 audio_handler 依赖 settings）。
enum AudioQualityToken { low, high, lossless, lossless24, hires }

String playQualityToken(AudioQualityToken token) {
  switch (token) {
    case AudioQualityToken.low:
      return '128k';
    case AudioQualityToken.high:
      return '320k';
    case AudioQualityToken.lossless:
      return 'flac';
    case AudioQualityToken.lossless24:
      return 'flac24bit';
    case AudioQualityToken.hires:
      return 'hires';
  }
}

class QualityReloadIntent {
  final Duration position;
  final bool resumeAfterReload;

  const QualityReloadIntent(this.position, this.resumeAfterReload);
}

QualityReloadIntent qualityReloadIntent({
  required Duration position,
  required Duration? duration,
  required bool desiredPlayingIntent,
}) {
  var clampedPosition = position.isNegative ? Duration.zero : position;
  if (duration != null &&
      duration >= Duration.zero &&
      clampedPosition > duration) {
    clampedPosition = duration;
  }
  return QualityReloadIntent(clampedPosition, desiredPlayingIntent);
}
