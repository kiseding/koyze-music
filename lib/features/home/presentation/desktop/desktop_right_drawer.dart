import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/widgets/desktop_song_context_menu.dart';
import '../../../../core/widgets/koyze_icon.dart';
import '../../../../core/widgets/koyze_song_tile.dart' show formatSongDuration;
import '../../../../core/widgets/song_artwork.dart';
import '../../../../router/app_router.dart' show rootNavigatorKey;
import '../../../lyric/presentation/lyric_view.dart';
import '../../../player/domain/music_item.dart';
import '../../../player/presentation/player_provider.dart';
import 'desktop_shell_state.dart';

/// 桌面端右侧可折叠抽屉（宽度 296dp）：常驻实时歌词 / 待播队列。
class DesktopRightDrawer extends ConsumerWidget {
  const DesktopRightDrawer({
    super.key,
    required this.activeTab,
    required this.onSelectTab,
    required this.onClose,
  });

  static const double drawerWidth = 296;

  final DesktopRightDrawerTab activeTab;
  final ValueChanged<DesktopRightDrawerTab> onSelectTab;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = AppColors.isDark(context);
    final bgColor = isDark
        ? const Color(0xFF141416)
        : const Color(0xFFF7F7FA);

    return Container(
      width: drawerWidth,
      decoration: BoxDecoration(
        color: bgColor,
        border: Border(
          left: BorderSide(color: AppColors.hairline(context), width: 0.7),
        ),
      ),
      child: Column(
        children: [
          // 顶部切换胶囊 + 收起按钮（与左侧栏顶栏 48dp 等高齐平）
          Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(color: AppColors.hairline(context), width: 0.7),
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: AppColors.scaffold(context),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppColors.hairline(context),
                      width: 0.7,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _SegmentPill(
                        label: '实时歌词',
                        selected: activeTab == DesktopRightDrawerTab.lyrics,
                        onTap: () => onSelectTab(DesktopRightDrawerTab.lyrics),
                      ),
                      _SegmentPill(
                        label: '待播队列',
                        selected: activeTab == DesktopRightDrawerTab.queue,
                        onTap: () => onSelectTab(DesktopRightDrawerTab.queue),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                _CloseIconButton(onTap: onClose),
              ],
            ),
          ),
          Expanded(
            child: activeTab == DesktopRightDrawerTab.lyrics
                ? const _DrawerLyricsPane()
                : const _DrawerQueuePane(),
          ),
        ],
      ),
    );
  }
}

class _DrawerLyricsPane extends ConsumerWidget {
  const _DrawerLyricsPane();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final song = ref.watch(currentMusicProvider);
    if (song == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '播放任意歌曲后，这里会实时同步歌词',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: AppColors.mutedText(context),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: SongArtwork(
                  song,
                  width: 42,
                  height: 42,
                  deferDuringEntrance: false,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.onScaffold(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      song.singer,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.mutedText(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const Expanded(
          child: ClipRect(
            child: LyricView(
              isFullScreen: false,
              horizontalPadding: 14,
            ),
          ),
        ),
      ],
    );
  }
}

class _DrawerQueuePane extends ConsumerWidget {
  const _DrawerQueuePane();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 监听播放态与当前曲目变化，确保切歌 / 队列变更时列表即时更新。
    ref.watch(playbackStateProvider);
    ref.watch(currentMusicProvider);
    final playerService = ref.watch(playerServiceProvider);
    final queue = playerService.queue;
    final currentIndex = playerService.currentIndex;

