import 'package:flutter/cupertino.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/adaptive_song_list.dart';
import '../../../core/widgets/desktop_song_table.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/empty_widget.dart';
import '../../../core/widgets/favorite_button.dart';
import '../../../core/widgets/koyze_song_tile.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../leaderboard/presentation/leaderboard_provider.dart'
    show platformDisplayNamesProvider;
import '../../player/domain/music_item.dart';
import '../../player/presentation/player_provider.dart';
import '../../playlist/presentation/playlist_provider.dart';
import '../../search/presentation/search_provider.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/loading_widget.dart';

class SongListDetailScreen extends ConsumerStatefulWidget {
  final MusicItem songList;
  const SongListDetailScreen({super.key, required this.songList});

  @override
  ConsumerState<SongListDetailScreen> createState() =>
      _SongListDetailScreenState();
}

class _SongListDetailScreenState extends ConsumerState<SongListDetailScreen> {
  final List<MusicItem> _songs = [];
  bool _isLoading = true;
  String? _error;
  DesktopSongSort? _desktopSort;

  @override
  void initState() {
    super.initState();
    _loadDetail();
  }

  Future<void> _loadDetail() async {
    setState(() {
      _isLoading = true;
      _error = null;
      _songs.clear();
    });
    try {
      final musicSourceService = ref.read(musicSourceServiceProvider);
      final platform = widget.songList.platform.isNotEmpty
          ? widget.songList.platform
          : widget.songList.source;
      final songs = await musicSourceService.getSongListDetail(
        platform,
        widget.songList.id,
      );
      if (mounted) {
        setState(() {
          _songs.addAll(songs);
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final favoriteSongs =
        ref.watch(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];
    if (DesktopShellScope.isDesktopOf(context)) {
      final s = S.of(context);
      final platformNames = ref.watch(platformDisplayNamesProvider);
      final sortedSongs = applyDesktopSongSort(
        _songs,
        _desktopSort,
        platformNames: platformNames,
      );
      return DesktopSubpageScaffold(
        title: widget.songList.name,
        subtitle: widget.songList.singer.trim().isEmpty
            ? null
            : widget.songList.singer.trim(),
        maxWidth: 1320,
        badge: (!_isLoading && _error == null && _songs.isNotEmpty)
            ? DesktopStatusPill(
                label: s.en ? '${_songs.length} tracks' : '${_songs.length} 首',
                color: AppColors.accentOf(context),
              )
            : null,
        actions: [
          if (!_isLoading && _error == null && sortedSongs.isNotEmpty)
            DesktopActionButton(
              icon: CupertinoIcons.play_fill,
              label: s.playAll,
              primary: true,
              onTap: () => ref
                  .read(playerServiceProvider)
                  .setQueue(
                    sortedSongs,
                    startIndex: 0,
                    manualPlayName: sortedSongs.first.name,
                  ),
            ),
          DesktopActionButton(
            icon: CupertinoIcons.refresh,
            label: s.refresh,
            loading: _isLoading,
            onTap: _isLoading ? null : _loadDetail,
          ),
        ],
        body: _isLoading
            ? const KoyzeSongListSkeleton(showIndex: true)
            : null,
        fixedBody: _isLoading
            ? null
            : _error != null
            ? EmptyWidget(
                icon: CupertinoIcons.exclamationmark_circle,
                iconColor: AppColors.error,
                message: s.loadFailed,
                subtitle: _error,
                actionText: s.retry,
                onAction: _loadDetail,
              )
            : _songs.isEmpty
            ? EmptyWidget(
                icon: CupertinoIcons.list_bullet,
                message: s.playlistEmpty,
              )
            : DesktopSongTable(
                songs: sortedSongs,
                topInset: 0,
                bottomPadding: 12,
                favoriteSongs: favoriteSongs,
                sort: _desktopSort,
                onSortChanged: (next) => setState(() => _desktopSort = next),
                onTapSong: (index) {
                  ref
                      .read(playerServiceProvider)
                      .setQueue(
                        sortedSongs,
                        startIndex: index,
                        manualPlayName: sortedSongs[index].name,
                      );
                },
              ),
      );
    }
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final toolbarHeight = songListToolbarHeight(context);
    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(
        toolbarHeight: toolbarHeight,
        title: widget.songList.name,
        showDesktopDivider: false,
      ),
      child: DesktopShellScope.isDesktopOf(context) &&
              !_isLoading &&
              _error == null &&
              _songs.isNotEmpty
          ? DesktopSongTable(
              songs: _songs,
              topInset: koyzeAppBarExtent(context, toolbarHeight: toolbarHeight),
              favoriteSongs: favoriteSongs,
              onTapSong: (index) {
                ref
                    .read(playerServiceProvider)
                    .setQueue(
                      _songs,
                      startIndex: index,
                      manualPlayName: _songs[index].name,
                    );
              },
            )
          : ShellContentFrame(
          maxWidth: 1180,
          child: _isLoading
              ? SingleChildScrollView(
                  physics: const NeverScrollableScrollPhysics(),
                  padding: koyzeAppBarContentPadding(
                    context,
                    toolbarHeight: toolbarHeight,
                    extra: 12,
                    bottom: 16 + bottomInset,
                  ),
                  child: const KoyzeSongListSkeleton(showIndex: true),
                )
              : _error != null
              ? EmptyWidget(
                  icon: CupertinoIcons.exclamationmark_circle,
                  iconColor: AppColors.error,
                  message: S.of(context).loadFailed,
                  subtitle: _error,
                  actionText: S.of(context).retry,
                  onAction: _loadDetail,
                )
              : _songs.isEmpty
              ? EmptyWidget(
                  icon: CupertinoIcons.list_bullet,
                  message: S.of(context).playlistEmpty,
                )
              : _buildSongList(
                  context,
                  favoriteSongs,
                  padding: koyzeAppBarContentPadding(
                    context,
                    extra: 12,
                    bottom: 16 + bottomInset,
                  ),
                ),
        ),
    );
  }

  Widget _buildSongList(
    BuildContext context,
    List<MusicItem> favoriteSongs, {
    required EdgeInsets padding,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final multiCol =
            AdaptiveSongList.columnCountFor(constraints.maxWidth) > 1;
        return AdaptiveSongList.builder(
          padding: padding,
          landscapeItemExtent: AppSong.rowExtent + 2,
          crossAxisSpacing: 12,
          mainAxisSpacing: 8,
          maxColumns: 2,
          itemCount: _songs.length,
          itemBuilder: (context, index) {
            final song = _songs[index];
            return KoyzeSongTile(
              song: song,
              index: index,
              showAlbum: true,
              margin: multiCol
                  ? EdgeInsets.zero
                  : const EdgeInsets.only(bottom: 8),
              onTap: () {
                final playerService = ref.read(playerServiceProvider);
                playerService.setQueue(
                  _songs,
                  startIndex: index,
                  manualPlayName: song.name,
                );
              },
              trailing: FavoriteButton(
                song: song,
                isFavorite: isFavoriteMusic(song, favoriteSongs),
              ),
            );
          },
        );
      },
    );
  }
}
