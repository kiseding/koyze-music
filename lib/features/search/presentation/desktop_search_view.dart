import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/text/artist_names.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/artwork_image.dart';
import '../../../core/widgets/desktop_song_context_menu.dart';
import '../../../core/widgets/favorite_button.dart';
import '../../../core/widgets/koyze_icon.dart';
import '../../../core/widgets/koyze_song_tile.dart'
    show formatSongDuration, watchIsCurrentSong;
import '../../../core/widgets/platform_icon.dart';
import '../../../core/widgets/song_artwork.dart';
import '../../../l10n/app_strings.dart';
import '../../../router/app_routes.dart';
import '../../home/presentation/desktop/desktop_shell_state.dart';
import '../../leaderboard/presentation/leaderboard_provider.dart'
    show platformDisplayNamesProvider;
import '../../player/domain/music_item.dart';
import '../../player/presentation/player_provider.dart';
import '../../recommend/domain/recommendation_engine.dart' show RecommendedSong;
import '../../recommend/presentation/recommendation_provider.dart';
import 'artist_detail_provider.dart';
import 'search_playlist_provider.dart';
import 'search_provider.dart';

enum _DesktopSearchTab { all, songs, artists, albums, playlists }

class _DesktopArtistGroup {
  _DesktopArtistGroup(this.name);

  final String name;
  final List<MusicItem> songs = [];

  String get platform => songs.isEmpty ? '' : songs.first.platform;
  String get source => songs.isEmpty ? '' : songs.first.source;
  String? get fallbackArtwork {
    for (final s in songs) {
      final a = s.artwork?.trim();
      if (a != null && a.isNotEmpty) return a;
    }
    return null;
  }
}

class _DesktopAlbumGroup {
  _DesktopAlbumGroup(this.name);

  final String name;
  final List<MusicItem> songs = [];

  String get artist => songs.isEmpty ? '' : songs.first.singer;
  String get platform => songs.isEmpty ? '' : songs.first.platform;
  String get source => songs.isEmpty ? '' : songs.first.source;
  String? get albumId {
    for (final s in songs) {
      final id = s.albumId?.trim();
      if (id != null && id.isNotEmpty) return id;
    }
    return null;
  }

  MusicItem? get leadSong => songs.isEmpty ? null : songs.first;
}

