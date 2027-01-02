import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/download/presentation/download_provider.dart';
import '../../features/player/domain/music_item.dart';
import '../../features/player/presentation/player_provider.dart';
import '../../features/playlist/presentation/playlist_picker.dart';
import '../../features/playlist/presentation/playlist_provider.dart';
import '../../features/song_info/presentation/song_info_sheet.dart';
import '../theme/app_colors.dart';
import 'app_notification.dart';
import 'koyze_icon.dart';
import 'koyze_menu.dart';
import 'root_shell_layout.dart';

enum _DesktopSongAction {
  play,
  playNext,
  toggleFavorite,
  addToPlaylist,
  download,
  info,
  artist,
  album,
  remove,
}

/// 桌面端歌曲右键上下文菜单（复用 Koyze 原生玻璃锚点菜单）。
Future<void> showDesktopSongContextMenu({
  required BuildContext context,
  required WidgetRef ref,
  required Offset globalPosition,
  required MusicItem song,
  VoidCallback? onPlay,
  VoidCallback? onArtist,
  VoidCallback? onAlbum,
  VoidCallback? onRemove,
  String removeLabel = '从歌单移除',
}) async {
  final tv = DesktopShellScope.isTvOf(context);
  final favorites =
      ref.read(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];
  final isFavorite = isFavoriteMusic(song, favorites);
  final anchor = Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1);

  final selected = await showKoyzeMenu<_DesktopSongAction>(
    context: context,
    anchor: anchor,
    anchorRadius: 12,
    items: [
      PopupMenuItem<_DesktopSongAction>(
        value: _DesktopSongAction.play,
        height: 40,
        child: _menuRow(context, CupertinoIcons.play_fill, '立即播放'),
      ),
      PopupMenuItem<_DesktopSongAction>(
        value: _DesktopSongAction.playNext,
        height: 40,
        child: _menuRow(context, CupertinoIcons.text_insert, '下一首播放'),
      ),
      PopupMenuItem<_DesktopSongAction>(
        value: _DesktopSongAction.toggleFavorite,
        height: 40,
        child: _menuRow(
          context,
          isFavorite ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
          isFavorite ? '取消收藏' : '收藏到「库」',
          iconColor: isFavorite ? CupertinoColors.systemPink : null,
        ),
      ),
      PopupMenuItem<_DesktopSongAction>(
        value: _DesktopSongAction.addToPlaylist,
        height: 40,
        child: _menuRow(context, CupertinoIcons.text_badge_plus, '添加到歌单…'),
      ),
      if (tv && onArtist != null && song.singer.trim().isNotEmpty)
        PopupMenuItem<_DesktopSongAction>(
          value: _DesktopSongAction.artist,
          height: 40,
          child: _menuRow(context, CupertinoIcons.person, '查看歌手'),
        ),
      if (tv && onAlbum != null)
        PopupMenuItem<_DesktopSongAction>(
          value: _DesktopSongAction.album,
          height: 40,
          child: _menuRow(context, CupertinoIcons.music_albums, '查看专辑'),
        ),
      const PopupMenuDivider(),
      if (!kIsWeb)
        PopupMenuItem<_DesktopSongAction>(
          value: _DesktopSongAction.download,
          height: 40,
          child: _menuRow(context, CupertinoIcons.arrow_down_circle, '下载到本地'),
        ),
      PopupMenuItem<_DesktopSongAction>(
        value: _DesktopSongAction.info,
        height: 40,
        child: _menuRow(context, CupertinoIcons.info_circle, '查看歌曲信息'),
      ),
      if (tv && onRemove != null)
        PopupMenuItem<_DesktopSongAction>(
          value: _DesktopSongAction.remove,
          height: 40,
          child: _menuRow(context, CupertinoIcons.minus_circle, removeLabel),
        ),
    ],
  );

  if (selected == null || !context.mounted) return;
  switch (selected) {
    case _DesktopSongAction.play:
      if (onPlay != null) {
        onPlay();
      } else {
        unawaited(
          ref.read(playerServiceProvider).playPlaylist([song], index: 0),
        );
      }
    case _DesktopSongAction.playNext:
      unawaited(ref.read(playerServiceProvider).playNext(song));
      showAppNotification('已将《${song.name}》设为下一首播放');
    case _DesktopSongAction.toggleFavorite:
      await ref.read(toggleFavoriteProvider)(song);
      showAppNotification(
        isFavorite ? '已取消收藏《${song.name}》' : '已收藏《${song.name}》到「库」',
      );
    case _DesktopSongAction.addToPlaylist:
      if (context.mounted) {
        await showPlaylistPicker(context: context, ref: ref, song: song);
      }
    case _DesktopSongAction.download:
      unawaited(ref.read(downloadSongProvider)(song));
      showAppNotification('已加入下载：《${song.name}》');
    case _DesktopSongAction.artist:
      onArtist?.call();
    case _DesktopSongAction.album:
      onAlbum?.call();
    case _DesktopSongAction.remove:
      onRemove?.call();
    case _DesktopSongAction.info:
      if (context.mounted) {
        await showSongInfoSheet(context, song);
      }
  }
}

Widget _menuRow(
  BuildContext context,
  IconData icon,
  String label, {
  Color? iconColor,
}) {
  final tv = DesktopShellScope.isTvOf(context);
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      KoyzeIcon(
        icon,
        size: tv ? 19 : 16,
        color: iconColor ?? AppColors.secondaryText(context),
      ),
      const SizedBox(width: 10),
      Flexible(
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: tv ? 16 : 13.5,
            fontWeight: FontWeight.w500,
            color: AppColors.onScaffold(context),
          ),
        ),
      ),
    ],
  );
}
