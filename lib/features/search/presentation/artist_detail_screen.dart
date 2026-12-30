import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/artwork_image.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_song_table.dart';
import '../../../core/widgets/empty_widget.dart';
import '../../../core/widgets/favorite_button.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/koyze_song_tile.dart';
import '../../../core/widgets/landscape_split_pane.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/pressable.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../l10n/app_strings.dart';
import '../../leaderboard/presentation/leaderboard_provider.dart'
    show platformDisplayNamesProvider;
import '../../player/domain/music_item.dart';
import '../../player/presentation/player_provider.dart';
import '../../playlist/presentation/playlist_provider.dart';
import '../domain/album_tracks.dart';
import '../domain/artist_albums.dart';
import '../domain/artist_songs.dart';
import 'album_tracks_provider.dart';
import 'artist_detail_provider.dart';
import 'search_provider.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
class ArtistDetailScreen extends ConsumerStatefulWidget {
  const ArtistDetailScreen({
    super.key,
    required this.artistName,
    required this.platform,
    required this.source,
  });

  final String artistName;
  final String platform;
  final String source;

  @override
  ConsumerState<ArtistDetailScreen> createState() => _ArtistDetailScreenState();
}

class _ArtistDetailScreenState extends ConsumerState<ArtistDetailScreen> {
  List<MusicItem>? _groupSource;
  List<ArtistAlbumGroup> _albumGroups = const [];
  final Map<String, bool> _expandedAlbums = <String, bool>{};
  int _selectedAlbumIndex = 0;
  /// 桌面端选中的左栏项：`-1` 表示「全部歌曲」，`>= 0` 表示对应专辑下标。
  int _desktopSelectedAlbum = -1;
  DesktopSongSort? _desktopSort;

  List<ArtistAlbumGroup> _groupsFor(List<MusicItem> songs) {
    if (!identical(_groupSource, songs)) {
      _groupSource = songs;
      _albumGroups = groupSongsByAlbum(songs);
    }
    return _albumGroups;
  }

  String _albumSectionKey(ArtistAlbumGroup group) {
    final first = group.songs.isEmpty ? '' : group.songs.first.identityKey;
    final last = group.songs.isEmpty ? '' : group.songs.last.identityKey;
    return '$_platformId:${group.name}:${group.songs.length}:$first:$last';
  }

  ArtistQuery get _query => (
    name: widget.artistName,
    platform: widget.platform,
    source: widget.source,
  );

  String get _platformId =>
      widget.source.isNotEmpty ? widget.source : widget.platform;

