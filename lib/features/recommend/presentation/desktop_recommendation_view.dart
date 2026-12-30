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
import '../../../l10n/app_strings.dart';
import '../../../router/app_routes.dart';
import '../../player/domain/music_item.dart';
import '../../player/domain/player_service.dart';
import '../../player/presentation/player_provider.dart';
import '../../sync/presentation/sync_phase1_provider.dart';
import '../domain/recommendation_engine.dart';
import '../domain/recommendation_tuning.dart';
import 'recommendation_provider.dart';

/// 桌面端「猜你喜欢」专属视图（方案 A · 私人漫游主舞台 + 精选封面卡 + 完整曲目表）：
/// - 顶部 Bento：左 7 列今日私人漫游横幅（播放全部 / 换一批 / AI 定制）+ 右 5 列按推荐理由实时筛选
/// - 中段「最懂你的精选」：4 张高契合大封面焦点卡
/// - 底部「更多为你推荐」：带推荐理由徽章、悬停收藏 / 不喜欢与右键菜单的桌面曲目表格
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
  String? _selectedReason;

  static const _warmAmber = Color(0xFFF97316);

  /// 从推荐结果中按出现频次提炼去重后的推荐理由标签（零硬编码）。
  List<String> _extractReasonTags(List<RecommendedSong> items) {
    final counts = <String, int>{};
    for (final rec in items) {
      for (final raw in rec.reasons) {
        final r = raw.trim();
        if (r.isEmpty) continue;
        counts[r] = (counts[r] ?? 0) + 1;
      }
    }
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted.take(7).map((e) => e.key).toList(growable: false);
  }

  /// 从当前推荐里提取前 4 位代表歌手用于口味画像展示。
  List<String> _extractTopArtists(List<RecommendedSong> items) {
    final counts = <String, int>{};
    final originalName = <String, String>{};
    for (final rec in items) {
      for (final raw in splitArtistNames(rec.song.singer)) {
        final name = raw.trim();
        if (name.isEmpty) continue;
        final key = name.toLowerCase();
        originalName.putIfAbsent(key, () => name);
        counts[key] = (counts[key] ?? 0) + 1;
      }
    }
    final sorted = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted
        .take(4)
        .map((e) => originalName[e.key]!)
        .toList(growable: false);
  }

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

          final reasonTags = _extractReasonTags(recommendations);
          final activeReason =
              _selectedReason != null && reasonTags.contains(_selectedReason)
              ? _selectedReason
              : null;
          final filtered = activeReason == null
              ? recommendations
              : recommendations
                    .where((r) => r.reasons.contains(activeReason))
                    .toList(growable: false);
          final activeSongs = filtered.map((r) => r.song).toList(growable: false);
          final picks = filtered.take(4).toList(growable: false);
          final rest = filtered.length > 4
              ? filtered.sublist(4)
              : const <RecommendedSong>[];
          final topArtists = _extractTopArtists(recommendations);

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
              final wideBento = contentW >= 840;
              final pickCols = contentW >= 720 ? 4 : 2;
              final showReasonCol = contentW >= 640;
              final showAlbumCol = contentW >= 880;

              return ScrollConfiguration(
                behavior: ScrollConfiguration.of(
                  context,
                ).copyWith(scrollbars: false),
                child: CustomScrollView(
                  slivers: [
                    // 顶部私人漫游 Bento 双卡
                    SliverToBoxAdapter(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1320),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(hPad, 20, hPad, 24),
                            child: wideBento
                                ? IntrinsicHeight(
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Expanded(
                                          flex: 7,
                                          child: _DailyMixHeroBanner(
                                            totalCount: recommendations.length,
                                            leadSongs: recommendations
                                                .take(3)
                                                .map((r) => r.song)
                                                .toList(growable: false),
                                            aiReady: widget.aiReady,
                                            onPlayAll: () => playAt(0),
                                            onRefresh: widget.onRefresh,
                                            onAiRecommend: widget.onAiRecommend,
                                          ),
                                        ),
                                        const SizedBox(width: 14),
                                        Expanded(
                                          flex: 5,
                                          child: _TasteFilterCard(
                                            tags: reasonTags,
                                            selectedTag: activeReason,
                                            filteredCount: filtered.length,
                                            topArtists: topArtists,
                                            tuning: widget.tuning,
                                            onSelectTag: (tag) => setState(
                                              () => _selectedReason = tag,
                                            ),
                                            onResetTuning: widget.onResetTuning,
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _DailyMixHeroBanner(
                                        totalCount: recommendations.length,
                                        leadSongs: recommendations
                                            .take(3)
                                            .map((r) => r.song)
                                            .toList(growable: false),
                                        aiReady: widget.aiReady,
                                        onPlayAll: () => playAt(0),
                                        onRefresh: widget.onRefresh,
                                        onAiRecommend: widget.onAiRecommend,
                                      ),
                                      const SizedBox(height: 14),
                                      _TasteFilterCard(
                                        tags: reasonTags,
                                        selectedTag: activeReason,
                                        filteredCount: filtered.length,
                                        topArtists: topArtists,
                                        tuning: widget.tuning,
                                        onSelectTag: (tag) => setState(
                                          () => _selectedReason = tag,
                                        ),
                                        onResetTuning: widget.onResetTuning,
                                      ),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                    ),

                    // 中段「最懂你的精选」Top 4 封面焦点卡
                    if (picks.isNotEmpty) ...[
                      SliverToBoxAdapter(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1320),
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 12),
                              child: Row(
                                children: [
                                  Text(
                                    '最懂你的精选',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.3,
                                      color: AppColors.onScaffold(context),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    '匹配度最高',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppColors.mutedText(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(
                          ((maxW - 1320) / 2).clamp(0.0, 4000.0) + hPad,
                          0,
                          ((maxW - 1320) / 2).clamp(0.0, 4000.0) + hPad,
                          rest.isNotEmpty ? 28 : 16,
                        ),
                        sliver: SliverGrid.builder(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: pickCols,
                                crossAxisSpacing: 14,
                                mainAxisSpacing: 14,
                                childAspectRatio: 0.78,
                              ),
                          itemCount: picks.length,
                          itemBuilder: (context, i) {
                            final rec = picks[i];
                            return _FeaturedRecommendCard(
                              rec: rec,
                              onTap: () => playAt(i),
                              onContextMenu: (pos) =>
                                  showDesktopSongContextMenu(
                                    context: context,
                                    ref: ref,
                                    globalPosition: pos,
                                    song: rec.song,
                                    onPlay: () => playAt(i),
                                  ),
                            );
                          },
                        ),
                      ),
                    ],

                    // 底部「更多为你推荐」桌面曲目表格
                    if (rest.isNotEmpty) ...[
                      SliverToBoxAdapter(
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1320),
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 12),
                              child: Row(
                                children: [
                                  Text(
                                    '更多为你推荐',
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
                                      '${rest.length} 首',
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
                                    for (var i = 0; i < rest.length; i++)
                                      _DesktopRecommendRow(
                                        rank: i + 5,
                                        rec: rest[i],
                                        showReasonCol: showReasonCol,
                                        showAlbumCol: showAlbumCol,
                                        onTap: () => playAt(i + 4),
                                        onTapArtist: () =>
                                            _openArtist(rest[i].song),
                                        onDislike: () =>
                                            _dislikeSong(rest[i].song),
                                        onContextMenu: (pos) =>
                                            showDesktopSongContextMenu(
                                              context: context,
                                              ref: ref,
                                              globalPosition: pos,
                                              song: rest[i].song,
                                              onPlay: () => playAt(i + 4),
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

/// 左侧「今日私人漫游」大横幅卡。
class _DailyMixHeroBanner extends StatelessWidget {
  const _DailyMixHeroBanner({
    required this.totalCount,
    required this.leadSongs,
    required this.aiReady,
    required this.onPlayAll,
    required this.onRefresh,
    required this.onAiRecommend,
  });

  final int totalCount;
  final List<MusicItem> leadSongs;
  final bool aiReady;
  final VoidCallback onPlayAll;
  final VoidCallback onRefresh;
  final VoidCallback onAiRecommend;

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

class _HeroActionButton extends StatefulWidget {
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
  State<_HeroActionButton> createState() => _HeroActionButtonState();
}

class _HeroActionButtonState extends State<_HeroActionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.primary
        ? CupertinoColors.white.withValues(alpha: _hover ? 0.92 : 1.0)
        : CupertinoColors.black.withValues(alpha: _hover ? 0.42 : 0.28);
    final fg = widget.primary ? CupertinoColors.black : CupertinoColors.white;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _hover ? 1.03 : 1.0,
          duration: const Duration(milliseconds: 120),
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(17),
              border: widget.primary
                  ? null
                  : Border.all(
                      color: CupertinoColors.white.withValues(alpha: 0.22),
                      width: 0.8,
                    ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                KoyzeIcon(widget.icon, size: 13.5, color: fg),
                const SizedBox(width: 6),
                Text(
                  widget.label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: widget.primary
                        ? FontWeight.w700
                        : FontWeight.w600,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 右侧「按推荐理由筛选」与口味画像/AI 调校状态卡。
class _TasteFilterCard extends StatelessWidget {
  const _TasteFilterCard({
    required this.tags,
    required this.selectedTag,
    required this.filteredCount,
    required this.topArtists,
    required this.tuning,
    required this.onSelectTag,
    required this.onResetTuning,
  });

  final List<String> tags;
  final String? selectedTag;
  final int filteredCount;
  final List<String> topArtists;
  final RecommendationTuning tuning;
  final ValueChanged<String?> onSelectTag;
  final Future<void> Function() onResetTuning;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final s = S.of(context);

    return Container(
      decoration: BoxDecoration(
        color: AppColors.card(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: AppColors.hairline(context).withValues(alpha: 0.78),
          width: 0.75,
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '按推荐理由筛选',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.onScaffold(context),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '已筛出 $filteredCount 首',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontFeatures: AppText.tabular,
                      color: AppColors.mutedText(context),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '点选不同推荐维度，快速聚焦此刻想听的氛围',
                style: TextStyle(
                  fontSize: 11.5,
                  color: AppColors.mutedText(context),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  _FilterChipPill(
                    label: '全部',
                    selected: selectedTag == null,
                    onTap: () => onSelectTag(null),
                  ),
                  for (final tag in tags)
                    _FilterChipPill(
                      label: tag,
                      selected: selectedTag == tag,
                      onTap: () => onSelectTag(tag),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.only(top: 10),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: AppColors.hairline(context).withValues(alpha: 0.65),
                  width: 0.6,
                ),
              ),
            ),
            child: tuning.isEmpty
                ? Row(
                    children: [
                      Expanded(
                        child: Text(
                          topArtists.isNotEmpty
                              ? '常听画像：${topArtists.join(' · ')}'
                              : '听歌越多，推荐越懂你',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.mutedText(context),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '实时更新',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: accent,
                        ),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      KoyzeIcon(
                        CupertinoIcons.sparkles,
                        size: 13,
                        color: accent,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${s.recommendTunedByAi} · ${tuning.describe()}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: AppColors.secondaryText(context),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => unawaited(onResetTuning()),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              s.recommendTuningReset,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: accent,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _FilterChipPill extends StatefulWidget {
  const _FilterChipPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_FilterChipPill> createState() => _FilterChipPillState();
}

class _FilterChipPillState extends State<_FilterChipPill> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final bg = widget.selected
        ? accent
        : (_hover ? AppColors.fill(context) : AppColors.scaffold(context));
    final fg = widget.selected
        ? CupertinoColors.white
        : (_hover
              ? AppColors.onScaffold(context)
              : AppColors.secondaryText(context));

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 130),
          constraints: const BoxConstraints(maxWidth: 180),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: widget.selected
                ? null
                : Border.all(
                    color: AppColors.hairline(context).withValues(alpha: 0.78),
                    width: 0.7,
                  ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: widget.selected
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 中段「最懂你的精选」大封面焦点卡。
class _FeaturedRecommendCard extends ConsumerStatefulWidget {
  const _FeaturedRecommendCard({
    required this.rec,
    required this.onTap,
    required this.onContextMenu,
  });

  final RecommendedSong rec;
  final VoidCallback onTap;
  final ValueChanged<Offset> onContextMenu;

  @override
  ConsumerState<_FeaturedRecommendCard> createState() =>
      _FeaturedRecommendCardState();
}

class _FeaturedRecommendCardState
    extends ConsumerState<_FeaturedRecommendCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final song = widget.rec.song;
    final isPlaying = watchIsCurrentSong(ref, song);
    final accent = AppColors.accentOf(context);
    final primaryReason = widget.rec.reasons.isNotEmpty
        ? widget.rec.reasons.first
        : null;
    final showPlay = _hover || isPlaying;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapUp: (d) => widget.onContextMenu(d.globalPosition),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: AppColors.card(context),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isPlaying
                  ? accent.withValues(alpha: 0.65)
                  : (_hover
                        ? accent.withValues(alpha: 0.42)
                        : AppColors.hairline(context).withValues(alpha: 0.78)),
              width: 0.8,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      AnimatedScale(
                        scale: _hover ? 1.04 : 1.0,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: SongArtwork(
                          song,
                          fit: BoxFit.cover,
                          deferDuringEntrance: false,
                        ),
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: const [0.0, 0.55, 1.0],
                            colors: [
                              CupertinoColors.black.withValues(alpha: 0.24),
                              CupertinoColors.black.withValues(alpha: 0.0),
                              CupertinoColors.black.withValues(alpha: 0.36),
                            ],
                          ),
                        ),
                      ),
                      if (primaryReason != null && primaryReason.isNotEmpty)
                        Positioned(
                          left: 8,
                          top: 8,
                          right: 8,
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: CupertinoColors.black.withValues(
                                  alpha: 0.48,
                                ),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                primaryReason,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: CupertinoColors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        right: 9,
                        bottom: 9,
                        child: AnimatedOpacity(
                          opacity: showPlay ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 140),
                          child: AnimatedScale(
                            scale: showPlay ? 1.0 : 0.88,
                            duration: const Duration(milliseconds: 150),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: isPlaying
                                    ? accent
                                    : CupertinoColors.white,
                                shape: BoxShape.circle,
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x44000000),
                                    blurRadius: 10,
                                    offset: Offset(0, 3),
                                  ),
                                ],
                              ),
                              alignment: Alignment.center,
                              child: KoyzeIcon(
                                isPlaying
                                    ? CupertinoIcons.waveform
                                    : CupertinoIcons.play_fill,
                                size: 14,
                                color: isPlaying
                                    ? CupertinoColors.white
                                    : CupertinoColors.black,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 9),
              Text(
                song.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: isPlaying || _hover
                      ? accent
                      : AppColors.onScaffold(context),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                song.singer,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: AppColors.mutedText(context),
                ),
              ),
            ],
          ),
        ),
      ),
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
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final song = widget.rec.song;
    final isPlaying = watchIsCurrentSong(ref, song);
    final accent = AppColors.accentOf(context);
    final duration = formatSongDuration(song.effectiveDuration);
    final reasonText = widget.rec.reasons.join(' · ');
    final showActions = _hover || isPlaying;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapUp: (d) => widget.onContextMenu(d.globalPosition),
        child: Container(
          margin: const EdgeInsets.only(bottom: 1),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: isPlaying
                ? accent.withValues(alpha: 0.13)
                : (_hover ? AppColors.fill(context) : const Color(0x00000000)),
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
                      : (_hover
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
                      ignoring: !showActions,
                      child: Opacity(
                        opacity: showActions ? 1.0 : 0.0,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            FavoriteButton(
                              song: song,
                              iconSize: 15,
                              buttonExtent: 26,
                            ),
                            MouseRegion(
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
                          ],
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
        ),
      ),
    );
  }
}
