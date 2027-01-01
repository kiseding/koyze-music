import 'dart:math';

import '../../player/domain/music_item.dart';

/// 每日推荐只从收藏中选歌，独立于「猜你喜欢」的刷新和播放记录。
List<MusicItem> dailyFavoriteMix(List<MusicItem> favorites, DateTime day) {
  const limit = 20;
  final pool = favorites.where((song) => song.isPlayable).toList()
    ..shuffle(Random(day.year * 10000 + day.month * 100 + day.day));
  final ids = <String>{};
  final tracks = <(String, String)>{};
  final artists = <String>{};
  final picks = <MusicItem>[];
  final extras = <MusicItem>[];
  for (final song in pool) {
    final artist = song.singer.trim().toLowerCase();
    final title = song.name.trim().toLowerCase();
    if (!ids.add(song.identityKey) || !tracks.add((title, artist))) continue;
    // 优先覆盖不同歌手，收藏集中时再用同一歌手的其他曲目补足。
    if (artists.add(artist)) {
      picks.add(song);
      if (picks.length == limit) break;
    } else {
      extras.add(song);
    }
  }
  return picks..addAll(extras.take(limit - picks.length));
}
