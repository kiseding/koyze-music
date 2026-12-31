import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/text/artist_names.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/desktop_song_context_menu.dart';
import '../../../core/widgets/empty_widget.dart';
import '../../../core/widgets/favorite_button.dart';
import '../../../core/widgets/koyze_icon.dart';
import '../../../core/widgets/koyze_song_tile.dart'
    show formatSongDuration, watchIsCurrentSong;
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/song_artwork.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../l10n/app_strings.dart';
import '../../../router/app_routes.dart';
import '../../player/domain/music_item.dart';
import '../../player/domain/player_service.dart';
import '../../player/presentation/player_provider.dart';
import '../../playlist/presentation/playlist_provider.dart'
    show favoriteSongsProvider, isFavoriteMusic;
import '../../sync/presentation/sync_phase1_provider.dart';
import '../domain/recommendation_engine.dart';
import '../domain/recommendation_tuning.dart';
import 'recommendation_provider.dart';

/// 桌面端「猜你喜欢」专属视图（私人漫游主舞台 + 完整曲目表）：
/// - 顶部：今日私人漫游横幅（播放全部 / 换一批 / AI 定制）
/// - 下方「为你推荐」：带推荐理由徽章、悬停收藏 / 不喜欢与右键菜单的桌面曲目表格
class DesktopRecommendationView extends ConsumerStatefulWidget {
  const DesktopRecommendationView({
    super.key,
    required this.recommendationsAsync,
    required this.tuning,
    required this.aiReady,
    required this.onRefresh,
    required this.onAiRecommend,
    required this.onResetTuning,
  });

  final AsyncValue<List<RecommendedSong>> recommendationsAsync;
  final RecommendationTuning tuning;
  final bool aiReady;
  final VoidCallback onRefresh;
  final VoidCallback onAiRecommend;
  final Future<void> Function() onResetTuning;

  @override
  ConsumerState<DesktopRecommendationView> createState() =>
      _DesktopRecommendationViewState();
}