    if (queue.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '待播队列为空',
            style: TextStyle(
              fontSize: 13,
              color: AppColors.mutedText(context),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
          child: Text(
            '共 ${queue.length} 首待播',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.mutedText(context),
            ),
          ),
        ),
        Expanded(
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              itemCount: queue.length,
              itemExtent: 56,
            itemBuilder: (context, index) {
              final mediaItem = queue[index];
              final song = _musicFromMediaItem(mediaItem);
              final playing = index == currentIndex;
              return _QueueDrawerTile(
                song: song,
                playing: playing,
                onTap: () {
                  final items = queue
                      .map(_musicFromMediaItem)
                      .toList(growable: false);
                  unawaited(
                    playerService.setQueue(
                      items,
                      startIndex: index,
                      manualPlayName: song.name,
                    ),
                  );
                },
                onRemove: playing
                    ? null
                    : () => unawaited(playerService.removeFromQueue(index)),
                onContextMenu: (pos) => showDesktopSongContextMenu(
                  context: rootNavigatorKey.currentContext ?? context,
                  ref: ref,
                  globalPosition: pos,
                  song: song,
                  onPlay: () {
                    final items = queue
                        .map(_musicFromMediaItem)
                        .toList(growable: false);
                    unawaited(
                      playerService.setQueue(
                        items,
                        startIndex: index,
                        manualPlayName: song.name,
                      ),
                    );
                  },
                ),
              );
            },
            ),
          ),
        ),
      ],
    );
  }

  MusicItem _musicFromMediaItem(MediaItem item) {
    final extras = item.extras;
    if (extras != null && extras.isNotEmpty) {
      return MusicItem.fromJson(Map<String, dynamic>.from(extras));
    }
    return MusicItem(
      id: item.id,
      name: item.title,
      singer: item.artist ?? '',
      album: item.album ?? '',
      duration: item.duration ?? Duration.zero,
      source: 'unknown',
      artwork: item.artUri?.toString(),
    );
  }
}

class _QueueDrawerTile extends StatefulWidget {
  const _QueueDrawerTile({
    required this.song,
    required this.playing,
    required this.onTap,
    required this.onRemove,
    required this.onContextMenu,
  });

  final MusicItem song;
  final bool playing;
  final VoidCallback onTap;
  final VoidCallback? onRemove;
  final ValueChanged<Offset> onContextMenu;

  @override
  State<_QueueDrawerTile> createState() => _QueueDrawerTileState();
}

class _QueueDrawerTileState extends State<_QueueDrawerTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final duration = formatSongDuration(widget.song.effectiveDuration);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapUp: (d) => widget.onContextMenu(d.globalPosition),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: widget.playing
                ? accent.withValues(alpha: 0.14)
                : (_hover ? AppColors.fill(context) : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SongArtwork(
                  widget.song,
                  width: 38,
                  height: 38,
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
                        fontWeight: widget.playing
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: widget.playing
                            ? accent
                            : AppColors.onScaffold(context),
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      widget.song.singer,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.mutedText(context),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (_hover && widget.onRemove != null)
                GestureDetector(
                  onTap: widget.onRemove,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: KoyzeIcon(
                      CupertinoIcons.xmark,
                      size: 13.5,
                      color: AppColors.mutedText(context),
                    ),
                  ),
                )
              else if (duration.isNotEmpty)
                Text(
                  duration,
                  style: TextStyle(
                    fontSize: 12,
                    fontFeatures: AppText.tabular,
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

class _SegmentPill extends StatelessWidget {
  const _SegmentPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: selected ? AppColors.card(context) : const Color(0x00000000),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected
                  ? AppColors.onScaffold(context)
                  : AppColors.mutedText(context),
            ),
          ),
        ),
      ),
    );
  }
}

class _CloseIconButton extends StatefulWidget {
  const _CloseIconButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_CloseIconButton> createState() => _CloseIconButtonState();
}

class _CloseIconButtonState extends State<_CloseIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '关闭右侧栏',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: _hover ? AppColors.fill(context) : const Color(0x00000000),
              borderRadius: BorderRadius.circular(8),
            ),
            alignment: Alignment.center,
            child: KoyzeIcon(
              CupertinoIcons.xmark,
              size: 13.5,
              color: _hover
                  ? AppColors.onScaffold(context)
                  : AppColors.mutedText(context),
            ),
          ),
        ),
      ),
    );
  }
}
