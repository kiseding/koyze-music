import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/music_source/platform/music_platform.dart';
import '../../../../core/text/artist_names.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/widgets/artwork_image.dart';
import '../../../../core/widgets/desktop_song_context_menu.dart';
import '../../../../core/widgets/favorite_button.dart';
import '../../../../core/widgets/koyze_icon.dart';
import '../../../../core/widgets/koyze_song_tile.dart'
    show formatSongDuration, formatSongSubtitle, watchIsCurrentSong;
import '../../../../core/widgets/song_artwork.dart';
import '../../../../router/app_router.dart';
import '../../../../router/app_routes.dart';
import '../../../leaderboard/presentation/leaderboard_provider.dart';
import '../../../player/domain/music_item.dart';
import '../../../player/presentation/player_provider.dart';
import '../../../playlist/presentation/playlist_provider.dart';
import '../../../recommend/domain/recommendation_engine.dart';
import '../../../recommend/presentation/recommendation_provider.dart';
import '../../../search/presentation/artist_detail_provider.dart';
import '../../../stats/data/play_history_store.dart';
import '../../../stats/presentation/play_history_provider.dart';

/// 根据榜单展示名动态识别「新歌榜」（零平台硬编码，完全由平台 JSON 名称驱动）。
bool isNewSongsLeaderboardCategory(LeaderboardCategory category) {
  final lower = category.name.toLowerCase();
  return lower.contains('新歌') ||
      lower.contains('新声') ||
      lower.contains('新曲') ||
      lower.contains('new song') ||
      lower.contains('new release') ||
      lower.contains('new music');
}

/// 桌面端音乐发现首页：
/// 1. 热门榜单（按已导入平台分签，不做聚合，3 栏 Top 3）
/// 2. 各平台新歌榜（仅当平台提供新歌类榜单时展示，2×3 编号小封面列表）
/// 3. 猜你喜欢（2×3 无框清爽行 + 播放全部 / 换一批）
/// 4. 常听歌手（克制的 56px 圆形头像）
///
/// 个人收藏、最近播放、本地与 NAS、下载管理与自建歌单全部归入左侧「库」与歌单树，
/// 首页零重复，保持大屏舒展留白与克制卡片尺度。
class DesktopHomeView extends ConsumerStatefulWidget {
  const DesktopHomeView({super.key});

  @override
  ConsumerState<DesktopHomeView> createState() => _DesktopHomeViewState();
}

