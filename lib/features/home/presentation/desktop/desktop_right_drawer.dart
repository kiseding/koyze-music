import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';

import '../../../../core/widgets/favorite_button.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/cupertino_kit.dart' show CupertinoTooltip;
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/widgets/desktop_song_context_menu.dart';
import '../../../../core/widgets/koyze_icon.dart';
import '../../../../core/widgets/koyze_song_tile.dart' show formatSongDuration;
import '../../../../core/widgets/song_artwork.dart';
import '../../../../core/widgets/tv_focusable.dart';
import '../../../../core/widgets/root_shell_layout.dart';
import '../../../../l10n/app_strings.dart';
import '../../../../router/app_router.dart'
    show rootNavigatorKey, pushPlayerRoute;
import '../../../lyric/presentation/lyric_view.dart';
import '../../../player/domain/music_item.dart';
import '../../../player/presentation/player_provider.dart';
import 'desktop_shell_state.dart';
import 'desktop_toolbar.dart';

/// 桌面端右侧可折叠抽屉：常驻实时歌词 / 待播队列。
class DesktopRightDrawer extends ConsumerWidget {
  const DesktopRightDrawer({
    super.key,
    required this.activeTab,
    required this.onSelectTab,
    required this.onClose,
  });

  final DesktopRightDrawerTab activeTab;
  final ValueChanged<DesktopRightDrawerTab> onSelectTab;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = AppColors.isDark(context);
    final song = ref.watch(currentMusicProvider);
    final isTv = DesktopShellScope.isTvOf(context);
    final windowHeight = MediaQuery.sizeOf(context).height;
    final bgColor = isTv
        ? (isDark ? const Color(0xFF141416) : const Color(0xFFF1F5F6))
        : AppColors.desktopPanel(context);

