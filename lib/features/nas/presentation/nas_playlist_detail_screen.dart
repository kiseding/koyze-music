import 'package:flutter/cupertino.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/adaptive_song_list.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/desktop_song_table.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/empty_widget.dart';
import '../../../core/widgets/favorite_button.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/koyze_song_tile.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../leaderboard/presentation/leaderboard_provider.dart'
    show platformDisplayNamesProvider;
import '../../player/domain/music_item.dart';
import '../../player/presentation/player_provider.dart';
import '../../playlist/presentation/playlist_provider.dart';
import '../domain/nas_kind.dart';
import 'nas_provider.dart';

class NasPlaylistDetailScreen extends ConsumerStatefulWidget {
  const NasPlaylistDetailScreen({
    super.key,
    required this.kind,
    required this.playlistId,
    this.playlistName,
  });

  final NasKind kind;
  final String playlistId;
  final String? playlistName;

  @override
  ConsumerState<NasPlaylistDetailScreen> createState() =>
      _NasPlaylistDetailScreenState();
}

class _NasPlaylistDetailScreenState
    extends ConsumerState<NasPlaylistDetailScreen> {
  DesktopSongSort? _desktopSort;

  @override
  Widget build(BuildContext context) {
    final kind = widget.kind;
    final playlistId = widget.playlistId;
    final playlistName = widget.playlistName;
    final key = NasPlaylistSongsKey(kind, playlistId);
    final songsAsync = ref.watch(nasPlaylistSongsProvider(key));
    final favoriteSongs =
        ref.watch(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];
    final title = playlistName?.trim().isNotEmpty == true
        ? playlistName!
        : S.of(context).nasPlaylistTitle(kind.title);

    if (DesktopShellScope.isDesktopOf(context)) {
      final s = S.of(context);
      return songsAsync.when(
        loading: () => DesktopSubpageScaffold(
          title: title,
          maxWidth: 1320,
          body: const KoyzeSongListSkeleton(showIndex: true),
        ),
        error: (error, _) => DesktopSubpageScaffold(
          title: title,
          maxWidth: 1320,
          fixedBody: EmptyWidget(
            icon: CupertinoIcons.exclamationmark_circle,
            iconColor: AppColors.error,
            message: s.loadFailed,
            subtitle: '$error',
            actionText: s.retry,
            onAction: () => ref.invalidate(nasPlaylistSongsProvider(key)),
          ),
        ),
        data: (songs) {
          if (songs.isEmpty) {
            return DesktopSubpageScaffold(
              title: title,
              maxWidth: 1320,
              fixedBody: EmptyWidget(
                icon: CupertinoIcons.list_bullet,
                message: s.playlistEmptyNas,
              ),
            );
          }
          final platformNames = ref.watch(platformDisplayNamesProvider);
          final sortedSongs = applyDesktopSongSort(
            songs,
            _desktopSort,
            platformNames: platformNames,
          );
          return DesktopSubpageScaffold(
            title: title,
            maxWidth: 1320,
            badge: DesktopStatusPill(
              label: s.en ? '${songs.length} tracks' : '${songs.length} 首',
              color: AppColors.accentOf(context),
            ),
            actions: [
              DesktopActionButton(
                icon: CupertinoIcons.play_fill,
                label: s.playAll,
                primary: true,
                onTap: () => _play(context, ref, sortedSongs, 0),
              ),
              DesktopActionButton(
                icon: CupertinoIcons.refresh,
                label: s.refresh,
                onTap: () => ref.invalidate(nasPlaylistSongsProvider(key)),
              ),
            ],
            fixedBody: DesktopSongTable(
              songs: sortedSongs,
              topInset: 0,
              bottomPadding: 12,
              favoriteSongs: favoriteSongs,
              sort: _desktopSort,
              onSortChanged: (next) => setState(() => _desktopSort = next),
              onTapSong: (index) => _play(context, ref, sortedSongs, index),
            ),
          );
        },
      );
    }

    final toolbarHeight = songListToolbarHeight(context);
    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(
        toolbarHeight: toolbarHeight,
        title: title,
        showDesktopDivider: false,
      ),
      child: songsAsync.when(
        loading: () => ShellContentFrame(
          child: SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            padding: koyzeAppBarContentPadding(
              context,
              toolbarHeight: toolbarHeight,
              extra: 8,
              bottom: 24,
            ),
            child: const KoyzeSongListSkeleton(showIndex: true),
          ),
        ),
        error: (error, _) => KoyzeAppBarBody(
          child: EmptyWidget(
            icon: CupertinoIcons.exclamationmark_circle,
            iconColor: AppColors.error,
            message: S.of(context).loadFailed,
            subtitle: '$error',
            actionText: S.of(context).retry,
            onAction: () => ref.invalidate(nasPlaylistSongsProvider(key)),
          ),
        ),
        data: (songs) {
          if (songs.isEmpty) {
            return KoyzeAppBarBody(
              child: EmptyWidget(
                icon: CupertinoIcons.list_bullet,
                message: S.of(context).playlistEmptyNas,
              ),
            );
          }
          if (DesktopShellScope.isDesktopOf(context)) {
            return DesktopSongTable(
              songs: songs,
              topInset: koyzeAppBarExtent(context, toolbarHeight: toolbarHeight),
              favoriteSongs: favoriteSongs,
              onTapSong: (index) => _play(context, ref, songs, index),
            );
          }
          return ShellContentFrame(
            child: AdaptiveSongList.builder(
              padding: koyzeAppBarContentPadding(
                context,
                extra: 8,
                horizontal: AppSpace.pageHorizontal,
                bottom: 32 + MediaQuery.paddingOf(context).bottom,
              ),
              landscapeItemExtent: AppSong.rowExtent + 2,
              itemCount: songs.length,
              itemBuilder: (context, index) {
                final song = songs[index];
                return KoyzeSongTile(
                  song: song,
                  index: index,
                  showAlbum: true,
                  showDuration: true,
                  margin: const EdgeInsets.only(bottom: 8),
                  onTap: () => _play(context, ref, songs, index),
                  trailing: FavoriteButton(
                    song: song,
                    isFavorite: isFavoriteMusic(song, favoriteSongs),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }

  Future<void> _play(
    BuildContext context,
    WidgetRef ref,
    List<MusicItem> songs,
    int index,
  ) async {
    try {
      await ref
          .read(playerServiceProvider)
          .playPlaylist(songs, index: index, manualPlayName: songs[index].name);
    } catch (error) {
      if (!context.mounted) return;
      showAppNotification(
        '${S.of(context).playFailed}: $error',
        type: AppNotificationType.error,
      );
    }
  }
}
