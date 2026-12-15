import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/app_notification.dart';
import '../../../l10n/app_strings.dart';
import '../../player/presentation/player_provider.dart';
import '../domain/playlist.dart';
import 'playlist_provider.dart';

/// 分页队列的生命周期长于打开它的弹窗，翻页时不再访问 WidgetRef。
Future<void> playSavedPlaylist(
  WidgetRef ref,
  Playlist playlist, {
  int startIndex = 0,
}) async {
  if (playlist.songCount <= 0) return;
  final s = S.of(ref.context);
  try {
    final service = ref.read(playlistServiceProvider);
    final player = ref.read(playerServiceProvider);
    await player.playPagedPlaylist(
      songCount: playlist.songCount,
      startIndex: startIndex,
      playlistId: playlist.id,
      manual: true,
      loadPage: (offset, limit) async {
        final page = await service.getSongsPage(
          playlist.id,
          offset: offset,
          limit: limit,
        );
        return page.songs;
      },
    );
  } catch (error) {
    showAppNotification(
      '${s.loadSongsFailed}: $error',
      type: AppNotificationType.error,
    );
  }
}
