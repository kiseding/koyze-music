import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_song_table.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/empty_widget.dart';
import '../../../core/widgets/favorite_button.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/koyze_song_tile.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../l10n/app_strings.dart';
import '../../leaderboard/presentation/leaderboard_provider.dart'
    show platformDisplayNamesProvider;
import '../../player/domain/music_item.dart';
import '../../player/presentation/player_provider.dart';
import '../../playlist/presentation/playlist_provider.dart';
import 'album_tracks_provider.dart';
import 'search_provider.dart';

/// 专辑详情页。
///
/// 曲目优先来自导入的平台专辑接口，取不到时显示同专辑的搜索结果。
class AlbumDetailScreen extends ConsumerStatefulWidget {
  const AlbumDetailScreen({
    super.key,
    required this.albumName,
    required this.artistName,
    required this.albumId,
    required this.platform,
    required this.source,
    this.year,
  });

  final String albumName;
  final String artistName;
  final String albumId;
  final String platform;
  final String source;
  final int? year;

  @override
  ConsumerState<AlbumDetailScreen> createState() => _AlbumDetailScreenState();
}

class _AlbumDetailScreenState extends ConsumerState<AlbumDetailScreen> {
  AlbumQuery get _query => (
    album: widget.albumName,
    artist: widget.artistName,
    albumId: widget.albumId,
    platform: widget.platform,
    source: widget.source,
    year: widget.year,
  );

  /// MusicBrainz 曲目正在回平台匹配音源的那一行（用曲目序号标记）。
  int? _matching;
  DesktopSongSort? _desktopSort;

  String get _platformId =>
      widget.source.isNotEmpty ? widget.source : widget.platform;

