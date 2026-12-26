import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/koyze_sheet.dart';
import '../../../l10n/app_strings.dart';
import '../../local_music/presentation/local_music_provider.dart';
import '../../player/domain/music_item.dart';
import '../../player/presentation/player_provider.dart';
import '../../stats/presentation/play_history_provider.dart';
import 'playlist_playback.dart';
import 'playlist_provider.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
Future<void> showSmartPlaylistsSheet(BuildContext context) async {
  final openRecent = await showKoyzeSheet<bool>(
    context: context,
    builder: (sheet) => SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          KoyzeSheetTitle(
            title: S.of(sheet).smartPlaylists,
            onClose: () => Navigator.pop(sheet),
          ),
          SmartPlaylistActions(
            onOpenRecent: () => Navigator.pop(sheet, true),
            onPlay: () => Navigator.pop(sheet),
          ),
        ],
      ),
    ),
  );
  if (openRecent == true && context.mounted) {
    await context.pushNamed(
      'playlistDetail',
      pathParameters: {'playlistId': 'recent'},
    );
  }
}

/// 首页弹窗和歌单页共用四项操作，只有弹窗需要在播放时关闭。
class SmartPlaylistActions extends ConsumerWidget {
  const SmartPlaylistActions({
    super.key,
    required this.onOpenRecent,
    this.onPlay,
  });

  final VoidCallback onOpenRecent;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    ref.watch(playlistRecentRevisionProvider);
    final recent = ref.watch(playlistServiceProvider).recent;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 最近播放包含在线歌曲，不依赖本地曲库的加载结果。
        KoyzeSheetAction(
          icon: CupertinoIcons.clock,
          tone: const Color(0xFF3E8BFF),
          label: s.recentPlays,
          subtitle: s.songCount(recent?.songCount ?? 0),
          onTap: onOpenRecent,
          trailing: FxIconButton(
            tooltip: s.playAll,
            icon: const KoyzeIcon(CupertinoIcons.play_circle_fill, size: 28),
            color: AppColors.accentOf(context),
            onPressed: recent == null || recent.songCount == 0
                ? null
                : () {
                    unawaited(playSavedPlaylist(ref, recent));
                    onPlay?.call();
                  },
          ),
        ),
        _LibraryRules(onPlay: onPlay),
      ],
    );
  }
}

final _librarySongsProvider = FutureProvider.autoDispose<List<MusicItem>>((
  ref,
) async {
  ref.watch(localMusicRevisionProvider);
  final library = await ref.watch(localMusicLibraryProvider.future);
  return library.songsByRecentlyAdded;
});

class _LibraryRules extends ConsumerWidget {
  const _LibraryRules({this.onPlay});

  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    ref.watch(playHistoryRevisionProvider);
    final library = ref.watch(_librarySongsProvider);
    return library.when(
      loading: () => const SizedBox(
        height: 192,
        child: Center(child: CupertinoActivityIndicator()),
      ),
      error: (_, _) => KoyzeSheetAction(
        icon: CupertinoIcons.refresh,
        label: s.loadFailed,
        subtitle: s.retry,
        onTap: () => ref.invalidate(localMusicLibraryProvider),
      ),
      data: (songs) {
        final counts = <String, int>{};
        for (final entry in ref.read(playHistoryStoreProvider).entries) {
          counts[entry.songId] = (counts[entry.songId] ?? 0) + 1;
        }
        final played = <MusicItem>[];
        final neverPlayed = <MusicItem>[];
        for (final song in songs) {
          (counts.containsKey(song.id) ? played : neverPlayed).add(song);
        }
        played.sort((a, b) => counts[b.id]!.compareTo(counts[a.id]!));

        Widget rule(
          IconData icon,
          Color tone,
          String title,
          String hint,
          List<MusicItem> list,
        ) {
          final enabled = list.isNotEmpty;
          return KoyzeSheetAction(
            icon: icon,
            tone: tone,
            label: title,
            subtitle: enabled
                ? '${s.smartSongCount(list.length)} · $hint'
                : s.smartEmpty,
            trailing: SizedBox.square(
              dimension: 48,
              child: KoyzeIcon(
                CupertinoIcons.play_circle_fill,
                size: 28,
                color: enabled
                    ? AppColors.accentOf(context)
                    : AppColors.mutedText(context).withValues(alpha: 0.45),
              ),
            ),
            onTap: !enabled
                ? null
                : () async {
                    unawaited(HapticFeedback.selectionClick());
                    final player = ref.read(playerServiceProvider);
                    onPlay?.call();
                    try {
                      await player.setQueue(
                        list,
                        manualPlayName: list.first.name,
                      );
                    } catch (error) {
                      showAppNotification(
                        '${s.loadSongsFailed}: $error',
                        type: AppNotificationType.error,
                      );
                    }
                  },
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            rule(
              CupertinoIcons.sparkles,
              const Color(0xFF30B66D),
              s.smartRecentlyAdded,
              s.smartRecentlyAddedHint,
              songs,
            ),
            rule(
              CupertinoIcons.flame_fill,
              const Color(0xFFFF9F2E),
              s.smartMostPlayed,
              s.smartMostPlayedHint,
              played,
            ),
            rule(
              CupertinoIcons.music_note,
              const Color(0xFFAF6BFF),
              s.smartNeverPlayed,
              s.smartNeverPlayedHint,
              neverPlayed,
            ),
          ],
        );
      },
    );
  }
}
