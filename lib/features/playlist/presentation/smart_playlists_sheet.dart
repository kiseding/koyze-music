import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/koyze_sheet.dart';
import '../../../l10n/app_strings.dart';
import '../../local_music/presentation/local_music_provider.dart';
import '../../player/domain/music_item.dart';
import '../../player/presentation/player_provider.dart';
import '../../stats/presentation/play_history_provider.dart';
import 'playlist_playback.dart';
import 'playlist_provider.dart';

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
          const _RecentPlays(),
          const _LibraryRules(),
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

/// 最近播放包含在线歌曲，不依赖本地曲库的加载结果。
class _RecentPlays extends ConsumerWidget {
  const _RecentPlays();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    ref.watch(playlistRecentRevisionProvider);
    final recent = ref.watch(playlistServiceProvider).recent;
    return KoyzeSheetAction(
      icon: Icons.history_rounded,
      tone: const Color(0xFF3E8BFF),
      label: s.recentPlays,
      subtitle: s.songCount(recent?.songCount ?? 0),
      onTap: () => Navigator.pop(context, true),
      trailing: IconButton(
        tooltip: s.playAll,
        icon: const Icon(Icons.play_circle_fill_rounded, size: 28),
        color: AppColors.accentOf(context),
        onPressed: recent == null || recent.songCount == 0
            ? null
            : () {
                unawaited(playSavedPlaylist(ref, recent));
                Navigator.pop(context);
              },
      ),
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
  const _LibraryRules();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    ref.watch(playHistoryRevisionProvider);
    final library = ref.watch(_librarySongsProvider);
    return library.when(
      loading: () => const SizedBox(
        height: 192,
        child: Center(child: CircularProgressIndicator.adaptive()),
      ),
      error: (_, _) => KoyzeSheetAction(
        icon: Icons.refresh_rounded,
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
              child: Icon(
                Icons.play_circle_fill_rounded,
                size: 28,
                color: enabled
                    ? AppColors.accentOf(context)
                    : Theme.of(context).disabledColor,
              ),
            ),
            onTap: !enabled
                ? null
                : () async {
                    unawaited(HapticFeedback.selectionClick());
                    final player = ref.read(playerServiceProvider);
                    Navigator.pop(context);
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
              Icons.fiber_new_rounded,
              const Color(0xFF30B66D),
              s.smartRecentlyAdded,
              s.smartRecentlyAddedHint,
              songs,
            ),
            rule(
              Icons.whatshot_rounded,
              const Color(0xFFFF9F2E),
              s.smartMostPlayed,
              s.smartMostPlayedHint,
              played,
            ),
            rule(
              Icons.music_off_rounded,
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
