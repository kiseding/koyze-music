import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:koyze/l10n/app_strings.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/desktop_song_table.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../download/presentation/download_provider.dart';
import '../../leaderboard/presentation/leaderboard_provider.dart'
    show platformDisplayNamesProvider;
import '../../player/domain/music_item.dart';
import '../../player/presentation/player_provider.dart';
import '../../settings/presentation/settings_provider.dart';
import '../domain/nas_library_groups.dart';
import 'nas_library_screen.dart';
import '../../../core/logging/app_log.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// 专辑 / 艺术家 / 文件夹的详情页。三者结构一样，只是标题和来源不同。
class NasCollectionScreen extends ConsumerStatefulWidget {
  const NasCollectionScreen({super.key, required this.collection});

  final NasCollection collection;

  @override
  ConsumerState<NasCollectionScreen> createState() =>
      _NasCollectionScreenState();
}

class _NasCollectionScreenState extends ConsumerState<NasCollectionScreen> {
  DesktopSongSort? _sort;

  @override
  Widget build(BuildContext context) {
    final collection = widget.collection;
    final on = AppColors.onScaffold(context);
    final songs = collection.songs;

    if (DesktopShellScope.isDesktopOf(context)) {
      final s = S.of(context);
      final platformNames = ref.watch(platformDisplayNamesProvider);
      final sortedSongs = applyDesktopSongSort(
        songs,
        _sort,
        platformNames: platformNames,
      );
      return DesktopSubpageScaffold(
        title: collection.title,
        subtitle: collection.subtitle,
        maxWidth: 1320,
        badge: DesktopStatusPill(
          label: s.en ? '${songs.length} tracks' : '${songs.length} 首',
          color: AppColors.accentOf(context),
        ),
        actions: [
          if (songs.isNotEmpty) ...[
            DesktopActionButton(
              icon: CupertinoIcons.play_fill,
              label: s.playAll,
              primary: true,
              onTap: () => _play(ref, sortedSongs, 0),
            ),
            DesktopActionButton(
              icon: CupertinoIcons.arrow_down_to_line,
              label: s.downloadCollection,
              onTap: () => _downloadAll(context, ref, songs),
            ),
          ],
        ],
        fixedBody: DesktopSongTable(
          songs: sortedSongs,
          topInset: 0,
          bottomPadding: 12,
          sort: _sort,
          onSortChanged: (next) => setState(() => _sort = next),
          onTapSong: (index) => _play(ref, sortedSongs, index),
        ),
      );
    }

    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(
        title: collection.title,
        actions: [
          FxIconButton(
            tooltip: S.of(context).downloadCollection,
            icon: KoyzeIcon(CupertinoIcons.arrow_down_to_line, color: on),
            onPressed: () => _downloadAll(context, ref, songs),
          ),
        ],
      ),
      child: NasLibraryScrollView(
        semanticChildCount: songs.length,
        slivers: [
          NasSongSliver(
            padding: EdgeInsets.fromLTRB(
              AppSpace.pageHorizontal,
              8,
              AppSpace.pageHorizontal,
              32 + MediaQuery.paddingOf(context).bottom,
            ),
            songs: songs,
            onPlay: (index) => _play(ref, songs, index),
          ),
        ],
      ),
    );
  }

  Future<void> _play(WidgetRef ref, List<MusicItem> songs, int index) async {
    if (songs.isEmpty) return;
    try {
      await ref
          .read(playerServiceProvider)
          .playPlaylist(songs, index: index, manualPlayName: songs[index].name);
    } catch (error) {
      AppLog.instance.record(
        'nas',
        'collection load failed: $error',
        level: AppLogLevel.warning,
      );
      // 播放失败由播放器自己提示。
    }
  }

  Future<void> _downloadAll(
    BuildContext context,
    WidgetRef ref,
    List<MusicItem> songs,
  ) async {
    if (songs.isEmpty) return;
    try {
      // 和单曲下载用同一档下载音质；NAS 侧再按服务器设置映射成码率上限。
      final quality = ref.read(downloadQualityProvider);
      await ref
          .read(downloadServiceProvider)
          .addTasks(songs, quality: audioQualityToken(quality));
      ref.read(downloadVersionProvider.notifier).state++;
      if (context.mounted) {
        showAppNotification(S.of(context).downloadQueued(songs.length));
      }
    } catch (error) {
      if (context.mounted) {
        showAppNotification(
          '${S.of(context).downloadFailed}: $error',
          type: AppNotificationType.error,
        );
      }
    }
  }
}
