import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/recommend/domain/daily_mix.dart';

void main() {
  final day = DateTime(2026, 12, 31);
  MusicItem song(int i, {String source = 'demo', bool playable = true}) =>
      MusicItem(
        id: '$i',
        name: 'Track $i',
        singer: 'Artist ${i % 4}',
        source: source,
        isPlayable: playable,
      );

  test('同一天顺序稳定，跨年换一批，不修改收藏顺序', () {
    final songs = List.generate(100, (i) => song(i));
    final mix = dailyFavoriteMix(songs, day);
    expect(mix, hasLength(20));
    expect(mix.take(4).map((s) => s.singer).toSet(), hasLength(4));
    expect(dailyFavoriteMix(songs, DateTime(2026, 12, 31, 20)), mix);
    expect(dailyFavoriteMix(songs, DateTime(2027)), isNot(mix));
    expect(songs.first.id, '0');
  });

  test('没有可用收藏时返回空，跨平台同曲只选一次', () {
    expect(dailyFavoriteMix([], day), isEmpty);
    expect(dailyFavoriteMix([song(1, playable: false)], day), isEmpty);
    final picks = dailyFavoriteMix([
      song(1),
      song(1, source: 'other'),
      song(2),
    ], day);
    expect(picks.map((s) => s.name), unorderedEquals(['Track 1', 'Track 2']));
  });
}
