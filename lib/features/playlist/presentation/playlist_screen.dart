import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../l10n/app_strings.dart';
import '../../../core/animations/micro_animations.dart';
import '../../../core/motion/motion_tokens.dart';
import '../../../core/music_source/platform/imported_platform_store.dart';
import '../../../core/widgets/platform_icon.dart';
import '../../../core/widgets/pressable.dart';
import '../../../core/widgets/frosted_tab_header.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/platform_colors.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/auto_text_input.dart';
import '../../../core/widgets/card_play_button.dart';
import '../../../core/widgets/artwork_collage.dart';
import '../../../core/widgets/artwork_image.dart';
import '../../../core/widgets/empty_widget.dart';
import '../../../core/widgets/koyze_song_tile.dart';
import '../../../core/widgets/origo_chrome.dart';
import '../domain/playlist.dart';
import '../domain/m3u_import.dart';
import '../domain/m3u_playlist.dart';
import '../domain/playlist_import_service.dart';
import '../domain/text_playlist.dart';
import '../domain/playlist_service.dart';
import '../../player/domain/music_item.dart';
import '../../local_music/presentation/local_music_provider.dart';
import '../../search/presentation/search_provider.dart';
import 'playlist_playback.dart';
import 'playlist_provider.dart';
import 'smart_playlists_sheet.dart';
import '../../player/presentation/player_provider.dart';
import '../../recommend/presentation/recommendation_provider.dart';
import '../../nas/presentation/nas_provider.dart';
import '../../subsonic/presentation/subsonic_provider.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/koyze_modal.dart';
import '../../../core/widgets/koyze_sheet.dart';
import '../../../core/widgets/loading_widget.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
enum PlaylistSortMode { recent, name, songCount }

class PlaylistScreen extends ConsumerStatefulWidget {
  const PlaylistScreen({super.key, this.standalone = false});

  final bool standalone;

  /// 供桌面端侧栏等外部入口直接唤起统一的「导入歌单」弹窗（链接导入 / M3U 文件导入）。
  static Future<void> showImportPlaylistDialog(
    BuildContext context,
    WidgetRef ref,
  ) => _PlaylistScreenState._showImportDialog(context, ref);

  /// 供桌面端侧栏等外部入口直接唤起统一的「新建歌单」弹窗。
  static Future<void> showCreatePlaylistDialog(
    BuildContext context,
    WidgetRef ref,
  ) => _PlaylistScreenState._showCreateDialog(context, ref);

  @override
  ConsumerState<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends ConsumerState<PlaylistScreen> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  PlaylistSortMode _sortMode = PlaylistSortMode.recent;
  bool _smartExpanded = false;

  String get _searchQuery => _searchController.text;

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  List<Playlist> _filterAndSort(List<Playlist> playlists) {
    // 系统歌单：我喜欢 / 最近播放 / 本地音乐 单独展示，不进普通列表
    var filtered = playlists
        .where(
          (p) => p.id != 'favorites' && p.id != 'recent' && p.id != 'local',
        )
        .toList();

    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      filtered = filtered.where((p) {
        if (p.name.toLowerCase().contains(q)) return true;
        if ((p.description ?? '').toLowerCase().contains(q)) return true;
        return false;
      }).toList();
    }

    switch (_sortMode) {
      case PlaylistSortMode.name:
        filtered.sort((a, b) => a.name.compareTo(b.name));
      case PlaylistSortMode.songCount:
        filtered.sort((a, b) => b.songCount.compareTo(a.songCount));
      case PlaylistSortMode.recent:
        break;
    }