/// 桌面端独立搜索页：原生 1.0× 桌面视觉密度，顶部集成搜索输入 + 水平来源芯片 +
/// 分类标签（综合 / 单曲 / 歌手 / 专辑 / 歌单），彻底摆脱移动端底部浮动搜索条与
/// 拥挤下拉框。
class DesktopSearchView extends ConsumerStatefulWidget {
  const DesktopSearchView({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onSearch,
    required this.onQueryChanged,
    required this.onSourceSelected,
    required this.onLoadMore,
    required this.onLoadPlaylistMore,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final void Function(String query, {bool recordHistory}) onSearch;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<String> onSourceSelected;
  final VoidCallback onLoadMore;
  final VoidCallback onLoadPlaylistMore;

  @override
  ConsumerState<DesktopSearchView> createState() => _DesktopSearchViewState();
}

class _DesktopSearchViewState extends ConsumerState<DesktopSearchView> {
  _DesktopSearchTab _activeTab = _DesktopSearchTab.all;
  String _lastSyncedQuery = '';

  @override
  void initState() {
    super.initState();
    _lastSyncedQuery = widget.controller.text;
  }

  void _runKeyword(String keyword) {
    final trimmed = keyword.trim();
    widget.controller.value = TextEditingValue(
      text: trimmed,
      selection: TextSelection.collapsed(offset: trimmed.length),
    );
    _lastSyncedQuery = trimmed;
    if (_activeTab != _DesktopSearchTab.all) {
      setState(() => _activeTab = _DesktopSearchTab.all);
    }
    widget.onSearch(trimmed, recordHistory: true);
  }

  List<_DesktopArtistGroup> _groupArtists(List<MusicItem> songs) {
    final groups = <String, _DesktopArtistGroup>{};
    for (final song in songs) {
      if (!song.isPlayable) continue;
      final names = splitArtistNames(song.singer);
      final name = names.isEmpty ? song.singer.trim() : names.first;
      if (name.isEmpty) continue;
      groups.putIfAbsent(name, () => _DesktopArtistGroup(name)).songs.add(song);
    }
    return groups.values.toList(growable: false);
  }

  List<_DesktopAlbumGroup> _groupAlbums(List<MusicItem> songs) {
    final groups = <String, _DesktopAlbumGroup>{};
    for (final song in songs) {
      if (!song.isPlayable) continue;
      final name = song.album.trim();
      if (name.isEmpty) continue;
      groups
          .putIfAbsent(name.toLowerCase(), () => _DesktopAlbumGroup(name))
          .songs
          .add(song);
    }
    return groups.values.toList(growable: false);
  }

  void _openArtist(String name, {String platform = '', String source = ''}) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    context.push(
      AppRoutes.artistUri(
        name: trimmed,
        platform: platform,
        source: source,
      ),
    );
  }

  void _openAlbum(_DesktopAlbumGroup group) {
    final albumId = group.albumId;
    context.push(
      Uri(
        path: '/album',
        queryParameters: {
          'album': group.name,
          'artist': group.artist,
          if (albumId != null) 'albumId': albumId,
          'platform': group.platform,
          'source': group.source,
        },
      ).toString(),
    );
  }

  void _openPlaylist(MusicItem item) {
    final query = Uri(
      queryParameters: {
        'id': item.id,
        'name': item.name,
        'singer': item.singer,
        'source': item.source,
        'platform': item.platform,
      },
    ).query;
    context.push('/songlist?$query');
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(desktopSearchFocusRequestProvider, (_, _) {
      if (!mounted) return;
      widget.focusNode.requestFocus();
      widget.controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: widget.controller.text.length,
      );
    });

    final searchState = ref.watch(searchStateProvider);
    final selectedSourceId = ref.watch(selectedSourceIdProvider);
    final allSources = ref.watch(allSearchSourcesProvider);
    final searchHistory = ref.watch(searchHistoryProvider);
    final supportsPlaylists = ref.watch(searchSourceSupportsPlaylistsProvider);
    final playlistState = ref.watch(searchPlaylistProvider);
    final visible = ref.watch(visibleSearchSongsProvider);
    final platformNames = ref.watch(platformDisplayNamesProvider);
    final recommendations =
        ref.watch(recommendationProvider).valueOrNull ??
        const <RecommendedSong>[];

    // 顶部栏全局搜索提交新关键词时，同步到搜索页输入框。
    if (searchState.query.isNotEmpty &&
        searchState.query != _lastSyncedQuery &&
        !widget.focusNode.hasFocus) {
      _lastSyncedQuery = searchState.query;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (widget.controller.text != searchState.query) {
          widget.controller.value = TextEditingValue(
            text: searchState.query,
            selection: TextSelection.collapsed(
              offset: searchState.query.length,
            ),
          );
        }
      });
    }

    final localMatches = visible.localMatches;
    final onlineSongs = visible.items;
    final allSongs = <MusicItem>[...localMatches, ...onlineSongs];
    final artists = _groupArtists(onlineSongs);
    final albums = _groupAlbums(onlineSongs);
    final playlists =
        playlistState.query == searchState.query &&
            playlistState.sourceId == searchState.sourceId
        ? playlistState.items
        : const <MusicItem>[];

    if (_activeTab == _DesktopSearchTab.playlists && !supportsPlaylists) {
      _activeTab = _DesktopSearchTab.all;
    }

    final isIdle =
        searchState.query.isEmpty &&
        searchState.items.isEmpty &&
        !searchState.isLoading;

    return Container(
      color: AppColors.scaffold(context),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxW = constraints.maxWidth;
          final hPad = maxW >= 1040 ? 34.0 : (maxW >= 680 ? 24.0 : 18.0);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 顶部搜索控制区：搜索框 + 来源芯片 + 分类 Tab（固定不随结果滚走）
              Container(
                decoration: BoxDecoration(
                  color: AppColors.scaffold(context),
                  border: Border(
                    bottom: BorderSide(
                      color: AppColors.hairline(context).withValues(alpha: 0.7),
                      width: 0.6,
                    ),
                  ),
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1280),
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(hPad, 18, hPad, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildSearchBarRow(context),
                          const SizedBox(height: 12),
                          _buildSourceChips(
                            context,
                            sources: allSources,
                            selectedId: selectedSourceId,
                          ),
                          if (!isIdle) ...[
                            const SizedBox(height: 12),
                            _buildResultTabsRow(
                              context,
                              songsCount: allSongs.length,
                              artistsCount: artists.length,
                              albumsCount: albums.length,
                              playlistsCount: playlists.length,
                              supportsPlaylists: supportsPlaylists,
                              playlistsLoaded: playlistState.loaded,
                              playableSongs: allSongs
                                  .where((s) => s.isPlayable)
                                  .toList(growable: false),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (searchState.isLoading)
                SizedBox(
                  height: 2,
                  child: ColoredBox(
                    color: AppColors.accentOf(context).withValues(alpha: 0.65),
                  ),
                ),
              // 主内容区
              Expanded(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(hPad, 20, hPad, 116),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1280),
                      child: isIdle
                          ? _buildIdleHub(
                              context,
                              history: searchHistory,
                              recommendations: recommendations,
                            )
                          : _buildResultsBody(
                              context,
                              maxW: math.min(maxW - hPad * 2, 1280.0),
                              searchState: searchState,
                              localMatches: localMatches,
                              allSongs: allSongs,
                              artists: artists,
                              albums: albums,
                              playlists: playlists,
                              playlistState: playlistState,
                              supportsPlaylists: supportsPlaylists,
                              selectedSourceId: selectedSourceId,
                              platformNames: platformNames,
                            ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSearchBarRow(BuildContext context) {
    final accent = AppColors.accentOf(context);
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 38,
            child: CupertinoTextField(
              controller: widget.controller,
              focusNode: widget.focusNode,
              placeholder: S.of(context).searchFieldHint,
              placeholderStyle: TextStyle(
                fontSize: 13.5,
                color: AppColors.mutedText(context),
              ),
              style: TextStyle(
                fontSize: 13.5,
                color: AppColors.onScaffold(context),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              prefix: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: KoyzeIcon(
                  CupertinoIcons.search,
                  size: 16,
                  color: AppColors.mutedText(context),
                ),
              ),
              suffix: ValueListenableBuilder<TextEditingValue>(
                valueListenable: widget.controller,
                builder: (context, value, _) {
                  if (value.text.isEmpty) return const SizedBox.shrink();
                  return MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        widget.controller.clear();
                        _lastSyncedQuery = '';
                        widget.onSearch('', recordHistory: false);
                        widget.focusNode.requestFocus();
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: KoyzeIcon(
                          CupertinoIcons.clear_circled_solid,
                          size: 16,
                          color: AppColors.mutedText(context),
                        ),
                      ),
                    ),
                  );
                },
              ),
              decoration: BoxDecoration(
                color: AppColors.card(context),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: AppColors.hairline(context),
                  width: 0.8,
                ),
              ),
              textInputAction: TextInputAction.search,
              onChanged: (value) {
                _lastSyncedQuery = value;
                widget.onQueryChanged(value);
              },
              onSubmitted: _runKeyword,
            ),
          ),
        ),
        const SizedBox(width: 10),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              final text = widget.controller.text.trim();
              if (text.isEmpty) {
                widget.focusNode.requestFocus();
              } else {
                _runKeyword(text);
              }
            },
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(11),
              ),
              alignment: Alignment.center,
              child: Text(
                S.of(context).searchAction,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: CupertinoColors.white,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSourceChips(
    BuildContext context, {
    required List<SearchSourceItem> sources,
    required String selectedId,
  }) {
    final accent = AppColors.accentOf(context);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < sources.length; i++) ...[
            if (i > 0) const SizedBox(width: 7),
            _SourceFilterChip(
              source: sources[i],
              selected: sources[i].id == selectedId,
              accent: accent,
              onTap: () => widget.onSourceSelected(sources[i].id),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildResultTabsRow(
    BuildContext context, {
    required int songsCount,
    required int artistsCount,
    required int albumsCount,
    required int playlistsCount,
    required bool supportsPlaylists,
    required bool playlistsLoaded,
    required List<MusicItem> playableSongs,
  }) {
    final accent = AppColors.accentOf(context);
    final tabs = <(_DesktopSearchTab, String, int?)>[
      (_DesktopSearchTab.all, '综合', null),
      (_DesktopSearchTab.songs, S.of(context).songs, songsCount),
      (_DesktopSearchTab.artists, S.of(context).artists, artistsCount),
      (_DesktopSearchTab.albums, S.of(context).albums, albumsCount),
      if (supportsPlaylists)
        (
          _DesktopSearchTab.playlists,
          S.of(context).playlists,
          playlistsLoaded ? playlistsCount : null,
        ),
    ];
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < tabs.length; i++) ...[
                  if (i > 0) const SizedBox(width: 6),
                  _ResultTabButton(
                    label: tabs[i].$2,
                    count: tabs[i].$3,
                    selected: _activeTab == tabs[i].$1,
                    accent: accent,
                    onTap: () => setState(() => _activeTab = tabs[i].$1),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (playableSongs.isNotEmpty) ...[
          const SizedBox(width: 12),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => unawaited(
                ref.read(playerServiceProvider).playPlaylist(
                  playableSongs,
                  index: 0,
                ),
              ),
              child: Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    KoyzeIcon(
                      CupertinoIcons.play_fill,
                      size: 11.5,
                      color: accent,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      '播放全部',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: accent,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildIdleHub(
    BuildContext context, {
    required List<String> history,
    required List<RecommendedSong> recommendations,
  }) {
    // 从当前推荐中提炼去重后的快捷歌手（带平台与兜底封面，用于拉取真实头像）
    // 以及少量歌名兜底，零平台硬编码。
    final quickArtists = <({String name, String platform, String? artwork})>[];
    final quickSongs = <String>[];
    final seen = <String>{};
    for (final rec in recommendations) {
      final artists = splitArtistNames(rec.song.singer);
      if (artists.isNotEmpty) {
        final a = artists.first.trim();
        if (a.isNotEmpty && seen.add(a.toLowerCase())) {
          final art = rec.song.artwork?.trim();
          quickArtists.add((
            name: a,
            platform: rec.song.platform,
            artwork: (art != null && art.isNotEmpty) ? art : null,
          ));
        }
      }
      if (quickArtists.length >= 10) break;
    }
    if (quickArtists.length < 10) {
      for (final rec in recommendations) {
        final title = rec.song.name.trim();
        if (title.isNotEmpty && seen.add(title.toLowerCase())) {
          quickSongs.add(title);
        }
        if (quickArtists.length + quickSongs.length >= 12) break;
      }
    }
    final hasQuickSuggestions =
        quickArtists.isNotEmpty || quickSongs.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (history.isNotEmpty) ...[
          Row(
            children: [
              Text(
                '最近搜索',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.onScaffold(context),
                ),
              ),
              const Spacer(),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () =>
                      unawaited(ref.read(searchHistoryProvider.notifier).clear()),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    child: Text(
                      '清空历史',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.mutedText(context),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final keyword in history)
                _HistoryChip(
                  label: keyword,
                  onTap: () => _runKeyword(keyword),
                  onDelete: () => unawaited(
                    ref.read(searchHistoryProvider.notifier).remove(keyword),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 30),
        ],
        if (hasQuickSuggestions) ...[
          Text(
            '猜你想搜',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppColors.onScaffold(context),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (var i = 0; i < quickArtists.length; i++)
                _QuickArtistChip(
                  name: quickArtists[i].name,
                  platform: quickArtists[i].platform,
                  fallbackArtworkUrl: quickArtists[i].artwork,
                  colorIndex: i,
                  onTap: () => _runKeyword(quickArtists[i].name),
                ),
              for (final keyword in quickSongs)
                _QuickSearchChip(
                  label: keyword,
                  onTap: () => _runKeyword(keyword),
                ),
            ],
          ),
        ] else if (history.isEmpty) ...[
          const SizedBox(height: 64),
          Center(
            child: Column(
              children: [
                KoyzeIcon(
                  CupertinoIcons.search,
                  size: 40,
                  color: AppColors.mutedText(context).withValues(alpha: 0.45),
                ),
                const SizedBox(height: 12),
                Text(
                  '输入歌名、歌手或专辑名开始搜索',
                  style: TextStyle(
                    fontSize: 14,
                    color: AppColors.mutedText(context),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildResultsBody(
    BuildContext context, {
    required double maxW,
    required SearchState searchState,
    required List<MusicItem> localMatches,
    required List<MusicItem> allSongs,
    required List<_DesktopArtistGroup> artists,
    required List<_DesktopAlbumGroup> albums,
    required List<MusicItem> playlists,
    required SearchPlaylistState playlistState,
    required bool supportsPlaylists,
    required String selectedSourceId,
    required Map<String, String> platformNames,
  }) {
    if (searchState.isLoading && allSongs.isEmpty && playlists.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 64),
        child: Center(child: CupertinoActivityIndicator(radius: 13)),
      );
    }

    if (searchState.error != null && allSongs.isEmpty) {
      return _buildMessageState(
        context,
        icon: CupertinoIcons.wifi_slash,
        iconColor: AppColors.error,
        title: S.of(context).searchErrorTitle,
        subtitle: S.of(context).searchFailed(searchState.error ?? ''),
        actionLabel: S.of(context).retry,
        onAction: () =>
            ref.read(searchStateProvider.notifier).search(searchState.query),
      );
    }

    final noResults =
        allSongs.isEmpty &&
        playlists.isEmpty &&
        (!supportsPlaylists || playlistState.loaded);
    if (noResults) {
      return _buildMessageState(
        context,
        icon: CupertinoIcons.search,
        iconColor: AppColors.mutedText(context),
        title: '没有找到与「${searchState.query}」相关的内容',
        subtitle: selectedSourceId != 'all'
            ? '可以尝试切换到「全网」搜索所有已导入平台'
            : '换个关键词试试看',
        actionLabel: selectedSourceId != 'all' ? '搜索全网' : null,
        onAction: selectedSourceId != 'all'
            ? () => widget.onSourceSelected('all')
            : null,
      );
    }

    return switch (_activeTab) {
      _DesktopSearchTab.all => _buildAllOverview(
        context,
        maxW: maxW,
        searchState: searchState,
        localMatches: localMatches,
        allSongs: allSongs,
        artists: artists,
        albums: albums,
        playlists: playlists,
        playlistState: playlistState,
        supportsPlaylists: supportsPlaylists,
        selectedSourceId: selectedSourceId,
        platformNames: platformNames,
      ),
      _DesktopSearchTab.songs => _buildSongsTableSection(
        context,
        maxW: maxW,
        query: searchState.query,
        localMatches: localMatches,
        allSongs: allSongs,
        hasMore: searchState.hasMore,
        isLoading: searchState.isLoading,
        showSourceBadge: selectedSourceId == 'all',
        platformNames: platformNames,
        showSectionHeader: false,
      ),
      _DesktopSearchTab.artists => _buildArtistsGrid(
        context,
        maxW: maxW,
        artists: artists,
      ),
      _DesktopSearchTab.albums => _buildAlbumsGrid(
        context,
        maxW: maxW,
        albums: albums,
      ),
      _DesktopSearchTab.playlists => _buildPlaylistsGrid(
        context,
        maxW: maxW,
        playlists: playlists,
        playlistState: playlistState,
      ),
    };
  }

  Widget _buildAllOverview(
    BuildContext context, {
    required double maxW,
    required SearchState searchState,
    required List<MusicItem> localMatches,
    required List<MusicItem> allSongs,
    required List<_DesktopArtistGroup> artists,
    required List<_DesktopAlbumGroup> albums,
    required List<MusicItem> playlists,
    required SearchPlaylistState playlistState,
    required bool supportsPlaylists,
    required String selectedSourceId,
    required Map<String, String> platformNames,
  }) {
    final hasArtists = artists.isNotEmpty;
    final hasAlbums = albums.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 顶部相关歌手 + 专辑横向精览（真实歌手头像 + 专辑卡片）
        if (hasArtists || hasAlbums) ...[
          if (hasArtists) ...[
            _SectionBar(
              title: '相关歌手',
              count: artists.length,
              actionLabel: artists.length > 6 ? '查看全部 ›' : null,
              onAction: artists.length > 6
                  ? () => setState(() => _activeTab = _DesktopSearchTab.artists)
                  : null,
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 102,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: math.min(artists.length, 10),
                separatorBuilder: (_, _) => const SizedBox(width: 14),
                itemBuilder: (context, i) => _DesktopSearchArtistCard(
                  group: artists[i],
                  colorIndex: i,
                  onTap: () => _openArtist(
                    artists[i].name,
                    platform: artists[i].platform,
                    source: artists[i].source,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),
          ],
          if (hasAlbums) ...[
            _SectionBar(
              title: '相关专辑',
              count: albums.length,
              actionLabel: albums.length > 6 ? '查看全部 ›' : null,
              onAction: albums.length > 6
                  ? () => setState(() => _activeTab = _DesktopSearchTab.albums)
                  : null,
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 76,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: math.min(albums.length, 10),
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, i) => _DesktopSearchAlbumStripCard(
                  group: albums[i],
                  onTap: () => _openAlbum(albums[i]),
                ),
              ),
            ),
            const SizedBox(height: 26),
          ],
        ],
        // 单曲表格区
        if (allSongs.isNotEmpty) ...[
          _buildSongsTableSection(
            context,
            maxW: maxW,
            query: searchState.query,
            localMatches: localMatches,
            allSongs: allSongs,
            hasMore: searchState.hasMore,
            isLoading: searchState.isLoading,
            showSourceBadge: selectedSourceId == 'all',
            platformNames: platformNames,
            showSectionHeader: true,
          ),
        ],
        // 相关歌单
        if (supportsPlaylists && (playlists.isNotEmpty || playlistState.isLoading)) ...[
          const SizedBox(height: 28),
          _SectionBar(
            title: '相关歌单',
            count: playlistState.loaded ? playlists.length : null,
            actionLabel: playlists.length > 6 ? '查看全部 ›' : null,
            onAction: playlists.length > 6
                ? () => setState(() => _activeTab = _DesktopSearchTab.playlists)
                : null,
          ),
          const SizedBox(height: 12),
          if (playlistState.isLoading && playlists.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(child: CupertinoActivityIndicator(radius: 10)),
            )
          else
            _buildPlaylistsGrid(
              context,
              maxW: maxW,
              playlists: playlists.take(8).toList(growable: false),
              playlistState: playlistState,
              showLoadMore: false,
            ),
        ],
      ],
    );
  }

  Widget _buildSongsTableSection(
    BuildContext context, {
    required double maxW,
    required String query,
    required List<MusicItem> localMatches,
    required List<MusicItem> allSongs,
    required bool hasMore,
    required bool isLoading,
    required bool showSourceBadge,
    required Map<String, String> platformNames,
    required bool showSectionHeader,
  }) {
    final showAlbumCol = maxW >= 620;
    final showSourceCol = showSourceBadge && maxW >= 780;
    final localKeys = {for (final s in localMatches) s.identityKey};
    final playableQueue = allSongs
        .where((s) => s.isPlayable)
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showSectionHeader) ...[
          _SectionBar(title: '单曲', count: allSongs.length),
          const SizedBox(height: 10),
        ],
        // 表格列头
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
          child: Row(
            children: [
              SizedBox(
                width: 30,
                child: Text(
                  '#',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.mutedText(context),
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
                    color: AppColors.mutedText(context),
                  ),
                ),
              ),
              if (showAlbumCol) ...[
                const SizedBox(width: 14),
                Expanded(
                  flex: 3,
                  child: Text(
                    '专辑',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.mutedText(context),
                    ),
                  ),
                ),
              ],
              if (showSourceCol) ...[
                const SizedBox(width: 12),
                SizedBox(
                  width: 60,
                  child: Text(
                    '来源',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.mutedText(context),
                    ),
                  ),
                ),
              ],
              const SizedBox(width: 72),
              SizedBox(
                width: 44,
                child: Text(
                  '时长',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.mutedText(context),
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 0.6,
          child: ColoredBox(color: AppColors.hairline(context)),
        ),
        const SizedBox(height: 4),
        for (var i = 0; i < allSongs.length; i++)
          _DesktopSearchSongRow(
            index: i + 1,
            song: allSongs[i],
            query: query,
            isLocal: localKeys.contains(allSongs[i].identityKey),
            showAlbumCol: showAlbumCol,
            showSourceCol: showSourceCol,
            sourceLabel: localKeys.contains(allSongs[i].identityKey)
                ? '本地'
                : (platformNames[allSongs[i].platform] ?? allSongs[i].platform),
            onPlay: () {
              final target = allSongs[i];
              if (!target.isPlayable) return;
              final idx = playableQueue.indexWhere(
                (s) => s.identityKey == target.identityKey,
              );
              unawaited(
                ref.read(playerServiceProvider).setQueue(
                  playableQueue,
                  startIndex: idx < 0 ? 0 : idx,
                  manualPlayName: target.name,
                ),
              );
            },
            onTapArtist: () {
              final names = splitArtistNames(allSongs[i].singer);
              final name = names.isEmpty
                  ? allSongs[i].singer.trim()
                  : names.first;
              _openArtist(
                name,
                platform: allSongs[i].platform,
                source: allSongs[i].source,
              );
            },
            onTapAlbum: allSongs[i].album.trim().isEmpty
                ? null
                : () {
                    final s = allSongs[i];
                    context.push(
                      Uri(
                        path: '/album',
                        queryParameters: {
                          'album': s.album.trim(),
                          'artist': s.singer,
                          if (s.albumId != null && s.albumId!.trim().isNotEmpty)
                            'albumId': s.albumId!.trim(),
                          'platform': s.platform,
                          'source': s.source,
                        },
                      ).toString(),
                    );
                  },
          ),
        if (hasMore) ...[
          const SizedBox(height: 16),
          Center(
            child: MouseRegion(
              cursor: isLoading
                  ? SystemMouseCursors.basic
                  : SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: isLoading ? null : widget.onLoadMore,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.card(context),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: AppColors.hairline(context),
                      width: 0.7,
                    ),
                  ),
                  child: isLoading
                      ? const CupertinoActivityIndicator(radius: 8)
                      : Text(
                          '加载更多歌曲',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: AppColors.secondaryText(context),
                          ),
                        ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildArtistsGrid(
    BuildContext context, {
    required double maxW,
    required List<_DesktopArtistGroup> artists,
  }) {
    if (artists.isEmpty) {
      return _buildMessageState(
        context,
        icon: CupertinoIcons.person,
        iconColor: AppColors.mutedText(context),
        title: '暂无相关歌手',
      );
    }
    return Wrap(
      spacing: 18,
      runSpacing: 18,
      children: [
        for (var i = 0; i < artists.length; i++)
          _DesktopSearchArtistCard(
            group: artists[i],
            colorIndex: i,
            large: true,
            onTap: () => _openArtist(
              artists[i].name,
              platform: artists[i].platform,
              source: artists[i].source,
            ),
          ),
      ],
    );
  }

  Widget _buildAlbumsGrid(
    BuildContext context, {
    required double maxW,
    required List<_DesktopAlbumGroup> albums,
  }) {
    if (albums.isEmpty) {
      return _buildMessageState(
        context,
        icon: CupertinoIcons.music_albums,
        iconColor: AppColors.mutedText(context),
        title: '暂无相关专辑',
      );
    }
    final cols = maxW >= 980 ? 5 : (maxW >= 720 ? 4 : (maxW >= 480 ? 3 : 2));
    final rows = (albums.length / cols).ceil();
    return Column(
      children: [
        for (var r = 0; r < rows; r++)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var c = 0; c < cols; c++) ...[
                  if (c > 0) const SizedBox(width: 16),
                  Expanded(
                    child: r * cols + c < albums.length
                        ? _DesktopSearchAlbumGridCard(
                            group: albums[r * cols + c],
                            onTap: () => _openAlbum(albums[r * cols + c]),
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

  Widget _buildPlaylistsGrid(
    BuildContext context, {
    required double maxW,
    required List<MusicItem> playlists,
    required SearchPlaylistState playlistState,
    bool showLoadMore = true,
  }) {
    if (playlistState.isLoading && playlists.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CupertinoActivityIndicator(radius: 12)),
      );
    }
    if (playlists.isEmpty) {
      return _buildMessageState(
        context,
        icon: CupertinoIcons.music_note_list,
        iconColor: AppColors.mutedText(context),
        title: S.of(context).searchPlaylistEmptyHint,
      );
    }
    final cols = maxW >= 980 ? 4 : (maxW >= 640 ? 3 : (maxW >= 420 ? 2 : 1));
    final rows = (playlists.length / cols).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var r = 0; r < rows; r++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                for (var c = 0; c < cols; c++) ...[
                  if (c > 0) const SizedBox(width: 12),
                  Expanded(
                    child: r * cols + c < playlists.length
                        ? _DesktopSearchPlaylistCard(
                            item: playlists[r * cols + c],
                            onTap: () => _openPlaylist(playlists[r * cols + c]),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          ),
        if (showLoadMore && playlistState.hasMore) ...[
          const SizedBox(height: 10),
          Center(
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: playlistState.isLoading ? null : widget.onLoadPlaylistMore,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.card(context),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: AppColors.hairline(context),
                      width: 0.7,
                    ),
                  ),
                  child: playlistState.isLoading
                      ? const CupertinoActivityIndicator(radius: 8)
                      : Text(
                          '加载更多歌单',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: AppColors.secondaryText(context),
                          ),
                        ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildMessageState(
    BuildContext context, {
    required IconData icon,
    required Color iconColor,
    required String title,
    String? subtitle,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final accent = AppColors.accentOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 64),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            KoyzeIcon(icon, size: 38, color: iconColor.withValues(alpha: 0.65)),
            const SizedBox(height: 12),
            Text(
              title,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: AppColors.onScaffold(context),
              ),
            ),
            if (subtitle != null && subtitle.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12.5,
                  color: AppColors.mutedText(context),
                ),
              ),
            ],
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onAction,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: accent,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Text(
                      actionLabel,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: CupertinoColors.white,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SourceFilterChip extends StatefulWidget {
  const _SourceFilterChip({
    required this.source,
    required this.selected,
    required this.accent,
    required this.onTap,
  });

  final SearchSourceItem source;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  State<_SourceFilterChip> createState() => _SourceFilterChipState();
}

class _SourceFilterChipState extends State<_SourceFilterChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final selected = widget.selected;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: selected
                ? widget.accent
                : (_hover ? AppColors.fill(context) : AppColors.card(context)),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: selected
                  ? widget.accent
                  : AppColors.hairline(context).withValues(alpha: 0.8),
              width: 0.7,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.source.iconUrl.isNotEmpty) ...[
                PlatformIcon(url: widget.source.iconUrl, size: 14),
                const SizedBox(width: 5),
              ],
              Text(
                widget.source.name,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected
                      ? CupertinoColors.white
                      : AppColors.onScaffold(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ResultTabButton extends StatefulWidget {
  const _ResultTabButton({
    required this.label,
    required this.selected,
    required this.accent,
    required this.onTap,
    this.count,
  });

  final String label;
  final int? count;
  final bool selected;
  final Color accent;
  final VoidCallback onTap;

  @override
  State<_ResultTabButton> createState() => _ResultTabButtonState();
}

class _ResultTabButtonState extends State<_ResultTabButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final fg = widget.selected
        ? widget.accent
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
          duration: const Duration(milliseconds: 120),
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: widget.selected
                ? widget.accent.withValues(alpha: 0.14)
                : (_hover ? AppColors.fill(context) : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: widget.selected
                      ? FontWeight.w700
                      : FontWeight.w500,
                  color: fg,
                ),
              ),
              if (widget.count != null) ...[
                const SizedBox(width: 4),
                Text(
                  '${widget.count}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontFeatures: AppText.tabular,
                    color: fg.withValues(alpha: 0.72),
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

class _SectionBar extends StatelessWidget {
  const _SectionBar({
    required this.title,
    this.count,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final int? count;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            color: AppColors.onScaffold(context),
          ),
        ),
        if (count != null) ...[
          const SizedBox(width: 6),
          Text(
            '$count',
            style: TextStyle(
              fontSize: 12.5,
              fontFeatures: AppText.tabular,
              color: AppColors.mutedText(context),
            ),
          ),
        ],
        const Spacer(),
        if (actionLabel != null && onAction != null)
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onAction,
              child: Text(
                actionLabel!,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: AppColors.accentOf(context),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _HistoryChip extends StatefulWidget {
  const _HistoryChip({
    required this.label,
    required this.onTap,
    required this.onDelete,
  });

  final String label;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  State<_HistoryChip> createState() => _HistoryChipState();
}

class _HistoryChipState extends State<_HistoryChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 30,
          constraints: const BoxConstraints(maxWidth: 220),
          padding: const EdgeInsets.only(left: 12, right: 8),
          decoration: BoxDecoration(
            color: _hover ? AppColors.fill(context) : AppColors.card(context),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: AppColors.hairline(context).withValues(alpha: 0.75),
              width: 0.6,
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
                    fontSize: 12.5,
                    color: AppColors.onScaffold(context),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onDelete,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: KoyzeIcon(
                    CupertinoIcons.xmark,
                    size: 11,
                    color: _hover
                        ? AppColors.secondaryText(context)
                        : AppColors.mutedText(context).withValues(alpha: 0.6),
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

class _QuickSearchChip extends StatefulWidget {
  const _QuickSearchChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  State<_QuickSearchChip> createState() => _QuickSearchChipState();
}

class _QuickSearchChipState extends State<_QuickSearchChip> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 30,
          constraints: const BoxConstraints(maxWidth: 220),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: _hover
                ? accent.withValues(alpha: 0.14)
                : AppColors.card(context),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: _hover
                  ? accent.withValues(alpha: 0.4)
                  : AppColors.hairline(context).withValues(alpha: 0.7),
              width: 0.6,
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
                    fontSize: 12.5,
                    color: _hover ? accent : AppColors.secondaryText(context),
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

/// 桌面端搜索空态「猜你想搜」的带头像歌手胶囊。
class _QuickArtistChip extends ConsumerStatefulWidget {
  const _QuickArtistChip({
    required this.name,
    required this.platform,
    required this.fallbackArtworkUrl,
    required this.colorIndex,
    required this.onTap,
  });

  final String name;
  final String platform;
  final String? fallbackArtworkUrl;
  final int colorIndex;
  final VoidCallback onTap;

  @override
  ConsumerState<_QuickArtistChip> createState() => _QuickArtistChipState();
}

class _QuickArtistChipState extends ConsumerState<_QuickArtistChip> {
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
    final accent = AppColors.accentOf(context);
    final palette = _palettes[widget.colorIndex % _palettes.length];
    final initial = widget.name.trim().isNotEmpty
        ? widget.name.trim().substring(0, 1)
        : '♪';
    final platformAvatar = ref
        .watch(
          artistAvatarProvider((
            name: widget.name,
            platform: widget.platform,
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
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: CupertinoColors.white,
          ),
        ),
      ),
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 38,
          constraints: const BoxConstraints(maxWidth: 220),
          padding: const EdgeInsets.fromLTRB(5, 5, 13, 5),
          decoration: BoxDecoration(
            color: _hover
                ? accent.withValues(alpha: 0.14)
                : AppColors.card(context),
            borderRadius: BorderRadius.circular(19),
            border: Border.all(
              color: _hover
                  ? accent.withValues(alpha: 0.45)
                  : AppColors.hairline(context).withValues(alpha: 0.72),
              width: 0.7,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 28,
                height: 28,
                foregroundDecoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: _hover
                      ? Border.all(color: accent, width: 1.4)
                      : null,
                ),
                child: ClipOval(
                  child: avatarUrl != null
                      ? ArtworkImage(
                          avatarUrl,
                          width: 28,
                          height: 28,
                          fit: BoxFit.cover,
                          deferDuringEntrance: false,
                          placeholder: fallbackBadge,
                          errorBuilder: (_, _, _) => fallbackBadge,
                        )
                      : fallbackBadge,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  widget.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: _hover ? accent : AppColors.onScaffold(context),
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

class _DesktopSearchArtistCard extends ConsumerStatefulWidget {
  const _DesktopSearchArtistCard({
    required this.group,
    required this.colorIndex,
    required this.onTap,
    this.large = false,
  });

  final _DesktopArtistGroup group;
  final int colorIndex;
  final VoidCallback onTap;
  final bool large;

  @override
  ConsumerState<_DesktopSearchArtistCard> createState() =>
      _DesktopSearchArtistCardState();
}

class _DesktopSearchArtistCardState
    extends ConsumerState<_DesktopSearchArtistCard> {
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
    final initial = widget.group.name.trim().isNotEmpty
        ? widget.group.name.trim().substring(0, 1)
        : '♪';
    final accent = AppColors.accentOf(context);
    final platformAvatar = ref
        .watch(
          artistAvatarProvider((
            name: widget.group.name,
            platform: widget.group.platform,
          )),
        )
        .valueOrNull;
    final avatarUrl = (platformAvatar != null && platformAvatar.isNotEmpty)
        ? platformAvatar
        : widget.group.fallbackArtwork;
    final avatarSize = widget.large ? 76.0 : 58.0;
    final tileWidth = widget.large ? 104.0 : 82.0;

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
          style: TextStyle(
            fontSize: widget.large ? 24 : 20,
            fontWeight: FontWeight.w700,
            color: CupertinoColors.white,
          ),
        ),
      ),
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: SizedBox(
          width: tileWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                width: avatarSize,
                height: avatarSize,
                foregroundDecoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: _hover
                      ? Border.all(color: accent, width: 2)
                      : null,
                ),
                child: ClipOval(
                  child: avatarUrl != null
                      ? ArtworkImage(
                          avatarUrl,
                          width: avatarSize,
                          height: avatarSize,
                          fit: BoxFit.cover,
                          deferDuringEntrance: false,
                          placeholder: fallbackBadge,
                          errorBuilder: (_, _, _) => fallbackBadge,
                        )
                      : fallbackBadge,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.group.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: _hover ? accent : AppColors.onScaffold(context),
                ),
              ),
              Text(
                '${widget.group.songs.length} 首',
                maxLines: 1,
                style: TextStyle(
                  fontSize: 11,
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

class _DesktopSearchAlbumStripCard extends StatefulWidget {
  const _DesktopSearchAlbumStripCard({
    required this.group,
    required this.onTap,
  });

  final _DesktopAlbumGroup group;
  final VoidCallback onTap;

  @override
  State<_DesktopSearchAlbumStripCard> createState() =>
      _DesktopSearchAlbumStripCardState();
}

class _DesktopSearchAlbumStripCardState
    extends State<_DesktopSearchAlbumStripCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final lead = widget.group.leadSong;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 220,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: _hover ? AppColors.fill(context) : AppColors.card(context),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: AppColors.hairline(context).withValues(alpha: 0.7),
              width: 0.6,
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: lead != null
                    ? SongArtwork(
                        lead,
                        width: 54,
                        height: 54,
                        deferDuringEntrance: false,
                      )
                    : Container(
                        width: 54,
                        height: 54,
                        color: AppColors.fill(context),
                        alignment: Alignment.center,
                        child: KoyzeIcon(
                          CupertinoIcons.music_albums,
                          size: 20,
                          color: AppColors.mutedText(context),
                        ),
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.group.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.onScaffold(context),
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      widget.group.artist,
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
            ],
          ),
        ),
      ),
    );
  }
}

class _DesktopSearchAlbumGridCard extends StatefulWidget {
  const _DesktopSearchAlbumGridCard({
    required this.group,
    required this.onTap,
  });

  final _DesktopAlbumGroup group;
  final VoidCallback onTap;

  @override
  State<_DesktopSearchAlbumGridCard> createState() =>
      _DesktopSearchAlbumGridCardState();
}

class _DesktopSearchAlbumGridCardState
    extends State<_DesktopSearchAlbumGridCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final lead = widget.group.leadSong;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: _hover
                      ? const [
                          BoxShadow(
                            color: Color(0x30000000),
                            blurRadius: 14,
                            offset: Offset(0, 6),
                          ),
                        ]
                      : null,
                ),
                clipBehavior: Clip.antiAlias,
                child: lead != null
                    ? SongArtwork(lead, fit: BoxFit.cover, deferDuringEntrance: false)
                    : Container(
                        color: AppColors.card(context),
                        alignment: Alignment.center,
                        child: KoyzeIcon(
                          CupertinoIcons.music_albums,
                          size: 28,
                          color: AppColors.mutedText(context),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              widget.group.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: _hover
                    ? AppColors.accentOf(context)
                    : AppColors.onScaffold(context),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              widget.group.artist,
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
    );
  }
}

class _DesktopSearchPlaylistCard extends StatefulWidget {
  const _DesktopSearchPlaylistCard({
    required this.item,
    required this.onTap,
  });

  final MusicItem item;
  final VoidCallback onTap;

  @override
  State<_DesktopSearchPlaylistCard> createState() =>
      _DesktopSearchPlaylistCardState();
}

class _DesktopSearchPlaylistCardState
    extends State<_DesktopSearchPlaylistCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: _hover ? AppColors.fill(context) : AppColors.card(context),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: AppColors.hairline(context).withValues(alpha: 0.7),
              width: 0.6,
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SongArtwork(
                  widget.item,
                  width: 52,
                  height: 52,
                  deferDuringEntrance: false,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.onScaffold(context),
                      ),
                    ),
                    if (widget.item.singer.trim().isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        widget.item.singer,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.mutedText(context),
                        ),
                      ),
                    ],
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

class _DesktopSearchSongRow extends ConsumerStatefulWidget {
  const _DesktopSearchSongRow({
    required this.index,
    required this.song,
    required this.query,
    required this.isLocal,
    required this.showAlbumCol,
    required this.showSourceCol,
    required this.sourceLabel,
    required this.onPlay,
    required this.onTapArtist,
    this.onTapAlbum,
  });

  final int index;
  final MusicItem song;
  final String query;
  final bool isLocal;
  final bool showAlbumCol;
  final bool showSourceCol;
  final String sourceLabel;
  final VoidCallback onPlay;
  final VoidCallback onTapArtist;
  final VoidCallback? onTapAlbum;

  @override
  ConsumerState<_DesktopSearchSongRow> createState() =>
      _DesktopSearchSongRowState();
}

class _DesktopSearchSongRowState extends ConsumerState<_DesktopSearchSongRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final isPlaying = watchIsCurrentSong(ref, widget.song);
    final accent = AppColors.accentOf(context);
    final duration = formatSongDuration(widget.song.effectiveDuration);
    final showActions = _hover || isPlaying;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPlay,
        onSecondaryTapUp: (d) => showDesktopSongContextMenu(
          context: context,
          ref: ref,
          globalPosition: d.globalPosition,
          song: widget.song,
          onPlay: widget.onPlay,
        ),
        child: Container(
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: isPlaying
                ? accent.withValues(alpha: 0.13)
                : (_hover ? AppColors.fill(context) : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              // 序号 / 悬停播放 / 播放波形
              SizedBox(
                width: 30,
                child: Center(
                  child: isPlaying
                      ? KoyzeIcon(
                          CupertinoIcons.waveform,
                          size: 14,
                          color: accent,
                        )
                      : (_hover
                            ? KoyzeIcon(
                                CupertinoIcons.play_fill,
                                size: 13,
                                color: accent,
                              )
                            : Text(
                                '${widget.index}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontFeatures: AppText.tabular,
                                  color: AppColors.mutedText(context),
                                ),
                              )),
                ),
              ),
              const SizedBox(width: 10),
              // 封面 + 歌名 + 歌手
              Expanded(
                flex: 5,
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: SongArtwork(
                        widget.song,
                        width: 36,
                        height: 36,
                        deferDuringEntrance: false,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.song.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: isPlaying
                                  ? accent
                                  : AppColors.onScaffold(context),
                            ),
                          ),
                          const SizedBox(height: 1.5),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: widget.onTapArtist,
                            child: Text(
                              widget.song.singer,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                color: AppColors.secondaryText(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // 专辑列
              if (widget.showAlbumCol) ...[
                const SizedBox(width: 14),
                Expanded(
                  flex: 3,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onTapAlbum,
                    child: Text(
                      widget.song.album.trim().isEmpty
                          ? '—'
                          : widget.song.album,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.secondaryText(context),
                      ),
                    ),
                  ),
                ),
              ],
              // 来源列
              if (widget.showSourceCol) ...[
                const SizedBox(width: 12),
                SizedBox(
                  width: 60,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: widget.isLocal
                            ? accent.withValues(alpha: 0.14)
                            : AppColors.fill(context),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        widget.sourceLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: widget.isLocal
                              ? accent
                              : AppColors.secondaryText(context),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              // 悬停收藏 + 更多菜单
              const SizedBox(width: 8),
              SizedBox(
                width: 64,
                child: IgnorePointer(
                  ignoring: !showActions,
                  child: Opacity(
                    opacity: showActions ? 1.0 : 0.0,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (!widget.isLocal)
                          FavoriteButton(
                            song: widget.song,
                            iconSize: 16,
                            buttonExtent: 28,
                          ),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (d) => showDesktopSongContextMenu(
                            context: context,
                            ref: ref,
                            globalPosition: d.globalPosition,
                            song: widget.song,
                            onPlay: widget.onPlay,
                          ),
                          child: SizedBox(
                            width: 28,
                            height: 28,
                            child: Center(
                              child: KoyzeIcon(
                                CupertinoIcons.ellipsis,
                                size: 15,
                                color: AppColors.secondaryText(context),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // 时长
              SizedBox(
                width: 44,
                child: Text(
                  duration,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 12,
                    fontFeatures: AppText.tabular,
                    color: AppColors.mutedText(context),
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