    return Container(
      decoration: BoxDecoration(
        color: bgColor,
        border: Border(
          left: BorderSide(color: AppColors.hairline(context), width: 0.7),
        ),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(
              left: 12,
              right: DesktopToolbar.rightInset,
            ),
            child: SizedBox(
              height: isTv && windowHeight < 450
                  ? 54
                  : DesktopToolbar.heightFor(windowHeight),
              child: Row(
                children: [
                  Flexible(
                    child: DesktopPanelSwitch(
                      selected: activeTab,
                      count:
                          ref.watch(
                            playbackQueueProvider.select(
                              (q) => q.valueOrNull?.length,
                            ),
                          ) ??
                          ref.read(playerServiceProvider).queue.length,
                      onToggle: () => onSelectTab(
                        activeTab == DesktopRightDrawerTab.lyrics
                            ? DesktopRightDrawerTab.queue
                            : DesktopRightDrawerTab.lyrics,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  if (song != null)
                    CupertinoTooltip(
                      message: S.of(context).desktopFocusPlayer,
                      child: TvFocusable(
                        onTap: () => unawaited(
                          pushPlayerRoute(
                            rootNavigatorKey.currentContext ?? context,
                            hasSong: true,
                          ),
                        ),
                        child: SizedBox.square(
                          dimension: 28,
                          child: Center(
                            child: KoyzeIcon(
                              CupertinoIcons.arrow_up_left_arrow_down_right,
                              size: 15,
                              color: AppColors.mutedText(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                  DesktopPanelToggle(open: true, onTap: onClose),
                ],
              ),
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
    final s = S.of(context);
    final song = ref.watch(currentMusicProvider);
    if (song == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            s.desktopLyricsEmptyHint,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: AppColors.mutedText(context)),
          ),
        ),
      );
    }

    void open() => unawaited(
      pushPlayerRoute(
        rootNavigatorKey.currentContext ?? context,
        hasSong: true,
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final side = (box.maxHeight * .34).clamp(48.0, box.maxWidth * .73);
        return Column(
          children: [
            if (box.maxHeight > 310)
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 12),
                child: TvFocusable(
                  onTap: open,
                  semanticLabel: s.desktopFocusPlayer,
                  child: Container(
                    width: side,
                    height: side,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x25102035),
                          offset: Offset(0, 9),
                          blurRadius: 20,
                        ),
                      ],
                    ),
                    child: SongArtwork(
                      song,
                      width: side,
                      height: side,
                      deferDuringEntrance: false,
                    ),
                  ),
                ),
              ),
            if (box.maxHeight > 140)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: TvFocusable(
                        onTap: open,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w700,
                                color: AppColors.onScaffold(context),
                              ),
                            ),
                            const SizedBox(height: 3),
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
                    ),
                    FavoriteButton(song: song, buttonExtent: 30, iconSize: 18),
                    Builder(
                      builder: (buttonContext) => TvFocusable(
                        semanticLabel: s.desktopMoreSongActions,
                        onTap: () {
                          final box =
                              buttonContext.findRenderObject() as RenderBox?;
                          if (box == null || !box.attached) return;
                          unawaited(
                            showDesktopSongContextMenu(
                              context:
                                  rootNavigatorKey.currentContext ??
                                  buttonContext,
                              ref: ref,
                              globalPosition: box.localToGlobal(
                                box.size.center(Offset.zero),
                              ),
                              song: song,
                            ),
                          );
                        },
                        child: SizedBox.square(
                          dimension: 28,
                          child: Center(
                            child: KoyzeIcon(
                              CupertinoIcons.ellipsis,
                              size: 17,
                              color: AppColors.mutedText(context),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            const Expanded(
              child: ClipRect(
                child: LyricView(isFullScreen: false, horizontalPadding: 14),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DrawerQueuePane extends ConsumerWidget {
  const _DrawerQueuePane();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(playbackStateProvider.select((s) => s.valueOrNull?.queueIndex));
    ref.watch(currentMusicProvider);
    final playerService = ref.watch(playerServiceProvider);
    final queue =
        ref.watch(playbackQueueProvider).valueOrNull ?? playerService.queue;
    final currentIndex = playerService.currentIndex;

    final s = S.of(context);
    if (queue.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            s.desktopQueueEmpty,
            style: TextStyle(fontSize: 13, color: AppColors.mutedText(context)),
          ),
        ),
      );
    }

    final playing = currentIndex >= 0 && currentIndex < queue.length;
    Widget caption(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
      child: Text(
        text,
        style: TextStyle(fontSize: 12, color: AppColors.mutedText(context)),
      ),
    );
    Widget tile(int index) {
      final item = queue[index];
      final song = _musicFromMediaItem(item);
      void play() => unawaited(playerService.playQueueItemAt(index, item));
      void remove() {
        final queue = playerService.queue;
        if (index < queue.length &&
            queue[index].id == item.id &&
            index != playerService.currentIndex) {
          unawaited(playerService.removeFromQueue(index));
        }
      }

      return _QueueDrawerTile(
        song: song,
        playing: index == currentIndex,
        onTap: play,
        onRemove: index == currentIndex ? null : remove,
        onContextMenu: (pos) => showDesktopSongContextMenu(
          context: rootNavigatorKey.currentContext ?? context,
          ref: ref,
          globalPosition: pos,
          song: song,
          onPlay: play,
          onRemove: index == currentIndex ? null : remove,
          removeLabel: s.desktopRemoveFromQueue,
        ),
      );
    }

    final remaining = queue.length - (playing ? 1 : 0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (playing) ...[
            caption(s.nowPlaying),
            SizedBox(height: 56, child: tile(currentIndex)),
          ],
          if (remaining > 0) ...[
            caption(s.desktopUpNextCount(remaining)),
            Expanded(
              child: ListView.builder(
                key: ValueKey(currentIndex),
                padding: const EdgeInsets.only(bottom: 12),
                itemCount: remaining,
                itemExtent: 56,
                itemBuilder: (context, i) =>
                    tile(playing ? (currentIndex + 1 + i) % queue.length : i),
              ),
            ),
          ],
        ],
      ),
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
  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final duration = formatSongDuration(widget.song.effectiveDuration);
    return TvFocusable(
      semanticLabel: widget.song.name,
      onTap: widget.onTap,
      onContextMenu: widget.onContextMenu,
      borderRadius: BorderRadius.circular(9),
      builder: (context, focused, hovered) {
        final active = focused || hovered;
        return Container(
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: widget.playing
                ? accent.withValues(alpha: 0.14)
                : (active ? AppColors.fill(context) : const Color(0x00000000)),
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
              if (hovered && widget.onRemove != null)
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
        );
      },
    );
  }
}

/// A single hit target prevents pointer travel when switching back and forth.
class DesktopPanelSwitch extends StatefulWidget {
  const DesktopPanelSwitch({
    super.key,
    required this.selected,
    required this.count,
    required this.onToggle,
  });
  final DesktopRightDrawerTab selected;
  final int count;
  final VoidCallback onToggle;
  @override
  State<DesktopPanelSwitch> createState() => _DesktopPanelSwitchState();
}

class _DesktopPanelSwitchState extends State<DesktopPanelSwitch> {
  final _clock = Stopwatch()..start();
  int _last = -400;
  @override
  Widget build(BuildContext context) {
    final lyrics = widget.selected == DesktopRightDrawerTab.lyrics;
    return Align(
      alignment: Alignment.centerLeft,
      child: Listener(
        onPointerSignal: (e) {
          if (e is! PointerScrollEvent || e.scrollDelta == Offset.zero) return;
          final now = _clock.elapsedMilliseconds;
          if (now - _last > 280) {
            final delta = e.scrollDelta;
            final forward =
                (delta.dy.abs() > delta.dx.abs() ? delta.dy : delta.dx) > 0;
            if (forward == lyrics) widget.onToggle();
          }
          _last = now;
        },
        child: CupertinoTooltip(
          message: DesktopShellScope.isTvOf(context)
              ? S.of(context).desktopSwitchLyricsQueueTv
              : S.of(context).desktopSwitchLyricsQueueShortcut,
          child: TvFocusable(
            onTap: widget.onToggle,
            semanticLabel: lyrics
                ? S.of(context).desktopShowQueue
                : S.of(context).desktopShowLyrics,
            child: Container(
              width: 150,
              height: 34,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: AppColors.fill(context),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Stack(
                children: [
                  AnimatedAlign(
                    duration: const Duration(milliseconds: 155),
                    curve: Curves.easeOut,
                    alignment: lyrics
                        ? Alignment.centerLeft
                        : Alignment.centerRight,
                    child: FractionallySizedBox(
                      widthFactor: .5,
                      heightFactor: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: AppColors.card(context),
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: const [
                            BoxShadow(
                              blurRadius: 4,
                              offset: Offset(0, 1),
                              color: Color(0x19111D29),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (final item in [
                        (S.of(context).lyrics, lyrics),
                        (S.of(context).desktopQueueCount(widget.count), !lyrics),
                      ])
                        Expanded(
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                item.$1,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: item.$2
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                  color: item.$2
                                      ? AppColors.onScaffold(context)
                                      : AppColors.mutedText(context),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
