import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/music_source/platform/music_platform.dart';
import '../../../../core/text/artist_names.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/desktop_type.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/widgets/artwork_image.dart';
import '../../../../core/widgets/desktop_song_context_menu.dart';
import '../../../../core/widgets/favorite_button.dart';
import '../../../../core/widgets/koyze_icon.dart';
import '../../../../core/widgets/koyze_song_tile.dart'
    show formatSongDuration, formatSongSubtitle, watchIsCurrentSong;
import '../../../../core/widgets/song_artwork.dart';
import '../../../../core/widgets/root_shell_layout.dart';
import '../../../../core/widgets/tv_focusable.dart';
import '../../../../router/app_router.dart';
import '../../../../router/app_routes.dart';
import '../../../leaderboard/presentation/leaderboard_provider.dart';
import '../../../leaderboard/presentation/desktop_chart_cards.dart';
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

/// Desktop discovery uses the configured sources, listening history and personal recommendations.
class DesktopHomeView extends ConsumerStatefulWidget {
  const DesktopHomeView({super.key});

  @override
  ConsumerState<DesktopHomeView> createState() => _DesktopHomeViewState();
}

class _DesktopHomeViewState extends ConsumerState<DesktopHomeView> {
  int _chartOffset = 0, _recentOffset = 0;
  String? _selectedChartPlatform;
  String? _selectedNewSongPlatform;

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
    final visibleCategories = ref.watch(desktopVisibleChartsProvider);
    final recommendationsAsync = ref.watch(recommendationProvider);
    final favoriteSongs =
        ref.watch(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];
    ref.watch(playHistoryRevisionProvider);
    final historyArtists = ref
        .watch(playHistoryStoreProvider)
        .topArtists(StatsRange.all, limit: 8);
    final recSongs = [
      for (final r
          in recommendationsAsync.valueOrNull ?? const <RecommendedSong>[])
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

    final byPlatform = <String, List<LeaderboardCategory>>{};
    for (final c in visibleCategories) {
      byPlatform.putIfAbsent(c.platform!, () => []).add(c);
    }
    final platformIds = byPlatform.keys.toList();
    final activeChartPlatform = platformIds.contains(_selectedChartPlatform)
        ? _selectedChartPlatform
        : null;
    final recent =
        ref
            .watch(
              playlistSongsPageProvider(
                const PlaylistSongsPageRequest(
                  playlistId: 'recent',
                  pageIndex: 0,
                  pageSize: 20,
                ),
              ),
            )
            .valueOrNull
            ?.songs ??
        const <MusicItem>[];
    final now = DateTime.now();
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
        final tv = DesktopShellScope.isTvOf(context);
        final songColumns = maxW >= (tv ? 1440 : 1220)
            ? 4
            : (maxW >= (tv ? 1000 : 780)
                  ? 3
                  : (maxW >= (tv ? 590 : 500) ? 2 : 1));
        final horizontalPad = maxW >= 1040 ? 34.0 : (maxW >= 680 ? 24.0 : 18.0);
        return Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              6,
              horizontalPad,
              32 + RootShellLayout.obscuredBottomOf(context),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1280),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '发现音乐',
                          style: DesktopType.pageTitle(
                            context,
                            TextStyle(
                              color: AppColors.onScaffold(context),
                              fontSize: maxW < 700 ? 23 : 27,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                      Text(
                        tv && maxW >= 520
                            ? '确认打开或播放  ·  长按确认查看更多'
                            : '${now.month} 月 ${now.day} 日   星期${'一二三四五六日'[now.weekday - 1]}',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.mutedText(context),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _buildMixes(recSongs, favoriteSongs, recent),
                  const SizedBox(height: 20),
                  _buildLeaderboardSection(
                    context,
                    platformIds: platformIds,
                    activePlatform: activeChartPlatform,
                    byPlatform: byPlatform,
                    displayNames: displayNames,
                    isLoading: categoriesAsync.isLoading && platformIds.isEmpty,
                  ),
                  if (recent.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    _recentShelf(recent),
                  ],
                  const SizedBox(height: 24),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '为你推荐',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppColors.onScaffold(context),
                          ),
                        ),
                      ),
                      _SectionLink(
                        label: '换一批',
                        onTap: () => unawaited(
                          ref.read(recommendationProvider.notifier).refresh(),
                        ),
                      ),
                      _SectionLink(
                        label: '全部 ›',
                        muted: true,
                        onTap: () => context.push(AppRoutes.recommend),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (recommendationsAsync.isLoading && recSongs.isEmpty)
                    const _InlineLoadingStrip()
                  else if (recSongs.isNotEmpty)
                    _MultiColumnSongGrid(
                      songs: recSongs.take(songColumns * 3).toList(),
                      queue: recSongs,
                      numbered: false,
                      columns: songColumns,
                    )
                  else
                    Text(
                      '听歌或收藏歌曲后，这里会更新你的推荐',
                      style: TextStyle(
                        color: AppColors.mutedText(context),
                        fontSize: 13,
                      ),
                    ),
                  const SizedBox(height: 24),
                  // 3. 常听歌手（中段穿插圆形头像带，打破连续列表疲劳）
                  _buildTopArtistsSection(
                    context,
                    topArtists,
                    artistArtwork: artistArtwork,
                  ),
                  // 4. 各平台新歌速递（底部清爽无框轻列表，存在时才展示）
                  if (activeNewSongPlatform != null) ...[
                    const SizedBox(height: 32),
                    _buildNewSongsSection(
                      context,
                      platformIds: newSongPlatformIds,
                      activePlatform: activeNewSongPlatform,
                      newSongChartsByPlatform: newSongChartsByPlatform,
                      displayNames: displayNames,
                      columns: songColumns,
                    ),
                  ],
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
  }) {
    final byId = {
      for (final charts in byPlatform.values)
        for (final c in charts) c.id: c,
    };
    final saved = ref
        .watch(desktopSavedChartsProvider)
        .map((id) => byId[id])
        .whereType<LeaderboardCategory>()
        .toList();
    final featured = activePlatform != null
        ? byPlatform[activePlatform]!
        : saved.isNotEmpty
        ? saved
        : [
            for (final group in byPlatform.values) group.first,
            for (final group in byPlatform.values) ...group.skip(1),
          ];
    final offset = _chartOffset < featured.length ? _chartOffset : 0;
    final preview = featured.skip(offset).take(3).toList();
    void select(String? id) => setState(() {
      _selectedChartPlatform = id;
      _chartOffset = 0;
    });
    void openAll() {
      ref.read(desktopChartFilterProvider.notifier).state = (
        platform: activePlatform,
        saved: false,
      );
      selectRootBranch(1);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '热门榜单',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: AppColors.onScaffold(context),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (platformIds.isNotEmpty)
                      ChartChip(
                        saved.isEmpty ? '精选' : '常看',
                        selected: activePlatform == null,
                        onTap: () => select(null),
                      ),
                    for (final id in platformIds) ...[
                      const SizedBox(width: 4),
                      ChartChip(
                        displayNames[id] ?? id,
                        selected: id == activePlatform,
                        onTap: () => select(id),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (featured.length > 3)
              TvFocusable(
                semanticLabel: '换一组榜单',
                onTap: () => setState(
                  () => _chartOffset = offset + 3 >= featured.length
                      ? 0
                      : offset + 3,
                ),
                child: Padding(
                  padding: const EdgeInsets.all(7),
                  child: KoyzeIcon(
                    CupertinoIcons.refresh,
                    size: 15,
                    color: AppColors.mutedText(context),
                  ),
                ),
              ),
            _SectionLink(label: '全部榜单 ›', muted: true, onTap: openAll),
          ],
        ),
        const SizedBox(height: 12),
        if (isLoading)
          const _InlineLoadingStrip()
        else if (preview.isEmpty)
          _EmptyPromptCard(
            title: '暂无可用榜单',
            subtitle: '导入平台配置，或在榜单管理中显示想看的榜单',
            actionLabel:
                platformIds.isEmpty &&
                    ref
                            .watch(leaderboardCategoriesProvider)
                            .valueOrNull
                            ?.isNotEmpty ==
                        true
                ? '榜单管理'
                : '前往配置平台',
            onAction: () => context.push(
              ref.read(leaderboardCategoriesProvider).valueOrNull?.isNotEmpty ==
                      true
                  ? AppRoutes.leaderboardSettings
                  : AppRoutes.platformApis,
            ),
          )
        else
          DesktopChartGroup(charts: preview, names: displayNames, home: true),
      ],
    );
  }

  Widget _buildMixes(
    List<MusicItem> recommendations,
    List<MusicItem> favorites,
    List<MusicItem> recent,
  ) {
    final date = DateTime.now();
    final daily = [...recommendations];
    if (daily.isEmpty) daily.addAll(favorites);
    if (daily.isEmpty) daily.addAll(recent);
    daily.shuffle(math.Random(date.year * 10000 + date.month * 100 + date.day));
    final picks = daily.take(20).toList();
    final cover = picks.firstOrNull;
    final second =
        recommendations
            .where((song) => song.identityKey != cover?.identityKey)
            .firstOrNull ??
        recent.lastOrNull ??
        favorites.lastOrNull ??
        recommendations.firstOrNull;
    void more() => context.push(AppRoutes.recommend);
    return LayoutBuilder(
      builder: (context, box) {
        final compact =
            MediaQuery.sizeOf(context).height < 590 || box.maxWidth < 680;
        final height = compact ? 146.0 : 190.0;
        final first = _MixCard(
          daily: true,
          cover: cover,
          compact: compact,
          onTap: () {
            if (picks.isEmpty) {
              more();
              return;
            }
            unawaited(
              ref.read(playerServiceProvider).playPlaylist(picks, index: 0),
            );
          },
        );
        final other = _MixCard(
          daily: false,
          cover: second,
          compact: compact,
          onTap: more,
        );
        if (box.maxWidth < 460) {
          return Column(
            children: [
              SizedBox(height: height, child: first),
              const SizedBox(height: 10),
              SizedBox(height: height, child: other),
            ],
          );
        }
        return SizedBox(
          height: height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 56, child: first),
              SizedBox(width: compact ? 12 : 16),
              Expanded(flex: 44, child: other),
            ],
          ),
        );
      },
    );
  }

  Widget _recentShelf(List<MusicItem> recent) {
    final ink = AppColors.onScaffold(context);
    return LayoutBuilder(
      builder: (context, box) {
        final capacity = box.maxWidth < 440
            ? 3
            : box.maxWidth < 580
            ? 4
            : box.maxWidth < 1050
            ? 5
            : 7;
        final count = math.min(recent.length, capacity);
        final offset = math.min(
          _recentOffset,
          math.max(0, recent.length - count),
        );
        final gap = box.maxWidth < 700 ? 12.0 : 16.0;
        final side = (box.maxWidth - (capacity - 1) * gap) / capacity;
        return Column(
          children: [
            Row(
              children: [
                Text(
                  '继续收听',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
                const Spacer(),
                if (recent.length > count)
                  for (final dir in [-1, 1])
                    TvFocusable(
                      semanticLabel: dir < 0 ? '上一组' : '下一组',
                      onTap: () => setState(() {
                        _recentOffset = dir < 0
                            ? (offset == 0
                                  ? recent.length - count
                                  : math.max(0, offset - count))
                            : (offset + count >= recent.length
                                  ? 0
                                  : math.min(
                                      recent.length - count,
                                      offset + count,
                                    ));
                      }),
                      child: Container(
                        width: 26,
                        height: 26,
                        alignment: Alignment.center,
                        margin: const EdgeInsets.only(left: 7),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: AppColors.hairline(context),
                          ),
                        ),
                        child: KoyzeIcon(
                          dir < 0
                              ? CupertinoIcons.chevron_left
                              : CupertinoIcons.chevron_right,
                          size: 13,
                          color: AppColors.mutedText(context),
                        ),
                      ),
                    ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                for (var i = 0; i < count; i++) ...[
                  if (i > 0) SizedBox(width: gap),
                  SizedBox(
                    width: side,
                    child: Builder(
                      builder: (context) {
                        final song = recent[i + offset];
                        void play() => unawaited(
                          ref
                              .read(playerServiceProvider)
                              .playPlaylist(recent, index: i + offset),
                        );
                        return TvFocusable(
                          onTap: play,
                          semanticLabel: song.name,
                          onContextMenu: (p) => showDesktopSongContextMenu(
                            context: context,
                            ref: ref,
                            globalPosition: p,
                            song: song,
                            onPlay: play,
                          ),
                          builder: (context, focused, hovered) => Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: SizedBox(
                                  height: math.min(194.0, side),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      SongArtwork(song, cacheWidth: 380),
                                      if (focused || hovered)
                                        const ColoredBox(
                                          color: Color(0x35101826),
                                          child: Center(
                                            child: KoyzeIcon(
                                              CupertinoIcons.play_circle_fill,
                                              size: 34,
                                              color: CupertinoColors.white,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                song.name,
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: ink,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                song.singer,
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.mutedText(context),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ],
        );
      },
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
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '新歌速递',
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
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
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
            Text(
              '你的音乐人图谱',
              style: TextStyle(
                fontSize: 12,
                color: AppColors.mutedText(context),
              ),
            ),
          ],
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
}

class _MixCard extends StatelessWidget {
  const _MixCard({
    required this.daily,
    required this.cover,
    required this.compact,
    required this.onTap,
  });
  final bool daily, compact;
  final MusicItem? cover;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final title = daily ? '每日推荐' : '猜你喜欢';
    final shade = daily ? const Color(0xff11433d) : const Color(0xff762e36);
    return TvFocusable(
      onTap: onTap,
      semanticLabel: title,
      borderRadius: BorderRadius.circular(17),
      builder: (context, focused, hovered) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(17),
          gradient: LinearGradient(
            begin: Alignment.bottomLeft,
            end: Alignment.topRight,
            colors: [
              shade,
              daily ? const Color(0xff628a70) : const Color(0xffdc7949),
            ],
          ),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            final artSide = math.min(box.maxWidth * .33, box.maxHeight * .73);
            final showCover = daily && box.maxWidth >= 275;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (cover != null)
                  Opacity(
                    opacity: daily ? .48 : .35,
                    child: SongArtwork(
                      cover!,
                      cacheWidth: 760,
                      placeholder: const SizedBox.shrink(),
                    ),
                  ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        shade.withValues(alpha: .95),
                        shade.withValues(alpha: .23),
                      ],
                    ),
                  ),
                ),
                if (!daily) const CustomPaint(painter: _WavePainter()),
                if (showCover)
                  Positioned(
                    right: box.maxWidth * .12,
                    top: (box.maxHeight - artSide) / 2,
                    child: Transform.rotate(
                      angle: .17,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned(
                            left: artSide * .33,
                            child: Container(
                              width: artSide,
                              height: artSide,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: SweepGradient(
                                  colors: [
                                    Color(0xff161818),
                                    Color(0xff4a4947),
                                    Color(0xff121413),
                                    Color(0xff545451),
                                    Color(0xff161818),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          Container(
                            width: artSide,
                            height: artSide,
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              color: shade,
                              borderRadius: BorderRadius.circular(6),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x61000000),
                                  blurRadius: 16,
                                  offset: Offset(0, 7),
                                ),
                              ],
                            ),
                            child: cover == null
                                ? const Center(
                                    child: KoyzeIcon(
                                      CupertinoIcons.music_note_2,
                                      color: CupertinoColors.white,
                                      size: 35,
                                    ),
                                  )
                                : SongArtwork(cover!, cacheWidth: 360),
                          ),
                        ],
                      ),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.only(
                    left: compact ? 16 : 24,
                    right: showCover ? box.maxWidth * .48 : 12,
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          KoyzeIcon(
                            daily
                                ? CupertinoIcons.waveform
                                : CupertinoIcons.sparkles,
                            color: CupertinoColors.white,
                            size: 13,
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              daily ? 'DAILY MIX' : 'FOR YOU',
                              maxLines: 1,
                              style: const TextStyle(
                                color: Color(0xddffffff),
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: compact ? 7 : 12),
                      Text(
                        title,
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: compact ? 22 : 27,
                          letterSpacing: -.6,
                          fontWeight: FontWeight.w800,
                          color: CupertinoColors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        daily ? '根据你的听歌偏好精选' : '从收藏出发，发现新歌',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xeaffffff),
                        ),
                      ),
                      SizedBox(height: compact ? 13 : 20),
                      AnimatedScale(
                        duration: const Duration(milliseconds: 140),
                        scale: focused || hovered ? 1.04 : 1,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: CupertinoColors.white,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              KoyzeIcon(
                                daily
                                    ? CupertinoIcons.play_fill
                                    : CupertinoIcons.chevron_right,
                                size: 13,
                                color: shade,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                daily && cover != null ? '播放全部' : '查看推荐',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: shade,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  const _WavePainter();
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final paint = Paint()
      ..color = const Color(0x36ffffff)
      ..style = PaintingStyle.stroke
      ..strokeWidth = .8;
    for (var i = 0; i < 20; i++) {
      final d = h * i / 52;
      final path = Path()
        ..moveTo(w * .32, h * .67)
        ..cubicTo(w * .52, h * .24 + d, w * .46, h * 1.18 - d, w * .75, h * .57)
        ..cubicTo(
          w * .88,
          h * .3 + d,
          w * .92,
          h * .08 + d,
          w * 1.1,
          h * .42 + d,
        );
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter oldDelegate) => false;
}

class _MultiColumnSongGrid extends StatelessWidget {
  const _MultiColumnSongGrid({
    required this.songs,
    required this.queue,
    required this.numbered,
    required this.columns,
  });

  final List<MusicItem> songs;
  final List<MusicItem> queue;
  final bool numbered;
  final int columns;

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
              queueIndex: math.min(i, queue.length - 1),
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
                              r * colCount + c,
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
  void _play() {
    unawaited(
      ref
          .read(playerServiceProvider)
          .playPlaylist(widget.queue, index: widget.queueIndex),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isPlaying = watchIsCurrentSong(ref, widget.song);
    final isFavorite = ref.watch(
      favoriteSongsProvider.select(
        (async) => isFavoriteMusic(widget.song, async.valueOrNull ?? const []),
      ),
    );
    final accent = AppColors.accentOf(context);
    final subtitle = formatSongSubtitle(widget.song, includeAlbum: true);
    final duration = formatSongDuration(widget.song.effectiveDuration);

    return TvFocusable(
      onTap: _play,
      onContextMenu: (pos) => showDesktopSongContextMenu(
        context: context,
        ref: ref,
        globalPosition: pos,
        song: widget.song,
        onPlay: _play,
      ),
      borderRadius: BorderRadius.circular(10),
      builder: (context, focused, hovered) {
        final active = focused || hovered;
        final showFav = active || isPlaying || isFavorite;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: isPlaying
                ? AppColors.card(context)
                : (active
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
                  if (active || isPlaying)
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
                ignoring: !showFav,
                child: Opacity(
                  opacity: showFav ? 1.0 : 0.0,
                  child: FavoriteButton(
                    song: widget.song,
                    isFavorite: isFavorite,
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
        );
      },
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
      child: Wrap(
        children: [
          for (final id in platformIds)
            TvFocusable(
              onTap: () => onSelect(id),
              selected: id == activeId,
              borderRadius: BorderRadius.circular(6.5),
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
    final fallbackBadge = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [palette.$1, palette.$2],
        ),
      ),
      child: Center(
        child: Text(
          initial,
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: CupertinoColors.white,
          ),
        ),
      ),
    );
    return TvFocusable(
      onTap: widget.onTap,
      borderRadius: BorderRadius.circular(14),
      focusScale: 1.04,
      onFocusChange: (focused) {
        if (_hover != focused && mounted) setState(() => _hover = focused);
      },
      builder: (context, focused, hovered) => SizedBox(
        width: 72,
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: 56,
              height: 56,
              foregroundDecoration: BoxDecoration(
                shape: BoxShape.circle,
                border: _hover ? Border.all(color: accent, width: 2) : null,
              ),
              child: ClipOval(
                child: avatarUrl != null
                    ? ArtworkImage(
                        avatarUrl,
                        width: 56,
                        height: 56,
                        fit: BoxFit.cover,
                        deferDuringEntrance: false,
                        placeholder: fallbackBadge,
                        errorBuilder: (_, _, _) => fallbackBadge,
                      )
                    : fallbackBadge,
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
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(18),
      focusScale: 1.04,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: accent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            KoyzeIcon(icon, size: 12.5, color: CupertinoColors.white),
            const SizedBox(width: 5),
            Text(
              label,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: CupertinoColors.white,
              ),
            ),
          ],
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
    return TvFocusable(
      onTap: widget.onTap,
      borderRadius: BorderRadius.circular(8),
      onFocusChange: (focused) {
        if (_hover != focused && mounted) setState(() => _hover = focused);
      },
      builder: (context, focused, hovered) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        child: Text(
          widget.label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w500,
            color: color,
            decoration: (_hover || focused || hovered) && !widget.muted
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