  @override
  Widget build(BuildContext context) {
    final tracks = ref.watch(albumTracksProvider(_query));
    final favoriteSongs =
        ref.watch(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final loadedList = tracks.valueOrNull;
    if (DesktopShellScope.isDesktopOf(context)) {
      final s = S.of(context);
      final title = widget.albumName.isEmpty
          ? s.unknownAlbum
          : widget.albumName;
      final subtitle = [
        if (widget.artistName.trim().isNotEmpty) widget.artistName.trim(),
        if (widget.year != null) '${widget.year}',
      ].join(' · ');
      return tracks.when(
        loading: () => DesktopSubpageScaffold(
          title: title,
          subtitle: subtitle.isEmpty ? null : subtitle,
          maxWidth: 1320,
          body: const KoyzeSongListSkeleton(showIndex: true),
        ),
        error: (error, _) => DesktopSubpageScaffold(
          title: title,
          subtitle: subtitle.isEmpty ? null : subtitle,
          maxWidth: 1320,
          fixedBody: EmptyWidget(
            icon: CupertinoIcons.exclamationmark_circle,
            iconColor: AppColors.error,
            message: s.loadFailed,
            subtitle: '$error',
            actionText: s.retry,
            onAction: () => ref.invalidate(albumTracksProvider(_query)),
          ),
        ),
        data: (list) {
          if (list.songs.isEmpty) {
            return DesktopSubpageScaffold(
              title: title,
              subtitle: subtitle.isEmpty ? null : subtitle,
              maxWidth: 1320,
              fixedBody: EmptyWidget(
                icon: CupertinoIcons.music_albums,
                message: s.albumTracksEmpty,
              ),
            );
          }
          final platformNames = ref.watch(platformDisplayNamesProvider);
          final sortedSongs = applyDesktopSongSort(
            list.songs,
            _desktopSort,
            platformNames: platformNames,
          );
          return DesktopSubpageScaffold(
            title: title,
            subtitle: subtitle.isEmpty ? null : subtitle,
            maxWidth: 1320,
            badge: DesktopStatusPill(
              label: s.en ? '${list.songs.length} tracks' : '${list.songs.length} 首',
              color: AppColors.accentOf(context),
            ),
            actions: [
              DesktopActionButton(
                icon: CupertinoIcons.play_fill,
                label: s.playAll,
                primary: true,
                onTap: () => _onTrackTap(
                  AlbumTrackList(
                    songs: sortedSongs,
                    origin: list.origin,
                    albumName: list.albumName,
                    artistName: list.artistName,
                    year: list.year,
                  ),
                  0,
                ),
              ),
            ],
            fixedBody: DesktopSongTable(
              songs: sortedSongs,
              topInset: 0,
              bottomPadding: 12,
              favoriteSongs: favoriteSongs,
              busyIndex: _matching,
              sort: _desktopSort,
              onSortChanged: (next) => setState(() => _desktopSort = next),
              onTapSong: (index) => _onTrackTap(
                AlbumTrackList(
                  songs: sortedSongs,
                  origin: list.origin,
                  albumName: list.albumName,
                  artistName: list.artistName,
                  year: list.year,
                ),
                index,
              ),
            ),
          );
        },
      );
    }
    final useDesktopTable =
        DesktopShellScope.isDesktopOf(context) &&
        loadedList != null &&
        loadedList.songs.isNotEmpty;
    final toolbarHeight = songListToolbarHeight(context);
    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(
        toolbarHeight: toolbarHeight,
        showDesktopDivider: !useDesktopTable,
        title: widget.albumName.isEmpty
            ? S.of(context).unknownAlbum
            : widget.albumName,
      ),
      child: useDesktopTable
          ? DesktopSongTable(
              songs: loadedList.songs,
              topInset: koyzeAppBarExtent(context, toolbarHeight: toolbarHeight),
              favoriteSongs: favoriteSongs,
              busyIndex: _matching,
              onTapSong: (index) => _onTrackTap(loadedList, index),
            )
          : ShellContentFrame(
        maxWidth: 1180,
        child: CustomScrollView(
          semanticChildCount: tracks.valueOrNull?.songs.length,
          slivers: [
            SliverToBoxAdapter(
              child: SizedBox(
                height: koyzeAppBarExtent(context, toolbarHeight: toolbarHeight),
              ),
            ),
            ...tracks.when<List<Widget>>(
              loading: () => const [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(0, 12, 0, 16),
                    child: KoyzeSongListSkeleton(showIndex: true),
                  ),
                ),
              ],
              error: (error, _) => [
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyWidget(
                    icon: CupertinoIcons.exclamationmark_circle,
                    iconColor: AppColors.error,
                    message: S.of(context).loadFailed,
                    subtitle: '$error',
                    actionText: S.of(context).retry,
                    onAction: () => ref.invalidate(albumTracksProvider(_query)),
                  ),
                ),
              ],
              data: (list) {
                if (list.songs.isEmpty) {
                  return [
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            S.of(context).albumTracksEmpty,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppColors.mutedText(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ];
                }
                return [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      AppSpace.pageHorizontal,
                      8,
                      AppSpace.pageHorizontal,
                      16 + bottomInset,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: _buildTrackCard(context, list, favoriteSongs),
                    ),
                  ),
                ];
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTrackCard(
    BuildContext context,
    AlbumTrackList list,
    List<MusicItem> favoriteSongs,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final twoCol = constraints.maxWidth >= 480 && list.songs.length >= 2;
        return GlassSurface(
          style: AppGlassStyle.regular,
          backdrop: false,
          solidBehind: true,
          borderRadius: BorderRadius.circular(AppSpace.cardRadius),
          border: Border.fromBorderSide(
            AppGlass.hairline(context, emphasized: false),
          ),
          child: twoCol
              ? Column(
                  children: [
                    for (
                      var row = 0;
                      row < list.songs.length;
                      row += 2
                    ) ...[
                      if (row > 0)
                        CupertinoDivider(
                          height: 1,
                          thickness: 0.5,
                          indent: 14,
                          endIndent: 14,
                          color: AppColors.hairline(context),
                        ),
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: _AlbumTrackRow(
                                song: list.songs[row],
                                index: row,
                                busy: _matching == row,
                                isFavorite: isFavoriteMusic(
                                  list.songs[row],
                                  favoriteSongs,
                                ),
                                onTap: () => _onTrackTap(list, row),
                              ),
                            ),
                            Container(
                              width: 0.5,
                              color: AppColors.hairline(context),
                            ),
                            Expanded(
                              child: row + 1 < list.songs.length
                                  ? _AlbumTrackRow(
                                      song: list.songs[row + 1],
                                      index: row + 1,
                                      busy: _matching == row + 1,
                                      isFavorite: isFavoriteMusic(
                                        list.songs[row + 1],
                                        favoriteSongs,
                                      ),
                                      onTap: () => _onTrackTap(list, row + 1),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                )
              : Column(
                  children: [
                    for (var index = 0; index < list.songs.length; index++) ...[
                      if (index > 0)
                        CupertinoDivider(
                          height: 1,
                          thickness: 0.5,
                          indent: 46,
                          endIndent: 14,
                          color: AppColors.hairline(context),
                        ),
                      _AlbumTrackRow(
                        song: list.songs[index],
                        index: index,
                        busy: _matching == index,
                        isFavorite: isFavoriteMusic(
                          list.songs[index],
                          favoriteSongs,
                        ),
                        onTap: () => _onTrackTap(list, index),
                      ),
                    ],
                  ],
                ),
        );
      },
    );
  }

  Future<void> _onTrackTap(AlbumTrackList list, int index) async {
    if (list.playable) {
      _playFrom(list.songs, index);
      return;
    }
    // 曲目来自搜索兜底时可能缺少播放所需字段，点击时回平台按歌名匹配一次。
    if (_matching != null) return;
    setState(() => _matching = index);
    final track = list.songs[index];
    try {
      final resolved = await resolveAlbumTrack(
        ref.read(musicSourceServiceProvider),
        track: track,
        artistName: list.artistName,
        platformId: _platformId,
      );
      if (!mounted) return;
      if (resolved == null) {
        showAppNotification(S.of(context).albumTracksEmpty);
        return;
      }
      await ref
          .read(playerServiceProvider)
          .setQueue([resolved], startIndex: 0, manualPlayName: resolved.name);
    } finally {
      if (mounted) setState(() => _matching = null);
    }
  }

  void _playFrom(List<MusicItem> songs, int index) {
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

class _AlbumTrackRow extends StatelessWidget {
  const _AlbumTrackRow({
    required this.song,
    required this.index,
    required this.busy,
    required this.isFavorite,
    required this.onTap,
  });

  final MusicItem song;
  final int index;
  final bool busy;
  final bool isFavorite;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accentText = AppColors.accentTextOf(context);
    final rawSinger = song.singer.trim();
    final subtitle = rawSinger == '未知歌手' ? '' : rawSinger;
    return KoyzeSongTile(
      song: song,
      index: index,
      showArtwork: false,
      style: KoyzeSongTileStyle.embedded,
      subtitle: subtitle,
      showDuration: true,
      onTap: busy ? null : onTap,
      leadingOverride: busy
          ? SizedBox(
              width: 30,
              height: 30,
              child: Center(
                child: SizedBox(
                  width: 15,
                  height: 15,
                  child: AppLoadingIndicator(strokeWidth: 2, color: accentText),
                ),
              ),
            )
          : null,
      trailing: FavoriteButton(song: song, isFavorite: isFavorite),
    );
  }
}
