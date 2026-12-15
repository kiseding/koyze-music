import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:rxdart/rxdart.dart';

/// 只改发给系统媒体会话的副本。应用内的歌曲、队列和播放记录始终使用原歌手。
class LockScreenAudioHandler extends CompositeAudioHandler {
  LockScreenAudioHandler(AudioHandler inner) : super(inner) {
    _subscription = inner.mediaItem.listen((_) => _publish());
  }

  final _systemItem = BehaviorSubject<MediaItem?>.seeded(null);
  late final StreamSubscription<MediaItem?> _subscription;
  MediaItem? _source;
  String? _shownLine;
  ({String mediaId, String line})? _lyric;

  @override
  ValueStream<MediaItem?> get mediaItem => _systemItem;

  String get currentLyricLine => _shownLine ?? '';

  void updateLyric(({String mediaId, String line})? lyric) {
    _lyric = lyric;
    _publish();
  }

  void _publish() {
    final item = super.mediaItem.value;
    if (item == null || item.id != _lyric?.mediaId) _lyric = null;
    final line = _lyric?.line;
    // MediaItem 的 == 只比较 id；封面或时长补齐时也要转发新的实例。
    if (identical(item, _source) && line == _shownLine) return;
    _source = item;
    _shownLine = line;
    // iOS Now Playing、鸿蒙 AVSession 和部分 Android 系统卡片读取 artist；
    // Android 的 MediaDescription 需要 displayTitle 才会采用 displaySubtitle。
    _systemItem.add(
      item == null || line == null
          ? item
          : item.copyWith(
              artist: line,
              displayTitle: item.displayTitle ?? item.title,
              displaySubtitle: line,
              displayDescription: item.displayDescription ?? item.album,
            ),
    );
  }

  Future<void> dispose() async {
    await _subscription.cancel();
    await _systemItem.close();
  }
}
