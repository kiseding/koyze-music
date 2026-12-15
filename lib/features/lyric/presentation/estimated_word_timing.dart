import 'package:flutter/widgets.dart' show Characters;

import '../domain/lyric.dart';

/// 只生成显示用的时间轴，不改歌词缓存、译文或原生逐字时间。
Lyrics withEstimatedWordTiming(Lyrics lyrics, {Duration? trackDuration}) {
  if (lyrics.isEmpty) return lyrics;
  final lines = lyrics.lines;
  return Lyrics(
    raw: lyrics.raw,
    lines: [
      for (var i = 0; i < lines.length; i++)
        _estimateLine(
          lines[i],
          i + 1 < lines.length ? lines[i + 1].time : trackDuration,
        ),
    ],
  );
}

final _latin = RegExp(r"^[a-zA-Z0-9À-ɏ'’]+$");
final _punctuation = RegExp(r'^[\s\p{P}]+$', unicode: true);

LyricLine _estimateLine(LyricLine line, Duration? end) {
  if (line.hasWordTiming || line.text.trim().isEmpty) return line;
  final gap = end == null ? null : (end - line.time).inMilliseconds;
  if (gap != null && gap < 100) return line;
  // 按字素分割，保留组合字符。拉丁单词连续填充，标点和空格不单独起拍。
  final parts = <String>[];
  final weights = <int>[];
  var prefix = '';
  var latin = false;
  for (final char in Characters(line.text)) {
    final isLatin = _latin.hasMatch(char);
    if (isLatin && latin) {
      parts.last += char;
      if (weights.last < 8) weights.last++;
    } else if (_punctuation.hasMatch(char)) {
      if (parts.isEmpty) {
        prefix += char;
      } else {
        parts.last += char;
      }
    } else {
      parts.add('$prefix$char');
      weights.add(3);
      prefix = '';
    }
    latin = isLatin && parts.isNotEmpty;
  }
  if (parts.isEmpty) return line;
  final total = weights.reduce((a, b) => a + b);
  // 长间奏和末句不拉满整段空白；短句也不能唱到下一句之后。
  final cap = (total * 180).clamp(1200, 6500);
  final span = gap == null ? cap : gap.clamp(0, cap);
  if (span < parts.length) return line;
  var elapsed = 0;
  var weight = 0;
  final words = <LyricWord>[];
  for (var i = 0; i < parts.length; i++) {
    weight += weights[i];
    final next = span * weight ~/ total;
    words.add(
      LyricWord(
        text: parts[i],
        time: line.time + Duration(milliseconds: elapsed),
        duration: Duration(milliseconds: next - elapsed),
      ),
    );
    elapsed = next;
  }
  return line.copyWith(words: words);
}
