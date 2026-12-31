import 'package:flutter/cupertino.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/auto_text_input.dart';
import '../../player/domain/music_item.dart';
import 'playlist_provider.dart';
import '../../../core/widgets/koyze_sheet.dart';
import '../../../core/widgets/koyze_swipe_action_tile.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
class PlaylistSwipeList extends StatefulWidget {
  const PlaylistSwipeList({super.key, required this.builder});
  final Widget Function(KoyzeSwipeController controller) builder;

  @override
  State<PlaylistSwipeList> createState() => _PlaylistSwipeListState();
}

class _PlaylistSwipeListState extends State<PlaylistSwipeList> {
  final controller = KoyzeSwipeController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollStartNotification>(
        onNotification: (_) {
          controller.close();
          return false;
        },
        child: widget.builder(controller),
      );
}

Widget swipeToAddSong({
  required BuildContext context,
  required KoyzeSwipeController controller,
  required MusicItem song,
  required int index,
  required Widget child,
  bool enabled = true,
  EdgeInsetsGeometry? margin,
}) => KoyzeSwipeActionTile(
  itemKey: (index, song.identityKey),
  enabled: enabled,
  controller: controller,
  margin: margin,
  actionLabel: S.of(context).addToPlaylist,
  actionIcon: CupertinoIcons.text_badge_plus,
  iconOnly: true,
  actionExtent: 64,
  actionColor: AppColors.accentOf(context),
  onAction: () => showKoyzeSheet(
    context: context,
    isScrollControlled: DesktopShellScope.isDesktopOf(context),
    builder: (_) => _PlaylistPickerContent(song: song),
  ),
  child: child,
);

/// 歌单选择器 BottomSheet
/// 用于将歌曲添加到指定歌单
Future<void> showPlaylistPicker({
  required BuildContext context,
  required WidgetRef ref,
  required MusicItem song,
}) {
  return showKoyzeSheet(
    context: context,
    isScrollControlled: DesktopShellScope.isDesktopOf(context),
    builder: (context) => _PlaylistPickerContent(song: song),
  );
}

class _PlaylistPickerContent extends ConsumerStatefulWidget {
  final MusicItem song;
  const _PlaylistPickerContent({required this.song});

  @override
  ConsumerState<_PlaylistPickerContent> createState() =>
      _PlaylistPickerContentState();
}

class _PlaylistPickerContentState
    extends ConsumerState<_PlaylistPickerContent> {
  final _newPlaylistController = TextEditingController();
  final _newPlaylistFocus = FocusNode();
  bool _showCreateField = false;

  @override
  void dispose() {
    _newPlaylistController.dispose();
    _newPlaylistFocus.dispose();
    super.dispose();
  }

  Future<void> _addToPlaylist(String playlistId) async {
    try {
      await ref.read(addSongToPlaylistProvider)(playlistId, widget.song);
      if (!mounted) return;
      Navigator.pop(context);
      showAppNotification(
        S.of(context).addedToPlaylist,
        type: AppNotificationType.success,
      );
    } catch (error) {
      if (!mounted) return;
      showAppNotification(
        '${S.of(context).addFailed}: $error',
        type: AppNotificationType.error,
      );
    }
  }

  Future<void> _createAndAdd() async {
    final name = _newPlaylistController.text.trim();
    if (name.isEmpty) return;
    try {
      await ref
          .read(playlistServiceProvider)
          .createPlaylist(name: name, songs: [widget.song]);
      if (!mounted) return;
      Navigator.pop(context);
      showAppNotification(
        S.of(context).playlistCreatedAndAdded,
        type: AppNotificationType.success,
      );
    } catch (error) {
      if (!mounted) return;
      showAppNotification(
        '${S.of(context).createFailed}: $error',
        type: AppNotificationType.error,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = DesktopShellScope.isDesktopOf(context);
    final playlists = ref.watch(playlistsProvider);
    final userPlaylists = playlists
        .where(
          (p) => p.id != 'recent' && p.id != 'local' && p.id != 'favorites',
        )
        .toList();

    Widget playlistRow(int index) {
      final playlist = userPlaylists[index];
      return KoyzeSheetAction(
        icon: CupertinoIcons.list_bullet,
        label: S.of(context).builtinPlaylistName(playlist.id, playlist.name),
        subtitle: S.of(context).playlistSongCount(playlist.songCount),
        onTap: () async => _addToPlaylist(playlist.id),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!desktop) const KoyzeSheetGrabber(),
        KoyzeSheetTitle(
          title: S.of(context).addToPlaylist,
          action: _buildCreateToggle(context),
          onClose: () => Navigator.pop(context),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _showCreateField
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(
                            color: AppColors.fill(context),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppColors.cardBorder(context),
                              width: 0.9,
                            ),
                          ),
                          child: CupertinoTextField(
                            controller: _newPlaylistController,
                            focusNode: _newPlaylistFocus,
                            textInputAction: TextInputAction.done,
                            style: TextStyle(
                              color: AppColors.onScaffold(context),
                              fontSize: 14.5,
                            ),
                            placeholder: S.of(context).newPlaylistName,
                            placeholderStyle: TextStyle(
                              color: AppColors.mutedText(context),
                              fontSize: 14.5,
                            ),
                            decoration: null,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            onSubmitted: (_) async => _createAndAdd(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      CupertinoButton(
                        onPressed: _createAndAdd,
                        minimumSize: const Size(64, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        color: AppColors.accentOf(
                          context,
                        ).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(14),
                        child: Text(
                          S.of(context).create,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppColors.accentOf(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
        if (userPlaylists.isEmpty && !_showCreateField)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
            child: Text(
              '暂无自建歌单，可点击右上角 + 新建并添加',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: AppColors.mutedText(context),
              ),
            ),
          )
        else if (desktop)
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemCount: userPlaylists.length,
              itemBuilder: (_, index) => playlistRow(index),
            ),
          )
        else
          for (var i = 0; i < userPlaylists.length; i++) playlistRow(i),
        const SizedBox(height: 6),
      ],
    );
  }

  /// 标题右侧的"新建歌单"圆钮：与关闭按钮尺寸严格对齐，展开时变成收起。
  Widget _buildCreateToggle(BuildContext context) {
    final isDesktop = DesktopShellScope.isDesktopOf(context);
    final accent = AppColors.accentOf(context);
    final extent = isDesktop && !DesktopShellScope.isTvOf(context) ? 30.0 : 36.0;
    return TvFocusable(
      isCircle: true,
      semanticLabel: _showCreateField
          ? S.of(context).collapseNewPlaylist
          : S.of(context).newPlaylist,
      onTap: () {
        final shouldShow = !_showCreateField;
        setState(() => _showCreateField = shouldShow);
        if (shouldShow) {
          requestTextInput(
            _newPlaylistFocus,
            initialDelay: const Duration(milliseconds: 220),
            retryDelay: const Duration(milliseconds: 180),
          );
        }
      },
      child: Container(
        width: extent,
        height: extent,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: accent.withValues(
            alpha: AppColors.isDark(context) ? 0.20 : 0.13,
          ),
          shape: BoxShape.circle,
          border: Border.all(
            color: accent.withValues(alpha: 0.24),
            width: 0.8,
          ),
        ),
        child: KoyzeIcon(
          _showCreateField ? CupertinoIcons.xmark : CupertinoIcons.add,
          size: isDesktop ? 15.0 : 20.0,
          color: accent,
        ),
      ),
    );
  }
}
