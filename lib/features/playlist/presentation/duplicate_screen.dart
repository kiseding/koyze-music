import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/animations/micro_animations.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/empty_widget.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../player/domain/music_item.dart';
import '../../player/presentation/player_provider.dart';
import '../domain/duplicate_detector.dart';
import '../domain/playlist.dart';
import 'playlist_provider.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/loading_widget.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
class DuplicateScreen extends ConsumerStatefulWidget {
  const DuplicateScreen({super.key});

  @override
  ConsumerState<DuplicateScreen> createState() => _DuplicateScreenState();
}

class _DuplicateScreenState extends ConsumerState<DuplicateScreen> {
  bool _removing = false;

  /// `null` 表示还没用手动改过，沿用每组「推荐保留以外」的默认勾选。
  Set<String>? _userSelection;

  @override
  Widget build(BuildContext context) {
    final playlistsAsync = ref.watch(hydratedPlaylistsProvider);
    if (DesktopShellScope.isDesktopOf(context)) {
      return _buildDesktopView(context, playlistsAsync);
    }

    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(title: S.of(context).duplicateSongs),
      child: playlistsAsync.when(
          loading: () => ShellContentFrame(
            child: KoyzeSongListSkeleton(
              padding: koyzeAppBarContentPadding(context, extra: 8, bottom: 24),
            ),
          ),
          error: (_, __) => KoyzeAppBarBody(
            child: EmptyWidget(
              icon: CupertinoIcons.exclamationmark_circle,
              message: S.of(context).loadFailed,
            ),
          ),
          data: (playlists) {
            final groups = _detectGroups(playlists);
            if (groups.isEmpty) {
              return KoyzeAppBarBody(
                child: EmptyWidget(
                  icon: CupertinoIcons.checkmark_seal_fill,
                  message: S.of(context).noDuplicateFavorites,
                ),
              );
            }
            final selected = _selectionFor(groups);
            return Column(
              children: [
                Expanded(
                  child: ShellContentFrame(
                    child: ListView.separated(
                      padding: koyzeAppBarContentPadding(
                        context,
                        extra: 8,
                        bottom: 20,
                      ),
                      itemCount: groups.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (context, index) =>
                          _buildGroup(context, groups[index], groups, selected),
                    ),
                  ),
                ),
                _buildBottomActionBar(context, groups, selected),
              ],
            );
          },
        ),
    );
  }

  Widget _buildDesktopView(
    BuildContext context,
    AsyncValue<List<Playlist>> playlistsAsync,
  ) {
    final s = S.of(context);
    return playlistsAsync.when(
      loading: () => DesktopSubpageScaffold(
        title: s.duplicateSongs,
        body: const KoyzeSongListSkeleton(padding: EdgeInsets.zero),
      ),
      error: (_, __) => DesktopSubpageScaffold(
        title: s.duplicateSongs,
        fixedBody: Center(
          child: EmptyWidget(
            icon: CupertinoIcons.exclamationmark_circle,
            message: s.loadFailed,
          ),
        ),
      ),
      data: (playlists) {
        final groups = _detectGroups(playlists);
        if (groups.isEmpty) {
          return DesktopSubpageScaffold(
            title: s.duplicateSongs,
            badge: DesktopStatusPill(
              label: s.en ? 'Clean' : '无重复',
              color: AppColors.success,
              showDot: true,
            ),
            fixedBody: Center(
              child: EmptyWidget(
                icon: CupertinoIcons.checkmark_seal_fill,
                message: s.noDuplicateFavorites,
              ),
            ),
          );
        }
        final selected = _selectionFor(groups);
        return DesktopSubpageScaffold(
          title: s.duplicateSongs,
          badge: DesktopStatusPill(
            label: s.en
                ? '${groups.length} groups · ${selected.length} selected'
                : '${groups.length} 组 · 已选 ${selected.length} 首',
            color: selected.isNotEmpty ? AppColors.warning : null,
          ),
          actions: [
            if (_userSelection != null)
              DesktopActionButton(
                icon: CupertinoIcons.sparkles,
                label: s.selectRecommended,
                onTap: _removing
                    ? null
                    : () {
                        HapticFeedback.selectionClick();
                        setState(() => _userSelection = null);
                      },
              ),
            DesktopActionButton(
              icon: CupertinoIcons.trash,
              label: _removing
                  ? s.working
                  : '${s.removeSelected} (${selected.length})',
              tone: AppColors.error,
              loading: _removing,
              onTap: _removing || selected.isEmpty
                  ? null
                  : () => _removeSongIds(selected.toList(growable: false)),
            ),
          ],
          body: LayoutBuilder(
            builder: (context, constraints) {
              final twoCols = constraints.maxWidth >= 880;
              if (!twoCols) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < groups.length; i++) ...[
                      if (i > 0) const SizedBox(height: 12),
                      _buildDesktopGroupCard(
                        context,
                        groups[i],
                        groups,
                        selected,
                      ),
                    ],
                  ],
                );
              }
              final left = <DuplicateGroup>[];
              final right = <DuplicateGroup>[];
              for (var i = 0; i < groups.length; i++) {
                (i.isEven ? left : right).add(groups[i]);
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < left.length; i++) ...[
                          if (i > 0) const SizedBox(height: 12),
                          _buildDesktopGroupCard(
                            context,
                            left[i],
                            groups,
                            selected,
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < right.length; i++) ...[
                          if (i > 0) const SizedBox(height: 12),
                          _buildDesktopGroupCard(
                            context,
                            right[i],
                            groups,
                            selected,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildDesktopGroupCard(
    BuildContext context,
    DuplicateGroup group,
    List<DuplicateGroup> groups,
    Set<String> selected,
  ) {
    final s = S.of(context);
    final groupSelected = [
      for (final song in group.songs)
        if (selected.contains(song.identityKey)) song.identityKey,
    ];
    return DesktopWorkbenchCard(
      title: group.title,
      subtitle: s.duplicateGroup(group.artist, group.count),
      icon: CupertinoIcons.music_note_list,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DesktopActionButton(
            icon: CupertinoIcons.play_fill,
            label: s.play,
            compact: true,
            onTap: () => ref
                .read(playerServiceProvider)
                .playPlaylist(
                  group.songs,
                  index: 0,
                  manualPlayName: group.songs.first.name,
                ),
          ),
          if (groupSelected.isNotEmpty) ...[
            const SizedBox(width: 6),
            DesktopActionButton(
              icon: CupertinoIcons.trash,
              label: '${groupSelected.length}',
              tone: AppColors.error,
              compact: true,
              onTap: _removing ? null : () => _removeSongIds(groupSelected),
            ),
          ],
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < group.songs.length; i++) ...[
            if (i > 0) const SizedBox(height: 4),
            _buildDesktopSongRow(
              context,
              group,
              group.songs[i],
              groups,
              selected,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDesktopSongRow(
    BuildContext context,
    DuplicateGroup group,
    MusicItem song,
    List<DuplicateGroup> groups,
    Set<String> selected,
  ) {
    final isBest = song.identityKey == group.bestSong.identityKey;
    final isSelected = selected.contains(song.identityKey);
    final accent = AppColors.accentOf(context);
    final accentText = AppColors.accentTextOf(context);

    return DesktopInteractiveRow(
      semanticLabel: _songLabel(song),
      selected: isSelected,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      onTap: _removing ? null : () => _toggleSelected(song, groups),
      child: Row(
        children: [
          KoyzeIcon(
            isSelected
                ? CupertinoIcons.checkmark_square_fill
                : CupertinoIcons.square,
            size: 18,
            color: isSelected ? accent : AppColors.mutedText(context),
          ),
          const SizedBox(width: 10),
          AnimatedIconSwitch(
            icon: isBest
                ? CupertinoIcons.star_fill
                : CupertinoIcons.music_note,
            keyValue: isBest
                ? CupertinoIcons.star_fill
                : CupertinoIcons.music_note,
            size: 16,
            color: isBest ? accentText : AppColors.mutedText(context),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _songLabel(song),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: isBest ? FontWeight.w600 : FontWeight.w400,
                color: AppColors.onScaffold(context),
              ),
            ),
          ),
          if (isBest) ...[
            const SizedBox(width: 8),
            DesktopStatusPill(
              label: S.of(context).keepSuggested,
              color: accent,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBottomActionBar(
    BuildContext context,
    List<DuplicateGroup> groups,
    Set<String> selected,
  ) {
    final accentText = AppColors.accentTextOf(context);
    return GlassSurface(
      style: AppGlassStyle.bar,
      border: Border(
        top: BorderSide(color: AppColors.hairline(context), width: 0.6),
      ),
      child: SafeArea(
        top: false,
        child: ShellContentFrame(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Row(
              children: [
                if (_userSelection != null) ...[
                  CupertinoButton(
                    onPressed: _removing
                        ? null
                        : () {
                            HapticFeedback.selectionClick();
                            setState(() => _userSelection = null);
                          },
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(
                      S.of(context).selectRecommended,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: accentText,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: CupertinoButton(
                    onPressed: _removing || selected.isEmpty
                        ? null
                        : () => _removeSongIds(selected.toList(growable: false)),
                    color: AppColors.error,
                    disabledColor: AppColors.error.withValues(alpha: 0.35),
                    minimumSize: const Size(0, 44),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    borderRadius: BorderRadius.circular(14),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const KoyzeIcon(
                          CupertinoIcons.trash,
                          size: 18,
                          color: CupertinoColors.white,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _removing
                              ? S.of(context).working
                              : S.of(context).removeSelected,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: CupertinoColors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 重复检测仅针对收藏列表。
  List<DuplicateGroup> _detectGroups(List<Playlist> playlists) {
    final favorites = playlists.where((p) => p.id == 'favorites').toList();
    final songs = favorites.isEmpty
        ? const <MusicItem>[]
        : favorites.first.songs;
    final ids = songs.map((s) => s.identityKey).toSet();
    return DuplicateDetector(songs: songs, favoriteIds: ids).detect();
  }

  Set<String> _selectionFor(List<DuplicateGroup> groups) {
    if (_userSelection != null) return _userSelection!;
    return {
      for (final group in groups)
        for (final song in group.redundantSongs) song.identityKey,
    };
  }

  Widget _buildGroup(
    BuildContext context,
    DuplicateGroup group,
    List<DuplicateGroup> groups,
    Set<String> selected,
  ) {
    final groupSelected = [
      for (final song in group.songs)
        if (selected.contains(song.identityKey)) song.identityKey,
    ];
    return GlassSurface(
      style: AppGlassStyle.regular,
      solidBehind: true,
      borderRadius: BorderRadius.circular(18),
      border: Border.fromBorderSide(
        AppGlass.hairline(context, emphasized: false),
      ),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      group.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.cardTitle(AppColors.onScaffold(context)),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      S.of(context).duplicateGroup(group.artist, group.count),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.mutedText(context),
                        fontFeatures: AppText.tabular,
                      ),
                    ),
                  ],
                ),
              ),
              FxIconButton(
                tooltip: S.of(context).play,
                icon: KoyzeIcon(
                  CupertinoIcons.play_fill,
                  size: 22,
                  color: AppColors.accentTextOf(context),
                ),
                onPressed: () => ref
                    .read(playerServiceProvider)
                    .playPlaylist(
                      group.songs,
                      index: 0,
                      manualPlayName: group.songs.first.name,
                    ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          CupertinoDivider(
            height: 1,
            thickness: 0.6,
            color: AppColors.hairline(context),
          ),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, constraints) {
              final size = MediaQuery.sizeOf(context);
              final landscape = size.width > size.height;
              final itemWidth = landscape
                  ? (constraints.maxWidth - 8) / 2
                  : constraints.maxWidth;
              return Wrap(
                spacing: landscape ? 8 : 0,
                children: [
                  for (final song in group.songs)
                    SizedBox(
                      width: itemWidth,
                      child: _buildSongRow(
                        context,
                        group,
                        song,
                        groups,
                        selected,
                      ),
                    ),
                ],
              );
            },
          ),
          if (groupSelected.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: CupertinoButton(
                onPressed: _removing
                    ? null
                    : () => _removeSongIds(groupSelected),
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const KoyzeIcon(
                      CupertinoIcons.trash,
                      size: 16,
                      color: AppColors.error,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      _removing
                          ? S.of(context).working
                          : S.of(context).removeGroupSelected,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        color: AppColors.error,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSongRow(
    BuildContext context,
    DuplicateGroup group,
    MusicItem song,
    List<DuplicateGroup> groups,
    Set<String> selected,
  ) {
    final isBest = song.identityKey == group.bestSong.identityKey;
    final isSelected = selected.contains(song.identityKey);
    final accent = AppColors.accentOf(context);
    final accentText = AppColors.accentTextOf(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _removing ? null : () => _toggleSelected(song, groups),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 46),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            children: [
              CupertinoCheckbox(
                value: isSelected,
                activeColor: accent,
                onChanged: _removing
                    ? null
                    : (_) => _toggleSelected(song, groups),
              ),
                AnimatedIconSwitch(
                  icon: isBest ? CupertinoIcons.star_fill : CupertinoIcons.music_note,
                  keyValue: isBest
                      ? CupertinoIcons.star_fill
                      : CupertinoIcons.music_note,
                  size: 18,
                  color: isBest ? accentText : AppColors.mutedText(context),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _songLabel(song),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: isBest ? FontWeight.w600 : FontWeight.w400,
                      color: AppColors.onScaffold(context),
                    ),
                  ),
                ),
                if (isBest) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      S.of(context).keepSuggested,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: accentText,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
    );
  }

  String _songLabel(MusicItem song) {
    final platform = song.platform.toUpperCase();
    return '${song.name} · $platform'
        '${(song.lyricsUrl?.isNotEmpty ?? false) ? S.of(context).hasLyricsMark : ''}';
  }

  void _toggleSelected(MusicItem song, List<DuplicateGroup> groups) {
    HapticFeedback.selectionClick();
    setState(() {
      final next = {..._selectionFor(groups)};
      if (!next.add(song.identityKey)) {
        next.remove(song.identityKey);
      }
      _userSelection = next;
    });
  }

  Future<void> _removeSongIds(List<String> songIds) async {
    if (songIds.isEmpty) return;
    setState(() => _removing = true);
    try {
      final service = ref.read(playlistServiceProvider);
      final removed = await service.removeSongsFromPlaylist(
        'favorites',
        songIds,
      );
      if (!mounted) return;
      setState(() {
        final leftover = _userSelection;
        if (leftover != null) {
          leftover.removeAll(songIds);
          if (leftover.isEmpty) _userSelection = null;
        }
      });
      showAppNotification(
        S.of(context).removedDuplicates(removed),
        type: AppNotificationType.success,
      );
    } catch (e) {
      if (!mounted) return;
      showAppNotification(
        '${S.of(context).removeFailed}: $e',
        type: AppNotificationType.error,
      );
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }
}
