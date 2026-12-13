// Copyright 2024 Koyze Contributors
// Licensed under the Apache License, Version 2.0

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/artwork_collage.dart';
import '../../../core/widgets/artwork_image.dart';
import '../../../l10n/app_strings.dart';
import '../../player/domain/music_item.dart';
import '../domain/playlist.dart';

/// 歌单详情页的视觉锚点页头。
///
/// 为什么不做成可滚动内容里的第一项：列表是按 `itemExtent` 固定行高的
/// 分页列表，页头进列表会把「定位到某首歌」的偏移计算全打乱；同时横屏下
/// 列表是网格，也塞不下一个整宽页头。所以页头固定在列表上方，靠监听滚动
/// 把自己的高度收掉——观感一样，但列表的偏移体系一动不动。
class PlaylistHeroHeader extends StatefulWidget {
  const PlaylistHeroHeader({
    super.key,
    required this.playlist,
    required this.songs,
    required this.scrollController,
    required this.topInset,
    this.enabled = true,
  });

  final Playlist playlist;

  /// 当前页歌曲，用来拼封面。空则退回「首字 + 渐变」。
  final List<MusicItem> songs;
  final ScrollController scrollController;

  /// 页头要自己让出顶栏（页面开着 extendBodyBehindAppBar）。
  final double topInset;

  /// 多选/编辑态下收起页头，把屏幕让给列表。
  final bool enabled;

  static const double expandedExtent = 108;

  @override
  State<PlaylistHeroHeader> createState() => _PlaylistHeroHeaderState();
}

class _PlaylistHeroHeaderState extends State<PlaylistHeroHeader> {
  static const double _collapseDistance = 96.0;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return SizedBox(height: widget.topInset);
    }
    // 直接由 ScrollController 连续驱动高度与淡出，替代原先 8 档阶梯量化导致的
    // 顿挫感，同时省去滚动期间的 setState。
    return AnimatedBuilder(
      animation: widget.scrollController,
      child: Padding(
        padding: EdgeInsets.only(top: widget.topInset),
        child: _body(context),
      ),
      builder: (context, child) {
        final offset = widget.scrollController.hasClients
            ? widget.scrollController.offset
            : 0.0;
        final progress = (offset / _collapseDistance).clamp(0.0, 1.0);
        final height =
            widget.topInset +
            PlaylistHeroHeader.expandedExtent * (1 - progress);
        final opacity = (1 - progress * 1.45).clamp(0.0, 1.0);
        return SizedBox(
          height: height,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topCenter,
              minHeight: widget.topInset + PlaylistHeroHeader.expandedExtent,
              maxHeight: widget.topInset + PlaylistHeroHeader.expandedExtent,
              child: FadeTransition(
                opacity: AlwaysStoppedAnimation<double>(opacity),
                child: Transform.translate(
                  offset: Offset(0, -14 * progress),
                  child: child,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _body(BuildContext context) {
    final playlist = widget.playlist;
    final name = S.of(context).builtinPlaylistName(playlist.id, playlist.name);
    final accent = AppColors.accentOf(context);
    final artworks = <String?>[
      if (playlist.coverUrl != null) playlist.coverUrl,
      for (final song in widget.songs) song.artwork,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: AppColors.isDark(context) ? 0.28 : 0.10,
                  ),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: ArtworkCollage(
              artworks: artworks,
              size: 88,
              radius: 16,
              artworkBuilder: (url, size) => ArtworkImage(
                url,
                width: size,
                height: size,
                fit: BoxFit.cover,
              ),
              fallback: _playlistFallbackCover(
                context,
                playlist.id,
                name,
                accent,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.pageTitle(
                    AppColors.onScaffold(context),
                  ).copyWith(fontSize: 20),
                ),
                const SizedBox(height: 5),
                Text(
                  S
                      .of(context)
                      .playlistMeta(playlist.songCount, playlist.description),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.caption(
                    AppColors.secondaryText(context),
                  ).copyWith(fontFeatures: AppText.tabular),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Widget _playlistFallbackCover(
  BuildContext context,
  String playlistId,
  String name,
  Color accent, {
  double iconSize = 34,
  double fontSize = 30,
}) {
  final isDark = AppColors.isDark(context);
  final (Color tone, IconData? icon) = switch (playlistId) {
    'local' => (const Color(0xFFAF6BFF), Icons.folder_rounded),
    'recent' => (const Color(0xFF3E8BFF), Icons.history_rounded),
    'favorites' => (const Color(0xFFFF453A), Icons.favorite_rounded),
    _ => (accent, null),
  };
  return DecoratedBox(
    decoration: BoxDecoration(
      color: tone.withValues(alpha: isDark ? 0.22 : 0.14),
      border: Border.all(
        color: tone.withValues(alpha: isDark ? 0.34 : 0.22),
        width: 0.8,
      ),
    ),
    child: Center(
      child: icon != null
          ? Icon(icon, size: iconSize, color: tone)
          : Text(
              name.isEmpty ? '♪' : name.substring(0, 1),
              style: TextStyle(
                color: AppColors.onScaffold(context),
                fontSize: fontSize,
                fontWeight: FontWeight.w700,
              ),
            ),
    ),
  );
}

/// 歌单详情页在横屏/宽屏下的左侧粘性视觉摘要栏。
///
/// 放大展示歌单封面拼贴、标题与元信息，
/// 让右侧整栏专注歌曲列表；封面通过 [ArtworkImage] 自动遵守入场动效延迟加载。
class PlaylistHeroSidebar extends StatelessWidget {
  const PlaylistHeroSidebar({
    super.key,
    required this.playlist,
    required this.songs,
  });

  final Playlist playlist;
  final List<MusicItem> songs;

  @override
  Widget build(BuildContext context) {
    final name = S.of(context).builtinPlaylistName(playlist.id, playlist.name);
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final artworks = <String?>[
      if (playlist.coverUrl != null) playlist.coverUrl,
      for (final song in songs) song.artwork,
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 260.0;
        final heightBudget = MediaQuery.sizeOf(context).height * 0.36;
        final widthBudget = available - 32;
        final rawCover = widthBudget < heightBudget
            ? widthBudget
            : heightBudget;
        final coverSize = rawCover.clamp(96.0, 260.0).toDouble();
        return GlassSurface(
          style: AppGlassStyle.regular,
          backdrop: false,
          solidBehind: true,
          borderRadius: BorderRadius.circular(20),
          padding: const EdgeInsets.all(16),
          border: Border.fromBorderSide(
            AppGlass.hairline(context, emphasized: false),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: isDark ? 0.30 : 0.11,
                        ),
                        blurRadius: 18,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: ArtworkCollage(
                    artworks: artworks,
                    size: coverSize,
                    radius: 18,
                    artworkBuilder: (url, size) => ArtworkImage(
                      url,
                      width: size,
                      height: size,
                      fit: BoxFit.cover,
                    ),
                    fallback: _playlistFallbackCover(
                      context,
                      playlist.id,
                      name,
                      accent,
                      iconSize: 44,
                      fontSize: 40,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppText.pageTitle(
                  AppColors.onScaffold(context),
                ).copyWith(fontSize: 19, height: 1.22),
              ),
              const SizedBox(height: 5),
              Text(
                S
                    .of(context)
                    .playlistMeta(playlist.songCount, playlist.description),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppText.caption(
                  AppColors.secondaryText(context),
                ).copyWith(fontFeatures: AppText.tabular),
              ),
            ],
          ),
        );
      },
    );
  }
}