class _DesktopRecommendationViewState
    extends ConsumerState<DesktopRecommendationView> {
  static const _warmAmber = Color(0xFFF97316);

  Future<void> _dislikeSong(MusicItem song) async {
    final s = S.of(context);
    try {
      await ref
          .read(ratingServiceProvider)
          .set(song.identityKey, PlayerService.dislikedRating);
      await ref.read(recommendationProvider.notifier).refresh();
      if (!mounted) return;
      showAppNotification(s.dislikedNote, type: AppNotificationType.success);
    } catch (error) {
      if (!mounted) return;
      showAppNotification(
        '${s.dislikeFailed}: $error',
        type: AppNotificationType.error,
      );
    }
  }

  void _openArtist(MusicItem song) {
    final artists = splitArtistNames(song.singer);
    if (artists.isEmpty) return;
    context.push(
      AppRoutes.artistUri(
        name: artists.first,
        platform: song.platform,
        source: song.source,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final bottomInset = RootShellLayout.obscuredBottomOf(context);
    final playerService = ref.read(playerServiceProvider);

    return Container(
      color: AppColors.scaffold(context),
      child: widget.recommendationsAsync.when(
        skipLoadingOnReload: true,
        skipLoadingOnRefresh: true,
        loading: () => Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1280),
            child: const Padding(
              padding: EdgeInsets.fromLTRB(32, 24, 32, 24),
              child: SingleChildScrollView(
                physics: NeverScrollableScrollPhysics(),
                child: KoyzeSongListSkeleton(showIndex: true),
              ),
            ),
          ),
        ),
        error: (error, _) => EmptyWidget(
          icon: CupertinoIcons.exclamationmark_circle,
          iconColor: AppColors.error,
          message: s.loadFailed,
          subtitle: '$error',
          actionText: s.retry,
          onAction: widget.onRefresh,
        ),
        data: (recommendations) {
          if (recommendations.isEmpty) {
            return EmptyWidget(
              icon: CupertinoIcons.sparkles,
              iconColor: _warmAmber,
              message: s.noRecommendations,
              subtitle: s.recommendationsNeedFavorites,
              actionText: s.refresh,
              onAction: widget.onRefresh,
            );
          }

          final activeSongs = recommendations
              .map((r) => r.song)
              .toList(growable: false);

          void playAt(int index) {
            if (index < 0 || index >= activeSongs.length) return;
            unawaited(
              playerService.playPlaylist(
                activeSongs,
                index: index,
                manualPlayName: activeSongs[index].name,
              ),
            );
          }

          return LayoutBuilder(
            builder: (context, constraints) {
              final maxW = constraints.maxWidth;
              final hPad = maxW >= 1040 ? 32.0 : (maxW >= 680 ? 24.0 : 16.0);
              final contentW = (maxW.clamp(0.0, 1320.0) - hPad * 2).clamp(
                0.0,
                1320.0,
              );
              final showReasonCol = contentW >= 640;
              final showAlbumCol = contentW >= 880;

              return ScrollConfiguration(
                behavior: ScrollConfiguration.of(
                  context,
                ).copyWith(scrollbars: false),
                child: CustomScrollView(
                  slivers: [
                    // 顶部私人漫游横幅
                    SliverToBoxAdapter(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1320),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(hPad, 20, hPad, 24),
                            child: _DailyMixHeroBanner(
                              totalCount: recommendations.length,
                              leadSongs: recommendations
                                  .take(3)
                                  .map((r) => r.song)
                                  .toList(growable: false),
                              aiReady: widget.aiReady,
                              tuning: widget.tuning,
                              onPlayAll: () => playAt(0),
                              onRefresh: widget.onRefresh,
                              onAiRecommend: widget.onAiRecommend,
                              onResetTuning: widget.onResetTuning,
                            ),
                          ),
                        ),
                      ),
                    ),

                    // 下方「为你推荐」桌面曲目表格
                    if (recommendations.isNotEmpty) ...[
                      SliverToBoxAdapter(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1320),
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 12),
                              child: Row(
                                children: [
                                  Text(
                                    '为你推荐',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.3,
                                      color: AppColors.onScaffold(context),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppColors.fill(context),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      '${recommendations.length} 首',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: AppText.tabular,
                                        color: AppColors.mutedText(context),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1320),
                            child: Padding(
                              padding: EdgeInsets.symmetric(horizontal: hPad),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: AppColors.card(context),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: AppColors.hairline(
                                      context,
                                    ).withValues(alpha: 0.78),
                                    width: 0.75,
                                  ),
                                ),
                                padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                                child: Column(
                                  children: [
                                    // 对齐表头
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                        10,
                                        6,
                                        10,
                                        8,
                                      ),
                                      child: Row(
                                        children: [
                                          SizedBox(
                                            width: 28,
                                            child: Center(
                                              child: Text(
                                                '#',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: AppColors.mutedText(
                                                    context,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            flex: 5,
                                            child: Text(
                                              '歌曲 / 歌手',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.mutedText(
                                                  context,
                                                ),
                                              ),
                                            ),
                                          ),
                                          if (showReasonCol) ...[
                                            const SizedBox(width: 12),
                                            Expanded(
                                              flex: 3,
                                              child: Text(
                                                '推荐理由',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: AppColors.mutedText(
                                                    context,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                          if (showAlbumCol) ...[
                                            const SizedBox(width: 12),
                                            Expanded(
                                              flex: 3,
                                              child: Text(
                                                '专辑',
                                                style: TextStyle(
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: AppColors.mutedText(
                                                    context,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                          const SizedBox(width: 12),
                                          SizedBox(
                                            width: 116,
                                            child: Text(
                                              '操作 / 时长',
                                              textAlign: TextAlign.right,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.mutedText(
                                                  context,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    SizedBox(
                                      height: 0.5,
                                      child: ColoredBox(
                                        color: AppColors.hairline(
                                          context,
                                        ).withValues(alpha: 0.7),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    for (var i = 0; i < recommendations.length; i++)
                                      _DesktopRecommendRow(
                                        rank: i + 1,
                                        rec: recommendations[i],
                                        showReasonCol: showReasonCol,
                                        showAlbumCol: showAlbumCol,
                                        onTap: () => playAt(i),
                                        onTapArtist: () =>
                                            _openArtist(recommendations[i].song),
                                        onDislike: () =>
                                            _dislikeSong(recommendations[i].song),
                                        onContextMenu: (pos) =>
                                            showDesktopSongContextMenu(
                                              context: context,
                                              ref: ref,
                                              globalPosition: pos,
                                              song: recommendations[i].song,
                                              onPlay: () => playAt(i),
                                              onArtist: () => _openArtist(recommendations[i].song),
                                              onRemove: () => _dislikeSong(recommendations[i].song),
                                              removeLabel: '不感兴趣',
                                            ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],

                    SliverToBoxAdapter(
                      child: SizedBox(height: 28 + bottomInset),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// 顶部「今日私人漫游」大横幅卡。
class _DailyMixHeroBanner extends StatelessWidget {
  const _DailyMixHeroBanner({
    required this.totalCount,
    required this.leadSongs,
    required this.aiReady,
    required this.tuning,
    required this.onPlayAll,
    required this.onRefresh,
    required this.onAiRecommend,
    required this.onResetTuning,
  });

  final int totalCount;
  final List<MusicItem> leadSongs;
  final bool aiReady;
  final RecommendationTuning tuning;
  final VoidCallback onPlayAll;
  final VoidCallback onRefresh;
  final VoidCallback onAiRecommend;
  final Future<void> Function() onResetTuning;

  @override
  Widget build(BuildContext context) {
    final lead = leadSongs.isNotEmpty ? leadSongs.first : null;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          stops: [0.0, 0.56, 1.0],
          colors: [Color(0xFFF97316), Color(0xFFB45309), Color(0xFF2A1609)],
        ),
        border: Border.all(
          color: CupertinoColors.white.withValues(alpha: 0.12),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          if (lead != null)
            Positioned.fill(
              child: Opacity(
                opacity: 0.22,
                child: SongArtwork(
                  lead,
                  fit: BoxFit.cover,
                  deferDuringEntrance: false,
                  placeholder: const SizedBox.shrink(),
                ),
              ),
            ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  stops: const [0.0, 0.58, 1.0],
                  colors: [
                    const Color(0xFFF97316).withValues(alpha: 0.78),
                    const Color(0xFF9A3412).withValues(alpha: 0.86),
                    const Color(0xFF1F1108).withValues(alpha: 0.94),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 3.5,
                            ),
                            decoration: BoxDecoration(
                              color: CupertinoColors.black.withValues(
                                alpha: 0.26,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const KoyzeIcon(
                                  CupertinoIcons.sparkles,
                                  size: 12,
                                  color: CupertinoColors.white,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  '每日私人推荐 · $totalCount 首',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: AppText.tabular,
                                    color: CupertinoColors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            S.of(context).forYou,
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.4,
                              color: CupertinoColors.white,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '基于你的常听歌手、红心收藏与最近播放实时生成',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: CupertinoColors.white.withValues(
                                alpha: 0.84,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (leadSongs.isNotEmpty) ...[
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 46.0 + (leadSongs.length - 1) * 26,
                        height: 48,
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            for (var i = leadSongs.length - 1; i >= 0; i--)
                              Positioned(
                                left: i * 26.0,
                                top: 0,
                                child: Container(
                                  width: 46,
                                  height: 46,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF2A1609),
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(
                                      color: CupertinoColors.white.withValues(
                                        alpha: 0.45,
                                      ),
                                      width: 1.5,
                                    ),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x40000000),
                                        blurRadius: 10,
                                        offset: Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(9.5),
                                    child: SongArtwork(
                                      leadSongs[i],
                                      width: 46,
                                      height: 46,
                                      deferDuringEntrance: false,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    _HeroActionButton(
                      icon: CupertinoIcons.play_fill,
                      label: '播放全部',
                      primary: true,
                      onTap: onPlayAll,
                    ),
                    _HeroActionButton(
                      icon: CupertinoIcons.refresh,
                      label: '换一批',
                      primary: false,
                      onTap: onRefresh,
                    ),
                    _HeroActionButton(
                      icon: CupertinoIcons.sparkles,
                      label: aiReady ? 'AI 定制口味' : 'AI 推荐',
                      primary: false,
                      onTap: onAiRecommend,
                    ),
                    if (tuning.isNotEmpty)
                      _HeroActionButton(
                        icon: CupertinoIcons.arrow_counterclockwise,
                        label: S.of(context).recommendTuningReset,
                        primary: false,
                        onTap: () => unawaited(onResetTuning()),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroActionButton extends StatelessWidget {
  const _HeroActionButton({
    required this.icon,
    required this.label,
    required this.primary,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool primary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? CupertinoColors.black : CupertinoColors.white;

    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(17),
      focusScale: 1.03,
      builder: (context, focused, hovered) {
        final active = hovered || focused;
        final bg = primary
            ? CupertinoColors.white.withValues(alpha: active ? 0.92 : 1.0)
            : CupertinoColors.black.withValues(alpha: active ? 0.42 : 0.28);

        return AnimatedScale(
          scale: active ? 1.03 : 1.0,
          duration: const Duration(milliseconds: 120),
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(17),
              border: primary
                  ? null
                  : Border.all(
                      color: CupertinoColors.white.withValues(alpha: 0.22),
                      width: 0.8,
                    ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                KoyzeIcon(icon, size: 13.5, color: fg),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: primary ? FontWeight.w700 : FontWeight.w600,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 底部桌面推荐表格行。
class _DesktopRecommendRow extends ConsumerStatefulWidget {
  const _DesktopRecommendRow({
    required this.rank,
    required this.rec,
    required this.showReasonCol,
    required this.showAlbumCol,
    required this.onTap,
    required this.onTapArtist,
    required this.onDislike,
    required this.onContextMenu,
  });

  final int rank;
  final RecommendedSong rec;
  final bool showReasonCol;
  final bool showAlbumCol;
  final VoidCallback onTap;
  final VoidCallback onTapArtist;
  final VoidCallback onDislike;
  final ValueChanged<Offset> onContextMenu;

  @override
  ConsumerState<_DesktopRecommendRow> createState() =>
      _DesktopRecommendRowState();
}

class _DesktopRecommendRowState extends ConsumerState<_DesktopRecommendRow> {
  @override
  Widget build(BuildContext context) {
    final song = widget.rec.song;
    final isPlaying = watchIsCurrentSong(ref, song);
    final isFavorite = ref.watch(
      favoriteSongsProvider.select(
        (async) => isFavoriteMusic(song, async.valueOrNull ?? const []),
      ),
    );
    final accent = AppColors.accentOf(context);
    final duration = formatSongDuration(song.effectiveDuration);
    final reasonText = widget.rec.reasons.join(' · ');

    return TvFocusable(
      onTap: widget.onTap,
      onContextMenu: widget.onContextMenu,
      borderRadius: BorderRadius.circular(10),
      builder: (context, focused, hovered) {
        final active = hovered || focused;
        final showActions = active || isPlaying;
        final showFav = showActions || isFavorite;
        return Container(
          margin: const EdgeInsets.only(bottom: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: isPlaying
                ? accent.withValues(alpha: 0.13)
                : (active ? AppColors.fill(context) : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 28,
                child: Center(
                  child: isPlaying
                      ? KoyzeIcon(
                          CupertinoIcons.waveform,
                          size: 13.5,
                          color: accent,
                        )
                      : (active
                            ? KoyzeIcon(
                                CupertinoIcons.play_fill,
                                size: 12.5,
                                color: accent,
                              )
                            : Text(
                                '${widget.rank}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  fontFeatures: AppText.tabular,
                                  color: AppColors.mutedText(context),
                                ),
                              )),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 5,
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: SongArtwork(
                        song,
                        width: 36,
                        height: 36,
                        deferDuringEntrance: false,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            song.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: isPlaying
                                  ? accent
                                  : AppColors.onScaffold(context),
                            ),
                          ),
                          const SizedBox(height: 1),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: widget.onTapArtist,
                            child: Text(
                              song.singer,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: AppColors.mutedText(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.showReasonCol) ...[
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: reasonText.isNotEmpty
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.scaffold(context),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: AppColors.hairline(
                                  context,
                                ).withValues(alpha: 0.7),
                                width: 0.6,
                              ),
                            ),
                            child: Text(
                              reasonText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: AppColors.secondaryText(context),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ],
              if (widget.showAlbumCol) ...[
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Text(
                    song.album.isNotEmpty ? song.album : '—',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.mutedText(context),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 12),
              SizedBox(
                width: 116,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    IgnorePointer(
                      ignoring: !showFav,
                      child: Opacity(
                        opacity: showFav ? 1.0 : 0.0,
                        child: FavoriteButton(
                          song: song,
                          isFavorite: isFavorite,
                          iconSize: 15,
                          buttonExtent: 26,
                        ),
                      ),
                    ),
                    IgnorePointer(
                      ignoring: !showActions,
                      child: Opacity(
                        opacity: showActions ? 1.0 : 0.0,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: widget.onDislike,
                            child: SizedBox(
                              width: 26,
                              height: 26,
                              child: Center(
                                child: KoyzeIcon(
                                  CupertinoIcons.hand_thumbsdown,
                                  size: 14,
                                  color: AppColors.mutedText(context),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 48,
                      child: Text(
                        duration.isNotEmpty ? duration : '--:--',
                        maxLines: 1,
                        softWrap: false,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontFeatures: AppText.tabular,
                          color: AppColors.mutedText(context),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
