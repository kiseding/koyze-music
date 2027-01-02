import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/leaderboard/presentation/leaderboard_provider.dart'
    show platformDisplayNamesProvider;
import '../../features/player/domain/music_item.dart';
import '../../features/playlist/presentation/playlist_provider.dart'
    show favoriteSongsProvider, isFavoriteMusic;
import '../../l10n/app_strings.dart';
import '../../router/app_routes.dart';
import '../text/artist_names.dart';
import '../theme/app_colors.dart';
import '../theme/desktop_type.dart';
import '../theme/app_tokens.dart';
import 'desktop_song_context_menu.dart';
import 'favorite_button.dart';
import 'koyze_icon.dart';
import 'koyze_song_tile.dart' show formatSongDuration, watchIsCurrentSong;
import 'root_shell_layout.dart';
import 'song_artwork.dart';
import 'tv_focusable.dart';

/// 桌面端曲目表可排序的属性列。
enum DesktopSongSortColumn { title, artist, album, source, duration }

/// 桌面端曲目表当前排序状态（null 表示默认原始顺序）。
class DesktopSongSort {
  const DesktopSongSort({required this.column, this.ascending = true});

  final DesktopSongSortColumn column;
  final bool ascending;

  /// 点击同一列：升序 → 降序 → 恢复默认；点击新列：升序。
  static DesktopSongSort? toggle(
    DesktopSongSort? current,
    DesktopSongSortColumn column,
  ) {
    if (current == null || current.column != column) {
      return DesktopSongSort(column: column, ascending: true);
    }
    if (current.ascending) {
      return DesktopSongSort(column: column, ascending: false);
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is DesktopSongSort &&
      other.column == column &&
      other.ascending == ascending;

  @override
  int get hashCode => Object.hash(column, ascending);
}

/// 按 [DesktopSongSort] 对桌面端曲目表做非破坏性视图排序；`sort == null` 时返回原顺序。
List<MusicItem> applyDesktopSongSort(
  List<MusicItem> songs,
  DesktopSongSort? sort, {
  Map<String, String> platformNames = const <String, String>{},
}) {
  if (sort == null || songs.length <= 1) return songs;
  final sorted = List<MusicItem>.of(songs);
  sorted.sort((a, b) {
    int cmp;
    switch (sort.column) {
      case DesktopSongSortColumn.title:
        cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      case DesktopSongSortColumn.artist:
        cmp = a.singer.toLowerCase().compareTo(b.singer.toLowerCase());
      case DesktopSongSortColumn.album:
        cmp = a.album.toLowerCase().compareTo(b.album.toLowerCase());
      case DesktopSongSortColumn.source:
        final sa = (platformNames[a.platform] ?? a.platform).toLowerCase();
        final sb = (platformNames[b.platform] ?? b.platform).toLowerCase();
        cmp = sa.compareTo(sb);
      case DesktopSongSortColumn.duration:
        final da = a.effectiveDuration.inMilliseconds;
        final db = b.effectiveDuration.inMilliseconds;
        if (da <= 0 && db <= 0) {
          cmp = 0;
        } else if (da <= 0) {
          return 1;
        } else if (db <= 0) {
          return -1;
        } else {
          cmp = da.compareTo(db);
        }
    }
    if (cmp == 0) {
      cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    }
    return sort.ascending ? cmp : -cmp;
  });
  return sorted;
}

// 按可见列数保存本次会话的分配比例，窗口缩放时先保留每列的最小宽度。
final _columnShares = StateProvider.family<List<double>?, int>(
  (ref, count) => null,
);

class _ColumnGrip extends StatefulWidget {
  const _ColumnGrip({required this.resize, required this.reset});
  final ValueChanged<double> resize;
  final VoidCallback reset;

  @override
  State<_ColumnGrip> createState() => _ColumnGripState();
}

class _ColumnGripState extends State<_ColumnGrip> {
  bool hovered = false;
  bool dragging = false;

  @override
  Widget build(BuildContext context) {
    final active = hovered || dragging;
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      onEnter: (_) => setState(() => hovered = true),
      onExit: (_) => setState(() => hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onDoubleTap: widget.reset,
        onHorizontalDragStart: (_) => setState(() => dragging = true),
        onHorizontalDragEnd: (_) => setState(() => dragging = false),
        onHorizontalDragCancel: () => setState(() => dragging = false),
        onHorizontalDragUpdate: (event) => widget.resize(event.delta.dx),
        child: SizedBox(
          width: 12,
          height: 24,
          child: Center(
            child: Container(
              width: active ? 2 : 1,
              height: active ? 20 : 14,
              color: active
                  ? AppColors.accentOf(context)
                  : AppColors.onScaffold(context).withValues(alpha: 0.10),
            ),
          ),
        ),
      ),
    );
  }
}

/// 桌面端歌单 / 榜单 / 专辑详情页统一使用的原生单列曲目表格：
/// 对齐表头与列宽（# / 歌曲 / 歌手 / 专辑 / 来源 / 操作·时长），
/// 舒适字号（歌名 14.5、歌手 13.5、专辑/时长 13、表头 12.5、封面 40×40、行高 58dp），
/// 支持点击表头属性栏切换排序、点击歌手进详情、悬停播放与收藏、右键完整上下文菜单及窄窗渐进隐藏次要列。
class DesktopSongTable extends ConsumerWidget {
  const DesktopSongTable({
    super.key,
    required this.songs,
    required this.topInset,
    required this.onTapSong,
    this.scrollController,
    this.storageKey,
    this.bottomPadding,
    this.footer,
    this.firstRowBuilder,
    this.rankOffset = 0,
    this.highlightTopThree = false,
    this.focusedSongId,
    this.isSelectionMode = false,
    this.selectedIds = const {},
    this.allFavorited = false,
    this.favoriteSongs,
    this.busyIndex,
    this.onRemoveSong,
    this.removeLabel = '从歌单移除',
    this.removeIcon = CupertinoIcons.minus_circle,
    this.subtitleFor,
    this.scrollHeader,
    this.onPlayFromContextMenu,
    this.sort,
    this.onSortChanged,
  });

