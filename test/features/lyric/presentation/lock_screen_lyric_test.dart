import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/audio/lock_screen_audio_handler.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/features/lyric/domain/lyric.dart';
import 'package:koyze/features/lyric/presentation/lock_screen_lyric.dart';
import 'package:koyze/features/lyric/presentation/lyric_provider.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/settings/presentation/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

MediaItem _track(String id) {
  final song = MusicItem(
    id: id,
    name: '歌名$id',
    singer: '歌手$id',
    source: 'test',
  );
  return MediaItem(
    id: song.identityKey,
    title: song.name,
    artist: song.singer,
    album: '专辑',
    extras: song.toJson(),
  );
}

void main() {
  testWidgets('没有界面帧时仍逐行更新，开关、偏移、跳转和切歌同步到系统副本', (tester) async {
    SharedPreferences.setMockInitialValues({'lyric_offset_ms': 0});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final inner = BaseAudioHandler();
    final system = LockScreenAudioHandler(inner);
    final pending = Completer<Lyrics>();
    final container = ProviderContainer(
      overrides: [
        lockScreenLyricEnabledProvider.overrideWith(
          () => LockScreenLyricNotifier(storage: () async => storage),
        ),
        lyricOffsetProvider.overrideWith(
          () => LyricOffsetNotifier(storage: () async => storage),
        ),
        currentMediaItemProvider.overrideWith((_) => inner.mediaItem),
        lyricLoaderProvider.overrideWithValue((song) async {
          if (song.id == 'B') return pending.future;
          return const Lyrics(
            raw: '',
            lines: [
              LyricLine(time: Duration(seconds: 1), text: '第一句'),
              LyricLine(time: Duration(seconds: 3), text: '第二句'),
              LyricLine(time: Duration(seconds: 4), text: '   '),
            ],
          );
        }),
      ],
    );
    final unbind = bindLockScreenLyrics(container, system);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const SizedBox()),
    );
    // 从这里到所有断言结束，只执行异步回调，不向 Flutter 请求绘制下一帧。
    final first = _track('A');
    inner.mediaItem.add(first);
    final position = container.read(playerPositionProvider.notifier);
    position.update(const Duration(seconds: 2));
    await tester.idle();
    expect(system.mediaItem.value, same(first));
    final toggle = container.read(lockScreenLyricEnabledProvider.notifier);
    toggle.setEnabled(true);
    await tester.idle();
    expect(system.mediaItem.value?.artist, '第一句');
    expect(system.mediaItem.value?.displayTitle, '歌名A');
    expect(system.mediaItem.value?.displaySubtitle, '第一句');
    expect(inner.mediaItem.value, same(first));
    expect(container.read(currentMusicProvider)?.singer, '歌手A');
    position.update(const Duration(seconds: 3));
    await tester.idle();
    expect(system.mediaItem.value?.artist, '第二句');
    final patched = first.copyWith(artUri: Uri.parse('file:///cover.jpg'));
    inner.mediaItem.add(patched);
    await tester.idle();
    expect(system.mediaItem.value?.artUri, patched.artUri);
    expect(system.mediaItem.value?.artist, '第二句');
    container.read(lyricOffsetProvider.notifier).setOffset(500);
    await tester.idle();
    expect(system.mediaItem.value?.artist, '第一句');
    position.update(const Duration(seconds: 5));
    await tester.idle();
    expect(system.mediaItem.value, same(patched));
    position.update(Duration.zero);
    await tester.idle();
    expect(system.mediaItem.value, same(patched));
    position.update(const Duration(seconds: 2));
    await tester.idle();
    expect(system.mediaItem.value?.artist, '第一句');
    final second = _track('B');
    inner.mediaItem.add(second);
    await tester.idle();
    expect(system.mediaItem.value, same(second));
    pending.complete(
      const Lyrics(
        raw: '',
        lines: [LyricLine(time: Duration.zero, text: '新歌首句')],
      ),
    );
    await tester.idle();
    expect(system.mediaItem.value?.artist, '新歌首句');
    toggle.setEnabled(false);
    expect(system.mediaItem.value, same(second));
    expect(system.mediaItem.value?.displaySubtitle, isNull);
    unbind();
    await tester.pumpWidget(const SizedBox());
    container.dispose();
    await tester.runAsync(system.dispose);
    await inner.mediaItem.close();
  }, timeout: const Timeout(Duration(seconds: 15)));
}
