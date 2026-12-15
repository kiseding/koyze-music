import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/lock_screen_audio_handler.dart';
import '../../player/presentation/player_provider.dart';
import '../../settings/presentation/settings_provider.dart';
import 'lyric_provider.dart';

/// 熄屏时没有 Flutter 帧，不能等派生 provider 在下一帧重建。
/// 直接订阅进度、媒体和歌词加载事件，在同一轮事件结束后读取校准过的时间轴。
void Function() bindLockScreenLyrics(
  ProviderContainer container,
  LockScreenAudioHandler handler,
) {
  final subscriptions = <ProviderSubscription<Object?>>[];
  var scheduled = false;

  void refresh() {
    if (scheduled) return;
    scheduled = true;
    scheduleMicrotask(() {
      scheduled = false;
      if (subscriptions.isEmpty) return;
      // 先刷新当前歌曲，触发 LyricNotifier 切歌并清空上一首的歌词。
      final music = container.read(currentMusicProvider);
      final lyrics = container.read(currentLyricLoadProvider).lyrics;
      final index = lyrics.getTimedLineIndex(
        container.read(lyricPositionProvider),
      );
      final line = index < 0 ? '' : lyrics.lines[index].text.trim();
      handler.updateLyric(
        music == null || line.isEmpty
            ? null
            : (mediaId: music.identityKey, line: line),
      );
    });
  }

  void stop() {
    for (final subscription in subscriptions) {
      subscription.close();
    }
    subscriptions.clear();
  }

  final toggle = container.listen(lockScreenLyricEnabledProvider, (_, enabled) {
    stop();
    if (!enabled) {
      handler.updateLyric(null);
      return;
    }
    for (final source in <ProviderListenable<Object?>>[
      currentMediaItemProvider,
      currentLyricLoadProvider,
      playerPositionProvider,
      lyricOffsetProvider,
    ]) {
      subscriptions.add(container.listen(source, (_, _) => refresh()));
    }
    refresh();
  }, fireImmediately: true);
  return () {
    toggle.close();
    stop();
  };
}