class _DesktopHomeViewState extends ConsumerState<DesktopHomeView> {
  String? _selectedChartPlatform;
  String? _selectedNewSongPlatform;
  int _recommendPage = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(ref.read(recommendationProvider.notifier).refreshIfStale());
    });
  }

  @override
  Widget build(BuildContext context) {
    final categoriesAsync = ref.watch(leaderboardCategoriesProvider);
    final displayNames = ref.watch(platformDisplayNamesProvider);
    final unavailable = ref.watch(leaderboardUnavailableProvider);
    final layout = ref.watch(leaderboardLayoutProvider);
    final recommendationsAsync = ref.watch(recommendationProvider);
    final favoriteSongs =
        ref.watch(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];
    ref.watch(playHistoryRevisionProvider);
    final historyArtists = ref
        .watch(playHistoryStoreProvider)
        .topArtists(StatsRange.all, limit: 8);
    final recSongs = [
      for (final r in recommendationsAsync.valueOrNull ?? const <RecommendedSong>[])
        r.song,
    ];
    final topArtists = _resolveTopArtists(
      historyArtists: historyArtists,
      favorites: favoriteSongs,
      recommendations: recSongs,
      limit: 8,
    );
    final artistArtwork = _resolveArtistArtworks([
      ...favoriteSongs,
      ...recSongs,
    ]);

    final hiddenKeys = {
      for (final item in layout)
        if (item.hidden) item.key,
    };

    final allCategories = categoriesAsync.valueOrNull ?? const <LeaderboardCategory>[];
    final visibleCategories = [
      for (final c in allCategories)
        if (c.platform != null &&
            c.platform!.isNotEmpty &&
            !unavailable.contains(c.id) &&
            !hiddenKeys.contains('category:${c.id}') &&
            !hiddenKeys.contains('platform:${c.platform}'))
          c,
    ];

    // 按导入顺序聚合各平台榜单（不做跨平台混合聚合）
    final byPlatform = <String, List<LeaderboardCategory>>{};
    for (final c in visibleCategories) {
      final pid = c.platform!;
      byPlatform.putIfAbsent(pid, () => []).add(c);
    }
    final platformIds = byPlatform.keys.toList(growable: false);

    final activeChartPlatform =
        (_selectedChartPlatform != null &&
            byPlatform.containsKey(_selectedChartPlatform))
        ? _selectedChartPlatform!
        : (platformIds.isNotEmpty ? platformIds.first : null);

    // 扫描哪些已导入平台提供新歌类榜单
    final newSongChartsByPlatform = <String, LeaderboardCategory>{};
    for (final pid in platformIds) {
      for (final c in byPlatform[pid]!) {
        if (isNewSongsLeaderboardCategory(c)) {
          newSongChartsByPlatform[pid] = c;
          break;
        }
      }
    }
    final newSongPlatformIds = newSongChartsByPlatform.keys.toList(
      growable: false,
    );
    final activeNewSongPlatform =
        (_selectedNewSongPlatform != null &&
            newSongChartsByPlatform.containsKey(_selectedNewSongPlatform))
        ? _selectedNewSongPlatform!
        : (newSongPlatformIds.isNotEmpty ? newSongPlatformIds.first : null);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        // 阶梯式自适应列数：
        // - 热门榜单：3 列 (>= 680) → 2 列 (>= 460) → 1 列 (< 460)
        // - 新歌榜 / 猜你喜欢：4 列 (>= 1220) → 3 列 (>= 780) → 2 列 (>= 500) → 1 列 (< 500)
        final chartColumns = maxW >= 680 ? 3 : (maxW >= 460 ? 2 : 1);
        final songColumns = maxW >= 1220
            ? 4
            : (maxW >= 780 ? 3 : (maxW >= 500 ? 2 : 1));
        final horizontalPad = maxW >= 1040 ? 34.0 : (maxW >= 680 ? 24.0 : 18.0);
        return Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              24,
              horizontalPad,
              116,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1360),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 1. 热门榜单（第一顺位，按平台分签，无聚合）
                  _buildLeaderboardSection(
                    context,
                    platformIds: platformIds,
                    activePlatform: activeChartPlatform,
                    byPlatform: byPlatform,
                    displayNames: displayNames,
                    isLoading: categoriesAsync.isLoading && platformIds.isEmpty,
                    chartColumns: chartColumns,
                  ),
                  // 2. 各平台新歌榜（第二顺位，存在时才展示）
                  if (activeNewSongPlatform != null) ...[
                    const SizedBox(height: 36),
                    _buildNewSongsSection(
                      context,
                      platformIds: newSongPlatformIds,
                      activePlatform: activeNewSongPlatform,
                      newSongChartsByPlatform: newSongChartsByPlatform,
                      displayNames: displayNames,
                      columns: songColumns,
                    ),
                  ],
                  // 3. 猜你喜欢（第三顺位）
                  const SizedBox(height: 36),
                  _buildRecommendationsSection(
                    context,
                    recommendationsAsync: recommendationsAsync,
                    columns: songColumns,
                  ),
                  // 4. 常听歌手（第四顺位）
                  const SizedBox(height: 36),
                  _buildTopArtistsSection(
                    context,
                    topArtists,
                    artistArtwork: artistArtwork,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLeaderboardSection(
    BuildContext context, {
    required List<String> platformIds,
    required String? activePlatform,
    required Map<String, List<LeaderboardCategory>> byPlatform,
    required Map<String, String> displayNames,
    required bool isLoading,
    required int chartColumns,
  }) {
    final maxCharts = chartColumns == 2 ? 2 : 3;
    final activeCharts = activePlatform == null
        ? const <LeaderboardCategory>[]
        : byPlatform[activePlatform]!.take(maxCharts).toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 10,
          spacing: 12,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '热门榜单',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: AppColors.onScaffold(context),
                  ),
                ),
                if (platformIds.isNotEmpty) ...[
                  const SizedBox(width: 14),
                  _PlatformSegmentedTabs(
                    platformIds: platformIds,
                    activeId: activePlatform,
                    displayNames: displayNames,
                    onSelect: (id) =>
                        setState(() => _selectedChartPlatform = id),
                  ),
                ],
              ],
            ),
            _SectionLink(
              label: '完整榜单 ›',
              onTap: () => selectRootBranch(1),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (isLoading)
          const _InlineLoadingStrip()
        else if (activeCharts.isEmpty)
          _EmptyPromptCard(
            title: '尚未导入平台榜单配置',
            subtitle: '导入平台 JSON 后，这里会自动按平台呈现热门榜单与新歌榜',
            actionLabel: '前往配置平台',
            onAction: () => context.push(AppRoutes.platformApis),
          )
        else if (chartColumns >= 2)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < activeCharts.length; i++) ...[
                if (i > 0) const SizedBox(width: 16),
                Expanded(
                  child: _DesktopChartCard(
                    category: activeCharts[i],
                    dotColor: _chartDotColor(context, i),
                  ),
                ),
              ],
            ],
          )
        else
          Column(
            children: [
              for (var i = 0; i < activeCharts.length; i++) ...[
                if (i > 0) const SizedBox(height: 14),
                _DesktopChartCard(
                  category: activeCharts[i],
                  dotColor: _chartDotColor(context, i),
                ),
              ],
            ],
          ),
      ],
    );
  }

  Widget _buildNewSongsSection(
    BuildContext context, {
    required List<String> platformIds,
    required String activePlatform,
    required Map<String, LeaderboardCategory> newSongChartsByPlatform,
    required Map<String, String> displayNames,
    required int columns,
  }) {
    final category = newSongChartsByPlatform[activePlatform]!;
    final songsAsync = ref.watch(leaderboardSongsProvider(category.id));
    final allSongs = songsAsync.valueOrNull ?? const <MusicItem>[];
    final targetCount = columns >= 2 ? columns * 3 : 6;
    final preview = allSongs.take(targetCount).toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 10,
          spacing: 12,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '新歌榜',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: AppColors.onScaffold(context),
                  ),
                ),
                if (platformIds.length > 1) ...[
                  const SizedBox(width: 14),
                  _PlatformSegmentedTabs(
                    platformIds: platformIds,
                    activeId: activePlatform,
                    displayNames: displayNames,
                    onSelect: (id) =>
                        setState(() => _selectedNewSongPlatform = id),
                  ),
                ],
                const SizedBox(width: 10),
                Text(
                  category.name,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: AppColors.mutedText(context),
                  ),
                ),
              ],
            ),
            _SectionLink(
              label: '查看完整新歌榜 ›',
              onTap: () => context.push(
                AppRoutes.leaderboardDetailUri(
                  id: category.id,
                  name: category.name,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (songsAsync.isLoading && preview.isEmpty)
          const _InlineLoadingStrip()
        else if (preview.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              '暂时没有加载到新歌榜曲目',
              style: TextStyle(
                fontSize: 13,
                color: AppColors.mutedText(context),
              ),
            ),
          )
        else
          _MultiColumnSongGrid(
            songs: preview,
            queue: allSongs,
            numbered: true,
            columns: columns,
          ),
      ],
    );
  }

  Widget _buildRecommendationsSection(
    BuildContext context, {
    required AsyncValue<List<RecommendedSong>> recommendationsAsync,
    required int columns,
  }) {
    final allRecs = recommendationsAsync.valueOrNull ?? const <RecommendedSong>[];
    final allSongs = [for (final r in allRecs) r.song];
    final pageSize = columns >= 2 ? columns * 3 : 6;
    final pageCount = allSongs.isEmpty ? 1 : (allSongs.length / pageSize).ceil();
    final safePage = _recommendPage % pageCount;
    final start = safePage * pageSize;
    final slice = allSongs.isEmpty
        ? const <MusicItem>[]
        : allSongs
              .skip(start)
              .take(pageSize)
              .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 10,
          spacing: 12,
          children: [
            Text(
              '猜你喜欢',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                color: AppColors.onScaffold(context),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (allSongs.isNotEmpty) ...[
                  _PrimaryPillButton(
                    icon: CupertinoIcons.play_fill,
                    label: '播放全部',
                    onTap: () => unawaited(
                      ref.read(playerServiceProvider).playPlaylist(
                        allSongs,
                        index: start < allSongs.length ? start : 0,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  _SectionLink(
                    label: '↻ 换一批',
                    muted: true,
                    onTap: () {
                      if (pageCount > 1) {
                        setState(() => _recommendPage = (_recommendPage + 1) % pageCount);
                      } else {
                        unawaited(
                          ref.read(recommendationProvider.notifier).refresh(),
                        );
                      }
                    },
                  ),
                  const SizedBox(width: 14),
                ],
                _SectionLink(
                  label: '查看全部 ›',
                  onTap: () => context.push(AppRoutes.recommend),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (recommendationsAsync.isLoading && slice.isEmpty)
          const _InlineLoadingStrip()
        else if (slice.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              '多听或收藏几首歌，猜你喜欢会更懂你的口味',
              style: TextStyle(
                fontSize: 13,
                color: AppColors.mutedText(context),
              ),
            ),
          )
        else
          _MultiColumnSongGrid(
            songs: slice,
            queue: allSongs,
            queueOffset: start,
            numbered: false,
            columns: columns,
          ),
      ],
    );
  }

  /// 优先用真实播放历史统计常听歌手；新设备 / 历史记录尚少时，
  /// 按「收藏曲目 → 猜你喜欢」顺位补齐，避免首页常听歌手整块空白。
  List<RankedItem> _resolveTopArtists({
    required List<RankedItem> historyArtists,
    required List<MusicItem> favorites,
    required List<MusicItem> recommendations,
    int limit = 8,
  }) {
    final result = <RankedItem>[...historyArtists];
    final seen = {for (final a in result) a.title.toLowerCase()};
    if (result.length >= limit) return result.take(limit).toList();

    void fillFromSongs(List<MusicItem> songs) {
      if (songs.isEmpty || result.length >= limit) return;
      final counts = <String, int>{};
      final displayName = <String, String>{};
      for (final song in songs) {
        if (song.singer.trim().isEmpty) continue;
        for (final name in artistNamesOf(song.singer)) {
          final key = name.toLowerCase();
          if (seen.contains(key)) continue;
          counts[key] = (counts[key] ?? 0) + 1;
          displayName.putIfAbsent(key, () => name);
        }
      }
      final ranked = counts.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      for (final entry in ranked) {
        if (result.length >= limit) break;
        seen.add(entry.key);
        final name = displayName[entry.key]!;
        result.add(
          RankedItem(
            id: 'artist:$name',
            title: name,
            subtitle: '${entry.value} 首',
            playCount: entry.value,
            totalSec: 0,
          ),
        );
      }
    }

    fillFromSongs(favorites);
    fillFromSongs(recommendations);
    return result;
  }

  Map<String, String> _resolveArtistArtworks(List<MusicItem> songs) {
    final map = <String, String>{};
    for (final song in songs) {
      final url = song.artwork?.trim();
      if (url == null || url.isEmpty) continue;
      for (final name in artistNamesOf(song.singer)) {
        map.putIfAbsent(name.toLowerCase(), () => url);
      }
    }
    return map;
  }

  Widget _buildTopArtistsSection(
    BuildContext context,
    List<RankedItem> artists, {
    required Map<String, String> artistArtwork,
  }) {
    final preferredPlatform = _selectedChartPlatform ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '常听歌手',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
            color: AppColors.onScaffold(context),
          ),
        ),
        const SizedBox(height: 16),
        if (artists.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              '播放或收藏几首喜欢的歌曲后，这里会展示你的常听歌手',
              style: TextStyle(
                fontSize: 13,
                color: AppColors.mutedText(context),
              ),
            ),
          )
        else
          Wrap(
            spacing: 24,
            runSpacing: 16,
            children: [
              for (var i = 0; i < artists.length; i++)
                _ArtistAvatarButton(
                  artist: artists[i],
                  preferredPlatform: preferredPlatform,
                  fallbackArtworkUrl:
                      artistArtwork[artists[i].title.toLowerCase()],
                  colorIndex: i,
                  onTap: () => context.push(
                    AppRoutes.artistUri(
                      name: artists[i].title,
                      platform: preferredPlatform,
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Color _chartDotColor(BuildContext context, int index) {
    return switch (index % 3) {
      0 => const Color(0xFFE0526C),
      1 => AppColors.accentOf(context),
      _ => const Color(0xFF3E8EE0),
    };
  }
}

class _DesktopChartCard extends ConsumerStatefulWidget {
  const _DesktopChartCard({
    required this.category,
    required this.dotColor,
  });

  final LeaderboardCategory category;
  final Color dotColor;

  @override
  ConsumerState<_DesktopChartCard> createState() => _DesktopChartCardState();
}

class _DesktopChartCardState extends ConsumerState<_DesktopChartCard> {
  bool _hoverHeader = false;
  bool _hoverPlay = false;

  @override
  Widget build(BuildContext context) {
    final category = widget.category;
    final dotColor = widget.dotColor;
    final songsAsync = ref.watch(leaderboardSongsProvider(category.id));
    final allSongs = songsAsync.valueOrNull ?? const <MusicItem>[];
    final topSongs = allSongs.take(4).toList(growable: false);
    final leadSong = topSongs.isNotEmpty ? topSongs[0] : null;
    final secondSong = topSongs.length > 1 ? topSongs[1] : null;
    final isDark = AppColors.isDark(context);
    final baseCard = AppColors.card(context).withValues(
      alpha: isDark ? 0.72 : 0.94,
    );

    void openDetail() => context.push(
      AppRoutes.leaderboardDetailUri(
        id: category.id,
        name: category.name,
      ),
    );

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: baseCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.hairline(context).withValues(alpha: 0.7),
          width: 0.6,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 顶部榜单氛围头图条：叠层榜首封面 + 渐变染色背景 + 圆形快捷播放键
          MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hoverHeader = true),
            onExit: (_) => setState(() => _hoverHeader = false),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: openDetail,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      dotColor.withValues(
                        alpha: isDark
                            ? (_hoverHeader ? 0.28 : 0.20)
                            : (_hoverHeader ? 0.19 : 0.13),
                      ),
                      dotColor.withValues(alpha: isDark ? 0.04 : 0.02),
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    _StackedChartArtwork(
                      leadSong: leadSong,
                      secondSong: secondSong,
                      fallbackCoverUrl: category.coverUrl,
                      accentColor: dotColor,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  category.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.25,
                                    color: AppColors.onScaffold(context),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              KoyzeIcon(
                                CupertinoIcons.chevron_right,
                                size: 12,
                                color: AppColors.mutedText(context),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            leadSong != null
                                ? 'No.1 ${leadSong.name}'
                                : (allSongs.isNotEmpty
                                      ? '${allSongs.length} 首上榜曲目'
                                      : '实时热榜'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: AppColors.secondaryText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    MouseRegion(
                      cursor: allSongs.isNotEmpty
                          ? SystemMouseCursors.click
                          : SystemMouseCursors.basic,
                      onEnter: (_) => setState(() => _hoverPlay = true),
                      onExit: (_) => setState(() => _hoverPlay = false),
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: allSongs.isEmpty
                            ? null
                            : () => unawaited(
                                ref.read(playerServiceProvider).playPlaylist(
                                  allSongs,
                                  index: 0,
                                ),
                              ),
                        child: AnimatedScale(
                          scale: _hoverPlay && allSongs.isNotEmpty ? 1.08 : 1.0,
                          duration: const Duration(milliseconds: 120),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: allSongs.isNotEmpty
                                  ? dotColor
                                  : dotColor.withValues(alpha: 0.35),
                              shape: BoxShape.circle,
                              boxShadow: allSongs.isNotEmpty
                                  ? [
                                      BoxShadow(
                                        color: dotColor.withValues(
                                          alpha: _hoverPlay ? 0.45 : 0.28,
                                        ),
                                        blurRadius: _hoverPlay ? 12 : 8,
                                        offset: const Offset(0, 3),
                                      ),
                                    ]
                                  : null,
                            ),
                            alignment: Alignment.center,
                            child: const KoyzeIcon(
                              CupertinoIcons.play_fill,
                              size: 13.5,
                              color: CupertinoColors.white,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(
            height: 0.5,
            child: ColoredBox(
              color: AppColors.hairline(context).withValues(alpha: 0.6),
            ),
          ),
          // 榜单名次行（去掉重复小封面，用排位数字 + 歌名歌手 + 悬停收藏 + 时长拉开层次）
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: songsAsync.isLoading && topSongs.isEmpty
                ? const SizedBox(
                    height: 156,
                    child: Center(child: CupertinoActivityIndicator(radius: 10)),
                  )
                : topSongs.isEmpty
                ? SizedBox(
                    height: 156,
                    child: Center(
                      child: Text(
                        '暂无曲目',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: AppColors.mutedText(context),
                        ),
                      ),
                    ),
                  )
                : Column(
                    children: [
                      for (var rank = 0; rank < topSongs.length; rank++)
                        _ChartRankRow(
                          rank: rank + 1,
                          song: topSongs[rank],
                          accentColor: dotColor,
                          onTap: () => unawaited(
                            ref.read(playerServiceProvider).playPlaylist(
                              allSongs,
                              index: rank,
                            ),
                          ),
                          onContextMenu: (pos) => showDesktopSongContextMenu(
                            context: context,
                            ref: ref,
                            globalPosition: pos,
                            song: topSongs[rank],
                            onPlay: () => unawaited(
                              ref.read(playerServiceProvider).playPlaylist(
                                allSongs,
                                index: rank,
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

class _StackedChartArtwork extends StatelessWidget {
  const _StackedChartArtwork({
    required this.leadSong,
    required this.secondSong,
    required this.fallbackCoverUrl,
    required this.accentColor,
  });

  final MusicItem? leadSong;
  final MusicItem? secondSong;
  final String? fallbackCoverUrl;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    Widget primaryCover;
    if (leadSong != null) {
      primaryCover = SongArtwork(
        leadSong!,
        width: 48,
        height: 48,
        deferDuringEntrance: false,
      );
    } else if (fallbackCoverUrl != null && fallbackCoverUrl!.isNotEmpty) {
      primaryCover = ArtworkImage(
        fallbackCoverUrl!,
        width: 48,
        height: 48,
        fit: BoxFit.cover,
      );
    } else {
      primaryCover = Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [accentColor, accentColor.withValues(alpha: 0.5)],
          ),
        ),
        alignment: Alignment.center,
        child: const KoyzeIcon(
          CupertinoIcons.chart_bar_fill,
          size: 20,
          color: CupertinoColors.white,
        ),
      );
    }

    return SizedBox(
      width: 55,
      height: 48,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (secondSong != null)
            Positioned(
              left: 13,
              top: 4,
              child: Opacity(
                opacity: 0.72,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SongArtwork(
                    secondSong!,
                    width: 40,
                    height: 40,
                    deferDuringEntrance: false,
                  ),
                ),
              ),
            ),
          Positioned(
            left: 0,
            top: 0,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 8,
                    offset: Offset(2, 3),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: primaryCover,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChartRankRow extends ConsumerStatefulWidget {
  const _ChartRankRow({
    required this.rank,
    required this.song,
    required this.accentColor,
    required this.onTap,
    required this.onContextMenu,
  });

  final int rank;
  final MusicItem song;
  final Color accentColor;
  final VoidCallback onTap;
  final ValueChanged<Offset> onContextMenu;

  @override
  ConsumerState<_ChartRankRow> createState() => _ChartRankRowState();
}

class _ChartRankRowState extends ConsumerState<_ChartRankRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final isPlaying = watchIsCurrentSong(ref, widget.song);
    final accent = AppColors.accentOf(context);
    final duration = formatSongDuration(widget.song.duration);
    final showFav = _hover || isPlaying;
    final rankColor = switch (widget.rank) {
      1 => widget.accentColor,
      2 || 3 => AppColors.onScaffold(context).withValues(alpha: 0.85),
      _ => AppColors.mutedText(context),
    };

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapUp: (d) => widget.onContextMenu(d.globalPosition),
        child: Container(
          margin: const EdgeInsets.only(bottom: 2),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: BoxDecoration(
            color: isPlaying
                ? accent.withValues(alpha: 0.14)
                : (_hover ? AppColors.fill(context) : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 22,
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
                                color: widget.accentColor,
                              )
                            : Text(
                                '${widget.rank}',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: widget.rank <= 3
                                      ? FontWeight.w800
                                      : FontWeight.w600,
                                  fontFeatures: AppText.tabular,
                                  color: rankColor,
                                ),
                              )),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.song.name,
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
                    Text(
                      widget.song.singer,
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
              const SizedBox(width: 6),
              IgnorePointer(
                ignoring: !showFav,
                child: Opacity(
                  opacity: showFav ? 1.0 : 0.0,
                  child: FavoriteButton(
                    song: widget.song,
                    iconSize: 15.5,
                    buttonExtent: 26,
                  ),
                ),
              ),
              if (duration.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(
                  duration,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontFeatures: AppText.tabular,
                    color: AppColors.mutedText(context),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _MultiColumnSongGrid extends StatelessWidget {
  const _MultiColumnSongGrid({
    required this.songs,
    required this.queue,
    required this.numbered,
    required this.columns,
    this.queueOffset = 0,
  });

  final List<MusicItem> songs;
  final List<MusicItem> queue;
  final bool numbered;
  final int columns;
  final int queueOffset;

  @override
  Widget build(BuildContext context) {
    final colCount = columns.clamp(1, 4);
    if (colCount == 1) {
      return Column(
        children: [
          for (var i = 0; i < songs.length; i++)
            _DesktopCleanSongRow(
              song: songs[i],
              rank: numbered ? i + 1 : null,
              queue: queue,
              queueIndex: math.min(queueOffset + i, queue.length - 1),
            ),
        ],
      );
    }

    final rows = (songs.length / colCount).ceil();
    final colGap = colCount >= 3 ? 16.0 : 28.0;
    final compact = colCount >= 3;
    return Column(
      children: [
        for (var r = 0; r < rows; r++)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              children: [
                for (var c = 0; c < colCount; c++) ...[
                  if (c > 0) SizedBox(width: colGap),
                  Expanded(
                    child: r * colCount + c < songs.length
                        ? _DesktopCleanSongRow(
                            song: songs[r * colCount + c],
                            rank: numbered ? r * colCount + c + 1 : null,
                            queue: queue,
                            queueIndex: math.min(
                              queueOffset + r * colCount + c,
                              queue.length - 1,
                            ),
                            compact: compact,
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _DesktopCleanSongRow extends ConsumerStatefulWidget {
  const _DesktopCleanSongRow({
    required this.song,
    required this.queue,
    required this.queueIndex,
    this.rank,
    this.compact = false,
  });

  final MusicItem song;
  final List<MusicItem> queue;
  final int queueIndex;
  final int? rank;
  final bool compact;

  @override
  ConsumerState<_DesktopCleanSongRow> createState() =>
      _DesktopCleanSongRowState();
}

class _DesktopCleanSongRowState extends ConsumerState<_DesktopCleanSongRow> {
  bool _hover = false;

  void _play() {
    unawaited(
      ref.read(playerServiceProvider).playPlaylist(
        widget.queue,
        index: widget.queueIndex,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isPlaying = watchIsCurrentSong(ref, widget.song);
    final accent = AppColors.accentOf(context);
    final subtitle = formatSongSubtitle(widget.song, includeAlbum: true);
    final duration = formatSongDuration(widget.song.duration);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _play,
        onDoubleTap: _play,
        onSecondaryTapUp: (d) => showDesktopSongContextMenu(
          context: context,
          ref: ref,
          globalPosition: d.globalPosition,
          song: widget.song,
          onPlay: _play,
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: isPlaying
                ? AppColors.card(context)
                : (_hover
                      ? AppColors.card(context).withValues(alpha: 0.72)
                      : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              if (widget.rank != null) ...[
                SizedBox(
                  width: 22,
                  child: Text(
                    widget.rank!.toString().padLeft(2, '0'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      fontFeatures: AppText.tabular,
                      color: widget.rank! <= 3
                          ? accent
                          : AppColors.mutedText(context),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(9),
                    child: SongArtwork(
                      widget.song,
                      width: 44,
                      height: 44,
                      deferDuringEntrance: false,
                    ),
                  ),
                  if (_hover || isPlaying)
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0x70000000),
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Center(
                          child: KoyzeIcon(
                            isPlaying
                                ? CupertinoIcons.waveform
                                : CupertinoIcons.play_fill,
                            size: 16,
                            color: CupertinoColors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.song.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: isPlaying
                            ? accent
                            : AppColors.onScaffold(context),
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.mutedText(context),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 6),
              IgnorePointer(
                ignoring: !(_hover || isPlaying),
                child: Opacity(
                  opacity: _hover || isPlaying ? 1.0 : 0.0,
                  child: FavoriteButton(
                    song: widget.song,
                    iconSize: 16.5,
                    buttonExtent: 28,
                  ),
                ),
              ),
              if (duration.isNotEmpty) ...[
                const SizedBox(width: 6),
                Text(
                  duration,
                  style: TextStyle(
                    fontSize: widget.compact ? 11.5 : 12,
                    fontFeatures: AppText.tabular,
                    color: AppColors.mutedText(context),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PlatformSegmentedTabs extends StatelessWidget {
  const _PlatformSegmentedTabs({
    required this.platformIds,
    required this.activeId,
    required this.displayNames,
    required this.onSelect,
  });

  final List<String> platformIds;
  final String? activeId;
  final Map<String, String> displayNames;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    return Container(
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: AppColors.card(context),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AppColors.hairline(context), width: 0.7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final id in platformIds)
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => onSelect(id),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 140),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: id == activeId ? accent : const Color(0x00000000),
                    borderRadius: BorderRadius.circular(6.5),
                  ),
                  child: Text(
                    displayNames[id] ?? id,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: id == activeId
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: id == activeId
                          ? CupertinoColors.white
                          : AppColors.secondaryText(context),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ArtistAvatarButton extends ConsumerStatefulWidget {
  const _ArtistAvatarButton({
    required this.artist,
    required this.colorIndex,
    required this.onTap,
    this.preferredPlatform = '',
    this.fallbackArtworkUrl,
  });

  final RankedItem artist;
  final int colorIndex;
  final VoidCallback onTap;
  final String preferredPlatform;
  final String? fallbackArtworkUrl;

  @override
  ConsumerState<_ArtistAvatarButton> createState() =>
      _ArtistAvatarButtonState();
}

class _ArtistAvatarButtonState extends ConsumerState<_ArtistAvatarButton> {
  bool _hover = false;

  static const _palettes = [
    (Color(0xFFB87349), Color(0xFF2B1C15)),
    (Color(0xFF3D6385), Color(0xFF13202E)),
    (Color(0xFF2B7294), Color(0xFF0E222D)),
    (Color(0xFF94404E), Color(0xFF2B1217)),
    (Color(0xFF7D4F78), Color(0xFF241624)),
    (Color(0xFF4A7D68), Color(0xFF172922)),
  ];

  @override
  Widget build(BuildContext context) {
    final palette = _palettes[widget.colorIndex % _palettes.length];
    final initial = widget.artist.title.trim().isNotEmpty
        ? widget.artist.title.trim().substring(0, 1)
        : '♪';
    final accent = AppColors.accentOf(context);
    final platformAvatar = ref
        .watch(
          artistAvatarProvider((
            name: widget.artist.title,
            platform: widget.preferredPlatform,
          )),
        )
        .valueOrNull;
    final avatarUrl = (platformAvatar != null && platformAvatar.isNotEmpty)
        ? platformAvatar
        : widget.fallbackArtworkUrl;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: SizedBox(
          width: 72,
          child: Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [palette.$1, palette.$2],
                  ),
                  border: Border.all(
                    color: _hover ? accent : const Color(0x00000000),
                    width: 2,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                alignment: Alignment.center,
                child: avatarUrl != null
                    ? ArtworkImage(
                        avatarUrl,
                        width: 56,
                        height: 56,
                        fit: BoxFit.cover,
                        placeholder: Center(
                          child: Text(
                            initial,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: CupertinoColors.white,
                            ),
                          ),
                        ),
                      )
                    : Text(
                        initial,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: CupertinoColors.white,
                        ),
                      ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.artist.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: _hover ? accent : AppColors.onScaffold(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PrimaryPillButton extends StatelessWidget {
  const _PrimaryPillButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: accent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KoyzeIcon(icon, size: 12, color: CupertinoColors.white),
              const SizedBox(width: 5),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: CupertinoColors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionLink extends StatefulWidget {
  const _SectionLink({
    required this.label,
    required this.onTap,
    this.muted = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool muted;

  @override
  State<_SectionLink> createState() => _SectionLinkState();
}

class _SectionLinkState extends State<_SectionLink> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final color = widget.muted
        ? (_hover
              ? AppColors.onScaffold(context)
              : AppColors.mutedText(context))
        : AppColors.accentOf(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Text(
          widget.label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: color,
            decoration: _hover && !widget.muted
                ? TextDecoration.underline
                : TextDecoration.none,
          ),
        ),
      ),
    );
  }
}

class _InlineLoadingStrip extends StatelessWidget {
  const _InlineLoadingStrip();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 110,
      child: Center(child: CupertinoActivityIndicator(radius: 11)),
    );
  }
}

class _EmptyPromptCard extends StatelessWidget {
  const _EmptyPromptCard({
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: AppColors.card(context),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.onScaffold(context),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppColors.mutedText(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          _PrimaryPillButton(
            icon: CupertinoIcons.add,
            label: actionLabel,
            onTap: onAction,
          ),
        ],
      ),
    );
  }
}