  final List<MusicItem> songs;
  final double topInset;
  final ValueChanged<int> onTapSong;
  final ScrollController? scrollController;
  final Key? storageKey;
  final double? bottomPadding;
  final Widget? footer;
  final Widget Function(Widget row)? firstRowBuilder;
  final int rankOffset;
  final bool highlightTopThree;
  final String? focusedSongId;
  final bool isSelectionMode;
  final Set<String> selectedIds;
  final bool allFavorited;
  final List<MusicItem>? favoriteSongs;
  final int? busyIndex;
  final ValueChanged<int>? onRemoveSong;
  final String removeLabel;
  final IconData removeIcon;
  final String Function(MusicItem)? subtitleFor;
  final Widget? scrollHeader;
  final ValueChanged<int>? onPlayFromContextMenu;
  final DesktopSongSort? sort;
  final ValueChanged<DesktopSongSort?>? onSortChanged;

  static const double rowExtent = 58.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platformNames = ref.watch(platformDisplayNamesProvider);
    final resolvedFavorites =
        favoriteSongs ??
        (allFavorited
            ? const <MusicItem>[]
            : ref.watch(favoriteSongsProvider).valueOrNull ??
                  const <MusicItem>[]);
    final obscuredBottom = RootShellLayout.obscuredBottomOf(context);
    final mediaBottom = MediaQuery.paddingOf(context).bottom;
    final resolvedBottomPad =
        bottomPadding ??
        ((obscuredBottom > mediaBottom ? obscuredBottom : mediaBottom) + 24);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final hPad = maxW >= 1040 ? 32.0 : (maxW >= 680 ? 22.0 : 14.0);
        final contentW = (maxW.clamp(0.0, 1280.0) - hPad * 2).clamp(
          0.0,
          1280.0,
        );
        final showAlbum = contentW >= 640;
        final showSource = contentW >= 820;