  @override
  Widget build(BuildContext context) {
    final songs = ref.watch(artistSongsProvider(_query));
    final mediaBottom = MediaQuery.paddingOf(context).bottom;
    final shellBottom = RootShellLayout.obscuredBottomOf(context);
    final bottomInset = shellBottom > mediaBottom ? shellBottom : mediaBottom;
    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(title: widget.artistName),
      child: songs.when(
        loading: () => ShellContentFrame(
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            padding: koyzeAppBarContentPadding(
              context,
              extra: 8,
              bottom: 16 + bottomInset,
            ),
            child: const KoyzeSongListSkeleton(showIndex: true),
          ),
        ),
        error: (error, _) => EmptyWidget(
          icon: CupertinoIcons.exclamationmark_circle,
          iconColor: AppColors.error,
          message: S.of(context).loadFailed,
          subtitle: '$error',
          actionText: S.of(context).retry,
          onAction: () => ref.invalidate(artistSongsProvider(_query)),
        ),
        data: (items) {
          if (items.isEmpty) {
            return EmptyWidget(
              icon: CupertinoIcons.person,
              message: S.of(context).playlistEmpty,
            );
          }
          final groups = _groupsFor(items);
          final selectedIndex = _selectedAlbumIndex.clamp(0, groups.length - 1);
          final topInset = koyzeAppBarExtent(context);
          final avatarUrl = ref
              .watch(
                artistAvatarProvider((
                  name: widget.artistName,
                  platform: _platformId,
                )),
              )
              .valueOrNull;
          String? fallbackArtwork;
          for (final item in items) {
            final art = item.artwork?.trim();
            if (art != null && art.isNotEmpty) {
              fallbackArtwork = art;
              break;
            }
          }
          final resolvedAvatar = (avatarUrl != null && avatarUrl.isNotEmpty)
              ? avatarUrl
              : fallbackArtwork;
          if (DesktopShellScope.isDesktopOf(context)) {
            return _buildDesktopBody(
              context,
              items: items,
              groups: groups,
              avatarUrl: resolvedAvatar,
              topInset: topInset,
              bottomInset: bottomInset,
            );
          }
          final compactList = ListView.builder(
            padding: koyzeAppBarContentPadding(
              context,
              extra: 8,
              bottom: 16 + bottomInset,
            ),
            itemCount: groups.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: _ArtistProfileBanner(
                    artistName: widget.artistName,
                    avatarUrl: resolvedAvatar,
                    albumCount: groups.length,
                    songCount: items.length,
                    onPlayAll: () => _play(ref, items, 0),
                  ),
                );
              }
              final group = groups[index - 1];
              final key = _albumSectionKey(group);
              return _ArtistAlbumSection(
                key: ValueKey<String>(key),
                group: group,
                artistName: widget.artistName,
                platformId: _platformId,
                expanded: _expandedAlbums.putIfAbsent(key, () => true),
                onExpandedChanged: (value) {
                  _expandedAlbums[key] = value;
                },
                onPlay: (songs, songIndex) => _play(ref, songs, songIndex),
              );
            },
          );
          return ShellContentFrame(
            maxWidth: 1180,
            child: LandscapeSplitPane(
              breakpoint: 520,
              leadingFraction: 0.36,
              minLeadingWidth: 196,
              maxLeadingWidth: 336,
              gap: 14,
              scrollableLeading: false,
              leading: ListView.separated(
                padding: EdgeInsets.fromLTRB(
                  AppSpace.pageHorizontal,
                  topInset + 8,
                  0,
                  20 + bottomInset,
                ),
                itemCount: groups.length + 1,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return _ArtistProfileBanner(
                      artistName: widget.artistName,
                      avatarUrl: resolvedAvatar,
                      albumCount: groups.length,
                      songCount: items.length,
                      compact: true,
                      onPlayAll: () => _play(ref, items, 0),
                    );
                  }
                  final albumIdx = index - 1;
                  final group = groups[albumIdx];
                  return _ArtistMasterAlbumTile(
                    group: group,
                    selected: albumIdx == selectedIndex,
                    onTap: () => setState(() => _selectedAlbumIndex = albumIdx),
                  );
                },
              ),
              trailing: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  0,
                  topInset + 8,
                  AppSpace.pageHorizontal,
                  20 + bottomInset,
                ),
                child: _ArtistAlbumSection(
                  key: ValueKey<String>(
                    'master-detail-${_albumSectionKey(groups[selectedIndex])}',
                  ),
                  group: groups[selectedIndex],
                  artistName: widget.artistName,
                  platformId: _platformId,
                  expanded: true,
                  collapsible: false,
                  onExpandedChanged: (_) {},
                  onPlay: (songs, songIndex) => _play(ref, songs, songIndex),
                ),
              ),
              compact: compactList,
            ),
          );
        },
      ),
    );
  }

  Widget _buildDesktopBody(
    BuildContext context, {
    required List<MusicItem> items,
    required List<ArtistAlbumGroup> groups,
    required String? avatarUrl,
    required double topInset,
    required double bottomInset,
  }) {
    final platformNames = ref.watch(platformDisplayNamesProvider);
    final favoriteSongs =
        ref.watch(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];
    final selectedAlbum =
        (_desktopSelectedAlbum >= 0 && _desktopSelectedAlbum < groups.length)
        ? _desktopSelectedAlbum
        : -1;
    final sortedAll = applyDesktopSongSort(
      items,
      _desktopSort,
      platformNames: platformNames,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 960;
        final railWidth = wide ? 286.0 : 244.0;
        final outerPad = wide ? 26.0 : 18.0;
        final showSplit = constraints.maxWidth >= 660;

        final railContent = ListView.separated(
          padding: EdgeInsets.fromLTRB(
            outerPad,
            topInset + 14,
            16,
            24 + bottomInset,
          ),
          itemCount: groups.length + 3,
          separatorBuilder: (_, index) => SizedBox(
            height: index == 0 ? 12 : (index == 1 ? 14 : 6),
          ),
          itemBuilder: (context, index) {
            if (index == 0) {
              return _DesktopArtistProfileCard(
                artistName: widget.artistName,
                avatarUrl: avatarUrl,
                albumCount: groups.length,
                songCount: items.length,
                onPlayAll: () => _play(ref, items, 0),
              );
            }
            if (index == 1) {
              return _DesktopAllSongsTile(
                songCount: items.length,
                selected: selectedAlbum == -1,
                onTap: () => setState(() {
                  _desktopSelectedAlbum = -1;
                  _desktopSort = null;
                }),
              );
            }
            if (index == 2) {
              return Padding(
                padding: const EdgeInsets.only(left: 4, top: 2),
                child: Text(
                  '专辑 (${groups.length})',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.mutedText(context),
                  ),
                ),
              );
            }
            final albumIdx = index - 3;
            final group = groups[albumIdx];
            return _ArtistMasterAlbumTile(
              group: group,
              selected: albumIdx == selectedAlbum,
              onTap: () => setState(() {
                _desktopSelectedAlbum = albumIdx;
                _desktopSort = null;
              }),
            );
          },
        );

        final rightPane = selectedAlbum == -1
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      wide ? 28 : 18,
                      topInset + 16,
                      wide ? 28 : 18,
                      6,
                    ),
                    child: Row(
                      children: [
                        Text(
                          '全部歌曲',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.25,
                            color: AppColors.onScaffold(context),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${items.length} 首',
                          style: TextStyle(
                            fontSize: 13,
                            fontFeatures: AppText.tabular,
                            color: AppColors.mutedText(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: DesktopSongTable(
                      songs: sortedAll,
                      topInset: 0,
                      bottomPadding: 24 + bottomInset,
                      favoriteSongs: favoriteSongs,
                      sort: _desktopSort,
                      onSortChanged: (next) =>
                          setState(() => _desktopSort = next),
                      onTapSong: (index) => _play(ref, sortedAll, index),
                      onPlayFromContextMenu: (index) =>
                          _play(ref, sortedAll, index),
                    ),
                  ),
                ],
              )
            : _DesktopArtistAlbumPane(
                key: ValueKey<String>(
                  'desktop-album-${_albumSectionKey(groups[selectedAlbum])}',
                ),
                group: groups[selectedAlbum],
                artistName: widget.artistName,
                platformId: _platformId,
                topInset: topInset,
                bottomInset: bottomInset,
                horizontalPad: wide ? 28 : 18,
                sort: _desktopSort,
                onSortChanged: (next) => setState(() => _desktopSort = next),
                onPlay: (songs, index) => _play(ref, songs, index),
              );

        if (!showSplit) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  18,
                  topInset + 12,
                  18,
                  8,
                ),
                child: _ArtistProfileBanner(
                  artistName: widget.artistName,
                  avatarUrl: avatarUrl,
                  albumCount: groups.length,
                  songCount: items.length,
                  onPlayAll: () => _play(ref, items, 0),
                ),
              ),
              Expanded(
                child: DesktopSongTable(
                  songs: sortedAll,
                  topInset: 0,
                  bottomPadding: 24 + bottomInset,
                  favoriteSongs: favoriteSongs,
                  sort: _desktopSort,
                  onSortChanged: (next) => setState(() => _desktopSort = next),
                  onTapSong: (index) => _play(ref, sortedAll, index),
                  onPlayFromContextMenu: (index) =>
                      _play(ref, sortedAll, index),
                ),
              ),
            ],
          );
        }

        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1380),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: railWidth, child: railContent),
                Container(
                  width: 0.6,
                  margin: EdgeInsets.only(top: topInset + 12, bottom: 20),
                  color: AppColors.hairline(context).withValues(alpha: 0.7),
                ),
                Expanded(child: rightPane),
              ],
            ),
          ),
        );
      },
    );
  }

  void _play(WidgetRef ref, List<MusicItem> songs, int index) {
    final playable = songs.where((song) => song.isPlayable).toList();
    if (playable.isEmpty) return;
    final selected = songs[index];
    final playableIndex = playable.indexWhere(
      (song) => song.identityKey == selected.identityKey,
    );
    ref
        .read(playerServiceProvider)
        .setQueue(
          playable,
          startIndex: playableIndex < 0 ? 0 : playableIndex,
          manualPlayName: selected.name,
        );
  }
}

