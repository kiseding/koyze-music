import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/artwork_image.dart';
import '../../../../core/widgets/song_artwork.dart';
import '../../domain/music_item.dart';
import '../player_provider.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
final _missingArtworkProvider = FutureProvider.autoDispose
    .family<String?, MusicItem>(
      (ref, song) => ref.watch(artworkFillProvider).resolve(song),
    );

/// 迷你栏补齐的封面也用于全屏和转场。按歌曲订阅，避免迟到的结果串到下一首。
final playerArtworkUrlProvider = Provider.autoDispose<String?>((ref) {
  final song = ref.watch(currentMusicProvider);
  if (song == null) return null;
  final url = song.artwork?.trim();
  if (url != null && url.isNotEmpty && !url.contains('{')) return url;
  final fill = ref.watch(artworkFillProvider);
  return fill.cachedFor(song) ?? ref.watch(_missingArtworkProvider(song)).value;
});

/// 小封面直接使用原先为全屏预热的解码档位，交接时复用同一张图片。
class PlayerCoverImage extends StatelessWidget {
  const PlayerCoverImage(this.url, {super.key});

  final String? url;

  @override
  Widget build(BuildContext context) {
    final artwork = url;
    if (artwork == null || artwork.isEmpty) return const _CoverPlaceholder();
    return ArtworkImage(
      artwork,
      cacheWidth: kPlayerArtworkDecodeWidth,
      deferDuringEntrance: false,
      frameBuilder: (_, child, frame, _) =>
          frame == null ? const _CoverPlaceholder() : child,
      errorBuilder: (_, _, _) => const _CoverPlaceholder(),
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder();

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => ColoredBox(
      color: AppColors.cardAlt(context),
      child: Center(
        child: KoyzeIcon(
          CupertinoIcons.music_note,
          color: AppColors.mutedText(context),
          size: (constraints.biggest.shortestSide * 0.46).clamp(0.0, 80.0),
        ),
      ),
    ),
  );
}