    return filtered;
  }

  /// 在库中按歌曲搜索：返回 (playlist, song, index)
  @override
  Widget build(BuildContext context) {
    final playlists = ref.watch(playlistsProvider);
    final playlistService = ref.watch(playlistServiceProvider);
    final favorites = playlistService.favorites;
    final local = playlistService.local;
    final playerService = ref.watch(playerServiceProvider);
    final filteredPlaylists = _filterAndSort(playlists);
    final songSearch = _searchQuery.isEmpty
        ? null
        : ref.watch(playlistSongSearchProvider(_searchQuery));
    final songHits = songSearch?.valueOrNull ?? const <PlaylistSongMatch>[];

    final bodyItems = _bodyItems(
      songHits: songHits,
      filteredPlaylists: filteredPlaylists,
      isLoading: songSearch?.isLoading ?? false,
    );
    final s = S.of(context);
    final isLandscapeShell = RootShellLayout.usesSideNavigationOf(context);
    if (isLandscapeShell && !widget.standalone && filteredPlaylists.isEmpty) {
      ref.watch(playlistRecentRevisionProvider);
    }
    void openImport() => _showImportDialog(context, ref);
    // 搜索块总高：46 输入框 + 10 上内边距 + 12 下内边距。
    const searchBlockHeight = 68.0;
    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: widget.standalone
          ? KoyzePageAppBar(
              title: s.playlists,
              actions: [
                FxIconButton(
                  icon: KoyzeIcon(
                    CupertinoIcons.text_badge_plus,
                    color: AppColors.onScaffold(context),
                  ),
                  tooltip: s.importPlaylist,
                  onPressed: openImport,
                ),
              ],
            )
          : null,
      // 主壳已固定预留底部导航和迷你播放器；键盘直接覆盖它们，避免重复预留空白。
      resizeToAvoidBottomInset: widget.standalone,
      child: Builder(
          builder: (bodyContext) {
            final headerInset = widget.standalone
                ? koyzeAppBarExtent(bodyContext)
                : (isLandscapeShell
                      ? landscapeFramelessTopInset(context)
                      : FrostedTabHeader.extent(context));
            final bottomInset = widget.standalone
                ? MediaQuery.paddingOf(bodyContext).bottom + 16
                : RootShellLayout.obscuredBottomOf(context);
            final searchBar = SizedBox(
              height: 46,
              // 玻璃条保持独立采样：仓库的回归测试把「列表滚到搜索框
              // 背后时，框内像素要跟着虚化档变化」写成了硬要求，改成
              // 不采样的凹槽会让这条要求失效，所以这里不跟风改材质。
              child: OrigoChromeSurface(
                borderRadius: BorderRadius.circular(16),
                style: AppGlassStyle.bar,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                // 与首页搜索入口保持同一条玻璃材质；这里背后会有列表滚过，
                // 所以单独采样，避免和列表/顶栏共用采样键。
                shareBackdrop: false,
                child: Row(
                  children: [
                    KoyzeIcon(
                      CupertinoIcons.search,
                      size: 19,
                      color: AppColors.secondaryText(context),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: CupertinoTextField(
                        controller: _searchController,
                        focusNode: _searchFocus,
                        style: TextStyle(
                          color: AppColors.onScaffold(context),
                          fontSize: 14,
                        ),
                        // 延迟过滤，避免每个字符整页 rebuild 抢焦点
                        onChanged: (_) {
                          Future.microtask(() {
                            if (mounted) setState(() {});
                          });
                        },
                        textInputAction: TextInputAction.search,
                        decoration: null,
                        padding: EdgeInsets.zero,
                        placeholder: S.of(context).searchLibraryHint,
                        placeholderStyle: TextStyle(
                          color: AppColors.secondaryText(context),
                          fontSize: 14,
                        ),
                      ),
                    ),
                    if (_searchQuery.isNotEmpty)
                      FxIconButton(
                        tooltip: S.of(context).clearSearch,
                        icon: KoyzeIcon(
                          CupertinoIcons.xmark,
                          size: 17,
                          color: AppColors.secondaryText(context),
                        ),
                        onPressed: () {
                          _searchController.clear();
                          setState(() {});
                        },
                      ),
                  ],
                ),
              ),
            );

            // 横屏侧栏且无搜索词时：采用全宽自适应 Bento 网格——
            // 无自建歌单时 5 张内置卡铺满「上 2 主推 + 下 3 等宽」不留右半空洞，
            // 也不显示空的自定义栏；有自建歌单时内置卡在上方紧凑展开（超宽屏单行 5 列、
            // 常规横屏 2+3），下方全宽 2–4 列展示自建歌单。
            final showLandscapeBento =
                isLandscapeShell && !widget.standalone && _searchQuery.isEmpty;

            return Stack(
              children: [
                if (!widget.standalone)
                  RootHeaderPublisher(
                    index: 2,
                    title: s.playlists,
                    actions: [
                      FrostedHeaderButton(
                        icon: CupertinoIcons.text_badge_plus,
                        label: s.importAction,
                        semanticLabel: s.importPlaylist,
                        onTap: openImport,
                      ),
                    ],
                  ),
                if (showLandscapeBento)
                  ShellContentFrame(
                    maxWidth: 1180,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final innerWidth = constraints.maxWidth - 32;
                        final hasCustom = filteredPlaylists.isNotEmpty;
                        final customCols = innerWidth >= 1200
                            ? 4
                            : (innerWidth >= 820
                                  ? 3
                                  : (innerWidth >= 440 ? 2 : 1));
                        // 1.0x 原生 1920×720 等高宽屏下若无自建歌单，内置卡下方
                        // 会有约 380pt 空域：就地承接最近/收藏的真实曲目做「快速续播」
                        // 多列卡片，绝不留大片空白，也绝不显示空自定义歌单占位栏。
                        final recent = playlistService.recent;
                        final quickResumePlaylist = !hasCustom
                            ? (recent != null && recent.songs.isNotEmpty
                                  ? recent
                                  : (favorites != null &&
                                            favorites.songs.isNotEmpty
                                        ? favorites
                                        : (local != null &&
                                                  local.songs.isNotEmpty
                                              ? local
                                              : null)))
                            : null;
                        final showQuickResume =
                            quickResumePlaylist != null &&
                            innerWidth >= 880 &&
                            constraints.maxHeight >= 460;
                        final customRows = <_PlaylistBodyItem>[
                          if (hasCustom) ...[
                            const _BodyGap(18),
                            _BodyHeader(
                              title: S.of(context).customPlaylists,
                              trailing: true,
                            ),
                            const _BodyGap(10),
                            if (customCols >= 3)
                              for (
                                var i = 0;
                                i < filteredPlaylists.length;
                                i += customCols
                              )
                                _BodyPlaylistRow(
                                  filteredPlaylists.sublist(
                                    i,
                                    (i + customCols).clamp(
                                      0,
                                      filteredPlaylists.length,
                                    ),
                                  ),
                                  customCols,
                                )
                            else if (customCols == 2)
                              for (
                                var i = 0;
                                i < filteredPlaylists.length;
                                i += 2
                              )
                                _BodyPlaylistPair(
                                  filteredPlaylists[i],
                                  i + 1 < filteredPlaylists.length
                                      ? filteredPlaylists[i + 1]
                                      : null,
                                )
                            else
                              for (final p in filteredPlaylists)
                                _BodyPlaylistItem(p),
                          ],
                        ];
                        final itemCount =
                            1 + customRows.length + (showQuickResume ? 1 : 0);
                        return ListView.builder(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            headerInset + 60,
                            16,
                            bottomInset,
                          ),
                          keyboardDismissBehavior:
                              ScrollViewKeyboardDismissBehavior.onDrag,
                          itemCount: itemCount,
                          itemBuilder: (context, index) {
                            if (index == 0) {
                              return _buildPresetGrid(
                                playerService,
                                landscape: true,
                                hasCustom: hasCustom,
                                favorites: favorites,
                                local: local,
                              );
                            }
                            if (showQuickResume && index == 1) {
                              return _buildLandscapeQuickResumeShelf(
                                context,
                                ref,
                                playlist: quickResumePlaylist,
                                innerWidth: innerWidth,
                              );
                            }
                            return _buildBodyItem(
                              context,
                              ref,
                              playerService,
                              customRows[index - 1],
                              favorites: favorites,
                              local: local,
                            );
                          },
                        );
                      },
                    ),
                  )
                else
                  ShellContentFrame(
                    maxWidth: isLandscapeShell ? 1180 : null,
                    child: ListView.builder(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        headerInset + searchBlockHeight,
                        16,
                        bottomInset,
                      ),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: bodyItems.length,
                      itemBuilder: (context, index) => _buildBodyItem(
                        context,
                        ref,
                        playerService,
                        bodyItems[index],
                        favorites: favorites,
                        local: local,
                      ),
                    ),
                  ),
                Positioned(
                  top: isLandscapeShell && !widget.standalone ? 0 : headerInset,
                  left: 0,
                  right: 0,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: isLandscapeShell && !widget.standalone
                          ? AppColors.scaffold(context)
                          : const Color(0x00000000),
                    ),
                    child: ShellContentFrame(
                      maxWidth: isLandscapeShell ? 1180 : null,
                      child: Padding(
                        // 与卡片左边缘同一条线（16）；横屏无顶栏时由顶部安全呼吸区
                        // 统一撑开（1.0x 为 34dp），滚动内容不会穿透顶部呼吸区。
                        padding: EdgeInsets.fromLTRB(
                          16,
                          isLandscapeShell && !widget.standalone
                              ? headerInset
                              : 10,
                          16,
                          12,
                        ),
                        child: isLandscapeShell && !widget.standalone
                            ? LayoutBuilder(
                                builder: (context, barBox) {
                                  final compactActions = barBox.maxWidth < 460;
                                  return Row(
                                    children: [
                                      Expanded(child: searchBar),
                                      SizedBox(width: compactActions ? 8 : 10),
                                      FrostedHeaderButton(
                                        icon: CupertinoIcons.add,
                                        label: compactActions ? null : s.create,
                                        semanticLabel: s.createPlaylist,
                                        onTap: () =>
                                            _showCreateDialog(context, ref),
                                      ),
                                    ],
                                  );
                                },
                              )
                            : searchBar,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
    );
  }

  void _openPlaylist(
    BuildContext context,
    Playlist playlist, {
    String? focusSongId,
  }) {
    context.pushNamed(
      'playlistDetail',
      pathParameters: {'playlistId': playlist.id},
      queryParameters: {if (focusSongId != null) 'focusSongId': focusSongId},
    );
  }

  /// 列表项的轻量描述：只有 itemBuilder 真正命中时才会构建对应 widget，
  /// 屏幕外的歌单/歌曲搜索命中不会被渲染。
  List<_PlaylistBodyItem> _bodyItems({
    required List<PlaylistSongMatch> songHits,
    required List<Playlist> filteredPlaylists,
    required bool isLoading,
  }) {
    final size = MediaQuery.sizeOf(context);
    final twoColPlaylists = size.width >= 480;
    List<_PlaylistBodyItem> playlistRows(List<Playlist> list) {
      if (!twoColPlaylists) {
        return [for (final playlist in list) _BodyPlaylistItem(playlist)];
      }
      final rows = <_PlaylistBodyItem>[];
      for (var i = 0; i < list.length; i += 2) {
        rows.add(
          _BodyPlaylistPair(list[i], i + 1 < list.length ? list[i + 1] : null),
        );
      }
      return rows;
    }

    if (_searchQuery.isEmpty) {
      return [
        const _BodyPresetGrid(),
        const _BodyGap(24),
        _BodyHeader(title: S.of(context).customPlaylists, trailing: true),
        if (filteredPlaylists.isNotEmpty) ...[
          const _BodyGap(12),
          ...playlistRows(filteredPlaylists),
        ],
      ];
    }
    final items = <_PlaylistBodyItem>[
      if (isLoading) const _BodyLoading(),
      if (songHits.isNotEmpty) ...[
        _BodyHeader(
          title: S.of(context).songsHeader(songHits.length),
          trailing: false,
        ),
        const _BodyGap(8),
        for (final hit in songHits) _BodySongHitItem(hit),
        const _BodyGap(16),
      ],
      if (filteredPlaylists.isNotEmpty) ...[
        _BodyHeader(
          title: S.of(context).playlistsHeader(filteredPlaylists.length),
          trailing: false,
        ),
        const _BodyGap(8),
        ...playlistRows(filteredPlaylists),
      ],
      if (songHits.isEmpty && filteredPlaylists.isEmpty)
        const _BodyEmptyResult(),
    ];
    if (size.width <= size.height) return items;
    final rows = <_PlaylistBodyItem>[];
    for (var index = 0; index < items.length; index++) {
      final item = items[index];
      if (item is! _BodySongHitItem) {
        rows.add(item);
        continue;
      }
      final second =
          index + 1 < items.length && items[index + 1] is _BodySongHitItem
          ? (items[++index] as _BodySongHitItem).hit
          : null;
      rows.add(_BodySongHitPair(item.hit, second));
    }
    return rows;
  }

  Widget _buildBodyItem(
    BuildContext context,
    WidgetRef ref,
    dynamic playerService,
    _PlaylistBodyItem item, {
    required Playlist? favorites,
    required Playlist? local,
  }) {
    final sortActive = _sortMode != PlaylistSortMode.recent;
    return switch (item) {
      _BodyPresetGrid() => _buildPresetGrid(
        playerService,
        favorites: favorites,
        local: local,
      ),
      _BodyGap(:final height) => SizedBox(height: height),
      _BodyHeader(:final title, :final trailing) => Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
              color: AppColors.secondaryText(context),
            ),
          ),
          const Spacer(),
          if (trailing) ...[
            FxIconButton(
              tooltip: S.of(context).newPlaylist,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              icon: KoyzeIcon(
                CupertinoIcons.add,
                color: AppColors.secondaryText(context),
                size: 18,
              ),
              onPressed: () => _showCreateDialog(context, ref),
            ),
            const SizedBox(width: 4),
            FxIconButton(
              tooltip: S.of(context).sortPlaylists,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              icon: KoyzeIcon(
                CupertinoIcons.arrow_up_arrow_down,
                color: sortActive
                    ? AppColors.accentTextOf(context)
                    : AppColors.secondaryText(context),
                size: 16.5,
              ),
              onPressed: () => _showSortMenu(context),
            ),
          ],
        ],
      ),
      _BodyPlaylistItem(:final playlist) => _buildPlaylistItem(
        context,
        ref,
        playlist,
      ),
      _BodyPlaylistRow(:final items, :final columns) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < columns; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(
              child: i < items.length
                  ? _buildPlaylistItem(context, ref, items[i])
                  : const SizedBox.shrink(),
            ),
          ],
        ],
      ),
      _BodyPlaylistPair(:final first, :final second) => Row(
        children: [
          Expanded(child: _buildPlaylistItem(context, ref, first)),
          const SizedBox(width: 12),
          Expanded(
            child: second == null
                ? const SizedBox.shrink()
                : _buildPlaylistItem(context, ref, second),
          ),
        ],
      ),
      _BodySongHitItem(:final hit) => _buildSongHitItem(
        context,
        ref,
        hit.playlist,
        hit.song,
        hit.index,
      ),
      _BodySongHitPair(:final first, :final second) => Row(
        children: [
          Expanded(
            child: _buildSongHitItem(
              context,
              ref,
              first.playlist,
              first.song,
              first.index,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: second == null
                ? const SizedBox.shrink()
                : _buildSongHitItem(
                    context,
                    ref,
                    second.playlist,
                    second.song,
                    second.index,
                  ),
          ),
        ],
      ),
      _BodyLoading() => const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: AppLoadingIndicator()),
      ),
      _BodyEmptyResult() => EmptyWidget(
        icon: CupertinoIcons.search,
        message: S.of(context).nothingMatched,
        actionText: S.of(context).clearSearch,
        onAction: () {
          _searchController.clear();
          setState(() {});
        },
      ),
    };
  }

  Widget _buildSongHitItem(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
    MusicItem song,
    int index,
  ) {
    final playlistLabel = S
        .of(context)
        .builtinPlaylistName(playlist.id, playlist.name);
    final subtitle = song.singer.trim().isEmpty
        ? playlistLabel
        : '${song.singer} · $playlistLabel';
    return KoyzeSongTile(
      song: song,
      index: index >= 0 ? index : null,
      subtitle: subtitle,
      playFeedbackOnTap: false,
      margin: const EdgeInsets.only(bottom: 8),
      onTap: () => _openPlaylist(context, playlist, focusSongId: song.id),
      trailing: FxIconButton(
        tooltip: S.of(context).play,
        icon: KoyzeIcon(
          CupertinoIcons.play_fill,
          color: AppColors.accentTextOf(context),
        ),
        onPressed: () => playSavedPlaylist(ref, playlist, startIndex: index),
      ),
    );
  }

  /// 无自建歌单且视口高宽充裕（如 1.0x 原生 1920×720）时的「快速续播」曲目架：
  /// 展示最近播放 / 收藏 / 本地曲库中的前 8–12 首真实可播歌曲，一点即播。
  Widget _buildLandscapeQuickResumeShelf(
    BuildContext context,
    WidgetRef ref, {
    required Playlist playlist,
    required double innerWidth,
  }) {
    final cols = innerWidth >= 1220 ? 4 : (innerWidth >= 880 ? 3 : 2);
    final maxSongs = cols * 3;
    final previewSongs = playlist.songs.take(maxSongs).toList(growable: false);
    if (previewSongs.isEmpty) return const SizedBox.shrink();
    final title = S.of(context).builtinPlaylistName(playlist.id, playlist.name);
    final rows = (previewSongs.length / cols).ceil();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 22),
        Row(
          children: [
            Text(
              title,
              style: TextStyle(
                color: AppColors.secondaryText(context),
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              S.of(context).songCount(playlist.songCount),
              style: TextStyle(
                color: AppColors.mutedText(context),
                fontSize: 12,
                fontFeatures: AppText.tabular,
              ),
            ),
            const Spacer(),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              onPressed: () => _openPlaylist(context, playlist),
              child: Text(
                S.of(context).viewAll,
                style: TextStyle(
                  color: AppColors.accentTextOf(context),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (var r = 0; r < rows; r++) ...[
          if (r > 0) const SizedBox(height: 10),
          Row(
            children: [
              for (var c = 0; c < cols; c++) ...[
                if (c > 0) const SizedBox(width: 12),
                Expanded(
                  child: (r * cols + c) < previewSongs.length
                      ? KoyzeSongTile(
                          song: previewSongs[r * cols + c],
                          index: r * cols + c,
                          showAlbum: false,
                          showDuration: true,
                          margin: EdgeInsets.zero,
                          onTap: () => playSavedPlaylist(
                            ref,
                            playlist,
                            startIndex: r * cols + c,
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  /// 横屏第二行平分剩余卡片，窄屏按一列或两列排。智能歌单始终在末行下方展开。
  Widget _buildPresetGrid(
    dynamic playerService, {
    required Playlist? favorites,
    required Playlist? local,
    bool landscape = false,
    bool hasCustom = false,
  }) {
    return Consumer(
      builder: (context, ref, _) {
        final cards = <Widget>[
          _buildFavoritesCard(context, ref, favorites),
          _buildRecommendCard(context, ref, playerService),
          _buildLocalCard(context, ref, local),
          if (ref.watch(anyNasConnectedProvider))
            _buildSubsonicCard(context, ref),
          Semantics(
            expanded: _smartExpanded,
            child: _buildSmartPlaylistsCard(context),
          ),
        ];
        return LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final singleRow = landscape && hasCustom && width >= 1340;
            final gap = singleRow
                ? 10.0
                : (landscape && width >= 1000 ? 14.0 : 12.0);
            final rows = <List<Widget>>[];
            if (singleRow) {
              rows.add(cards);
            } else if (landscape && width >= 640) {
              rows.add(cards.sublist(0, 2));
              rows.add(cards.sublist(2));
            } else {
              final columns = width >= 480 ? 2 : 1;
              for (var i = 0; i < cards.length; i += columns) {
                rows.add(cards.skip(i).take(columns).toList());
              }
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final row in rows) ...[
                  if (row != rows.first) SizedBox(height: gap),
                  Row(
                    children: [
                      for (var i = 0; i < row.length; i++) ...[
                        if (i > 0) SizedBox(width: gap),
                        Expanded(child: row[i]),
                      ],
                    ],
                  ),
                ],
                AnimatedSize(
                  alignment: Alignment.topCenter,
                  duration: motionDuration(context, MotionDuration.normal),
                  curve: MotionCurve.easeInOut,
                  child: _smartExpanded
                      ? Padding(
                          padding: EdgeInsets.only(top: gap),
                          child: OrigoChromeSurface(
                            solidBehind: true,
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: SmartPlaylistActions(
                              onOpenRecent: () => context.pushNamed(
                                'playlistDetail',
                                pathParameters: {'playlistId': 'recent'},
                              ),
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildFavoritesCard(
    BuildContext context,
    WidgetRef ref,
    Playlist? favorites,
  ) {
    final songCount = favorites?.songCount ?? 0;
    return _PresetCard(
      icon: CupertinoIcons.heart_fill,
      tone: const Color(0xFFFF453A),
      title: S.of(context).favorites,
      subtitle: S.of(context).songCount(songCount),
      onTap: () => context.pushNamed(
        'playlistDetail',
        pathParameters: {'playlistId': 'favorites'},
      ),
      onPlay: favorites != null && favorites.songCount > 0
          ? () => playSavedPlaylist(ref, favorites)
          : null,
    );
  }

  Widget _buildSmartPlaylistsCard(BuildContext context) {
    final s = S.of(context);
    return _PresetCard(
      icon: CupertinoIcons.layers_alt,
      tone: const Color(0xFF2E7D32),
      title: s.smartPlaylists,
      subtitle: s.smartPlaylistsSubtitle,
      expanded: _smartExpanded,
      onTap: () => setState(() => _smartExpanded = !_smartExpanded),
    );
  }

  Widget _buildLocalCard(BuildContext context, WidgetRef ref, Playlist? local) {
    final songCount = local?.songCount ?? 0;
    return _PresetCard(
      icon: CupertinoIcons.folder_fill,
      tone: const Color(0xFFAF6BFF),
      title: S.of(context).localMusic,
      subtitle: songCount == 0
          ? S.of(context).chooseFolderToScan
          : S.of(context).songCount(songCount),
      onTap: () => context.pushNamed(
        'playlistDetail',
        pathParameters: {'playlistId': 'local'},
      ),
      onPlay: local != null && local.songCount > 0
          ? () => playSavedPlaylist(ref, local)
          : null,
    );
  }

  Widget _buildRecommendCard(
    BuildContext context,
    WidgetRef ref,
    dynamic playerService,
  ) {
    final recommendationsAsync = ref.watch(recommendationProvider);
    final recommendations = recommendationsAsync.valueOrNull ?? const [];
    final count = recommendations.length;
    return _PresetCard(
      icon: CupertinoIcons.sparkles,
      tone: const Color(0xFFFF9F2E),
      title: S.of(context).forYou,
      subtitle: count > 0
          ? S.of(context).recommendedSongs(count)
          : S.of(context).recommendAfterFavorites,
      onTap: () => context.push('/recommend'),
      onPlay: recommendations.isEmpty
          ? null
          : () => playerService.playPlaylist(
              recommendations.map((item) => item.song).toList(),
              manualPlayName: recommendations.first.song.name,
            ),
    );
  }

  Widget _buildSubsonicCard(BuildContext context, WidgetRef ref) {
    final subsonicConnected = ref.watch(subsonicConnectedProvider);
    final host = subsonicConnected
        ? ref.watch(subsonicConfigProvider).hostLabel
        : '';
    final songsAsync = subsonicConnected
        ? ref.watch(subsonicLibrarySongsProvider)
        : const AsyncValue<List<MusicItem>>.data([]);
    final songs = songsAsync.valueOrNull ?? const <MusicItem>[];
    final songCount = songs.length;
    final subtitle = songsAsync.isLoading
        ? S.of(context).loadingHost(host)
        : songCount > 0
        ? S.of(context).songCount(songCount)
        : (host.isNotEmpty ? host : S.of(context).nasHosts);
    return _PresetCard(
      icon: CupertinoIcons.cloud,
      tone: const Color(0xFF38BDF8),
      title: S.of(context).nasLibrary,
      subtitle: subtitle,
      onTap: () => context.push('/subsonic'),
      onPlay: !subsonicConnected || songCount <= 0
          ? null
          : () => _playSubsonicLibrary(ref, songs),
    );
  }

  Future<void> _playSubsonicLibrary(
    WidgetRef ref,
    List<MusicItem> songs,
  ) async {
    try {
      var queue = songs;
      if (queue.isEmpty) {
        queue = await ref.read(subsonicServiceProvider).getLibrarySongs();
      }
      if (queue.isEmpty) {
        if (!mounted) return;
        showAppNotification(
          S.of(context).noSongsOnServer,
          type: AppNotificationType.info,
        );
        return;
      }
      await ref
          .read(playerServiceProvider)
          .playPlaylist(queue, manualPlayName: queue.first.name);
    } catch (error) {
      if (!mounted) return;
      showAppNotification(
        '${S.of(context).playFailed}: $error',
        type: AppNotificationType.error,
      );
    }
  }

  /// 歌单卡上的封面候选：优先歌单自定义封面，其次首曲封面。
  ///
  /// 用同步的 peek 缓存而不是异步 provider：列表滚动时每行发一次请求既慢
  /// 又容易被取消；没 peek 到就退回首字占位。
  List<String?> _playlistPreviewArtworks(WidgetRef ref, Playlist playlist) {
    final artworks = <String?>[playlist.coverUrl];
    if (playlist.songCount <= 0) return artworks;
    final page = ref.watch(
      playlistSongsPageCacheProvider(
        PlaylistSongsPageRequest(playlistId: playlist.id, pageIndex: 0),
      ),
    );
    final songs = page?.songs ?? const [];
    for (final song in songs.take(4)) {
      artworks.add(song.artwork);
    }
    return artworks;
  }

  Widget _buildPlaylistItem(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Pressable(
        borderRadius: BorderRadius.circular(18),
        captureExpandRect: true,
        onTap: () {
          _openPlaylist(context, playlist);
        },
        child: OrigoChromeSurface(
          borderRadius: BorderRadius.circular(18),
          padding: const EdgeInsets.all(12),
          backdrop: false,
          solidBehind: true,
          child: Row(
            children: [
              // 有曲目时用前四首的封面拼一张——多张歌单并排时，单色首字
              // 渐变看起来像占位图；拼贴立刻就有成熟客户端的味道。缓存里还
              // 没有这一页（没打开过这个歌单）时退回首字，不会多拉一次 IO。
              ArtworkCollage(
                artworks: _playlistPreviewArtworks(ref, playlist),
                size: 48,
                radius: 14,
                artworkBuilder: (url, size) => ArtworkImage(
                  url,
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                ),
                fallback: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        AppColors.accentOf(context).withAlpha(100),
                        AppColors.accentOf(context).withAlpha(40),
                      ],
                    ),
                  ),
                  child: Center(
                    child: Text(
                      // 空名歌单显示音符占位，避免 substring 崩溃。
                      playlist.name.isEmpty
                          ? '♪'
                          : playlist.name.substring(0, 1),
                      style: TextStyle(
                        color: AppColors.onScaffold(context),
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      S
                          .of(context)
                          .builtinPlaylistName(playlist.id, playlist.name),
                      style: TextStyle(
                        color: AppColors.onScaffold(context),
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      S
                          .of(context)
                          .playlistMeta(
                            playlist.songCount,
                            playlist.description,
                          ),
                      style: TextStyle(
                        color: AppColors.secondaryText(context),
                        fontSize: 11.5,
                        fontFeatures: AppText.tabular,
                      ),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              FxIconButton(
                tooltip: S.of(context).more,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                icon: KoyzeIcon(
                  CupertinoIcons.ellipsis,
                  color: AppColors.secondaryText(context),
                  size: 19,
                ),
                onPressed: () => _showPlaylistMoreMenu(context, ref, playlist),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Future<void> _showCreateDialog(BuildContext context, WidgetRef ref) {
    final nameController = TextEditingController();
    final descController = TextEditingController();
    final nameFocus = FocusNode();
    final descFocus = FocusNode();
    var keyboardRequested = false;

    Future<void> submit(BuildContext dialogContext) async {
      final name = nameController.text.trim();
      if (name.isEmpty) return;
      final desc = descController.text.trim();
      try {
        await ref.read(createPlaylistProvider)(
          name,
          description: desc.isEmpty ? null : desc,
        );
        if (dialogContext.mounted) Navigator.pop(dialogContext);
      } catch (error) {
        if (!dialogContext.mounted) return;
        showAppNotification(
          '${S.of(context).createFailed}: $error',
          type: AppNotificationType.error,
        );
      }
    }

    return showKoyzeDialog(
      context: context,
      builder: (dialogContext) {
        if (!keyboardRequested) {
          keyboardRequested = true;
          requestTextInput(
            nameFocus,
            initialDelay: const Duration(milliseconds: 280),
            retryDelay: const Duration(milliseconds: 220),
          );
        }
        return KoyzeDialog(
          backgroundColor: AppColors.dialogBg(dialogContext),
          title: Text(
            S.of(context).createPlaylist,
            style: TextStyle(color: AppColors.onScaffold(dialogContext)),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CupertinoTextField(
                controller: nameController,
                focusNode: nameFocus,
                textInputAction: TextInputAction.next,
                onSubmitted: (_) => descFocus.requestFocus(),
                style: TextStyle(color: AppColors.onScaffold(dialogContext)),
                placeholder: S.of(context).playlistName,
                placeholderStyle: TextStyle(
                  color: AppColors.mutedText(dialogContext),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: AppColors.fill2(dialogContext),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              const SizedBox(height: 8),
              CupertinoTextField(
                controller: descController,
                focusNode: descFocus,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) async => submit(dialogContext),
                style: TextStyle(color: AppColors.onScaffold(dialogContext)),
                placeholder: S.of(context).descriptionOptional,
                placeholderStyle: TextStyle(
                  color: AppColors.mutedText(dialogContext),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: AppColors.fill2(dialogContext),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ],
          ),
          actions: [
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(
                S.of(dialogContext).cancel,
                style: TextStyle(color: AppColors.mutedText(dialogContext)),
              ),
            ),
            CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              onPressed: () async => submit(dialogContext),
              child: Text(S.of(dialogContext).create),
            ),
          ],
        );
      },
    ).whenComplete(() {
      nameController.dispose();
      descController.dispose();
      nameFocus.dispose();
      descFocus.dispose();
    });
  }

  void _showEditDialog(BuildContext context, WidgetRef ref, Playlist playlist) {
    final nameController = TextEditingController(text: playlist.name);
    final descController = TextEditingController(
      text: playlist.description ?? '',
    );
    final nameFocus = FocusNode();
    final descFocus = FocusNode();
    var keyboardRequested = false;

    showKoyzeDialog(
      context: context,
      builder: (ctx) {
        if (!keyboardRequested) {
          keyboardRequested = true;
          requestTextInput(
            nameFocus,
            initialDelay: const Duration(milliseconds: 280),
            retryDelay: const Duration(milliseconds: 220),
          );
        }
        return KoyzeDialog(
          backgroundColor: AppColors.dialogBg(ctx),
          title: Text(
            S.of(context).editPlaylist,
            style: TextStyle(color: AppColors.onScaffold(ctx)),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CupertinoTextField(
                controller: nameController,
                focusNode: nameFocus,
                textInputAction: TextInputAction.next,
                onSubmitted: (_) => descFocus.requestFocus(),
                style: TextStyle(color: AppColors.onScaffold(ctx)),
                placeholder: S.of(context).playlistName,
                placeholderStyle: TextStyle(color: AppColors.mutedText(ctx)),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: AppColors.fill2(ctx),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              const SizedBox(height: 8),
              CupertinoTextField(
                controller: descController,
                focusNode: descFocus,
                textInputAction: TextInputAction.done,
                style: TextStyle(color: AppColors.onScaffold(ctx)),
                placeholder: S.of(context).descriptionOptional,
                placeholderStyle: TextStyle(color: AppColors.mutedText(ctx)),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: AppColors.fill2(ctx),
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ],
          ),
          actions: [
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              onPressed: () => Navigator.pop(ctx),
              child: Text(
                S.of(ctx).cancel,
                style: TextStyle(color: AppColors.mutedText(ctx)),
              ),
            ),
            CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              onPressed: () async {
                if (nameController.text.isNotEmpty) {
                  try {
                    await ref
                        .read(playlistServiceProvider)
                        .updatePlaylist(
                          id: playlist.id,
                          name: nameController.text,
                          description: descController.text.isEmpty
                              ? null
                              : descController.text,
                        );
                    if (ctx.mounted) Navigator.pop(ctx);
                  } catch (error) {
                    if (!ctx.mounted) return;
                    showAppNotification(
                      '${S.of(context).saveFailed}: $error',
                      type: AppNotificationType.error,
                    );
                  }
                }
              },
              child: Text(S.of(ctx).save),
            ),
          ],
        );
      },
    ).whenComplete(() {
      nameController.dispose();
      descController.dispose();
      nameFocus.dispose();
      descFocus.dispose();
    });
  }

  void _showSortMenu(BuildContext context) {
    showKoyzeSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            KoyzeSheetTitle(
              title: S.of(context).sortBy,
              onClose: () => Navigator.pop(context),
            ),
            _sortOption(
              context,
              PlaylistSortMode.recent,
              CupertinoIcons.clock_fill,
              S.of(context).recentlyAdded,
            ),
            _sortOption(
              context,
              PlaylistSortMode.name,
              CupertinoIcons.sort_down,
              S.of(context).sortByName,
            ),
            _sortOption(
              context,
              PlaylistSortMode.songCount,
              CupertinoIcons.music_note,
              S.of(context).sortByCount,
            ),
            const SizedBox(height: 4),
          ],
        ),
      ),
    );
  }

  Widget _sortOption(
    BuildContext context,
    PlaylistSortMode mode,
    IconData icon,
    String label,
  ) {
    final isSelected = _sortMode == mode;
    final accent = AppColors.accentOf(context);
    return KoyzeSheetAction(
      icon: icon,
      label: label,
      selected: isSelected,
      trailing: isSelected
          ? KoyzeIcon(CupertinoIcons.checkmark, color: accent, size: 20)
          : null,
      onTap: () {
        setState(() => _sortMode = mode);
        Navigator.pop(context);
      },
    );
  }

  /// 从文本歌单文件导入歌单。
  ///
  /// 支持 M3U / M3U8 / PLS / XSPF / WPL / ASX / TXT：这些都是「曲目清单」，
  /// 不是音频，解析后只匹配本地曲库里已有的歌。M3U 没有音源标识，硬去
  /// 在线搜索很容易把翻唱、现场版都搜进来，导入结果反而更差。
  static Future<bool> _importPlaylistFile(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final s = S.of(context);
    try {
      final picked = await FilePicker.pickFiles(
        // 不按扩展名过滤：Android 把 .m3u 归到音频 MIME，custom 过滤既会
        // 混进音频文件，也会漏掉 PLS/XSPF。放开选择、读进来按内容判断，
        // 选错时给一句「这是音频文件」比列一堆选不中的扩展名更有用。
        type: FileType.any,
        withData: true,
      );
      if (picked == null || picked.files.isEmpty) return false;
      final file = picked.files.first;
      final bytes = file.bytes;
      if (bytes == null) {
        if (!context.mounted) return false;
        showAppNotification(
          s.importFileBinary,
          type: AppNotificationType.error,
        );
        return false;
      }

      final parsed = parseTextPlaylist(
        fileName: file.name,
        content: decodeM3uBytes(bytes),
        baseDirectory: _directoryOf(file.path),
      );
      final library = await ref.read(localMusicLibraryProvider.future);
      final result = matchM3uToLibrary(parsed.document, library.songs);
      if (!context.mounted) return false;
      if (result.isEmpty) {
        showAppNotification(s.importM3uEmpty, type: AppNotificationType.info);
        return false;
      }
      final name = file.name.replaceFirst(RegExp(r'\.[^.]+$'), '').trim();
      await ref
          .read(playlistServiceProvider)
          .createPlaylist(
            name: name.isEmpty ? parsed.format.label : name,
            songs: result.songs,
          );
      if (!context.mounted) return false;
      showAppNotification(
        s.importM3uResult(result.songs.length, result.skipped),
        type: AppNotificationType.success,
      );
      return true;
    } on PlaylistFileException catch (error) {
      if (!context.mounted) return false;
      showAppNotification(switch (error.failure) {
        PlaylistReadFailure.audioFile => s.importFileIsAudio,
        PlaylistReadFailure.binaryFile => s.importFileBinary,
        PlaylistReadFailure.empty => s.importFileEmpty,
        PlaylistReadFailure.malformed => s.importFileMalformed,
      }, type: AppNotificationType.error);
      return false;
    } catch (error) {
      if (!context.mounted) return false;
      showAppNotification(
        S.of(context).actionFailedShort,
        type: AppNotificationType.error,
      );
      return false;
    }
  }

  static String? _directoryOf(String? path) {
    if (path == null || path.isEmpty) return null;
    final slash = path.lastIndexOf('/');
    final backslash = path.lastIndexOf(r'\');
    final separator = slash > backslash ? slash : backslash;
    if (separator <= 0) return null;
    return path.substring(0, separator);
  }

  static bool _importDialogOpen = false;

  static Future<void> _showImportDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    if (_importDialogOpen) return;
    _importDialogOpen = true;
    final inputCtrl = TextEditingController();
    final inputFocus = FocusNode();
    var keyboardRequested = false;
    // 链接页只列声明了歌单规则的平台。没有声明的配置不会出现在这里，
    // 也不会再回落到平台专用的旧实现。
    final manager = ref.read(musicSourceServiceProvider).platformManager;
    final linkOptions = [
      for (final item in manager.playlistImporters)
        _ImportPlatformOption(
          item.id,
          item.shortName,
          CupertinoIcons.globe,
          iconUrl: ImportedPlatformRegistry.get(item.id)?.api.iconUrl ?? '',
        ),
    ];
    var platform = linkOptions.isNotEmpty ? linkOptions.first.id : '';
    var importTab = 0;
    var busy = false;
    String? error;
    // 分批拉取曲目详情时展示进度，避免用户以为请求已经卡住。
    var progress = '';

    await showKoyzeDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            if (importTab == 0 && !keyboardRequested) {
              keyboardRequested = true;
              requestTextInput(
                inputFocus,
                initialDelay: const Duration(milliseconds: 280),
                retryDelay: const Duration(milliseconds: 220),
              );
            }
            final isDark = AppColors.isDark(ctx);
            final accent = AppColors.accentOf(ctx);
            final accentText = AppColors.accentTextOf(ctx);
            final borderColor = AppColors.cardBorder(ctx);
            final fillColor = AppColors.fill(ctx);
            final screenSize = MediaQuery.sizeOf(ctx);
            final desktop = DesktopShellScope.isDesktopOf(ctx);
            final compactDialog = screenSize.height < 520;
            final inlineTabs = compactDialog && (!desktop || screenSize.width >= 470);
            final hPad = compactDialog ? 18.0 : 22.0;
            final segmentedControl = GlassSegmentedControl(
              useOwnLayer: true,
              height: compactDialog ? 34 : 40,
              enabled: !busy,
              backgroundColor: fillColor,
              selectedIndex: importTab,
              selectedTextStyle: TextStyle(
                fontSize: compactDialog ? 12.5 : 13.5,
                fontWeight: FontWeight.w700,
                color: accentText,
              ),
              unselectedTextStyle: TextStyle(
                fontSize: compactDialog ? 12.5 : 13.5,
                fontWeight: FontWeight.w700,
                color: AppColors.secondaryText(ctx),
              ),
              segments: [
                GlassSegment(label: S.of(context).importTabLink),
                GlassSegment(label: S.of(context).importTabFile),
              ],
              onSegmentSelected: (value) {
                if (busy) return;
                setLocal(() {
                  importTab = value;
                  error = null;
                });
              },
            );
            return KoyzeDialog(
              maxWidth: desktop ? 500 : compactDialog ? 540 : 460,
              insetPadding: EdgeInsets.symmetric(
                horizontal: compactDialog ? 16 : 20,
                vertical: compactDialog ? 10 : 24,
              ),
              clipBehavior: Clip.antiAlias,
              contentPadding: EdgeInsets.zero,
              constrainContent: true,
              content: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: desktop ? 500 : compactDialog ? 540 : 460,
                  maxHeight:
                      screenSize.height * (compactDialog ? 0.92 : 0.84),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        hPad,
                        compactDialog ? 14 : 20,
                        compactDialog ? 12 : 14,
                        compactDialog ? 10 : 14,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: compactDialog ? 36 : 44,
                            height: compactDialog ? 36 : 44,
                            decoration: BoxDecoration(
                              color: accent.withValues(
                                alpha: isDark ? 0.18 : 0.12,
                              ),
                              borderRadius: BorderRadius.circular(
                                compactDialog ? 11 : 14,
                              ),
                              border: Border.all(
                                color: accent.withValues(alpha: 0.24),
                                width: 0.8,
                              ),
                            ),
                            child: KoyzeIcon(
                              CupertinoIcons.text_badge_plus,
                              color: accentText,
                              size: compactDialog ? 19 : 23,
                            ),
                          ),
                          SizedBox(width: compactDialog ? 10 : 13),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  S.of(context).importPlaylist,
                                  style: TextStyle(
                                    fontSize: compactDialog ? 16 : 18,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.3,
                                    color: AppColors.onScaffold(ctx),
                                  ),
                                ),
                                if (!compactDialog) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    importTab == 0
                                        ? S.of(context).pastePlaylistLink
                                        : S.of(context).importM3uHint,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: AppColors.secondaryText(ctx),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (inlineTabs) ...[
                            const SizedBox(width: 8),
                            SizedBox(width: 148, child: segmentedControl),
                          ],
                          const SizedBox(width: 8),
                          IgnorePointer(
                            ignoring: busy,
                            child: AnimatedOpacity(
                              opacity: busy ? 0.45 : 1,
                              duration: const Duration(milliseconds: 160),
                              child: KoyzeSheetClose(
                                tooltip: S.of(context).closeImport,
                                onTap: () => Navigator.pop(ctx),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!inlineTabs)
                      Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, compactDialog ? 8 : 16),
                        child: SizedBox(
                          width: double.infinity,
                          child: segmentedControl,
                        ),
                      ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                          hPad,
                          0,
                          hPad,
                          compactDialog ? 10 : 18,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (importTab == 0) ...[
                              Text(
                                S.of(context).sourcePlatform,
                                style: TextStyle(
                                  color: AppColors.secondaryText(ctx),
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SizedBox(height: compactDialog ? 6 : 8),
                              if (linkOptions.isEmpty)
                                Container(
                                  padding: const EdgeInsets.all(13),
                                  decoration: BoxDecoration(
                                    color: AppColors.error.withValues(
                                      alpha: .10,
                                    ),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: AppColors.error.withValues(
                                        alpha: 0.24,
                                      ),
                                      width: 0.8,
                                    ),
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const KoyzeIcon(
                                        CupertinoIcons.info_circle,
                                        color: AppColors.error,
                                        size: 16,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          S
                                              .of(context)
                                              .playlistImportNoPlatforms,
                                          style: const TextStyle(
                                            color: AppColors.error,
                                            fontSize: 12.5,
                                            height: 1.35,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                )
                              else
                                _ImportPlatformSelector(
                                  value: platform,
                                  enabled: !busy,
                                  options: linkOptions,
                                  onChanged: (value) =>
                                      setLocal(() => platform = value),
                                ),
                              SizedBox(height: compactDialog ? 10 : 16),
                              Row(
                                children: [
                                  Text(
                                    S.of(context).playlistLinkOrId,
                                    style: TextStyle(
                                      color: AppColors.secondaryText(ctx),
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const Spacer(),
                                  Pressable(
                                    borderRadius: BorderRadius.circular(999),
                                    onTap: busy
                                        ? null
                                        : () async {
                                            final clip =
                                                await Clipboard.getData(
                                                  Clipboard.kTextPlain,
                                                );
                                            final pasted =
                                                clip?.text?.trim() ?? '';
                                            if (!ctx.mounted ||
                                                pasted.isEmpty) {
                                              return;
                                            }
                                            setLocal(() {
                                              inputCtrl.text = pasted;
                                              inputCtrl.selection =
                                                  TextSelection.collapsed(
                                                    offset: pasted.length,
                                                  );
                                              error = null;
                                            });
                                          },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: accent.withValues(
                                          alpha: isDark ? 0.16 : 0.10,
                                        ),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          KoyzeIcon(
                                            CupertinoIcons.doc_on_clipboard,
                                            size: 13,
                                            color: accentText,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            S.of(context).pasteAction,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: accentText,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              SizedBox(height: compactDialog ? 6 : 8),
                              ValueListenableBuilder<TextEditingValue>(
                                valueListenable: inputCtrl,
                                builder: (ctx, value, _) {
                                  return CupertinoTextField(
                                    controller: inputCtrl,
                                    focusNode: inputFocus,
                                    keyboardType: desktopSafeKeyboardType(
                                      TextInputType.url,
                                    ),
                                    textInputAction: TextInputAction.done,
                                    autocorrect: false,
                                    enabled: !busy,
                                    minLines: compactDialog ? 1 : 2,
                                    maxLines: compactDialog ? 2 : 3,
                                    style: TextStyle(
                                      color: AppColors.onScaffold(ctx),
                                      fontSize: 14,
                                      height: 1.4,
                                    ),
                                    placeholder: S
                                        .of(context)
                                        .playlistLinkExample,
                                    placeholderStyle: TextStyle(
                                      color: AppColors.mutedText(ctx),
                                      fontSize: 13.5,
                                    ),
                                    padding: EdgeInsets.fromLTRB(
                                      8,
                                      compactDialog ? 10 : 12,
                                      8,
                                      compactDialog ? 10 : 12,
                                    ),
                                    prefix: Padding(
                                      padding: EdgeInsets.only(
                                        left: 12,
                                        bottom: compactDialog ? 0 : 20,
                                      ),
                                      child: KoyzeIcon(
                                        CupertinoIcons.link,
                                        size: 19,
                                        color: AppColors.secondaryText(ctx),
                                      ),
                                    ),
                                    suffix: value.text.isEmpty || busy
                                        ? null
                                        : Padding(
                                            padding: EdgeInsets.only(
                                              right: 4,
                                              bottom: compactDialog ? 0 : 20,
                                            ),
                                            child: FxIconButton(
                                              tooltip: S
                                                  .of(context)
                                                  .clearSearch,
                                              icon: KoyzeIcon(
                                                CupertinoIcons
                                                    .xmark_circle_fill,
                                                size: 18,
                                                color: AppColors.mutedText(ctx),
                                              ),
                                              onPressed: () {
                                                inputCtrl.clear();
                                                setLocal(() => error = null);
                                              },
                                            ),
                                          ),
                                    decoration: BoxDecoration(
                                      color: fillColor,
                                      borderRadius: BorderRadius.circular(15),
                                      border: Border.all(
                                        color: borderColor.withValues(
                                          alpha: 0.75,
                                        ),
                                        width: 0.8,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ] else if (importTab == 1) ...[
                              Container(
                                padding: compactDialog
                                    ? const EdgeInsets.fromLTRB(14, 12, 14, 12)
                                    : const EdgeInsets.fromLTRB(18, 20, 18, 18),
                                decoration: BoxDecoration(
                                  color: fillColor,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: borderColor.withValues(alpha: 0.85),
                                    width: 0.8,
                                  ),
                                ),
                                child: compactDialog
                                    ? Row(
                                        children: [
                                          Container(
                                            width: 44,
                                            height: 44,
                                            decoration: BoxDecoration(
                                              color: accent.withValues(
                                                alpha: isDark ? 0.18 : 0.12,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                            ),
                                            child: KoyzeIcon(
                                              CupertinoIcons.doc_text,
                                              size: 22,
                                              color: accentText,
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  S.of(context).importM3uHint,
                                                  style: TextStyle(
                                                    color: AppColors.onScaffold(
                                                      ctx,
                                                    ),
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                                const SizedBox(height: 3),
                                                Text(
                                                  S
                                                      .of(context)
                                                      .importM3uPickHint,
                                                  style: TextStyle(
                                                    color:
                                                        AppColors.secondaryText(
                                                          ctx,
                                                        ),
                                                    fontSize: 12,
                                                    height: 1.3,
                                                  ),
                                                ),
                                                const SizedBox(height: 8),
                                                const _PlaylistFormatChips(),
                                              ],
                                            ),
                                          ),
                                        ],
                                      )
                                    : Column(
                                        children: [
                                          Container(
                                            width: 50,
                                            height: 50,
                                            decoration: BoxDecoration(
                                              color: accent.withValues(
                                                alpha: isDark ? 0.18 : 0.12,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(16),
                                            ),
                                            child: KoyzeIcon(
                                              CupertinoIcons.doc_text,
                                              size: 25,
                                              color: accentText,
                                            ),
                                          ),
                                          const SizedBox(height: 12),
                                          Text(
                                            S.of(context).importM3uHint,
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              color: AppColors.onScaffold(ctx),
                                              fontSize: 14.5,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          const SizedBox(height: 5),
                                          Text(
                                            S.of(context).importM3uPickHint,
                                            textAlign: TextAlign.center,
                                            style: TextStyle(
                                              color: AppColors.secondaryText(
                                                ctx,
                                              ),
                                              fontSize: 12.5,
                                              height: 1.4,
                                            ),
                                          ),
                                          const SizedBox(height: 14),
                                          const _PlaylistFormatChips(),
                                        ],
                                      ),
                              ),
                              SizedBox(height: compactDialog ? 8 : 12),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: fillColor.withValues(alpha: 0.6),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    KoyzeIcon(
                                      CupertinoIcons.info_circle,
                                      size: 15,
                                      color: AppColors.mutedText(ctx),
                                    ),
                                    const SizedBox(width: 7),
                                    Expanded(
                                      child: Text(
                                        S.of(context).importM3uOnlyLocal,
                                        style: TextStyle(
                                          color: AppColors.mutedText(ctx),
                                          fontSize: 12,
                                          height: 1.35,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            if (error != null) ...[
                              const SizedBox(height: 12),
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: AppColors.error.withValues(alpha: .12),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: AppColors.error.withValues(
                                      alpha: 0.26,
                                    ),
                                    width: 0.8,
                                  ),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const KoyzeIcon(
                                      CupertinoIcons.exclamationmark_circle,
                                      size: 16,
                                      color: AppColors.error,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        error!,
                                        style: const TextStyle(
                                          color: AppColors.error,
                                          fontSize: 12.5,
                                          height: 1.35,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        hPad,
                        compactDialog ? 2 : 4,
                        hPad,
                        compactDialog ? 14 : 20,
                      ),
                      child: SizedBox(
                        width: double.infinity,
                        child: importTab == 0
                            ? CupertinoButton.filled(
                                minimumSize: Size.fromHeight(
                                  compactDialog ? 42 : 48,
                                ),
                                borderRadius: BorderRadius.circular(15),
                                padding: EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: compactDialog ? 9 : 12,
                                ),
                                onPressed: busy || linkOptions.isEmpty
                                    ? null
                                    : () async {
                                        final input = inputCtrl.text.trim();
                                        if (input.isEmpty) {
                                          setLocal(
                                            () => error = S
                                                .of(context)
                                                .enterLinkOrId,
                                          );
                                          return;
                                        }
                                        setLocal(() {
                                          busy = true;
                                          error = null;
                                          progress = '';
                                        });
                                        try {
                                          final imported =
                                              await PlaylistImportService(
                                                platforms: manager,
                                              ).import(
                                                input: input,
                                                platformHint: platform,
                                                onProgress: (loaded, total) {
                                                  if (!ctx.mounted) return;
                                                  setLocal(() {
                                                    progress = total > 0
                                                        ? S
                                                              .of(context)
                                                              .importProgress(
                                                                loaded,
                                                                total,
                                                              )
                                                        : '';
                                                  });
                                                },
                                              );
                                          if (!ctx.mounted) return;
                                          final importedDescription = S
                                              .of(context)
                                              .importedFrom(imported.source);
                                          final ok = await _confirmImport(
                                            ctx,
                                            imported,
                                          );
                                          if (ok) {
                                            await ref
                                                .read(playlistServiceProvider)
                                                .createPlaylist(
                                                  name: imported.name,
                                                  description:
                                                      importedDescription,
                                                  songs: imported.songs,
                                                );
                                            if (ctx.mounted) {
                                              Navigator.pop(ctx);
                                            }
                                            if (context.mounted) {
                                              showAppNotification(
                                                S
                                                    .of(context)
                                                    .importedResult(
                                                      imported.name,
                                                      imported.songs.length,
                                                    ),
                                                type: AppNotificationType.success,
                                              );
                                            }
                                          } else {
                                            if (!ctx.mounted) return;
                                            setLocal(() => busy = false);
                                          }
                                        } catch (e) {
                                          if (!ctx.mounted) return;
                                          setLocal(() {
                                            busy = false;
                                            error = e.toString().replaceFirst(
                                              'Exception: ',
                                              '',
                                            );
                                          });
                                        }
                                      },
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (busy)
                                      const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: AppLoadingIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    else
                                      const KoyzeIcon(
                                        CupertinoIcons.sparkles,
                                        size: 18,
                                      ),
                                    const SizedBox(width: 8),
                                    Text(
                                      busy
                                          ? (progress.isEmpty
                                                ? S.of(context).parsingPlaylist
                                                : S
                                                      .of(context)
                                                      .parsingProgress(
                                                        progress,
                                                      ))
                                          : S.of(context).parsePlaylist,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.1,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : importTab == 1
                            ? CupertinoButton.filled(
                                minimumSize: Size.fromHeight(
                                  compactDialog ? 42 : 48,
                                ),
                                borderRadius: BorderRadius.circular(15),
                                padding: EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: compactDialog ? 9 : 12,
                                ),
                                onPressed: busy
                                    ? null
                                    : () async {
                                        setLocal(() {
                                          busy = true;
                                          error = null;
                                        });
                                        final imported =
                                            await _importPlaylistFile(ctx, ref);
                                        if (!ctx.mounted) return;
                                        if (imported) {
                                          Navigator.pop(ctx);
                                        } else {
                                          setLocal(() => busy = false);
                                        }
                                      },
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const KoyzeIcon(
                                      CupertinoIcons.folder_open,
                                      size: 18,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      S.of(context).importM3uPick,
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.1,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ).whenComplete(() {
      _importDialogOpen = false;
      inputCtrl.dispose();
      inputFocus.dispose();
    });
  }

  /// 解析出公开歌单后的确认步骤。
  static Future<bool> _confirmImport(
    BuildContext context,
    ImportedPlaylist imported,
  ) async {
    final ok = await showKoyzeDialog<bool>(
      context: context,
      builder: (c2) => KoyzeDialog(
        title: Text(
          imported.name,
          style: TextStyle(color: AppColors.onScaffold(context)),
        ),
        content: Text(
          S.of(context).confirmImport(imported.songs.length),
          style: TextStyle(color: AppColors.mutedText(context)),
        ),
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            onPressed: () => Navigator.pop(c2, false),
            child: Text(
              S.of(context).cancel,
              style: TextStyle(color: AppColors.mutedText(context)),
            ),
          ),
          CupertinoButton.filled(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            onPressed: () => Navigator.pop(c2, true),
            child: Text(S.of(context).importAction),
          ),
        ],
      ),
    );
    return ok == true;
  }

  void _showPlaylistMoreMenu(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) {
    // 歌单列表里的三点菜单和其它「更多操作」面板走同一套底部弹层：
    // KoyzeSheetTitle 定标题行，KoyzeSheetAction 定动作行。之前这里是居中
    // 对话框，和歌曲详情、排序面板的材质/动效都不一致。
    showKoyzeSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            KoyzeSheetTitle(
              title: S.of(sheetCtx).moreActions,
              subtitle: S
                  .of(sheetCtx)
                  .builtinPlaylistName(playlist.id, playlist.name),
              onClose: () => Navigator.pop(sheetCtx),
            ),
            if (playlist.id != 'recent')
              KoyzeSheetAction(
                icon: CupertinoIcons.pencil,
                label: S.of(sheetCtx).editPlaylist,
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _showEditDialog(context, ref, playlist);
                },
              ),
            if (playlist.id != 'favorites' && playlist.songCount > 0)
              KoyzeSheetAction(
                icon: CupertinoIcons.heart,
                label: S.of(sheetCtx).addAllToFavorites,
                onTap: () async {
                  final int added;
                  try {
                    added = await ref
                        .read(playlistServiceProvider)
                        .addAllSongsToFavorites(playlist.id);
                  } catch (error) {
                    if (!context.mounted) return;
                    showAppNotification(
                      '${S.of(context).addFailed}: $error',
                      type: AppNotificationType.error,
                    );
                    return;
                  }
                  if (!sheetCtx.mounted) return;
                  Navigator.pop(sheetCtx);
                  if (!context.mounted) return;
                  showAppNotification(
                    added == 0
                        ? S.of(context).alreadyInFavorites
                        : S.of(context).addedToFavorites(added),
                    type: added == 0
                        ? AppNotificationType.info
                        : AppNotificationType.success,
                  );
                },
              ),
            if (playlist.id != 'favorites' && playlist.id != 'recent')
              KoyzeSheetAction(
                icon: CupertinoIcons.trash,
                label: S.of(sheetCtx).deletePlaylist,
                danger: true,
                onTap: () async {
                  try {
                    await ref
                        .read(playlistServiceProvider)
                        .deletePlaylist(playlist.id);
                  } catch (error) {
                    if (!context.mounted) return;
                    showAppNotification(
                      '${S.of(context).deleteFailed}: $error',
                      type: AppNotificationType.error,
                    );
                    return;
                  }
                  if (!sheetCtx.mounted) return;
                  Navigator.pop(sheetCtx);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// 预设歌单入口卡。
///
/// 五个入口共用同一套静态卡片底色，只有图标色调区分。之前的做法是每张卡都
/// 自带一条高饱和渐变（绿 / 橙 / 紫 / 品红 / 蓝），堆在一起就是一块调色板，
/// 与首页快捷卡的材质也对不上。统一材质后，页面靠图标色分门别类，
/// 主次交给字号和位置，而不是靠谁更亮。
class _PresetCard extends StatelessWidget {
  const _PresetCard({
    required this.icon,
    required this.tone,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.expanded,
    this.onPlay,
  });

  final IconData icon;
  final Color tone;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool? expanded;

  /// 为 null 时按钮仍在位（禁用态），避免卡片右侧塌成一块空白。
  final VoidCallback? onPlay;

  static const double _height = 72;
  static const double _iconExtent = 52;

  /// 图标在卡内垂直居中，上下留白必然等于 (_height - _iconExtent) / 2 = 10。
  /// 原来图标只有 38，四边各空 17，一行看下来像五条空盒子；图标放大到 52
  /// 后留白减半，左右仍用同一个 10，四边才对得上。
  static const double _inset = (_height - _iconExtent) / 2;

  @override
  Widget build(BuildContext context) {
    return HoverFloat(
      child: Pressable(
        borderRadius: BorderRadius.circular(18),
        captureExpandRect: expanded == null,
        semanticLabel: title,
        onTap: onTap,
        // 固定高度：五个入口的副标题长短不一（"3 songs" / "Choose a folder
        // to scan this device"），高度随内容走会让并排两张卡的基线错开。
        child: SizedBox(
          height: _height,
          child: OrigoChromeSurface(
            borderRadius: BorderRadius.circular(18),
            accent: tone,
            solidBehind: true,
            // 四边同一个 10：内容区 52 正好等于图标，图标即卡的内边界。
            padding: const EdgeInsets.all(_inset),
            child: Row(
              children: [
                Container(
                  width: _iconExtent,
                  height: _iconExtent,
                  decoration: BoxDecoration(
                    color: tone.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(_iconExtent * 0.29),
                  ),
                  child: KoyzeIcon(icon, color: tone, size: _iconExtent * 0.5),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.onScaffold(context),
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.1,
                        ),
                      ),
                      const SizedBox(height: 2.5),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.secondaryText(context),
                          fontSize: 11.8,
                          height: 1.2,
                          fontFeatures: AppText.tabular,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (expanded != null)
                  AnimatedRotation(
                    turns: expanded! ? 0.5 : 0,
                    duration: motionDuration(context, MotionDuration.normal),
                    curve: MotionCurve.easeInOut,
                    child: SizedBox.square(
                      dimension: 42,
                      child: KoyzeIcon(
                        CupertinoIcons.chevron_down,
                        color: AppColors.mutedText(context),
                      ),
                    ),
                  )
                else
                  CardPlayButton(
                    size: 42,
                    color: AppColors.onScaffold(context),
                    backgroundColor: onPlay == null
                        ? (AppColors.isDark(context)
                              ? CupertinoColors.white.withValues(alpha: 0.03)
                              : CupertinoColors.black.withValues(alpha: 0.03))
                        : (AppColors.isDark(context)
                              ? CupertinoColors.white.withValues(alpha: 0.08)
                              : CupertinoColors.black.withValues(alpha: 0.06)),
                    onPressed: onPlay,
                    icon: KoyzeIcon(
                      CupertinoIcons.play_fill,
                      color: onPlay == null
                          ? AppColors.mutedText(context).withValues(alpha: 0.45)
                          : AppColors.onScaffold(
                              context,
                            ).withValues(alpha: 0.78),
                      size: 20,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 歌单页列表项的轻量描述（不包含真实 widget，避免屏幕外内容被构建）。
sealed class _PlaylistBodyItem {
  const _PlaylistBodyItem();
}

class _BodyPresetGrid extends _PlaylistBodyItem {
  const _BodyPresetGrid();
}

class _BodyGap extends _PlaylistBodyItem {
  const _BodyGap(this.height);

  final double height;
}

class _BodyHeader extends _PlaylistBodyItem {
  const _BodyHeader({required this.title, required this.trailing});

  final String title;
  final bool trailing;
}

class _BodyPlaylistItem extends _PlaylistBodyItem {
  const _BodyPlaylistItem(this.playlist);

  final Playlist playlist;
}

class _BodyPlaylistRow extends _PlaylistBodyItem {
  const _BodyPlaylistRow(this.items, this.columns);

  final List<Playlist> items;
  final int columns;
}

class _BodyPlaylistPair extends _PlaylistBodyItem {
  const _BodyPlaylistPair(this.first, this.second);

  final Playlist first;
  final Playlist? second;
}

class _BodySongHitItem extends _PlaylistBodyItem {
  const _BodySongHitItem(this.hit);

  final PlaylistSongMatch hit;
}

class _BodySongHitPair extends _PlaylistBodyItem {
  const _BodySongHitPair(this.first, this.second);

  final PlaylistSongMatch first;
  final PlaylistSongMatch? second;
}

class _BodyLoading extends _PlaylistBodyItem {
  const _BodyLoading();
}

class _BodyEmptyResult extends _PlaylistBodyItem {
  const _BodyEmptyResult();
}

/// 导入弹窗里的平台选择器。
///
/// 原来是 Material 的 DropdownButtonFormField：描边输入框 + 系统下拉菜单，
/// 在这个全玻璃的弹窗里像一块放错位置的设置项。改成四颗等宽的品牌色胶囊：
/// 选中态是平台色淡底 + 细描边，未选中是中性填充，和榜单页的平台胶囊
/// 同一套视觉语言，也不用再弹一层菜单。
/// 导入弹窗里的一个平台选项。
class _ImportPlatformOption {
  const _ImportPlatformOption(
    this.id,
    this.label,
    this.icon, {
    this.iconUrl = '',
  });

  final String id;
  final String label;
  final IconData icon;
  final String iconUrl;
}

class _ImportPlatformSelector extends StatelessWidget {
  const _ImportPlatformSelector({
    required this.value,
    required this.onChanged,
    required this.options,
    this.enabled = true,
  });

  final String value;
  final ValueChanged<String> onChanged;

  /// 这里只列声明了歌单规则的平台；接口配置是链接导入的唯一来源。
  final List<_ImportPlatformOption> options;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: enabled ? 1 : 0.55,
      child: options.length <= 4
          ? Row(
              children: [
                for (var index = 0; index < options.length; index++) ...[
                  if (index > 0) const SizedBox(width: 8),
                  Expanded(child: _buildOption(context, options[index])),
                ],
              ],
            )
          : Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in options) _buildOption(context, option),
              ],
            ),
    );
  }

  Widget _buildOption(BuildContext context, _ImportPlatformOption option) {
    final selected = value == option.id;
    final color = platformBrandColor(context, option.id);
    final isDark = AppColors.isDark(context);
    final fallbackIcon = KoyzeIcon(
      option.icon,
      size: 16,
      color: selected ? color : AppColors.mutedText(context),
    );
    return Pressable(
      borderRadius: BorderRadius.circular(13),
      selected: selected,
      onTap: enabled ? () => onChanged(option.id) : null,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: selected
              ? color.withValues(alpha: isDark ? 0.20 : 0.11)
              : AppColors.fill(context),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: selected
                ? color.withValues(alpha: 0.55)
                : AppColors.cardBorder(context).withValues(alpha: 0.55),
            width: selected ? 1.1 : 0.7,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (option.iconUrl.isNotEmpty)
              PlatformIcon(
                url: option.iconUrl,
                size: 17,
                fallback: fallbackIcon,
              )
            else
              fallbackIcon,
            const SizedBox(width: 6),
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  option.label,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.1,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected ? color : AppColors.secondaryText(context),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 导入弹窗里的格式标签：一眼看清「歌单是文本，不是音频」。
class _PlaylistFormatChips extends StatelessWidget {
  const _PlaylistFormatChips();

  static const List<String> _formats = [
    'M3U',
    'M3U8',
    'PLS',
    'XSPF',
    'WPL',
    'ASX',
    'TXT',
  ];

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final format in _formats)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.fill2(context),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: AppColors.cardBorder(context).withValues(alpha: 0.55),
                width: 0.6,
              ),
            ),
            child: Text(
              format,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.1,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.4,
                color: AppColors.secondaryText(context),
              ),
            ),
          ),
      ],
    );
  }
}