/// 歌手详情页顶部头像与简介横幅（移动端竖屏与桌面端/横屏分栏共用）。
class _ArtistProfileBanner extends StatelessWidget {
  const _ArtistProfileBanner({
    required this.artistName,
    required this.avatarUrl,
    required this.albumCount,
    required this.songCount,
    required this.onPlayAll,
    this.compact = false,
  });

  final String artistName;
  final String? avatarUrl;
  final int albumCount;
  final int songCount;
  final VoidCallback onPlayAll;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final avatarSize = compact ? 52.0 : 68.0;
    final initial = artistName.trim().isNotEmpty
        ? artistName.trim().substring(0, 1)
        : '♪';

    final fallbackBadge = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accent.withValues(alpha: 0.72),
            accent.withValues(alpha: 0.25),
          ],
        ),
      ),
      child: Center(
        child: Text(
          initial,
          style: TextStyle(
            fontSize: compact ? 18 : 24,
            fontWeight: FontWeight.w700,
            color: CupertinoColors.white,
          ),
        ),
      ),
    );

    return GlassSurface(
      style: AppGlassStyle.regular,
      borderRadius: BorderRadius.circular(18),
      child: Padding(
        padding: EdgeInsets.all(compact ? 12 : 16),
        child: Row(
          children: [
            Container(
              width: avatarSize,
              height: avatarSize,
              foregroundDecoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppColors.hairline(context),
                  width: 0.8,
                ),
              ),
              child: ClipOval(
                child: avatarUrl != null
                    ? ArtworkImage(
                        avatarUrl!,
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
            SizedBox(width: compact ? 12 : 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    artistName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 16 : 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                      color: AppColors.onScaffold(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$albumCount 张专辑 · $songCount 首歌曲',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 12 : 13,
                      color: AppColors.secondaryText(context),
                    ),
                  ),
                ],
              ),
            ),
            if (!compact) ...[
              const SizedBox(width: 10),
              Pressable(
                scale: 0.94,
                borderRadius: BorderRadius.circular(18),
                onTap: onPlayAll,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      KoyzeIcon(
                        CupertinoIcons.play_fill,
                        size: 13,
                        color: CupertinoColors.white,
                      ),
                      SizedBox(width: 5),
                      Text(
                        '播放',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: CupertinoColors.white,
                        ),
                      ),
                    ],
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

/// 一张专辑及其可折叠曲目列表。
class _ArtistAlbumSection extends ConsumerStatefulWidget {
  const _ArtistAlbumSection({
    super.key,
    required this.group,
    required this.artistName,
    required this.platformId,
    required this.expanded,
    this.collapsible = true,
    required this.onExpandedChanged,
    required this.onPlay,
  });

  final ArtistAlbumGroup group;
  final String artistName;
  final String platformId;
  final bool expanded;
  final bool collapsible;
  final ValueChanged<bool> onExpandedChanged;
  final void Function(List<MusicItem> songs, int index) onPlay;

  @override
  ConsumerState<_ArtistAlbumSection> createState() =>
      _ArtistAlbumSectionState();
}

class _ArtistAlbumSectionState extends ConsumerState<_ArtistAlbumSection> {
  late bool _expanded = widget.expanded;
  List<MusicItem>? _sourceSongs;
  String? _filteredArtist;

  @override
  void didUpdateWidget(covariant _ArtistAlbumSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expanded != widget.expanded) {
      _expanded = widget.expanded;
    }
  }

  List<MusicItem> _filteredSongs = const [];

  String get _albumId {
    for (final song in widget.group.songs) {
      final id = albumIdOf(song);
      if (id.isNotEmpty) return id;
    }
    return '';
  }

  Future<void> _playTrack(
    BuildContext context,
    List<MusicItem> songs,
    int index,
  ) async {
    final song = songs[index];
    if (song.isPlayable) {
      widget.onPlay(songs, index);
      return;
    }
    final service = ref.read(musicSourceServiceProvider);
    final match = await resolveAlbumTrack(
      service,
      track: song,
      artistName: widget.artistName,
      platformId: widget.platformId,
    );
    if (!context.mounted || match == null) return;
    widget.onPlay([match], 0);
  }

  @override
  Widget build(BuildContext context) {
    final albumId = _albumId;
    final async = ref.watch(
      artistAlbumTracksProvider((
        albumId: albumId,
        platform: widget.platformId,
        album: widget.group.name,
        artist: widget.artistName,
      )),
    );
    final full = async.valueOrNull;
    final sourceSongs = (full != null && full.isNotEmpty)
        ? full
        : widget.group.songs;
    if (!identical(_sourceSongs, sourceSongs) ||
        _filteredArtist != widget.artistName) {
      _sourceSongs = sourceSongs;
      _filteredArtist = widget.artistName;
      _filteredSongs = sourceSongs
          .where(
            (song) =>
                song.source == 'musicbrainz' ||
                songsForArtist([song], widget.artistName).isNotEmpty,
          )
          .toList(growable: false);
    }
    final songs = _filteredSongs;
    final favoriteSongs =
        ref.watch(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.cardGap),
      child: GlassSurface(
        style: AppGlassStyle.regular,
        backdrop: false,
        solidBehind: true,
        borderRadius: BorderRadius.circular(AppSpace.cardRadius),
        border: Border.fromBorderSide(
          AppGlass.hairline(context, emphasized: false),
        ),
        child: Column(
          children: [
            _AlbumHeader(
              group: widget.group,
              coverUrl:
                  _firstArtwork(songs) ?? _firstArtwork(widget.group.songs),
              songCount: songs.length,
              loading: async.isLoading,
              expanded: widget.collapsible ? _expanded : true,
              collapsible: widget.collapsible,
              favorites: favoriteSongs,
              onTap: widget.collapsible
                  ? () {
                      final next = !_expanded;
                      setState(() => _expanded = next);
                      widget.onExpandedChanged(next);
                    }
                  : null,
              onFavorite: () => _toggleAlbumFavorite(songs),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: (!widget.collapsible || _expanded)
                  ? Column(
                      children: [
                        CupertinoDivider(
                          height: 1,
                          thickness: 0.6,
                          indent: 14,
                          endIndent: 14,
                          color: AppColors.hairline(context),
                        ),
                        for (var index = 0; index < songs.length; index++)
                          _ArtistSongRow(
                            song: songs[index],
                            index: index,
                            isFavorite: isFavoriteMusic(
                              songs[index],
                              favoriteSongs,
                            ),
                            onTap: () => _playTrack(context, songs, index),
                          ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleAlbumFavorite(List<MusicItem> songs) async {
    final favorites =
        ref.read(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];
    final playable = songs.where((song) => song.isPlayable).toList();
    if (playable.isEmpty) return;
    final allFavorited = playable.every(
      (song) => isFavoriteMusic(song, favorites),
    );
    final toggle = ref.read(toggleFavoriteProvider);
    for (final song in playable) {
      if (isFavoriteMusic(song, favorites) == allFavorited) {
        await toggle(song);
      }
    }
    ref.invalidate(favoriteSongsProvider);
  }
}

String? _firstArtwork(List<MusicItem> songs) {
  for (final song in songs) {
    final artwork = song.artwork;
    if (artwork != null && artwork.isNotEmpty) return artwork;
  }
  return null;
}

class _AlbumHeader extends StatelessWidget {
  const _AlbumHeader({
    required this.group,
    required this.coverUrl,
    required this.songCount,
    required this.loading,
    required this.expanded,
    this.collapsible = true,
    required this.favorites,
    required this.onTap,
    required this.onFavorite,
  });

  final ArtistAlbumGroup group;
  final String? coverUrl;
  final int songCount;
  final bool loading;
  final bool expanded;
  final bool collapsible;
  final List<MusicItem> favorites;
  final VoidCallback? onTap;
  final VoidCallback onFavorite;

  @override
  Widget build(BuildContext context) {
    final albumSongs = group.songs.where((song) => song.isPlayable).toList();
    final albumFavorited =
        albumSongs.isNotEmpty &&
        albumSongs.every((song) => isFavoriteMusic(song, favorites));
    final time = group.time;
    final releaseDate = time == null
        ? null
        : '${time.year}-${time.month.toString().padLeft(2, '0')}';
    final name = group.name.trim().isEmpty
        ? S.of(context).unknownAlbum
        : group.name;
    final cover = coverUrl;
    final subtitle = [
      if (releaseDate != null) releaseDate,
      S.of(context).songCount(songCount),
    ].join(' · ');
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 11, 10, 11),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: cover == null || cover.isEmpty
                  ? const ArtworkPlaceholder(extent: 56)
                  : ArtworkImage(
                      cover,
                      width: 56,
                      height: 56,
                      cacheWidth: 168,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          const ArtworkPlaceholder(extent: 56),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.cardTitle(
                      AppColors.onScaffold(context),
                    ).copyWith(fontSize: 15.5, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.caption(
                            AppColors.secondaryText(context),
                          ).copyWith(fontFeatures: AppText.tabular),
                        ),
                      ),
                      if (loading) ...[
                        const SizedBox(width: 6),
                        SizedBox(
                          width: 11,
                          height: 11,
                          child: AppLoadingIndicator(
                            strokeWidth: 1.6,
                            color: AppColors.mutedText(context),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            FxIconButton(
              tooltip: albumFavorited
                  ? S.of(context).unfavorite
                  : S.of(context).favorite,
              onPressed: albumSongs.isEmpty ? null : onFavorite,
              icon: KoyzeIcon(
                albumFavorited
                    ? CupertinoIcons.heart_fill
                    : CupertinoIcons.heart,
                size: 22,
                color: albumFavorited
                    ? AppColors.error
                    : AppColors.secondaryText(context),
              ),
            ),
            if (collapsible)
              AnimatedRotation(
                turns: expanded ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: KoyzeIcon(
                  CupertinoIcons.chevron_down,
                  size: 20,
                  color: AppColors.secondaryText(context),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ArtistMasterAlbumTile extends StatelessWidget {
  const _ArtistMasterAlbumTile({
    required this.group,
    required this.selected,
    required this.onTap,
  });

  final ArtistAlbumGroup group;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final time = group.time;
    final releaseDate = time == null
        ? null
        : '${time.year}-${time.month.toString().padLeft(2, '0')}';
    final name = group.name.trim().isEmpty
        ? S.of(context).unknownAlbum
        : group.name;
    final cover = _firstArtwork(group.songs);
    final subtitle = [
      if (releaseDate != null) releaseDate,
      S.of(context).songCount(group.songs.length),
    ].join(' · ');
    return Pressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.fromLTRB(10, 9, 12, 9),
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: isDark ? 0.16 : 0.10)
              : AppColors.card(context).withValues(alpha: isDark ? 0.72 : 0.88),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? accent.withValues(alpha: isDark ? 0.50 : 0.42)
                : AppColors.hairline(context),
            width: selected ? 1.1 : 0.6,
          ),
        ),
        child: Row(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: 3,
              height: selected ? 26 : 0,
              margin: EdgeInsets.only(right: selected ? 8 : 0),
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: cover == null || cover.isEmpty
                  ? const ArtworkPlaceholder(extent: 46)
                  : ArtworkImage(
                      cover,
                      width: 46,
                      height: 46,
                      cacheWidth: 138,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) =>
                          const ArtworkPlaceholder(extent: 46),
                    ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.onScaffold(context),
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.caption(
                      selected
                          ? AppColors.accentTextOf(context)
                          : AppColors.mutedText(context),
                    ).copyWith(fontFeatures: AppText.tabular),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArtistSongRow extends StatelessWidget {
  const _ArtistSongRow({
    required this.song,
    required this.index,
    required this.isFavorite,
    required this.onTap,
  });

  final MusicItem song;
  final int index;
  final bool isFavorite;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return KoyzeSongTile(
      song: song,
      index: index,
      style: KoyzeSongTileStyle.embedded,
      showDuration: true,
      onTap: onTap,
      trailing: FavoriteButton(song: song, isFavorite: isFavorite),
    );
  }
}

/// 桌面端歌手页左侧头像卡片（带播放全部主按钮）。
class _DesktopArtistProfileCard extends StatelessWidget {
  const _DesktopArtistProfileCard({
    required this.artistName,
    required this.avatarUrl,
    required this.albumCount,
    required this.songCount,
    required this.onPlayAll,
  });

  final String artistName;
  final String? avatarUrl;
  final int albumCount;
  final int songCount;
  final VoidCallback onPlayAll;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final initial = artistName.trim().isNotEmpty
        ? artistName.trim().substring(0, 1)
        : '♪';

    final fallbackBadge = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            accent.withValues(alpha: 0.72),
            accent.withValues(alpha: 0.25),
          ],
        ),
      ),
      child: Center(
        child: Text(
          initial,
          style: const TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: CupertinoColors.white,
          ),
        ),
      ),
    );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card(context).withValues(alpha: isDark ? 0.78 : 0.94),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.hairline(context).withValues(alpha: 0.75),
          width: 0.7,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 56,
                height: 56,
                foregroundDecoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppColors.hairline(context),
                    width: 0.8,
                  ),
                ),
                child: ClipOval(
                  child: avatarUrl != null
                      ? ArtworkImage(
                          avatarUrl!,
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
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      artistName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        color: AppColors.onScaffold(context),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$albumCount 张专辑 · $songCount 首歌曲',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontFeatures: AppText.tabular,
                        color: AppColors.secondaryText(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TvFocusable(
            onTap: onPlayAll,
            borderRadius: BorderRadius.circular(11),
            builder: (context, focused, hovered) {
              return Container(
                height: 36,
                decoration: BoxDecoration(
                  color: (focused || hovered)
                      ? accent.withValues(alpha: 0.90)
                      : accent,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    KoyzeIcon(
                      CupertinoIcons.play_fill,
                      size: 13.5,
                      color: CupertinoColors.white,
                    ),
                    SizedBox(width: 6),
                    Text(
                      '播放全部',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: CupertinoColors.white,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// 桌面端左栏顶部的「全部歌曲」入口行。
class _DesktopAllSongsTile extends StatelessWidget {
  const _DesktopAllSongsTile({
    required this.songCount,
    required this.selected,
    required this.onTap,
  });

  final int songCount;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      builder: (context, focused, hovered) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: isDark ? 0.18 : 0.11)
                : ((focused || hovered)
                      ? AppColors.fill(context)
                      : AppColors.card(context).withValues(
                          alpha: isDark ? 0.68 : 0.86,
                        )),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? accent.withValues(alpha: isDark ? 0.50 : 0.42)
                  : AppColors.hairline(context),
              width: selected ? 1.0 : 0.6,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: selected ? 0.22 : 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                alignment: Alignment.center,
                child: KoyzeIcon(
                  CupertinoIcons.music_note_2,
                  size: 15,
                  color: accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '全部歌曲',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: AppColors.onScaffold(context),
                  ),
                ),
              ),
              Text(
                '$songCount',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  fontFeatures: AppText.tabular,
                  color: selected
                      ? AppColors.accentTextOf(context)
                      : AppColors.mutedText(context),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 桌面端歌手页右侧单张专辑视图：精致专辑头 + 统一 [DesktopSongTable] 曲目表。
class _DesktopArtistAlbumPane extends ConsumerStatefulWidget {
  const _DesktopArtistAlbumPane({
    super.key,
    required this.group,
    required this.artistName,
    required this.platformId,
    required this.topInset,
    required this.bottomInset,
    required this.horizontalPad,
    required this.sort,
    required this.onSortChanged,
    required this.onPlay,
  });

  final ArtistAlbumGroup group;
  final String artistName;
  final String platformId;
  final double topInset;
  final double bottomInset;
  final double horizontalPad;
  final DesktopSongSort? sort;
  final ValueChanged<DesktopSongSort?> onSortChanged;
  final void Function(List<MusicItem> songs, int index) onPlay;

  @override
  ConsumerState<_DesktopArtistAlbumPane> createState() =>
      _DesktopArtistAlbumPaneState();
}

class _DesktopArtistAlbumPaneState
    extends ConsumerState<_DesktopArtistAlbumPane> {
  String get _albumId {
    for (final song in widget.group.songs) {
      final id = albumIdOf(song);
      if (id.isNotEmpty) return id;
    }
    return '';
  }

  Future<void> _playTrack(
    BuildContext context,
    List<MusicItem> songs,
    int index,
  ) async {
    final song = songs[index];
    if (song.isPlayable) {
      widget.onPlay(songs, index);
      return;
    }
    final service = ref.read(musicSourceServiceProvider);
    final match = await resolveAlbumTrack(
      service,
      track: song,
      artistName: widget.artistName,
      platformId: widget.platformId,
    );
    if (!context.mounted || match == null) return;
    widget.onPlay([match], 0);
  }

  Future<void> _toggleAlbumFavorite(List<MusicItem> songs) async {
    final favorites =
        ref.read(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];
    final playable = songs.where((song) => song.isPlayable).toList();
    if (playable.isEmpty) return;
    final allFavorited = playable.every(
      (song) => isFavoriteMusic(song, favorites),
    );
    final toggle = ref.read(toggleFavoriteProvider);
    for (final song in playable) {
      if (isFavoriteMusic(song, favorites) == allFavorited) {
        await toggle(song);
      }
    }
    ref.invalidate(favoriteSongsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(
      artistAlbumTracksProvider((
        albumId: _albumId,
        platform: widget.platformId,
        album: widget.group.name,
        artist: widget.artistName,
      )),
    );
    final full = async.valueOrNull;
    final sourceSongs = (full != null && full.isNotEmpty)
        ? full
        : widget.group.songs;
    final filteredSongs = sourceSongs
        .where(
          (song) =>
              song.source == 'musicbrainz' ||
              songsForArtist([song], widget.artistName).isNotEmpty,
        )
        .toList(growable: false);
    final platformNames = ref.watch(platformDisplayNamesProvider);
    final sortedSongs = applyDesktopSongSort(
      filteredSongs,
      widget.sort,
      platformNames: platformNames,
    );
    final favoriteSongs =
        ref.watch(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];
    final playable = filteredSongs.where((s) => s.isPlayable).toList();
    final albumFavorited =
        playable.isNotEmpty &&
        playable.every((s) => isFavoriteMusic(s, favoriteSongs));
    final cover =
        _firstArtwork(filteredSongs) ?? _firstArtwork(widget.group.songs);
    final time = widget.group.time;
    final releaseDate = time == null
        ? null
        : '${time.year}-${time.month.toString().padLeft(2, '0')}';
    final albumName = widget.group.name.trim().isEmpty
        ? S.of(context).unknownAlbum
        : widget.group.name;
    final subtitle = [
      if (releaseDate != null) releaseDate,
      S.of(context).songCount(filteredSongs.length),
    ].join(' · ');
    final accent = AppColors.accentOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            widget.horizontalPad,
            widget.topInset + 14,
            widget.horizontalPad,
            10,
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: cover == null || cover.isEmpty
                    ? const ArtworkPlaceholder(extent: 64)
                    : ArtworkImage(
                        cover,
                        width: 64,
                        height: 64,
                        cacheWidth: 192,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const ArtworkPlaceholder(extent: 64),
                      ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      albumName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.3,
                        color: AppColors.onScaffold(context),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        Text(
                          subtitle,
                          style: TextStyle(
                            fontSize: 13,
                            fontFeatures: AppText.tabular,
                            color: AppColors.secondaryText(context),
                          ),
                        ),
                        if (async.isLoading) ...[
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 12,
                            height: 12,
                            child: AppLoadingIndicator(
                              strokeWidth: 1.6,
                              color: AppColors.mutedText(context),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              TvFocusable(
                onTap: sortedSongs.isEmpty
                    ? null
                    : () => _playTrack(context, sortedSongs, 0),
                borderRadius: BorderRadius.circular(999),
                builder: (context, focused, hovered) => Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: (focused || hovered)
                        ? accent.withValues(alpha: 0.90)
                        : accent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      KoyzeIcon(
                        CupertinoIcons.play_fill,
                        size: 13,
                        color: CupertinoColors.white,
                      ),
                      SizedBox(width: 5),
                      Text(
                        '播放专辑',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: CupertinoColors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              TvFocusable(
                onTap: playable.isEmpty
                    ? null
                    : () => _toggleAlbumFavorite(filteredSongs),
                borderRadius: BorderRadius.circular(999),
                builder: (context, focused, hovered) => Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: (focused || hovered)
                        ? AppColors.fill(context)
                        : AppColors.card(context),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: AppColors.hairline(context),
                      width: 0.7,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      KoyzeIcon(
                        albumFavorited
                            ? CupertinoIcons.heart_fill
                            : CupertinoIcons.heart,
                        size: 14.5,
                        color: albumFavorited
                            ? AppColors.error
                            : AppColors.secondaryText(context),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        albumFavorited ? '已收藏' : '收藏专辑',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.onScaffold(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: DesktopSongTable(
            songs: sortedSongs,
            topInset: 0,
            bottomPadding: 24 + widget.bottomInset,
            favoriteSongs: favoriteSongs,
            sort: widget.sort,
            onSortChanged: widget.onSortChanged,
            onTapSong: (index) => _playTrack(context, sortedSongs, index),
            onPlayFromContextMenu: (index) =>
                _playTrack(context, sortedSongs, index),
          ),
        ),
      ],
    );
  }
}