        final minimum = <double>[
          110,
          66,
          if (showAlbum) 68,
          if (showSource) 54,
        ];
        final count = minimum.length;
        // 两侧行内边距、序号、列间距和尾部操作区与下方 Row 保持一致。
        final available =
            contentW -
            20 -
            38 -
            10 -
            12 * (count - 1) -
            10 -
            (isSelectionMode ? 58 : 124);
        final spare = available - minimum.reduce((a, b) => a + b);
        final isTv = DesktopShellScope.isTvOf(context);
        final resizable = spare > 0 && !isTv;
        final unit = (available - (showSource ? 74 : 0)) / (showAlbum ? 11 : 8);
        final defaults = <double>[
          5 * unit,
          3 * unit,
          if (showAlbum) 3 * unit,
          if (showSource) 74,
        ];
        final provider = _columnShares(count);
        return Consumer(
          builder: (context, ref, _) {
            final shares = resizable ? ref.watch(provider) : null;
            final flex = List<int>.generate(count, (i) {
              final width = shares == null
                  ? defaults[i]
                  : minimum[i] + shares[i] * spare;
              return (width * 100).round().clamp(1, 128000);
            });
            Widget divider(int left) {
              if (!resizable) return const SizedBox(width: 12);
              return _ColumnGrip(
                reset: () => ref.read(provider.notifier).state = null,
                resize: (dx) {
                  final next =
                      ref.read(provider)?.toList() ??
                      List<double>.generate(
                        count,
                        (i) => (defaults[i] - minimum[i]) / spare,
                      );
                  final delta = (dx / spare).clamp(-next[left], next[left + 1]);
                  next[left] += delta;
                  next[left + 1] -= delta;
                  ref.read(provider.notifier).state = next;
                },
              );
            }

            final header = Container(
              margin: EdgeInsets.symmetric(horizontal: hPad),
              decoration: BoxDecoration(
                color: AppColors.onScaffold(
                  context,
                ).withValues(alpha: AppColors.isDark(context) ? 0.07 : 0.04),
                borderRadius: BorderRadius.circular(6),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              child: Row(
                children: [
                  SizedBox(
                    width: 38,
                    child: Center(
                      child: onSortChanged != null && sort != null
                          ? TvFocusable(
                              semanticLabel: '恢复默认排序',
                              onTap: () => onSortChanged!(null),
                              child: Center(
                                child: Text(
                                  '#',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.mutedText(context),
                                  ),
                                ),
                              ),
                            )
                          : Text(
                              '#',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.mutedText(context),
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: flex[0],
                    child: _SortableHeaderCell(
                      label: '歌曲',
                      column: DesktopSongSortColumn.title,
                      sort: sort,
                      onSortChanged: onSortChanged,
                    ),
                  ),
                  divider(0),
                  Expanded(
                    flex: flex[1],
                    child: _SortableHeaderCell(
                      label: '歌手',
                      column: DesktopSongSortColumn.artist,
                      sort: sort,
                      onSortChanged: onSortChanged,
                    ),
                  ),
                  if (showAlbum) ...[
                    divider(1),
                    Expanded(
                      flex: flex[2],
                      child: _SortableHeaderCell(
                        label: '专辑',
                        column: DesktopSongSortColumn.album,
                        sort: sort,
                        onSortChanged: onSortChanged,
                      ),
                    ),
                  ],
                  if (showSource) ...[
                    divider(2),
                    Expanded(
                      flex: flex[3],
                      child: _SortableHeaderCell(
                        label: '来源',
                        column: DesktopSongSortColumn.source,
                        sort: sort,
                        onSortChanged: onSortChanged,
                      ),
                    ),
                  ],
                  const SizedBox(width: 10),
                  SizedBox(
                    width: isSelectionMode ? 58 : 124,
                    child: _SortableHeaderCell(
                      label: isTv
                          ? S.of(context).songInfoDuration
                          : isSelectionMode
                          ? '时长'
                          : '操作 / 时长',
                      column: DesktopSongSortColumn.duration,
                      sort: sort,
                      onSortChanged: onSortChanged,
                      alignRight: true,
                    ),
                  ),
                ],
              ),
            );
            Widget buildRow(BuildContext context, int index) {
              final song = songs[index];
              final rank = rankOffset + index + 1;
              final focused = focusedSongId != null && song.id == focusedSongId;
              final selected = selectedIds.contains(song.identityKey);
              final platformKey = song.platform.isNotEmpty
                  ? song.platform
                  : song.source;
              final sourceLabel =
                  platformNames[platformKey] ?? platformKey.toUpperCase();
              void openArtist() {
                final artists = splitArtistNames(song.singer);
                if (artists.isEmpty) return;
                context.push(
                  AppRoutes.artistUri(
                    name: artists.first,
                    platform: song.platform,
                    source: song.source,
                  ),
                );
              }

              return _DesktopSongTableRow(
                flex: flex,
                rank: rank,
                highlightRank: highlightTopThree && rank <= 3,
                song: song,
                sourceLabel: sourceLabel,
                subtitle: subtitleFor?.call(song),
                removeIcon: removeIcon,
                showAlbum: showAlbum,
                showSource: showSource,
                focused: focused,
                busy: busyIndex == index,
                isSelectionMode: isSelectionMode,
                selected: selected,
                isFavorite: allFavorited
                    ? true
                    : isFavoriteMusic(song, resolvedFavorites),
                onTap: () => onTapSong(index),
                onTapArtist: openArtist,
                onRemove: onRemoveSong == null
                    ? null
                    : () => onRemoveSong!(index),
                onContextMenu: (pos) => showDesktopSongContextMenu(
                  context: context,
                  ref: ref,
                  globalPosition: pos,
                  song: song,
                  onArtist: openArtist,
                  removeLabel: removeLabel,
                  onRemove: onRemoveSong == null
                      ? null
                      : () => onRemoveSong!(index),
                  onPlay: () => (onPlayFromContextMenu ?? onTapSong)(index),
                ),
              );
            }

            final padding = EdgeInsets.fromLTRB(
              hPad,
              6,
              hPad,
              resolvedBottomPad,
            );
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1280),
                child: ScrollConfiguration(
                  behavior: ScrollConfiguration.of(
                    context,
                  ).copyWith(scrollbars: false),
                  child: scrollHeader != null
                      ? CustomScrollView(
                          key: storageKey,
                          controller: scrollController,
                          slivers: [
                            SliverPadding(
                              padding: EdgeInsets.fromLTRB(
                                hPad,
                                topInset,
                                hPad,
                                0,
                              ),
                              sliver: SliverToBoxAdapter(child: scrollHeader),
                            ),
                            SliverToBoxAdapter(child: header),
                            SliverPadding(
                              padding: padding,
                              sliver: SliverFixedExtentList.builder(
                                itemExtent: rowExtent,
                                itemCount: songs.length,
                                itemBuilder: buildRow,
                              ),
                            ),
                          ],
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            SizedBox(height: topInset),
                            header,
                            Expanded(
                              child: ListView.builder(
                                key: storageKey,
                                controller: scrollController,
                                itemCount: songs.length + (footer == null ? 0 : 1),
                                itemExtent: rowExtent,
                                padding: padding,
                                itemBuilder: (context, index) {
                                  if (index == songs.length) return footer!;
                                  final row = buildRow(context, index);
                                  return index == 0 && firstRowBuilder != null
                                      ? firstRowBuilder!(row)
                                      : row;
                                },
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _DesktopSongTableRow extends ConsumerStatefulWidget {
  const _DesktopSongTableRow({
    required this.rank,
    required this.flex,
    required this.highlightRank,
    required this.song,
    required this.sourceLabel,
    required this.subtitle,
    required this.removeIcon,
    required this.showAlbum,
    required this.showSource,
    required this.focused,
    required this.busy,
    required this.isSelectionMode,
    required this.selected,
    required this.isFavorite,
    required this.onTap,
    required this.onTapArtist,
    required this.onContextMenu,
    this.onRemove,
  });

  final int rank;
  final List<int> flex;
  final bool highlightRank;
  final MusicItem song;
  final String sourceLabel;
  final String? subtitle;
  final IconData removeIcon;
  final bool showAlbum;
  final bool showSource;
  final bool focused;
  final bool busy;
  final bool isSelectionMode;
  final bool selected;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onTapArtist;
  final ValueChanged<Offset> onContextMenu;
  final VoidCallback? onRemove;

  @override
  ConsumerState<_DesktopSongTableRow> createState() =>
      _DesktopSongTableRowState();
}

class _DesktopSongTableRowState extends ConsumerState<_DesktopSongTableRow> {
  bool _hoverArtist = false;

  @override
  Widget build(BuildContext context) {
    final desktopType = DesktopType.enabled(context);
    final metadataHeight =
        desktopType ? DesktopType.height(context, 13, 1.35) : null;
    final isPlaying = watchIsCurrentSong(ref, widget.song);
    final accent = AppColors.accentOf(context);
    final duration = formatSongDuration(widget.song.effectiveDuration);

    return TvFocusable(
      semanticLabel: widget.song.name,
      onTap: widget.onTap,
      onContextMenu: widget.isSelectionMode ? null : widget.onContextMenu,
      borderRadius: BorderRadius.circular(10),
      builder: (context, hasFocus, hovered) {
        final active = hasFocus || hovered;
        final showFav = active || isPlaying || widget.isFavorite;
        final showExtra = active || isPlaying;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: isPlaying || widget.focused
                ? accent.withValues(alpha: 0.13)
                : (widget.selected
                      ? accent.withValues(alpha: 0.10)
                      : (active
                            ? AppColors.fill(context)
                            : const Color(0x00000000))),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              // 序号 / 播放态 / 加载态 / 多选框
              SizedBox(
                width: 38,
                child: Center(
                  child: widget.isSelectionMode
                      ? ExcludeFocus(
                          excluding: DesktopShellScope.isTvOf(context),
                          child: CupertinoCheckbox(
                            value: widget.selected,
                            activeColor: accent,
                            onChanged: (_) => widget.onTap(),
                          ),
                        )
                      : widget.busy
                      ? const CupertinoActivityIndicator(radius: 8)
                      : isPlaying
                      ? KoyzeIcon(
                          CupertinoIcons.waveform,
                          size: 15,
                          color: accent,
                        )
                      : (active
                            ? KoyzeIcon(
                                CupertinoIcons.play_fill,
                                size: 14,
                                color: accent,
                              )
                            : Text(
                                '${widget.rank}',
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: widget.highlightRank
                                      ? FontWeight.w800
                                      : FontWeight.w500,
                                  fontFeatures: AppText.tabular,
                                  color: widget.highlightRank
                                      ? accent
                                      : AppColors.mutedText(context),
                                ),
                              )),
                ),
              ),
              const SizedBox(width: 10),
              // 封面 + 歌名
              Expanded(
                flex: widget.flex[0],
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SongArtwork(
                        widget.song,
                        width: 40,
                        height: 40,
                        cacheWidth: 112,
                        deferDuringEntrance: false,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Flexible(
                            child: Text(
                              widget.song.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: desktopType ? 14 : 14.5,
                                fontWeight: desktopType
                                    ? FontWeight.w500
                                    : FontWeight.w600,
                                height: desktopType
                                    ? DesktopType.height(context, 14, 1.35)
                                    : null,
                                color: isPlaying
                                    ? accent
                                    : AppColors.onScaffold(context),
                              ),
                            ),
                          ),
                          if (widget.subtitle?.isNotEmpty == true)
                            Flexible(
                              child: Text(
                                widget.subtitle!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: AppColors.mutedText(context),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              // 歌手列（可点击进歌手详情）
              Expanded(
                flex: widget.flex[1],
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    onEnter: (_) => setState(() => _hoverArtist = true),
                    onExit: (_) => setState(() => _hoverArtist = false),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: widget.onTapArtist,
                      child: Text(
                        widget.song.singer,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: desktopType ? 13 : 13.5,
                          fontWeight: desktopType ? FontWeight.w400 : null,
                          height: metadataHeight,
                          color: _hoverArtist
                              ? accent
                              : AppColors.secondaryText(context),
                          decoration: _hoverArtist
                              ? TextDecoration.underline
                              : TextDecoration.none,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // 专辑列
              if (widget.showAlbum) ...[
                const SizedBox(width: 12),
                Expanded(
                  flex: widget.flex[2],
                  child: Text(
                    widget.song.album.isNotEmpty ? widget.song.album : '—',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: desktopType ? FontWeight.w400 : null,
                      height: metadataHeight,
                      color: AppColors.mutedText(context),
                    ),
                  ),
                ),
              ],
              // 平台来源列
              if (widget.showSource) ...[
                const SizedBox(width: 12),
                Expanded(
                  flex: widget.flex[3],
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: widget.sourceLabel.isNotEmpty
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.card(context),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: AppColors.hairline(
                                  context,
                                ).withValues(alpha: 0.7),
                                width: 0.6,
                              ),
                            ),
                            child: Text(
                              widget.sourceLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w500,
                                color: AppColors.mutedText(context),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ],
              const SizedBox(width: 10),
              // 右侧操作 + 时长
              SizedBox(
                width: widget.isSelectionMode ? 58 : 124,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (hasFocus && !widget.isSelectionMode)
                      SizedBox(
                        width: 64,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            S.of(context).tvSongMenuHint,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.secondaryText(context),
                            ),
                          ),
                        ),
                      )
                    else if (!widget.isSelectionMode) ...[
                      IgnorePointer(
                        ignoring: !showFav,
                        child: Opacity(
                          opacity: showFav ? 1.0 : 0.0,
                          child: FavoriteButton(
                            song: widget.song,
                            isFavorite: widget.isFavorite,
                            iconSize: 16.5,
                            buttonExtent: 28,
                          ),
                        ),
                      ),
                      IgnorePointer(
                        ignoring: !showExtra,
                        child: Opacity(
                          opacity: showExtra ? 1.0 : 0.0,
                          child: Builder(
                            builder: (btnCtx) => GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                if (widget.onRemove != null) {
                                  widget.onRemove!();
                                  return;
                                }
                                final box =
                                    btnCtx.findRenderObject() as RenderBox?;
                                if (box == null) return;
                                final pos = box.localToGlobal(
                                  box.size.center(Offset.zero),
                                );
                                widget.onContextMenu(pos);
                              },
                              child: SizedBox(
                                width: 28,
                                height: 28,
                                child: Center(
                                  child: KoyzeIcon(
                                    widget.onRemove != null
                                        ? widget.removeIcon
                                        : CupertinoIcons.ellipsis,
                                    size: 16,
                                    color: AppColors.mutedText(context),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    SizedBox(
                      width: 54,
                      child: Text(
                        duration.isNotEmpty ? duration : '—',
                        maxLines: 1,
                        softWrap: false,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 13,
                          fontFeatures: AppText.tabular,
                          color: AppColors.mutedText(context),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SortableHeaderCell extends StatelessWidget {
  const _SortableHeaderCell({
    required this.label,
    required this.column,
    required this.sort,
    required this.onSortChanged,
    this.alignRight = false,
  });

  final String label;
  final DesktopSongSortColumn column;
  final DesktopSongSort? sort;
  final ValueChanged<DesktopSongSort?>? onSortChanged;
  final bool alignRight;

  Widget _buildAligned(BuildContext context, {required bool highlighted}) {
    final active = sort?.column == column;
    final ascending = sort?.ascending ?? true;
    final interactive = onSortChanged != null;
    final accentText = AppColors.accentTextOf(context);
    final muted = AppColors.secondaryText(context);
    final on = AppColors.onScaffold(context);
    final textColor = active
        ? accentText
        : (highlighted && interactive ? on : muted);

    return Align(
      alignment: alignRight ? Alignment.centerRight : Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                color: textColor,
              ),
            ),
          ),
          if (active) ...[
            const SizedBox(width: 4),
            KoyzeIcon(
              ascending
                  ? CupertinoIcons.chevron_up
                  : CupertinoIcons.chevron_down,
              size: 11,
              fontWeight: FontWeight.w700,
              color: accentText,
            ),
          ] else if (highlighted && interactive) ...[
            const SizedBox(width: 4),
            KoyzeIcon(
              CupertinoIcons.chevron_up,
              size: 10.5,
              color: muted.withValues(alpha: 0.60),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTv = DesktopShellScope.isTvOf(context);
    if (onSortChanged == null) {
      final cell = _buildAligned(context, highlighted: false);
      return isTv ? SizedBox(height: 30, child: cell) : cell;
    }
    return TvFocusable(
      semanticLabel: isTv ? label : null,
      onTap: () => onSortChanged!(DesktopSongSort.toggle(sort, column)),
      borderRadius: BorderRadius.circular(6),
      builder: (context, focused, hovered) => Padding(
        padding: isTv
            ? const EdgeInsets.symmetric(vertical: 9, horizontal: 4)
            : const EdgeInsets.symmetric(vertical: 2),
        child: _buildAligned(context, highlighted: focused || hovered),
      ),
    );
  }
}
