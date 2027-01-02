import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_sficon/flutter_sficon.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' show GlassButton;
import '../../../l10n/app_strings.dart';
import '../../../core/pagination/page_range.dart';
import '../../../core/platform/save_file_target.dart';
import '../../../core/storage/storage_service.dart';
import '../../../core/text/pinyin_text.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/desktop_song_table.dart';
import '../../../core/widgets/koyze_song_tile.dart';
import '../../../core/widgets/koyze_swipe_action_tile.dart';
import '../../../core/widgets/song_artwork.dart';
import '../../../core/widgets/auto_text_input.dart';
import '../../../core/widgets/favorite_button.dart';
import '../../../core/widgets/adaptive_song_list.dart';
import '../../../core/widgets/empty_widget.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/page_navigation_bar.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../data/playlist_repository.dart';
import '../domain/playlist.dart';
import '../domain/m3u_playlist.dart';
import 'playlist_occurrence.dart';
import 'playlist_provider.dart';
import 'playlist_picker.dart';
import '../../download/presentation/download_provider.dart';
import '../../leaderboard/presentation/leaderboard_provider.dart'
    show platformDisplayNamesProvider;
import '../../player/domain/music_item.dart';
import '../../player/presentation/player_provider.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/koyze_icon.dart';
import '../../../core/widgets/koyze_menu.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import 'package:koyze/core/widgets/koyze_modal.dart';

final localArtworkPromptStorageProvider = Provider<Future<StorageService>>(
  (ref) => StorageService.instance,
);

class PlaylistDetailScreen extends ConsumerStatefulWidget {
  const PlaylistDetailScreen({
    super.key,
    required this.playlistId,
    this.focusSongId,
  });

  final String playlistId;
  final String? focusSongId;

  @override
  ConsumerState<PlaylistDetailScreen> createState() =>
      _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends ConsumerState<PlaylistDetailScreen> {
  bool _isEditing = false;
  final List<PlaylistSongOccurrence> _reorderedSongs = [];
  String? _reorderedPlaylistId;
  final ScrollController _scrollController = ScrollController();
  final KoyzeSwipeController _swipeController = KoyzeSwipeController();
  bool _initialFocusStarted = false;
  int? _pendingCenteredSongIndex;
  int? _pendingPageScrollReset;
  int _lastListColumns = 1;
  int _pageIndex = 0;
  final _pageFocus = PageTurnFocus();
  final Set<String> _selectedFavoriteIds = {};
  bool _desktopSelecting = false;
  bool _selectionBusy = false;
  bool _localArtworkPromptCheckStarted = false;
  bool _localArtworkPromptShown = false;
  DesktopSongSort? _desktopSort;

  static const _localArtworkPromptDismissedKey =
      'local_music_artwork_prompt_dismissed';

  @override
  void didUpdateWidget(covariant PlaylistDetailScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playlistId != widget.playlistId) {
      _resetSelection();
      _pageIndex = 0;
      _initialFocusStarted = false;
      _pendingCenteredSongIndex = null;
      _pendingPageScrollReset = null;
      _desktopSort = null;
      _swipeController.close();
    }
  }

  @override
  void dispose() {
    _swipeController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Playlist? _resolvePlaylist() {
    ref.watch(playlistRevisionProvider);
    return ref.watch(playlistServiceProvider).getPlaylist(widget.playlistId);
  }

  void _syncReorderedSongs(Playlist playlist, {bool force = false}) {
    if (!force &&
        _isEditing &&
        _reorderedPlaylistId == playlist.id &&
        _reorderedSongs.isNotEmpty) {
      return;
    }
    _reorderedPlaylistId = playlist.id;
    _reorderedSongs
      ..clear()
      ..addAll(buildPlaylistOccurrences(playlist.id, playlist.songs));
  }

  void _prepareInitialFocus(Playlist playlist, dynamic playerService) {
    if (_initialFocusStarted) return;
    _initialFocusStarted = true;

    final focusId = widget.focusSongId;
    if (focusId != null) {
      final index = playlist.songs.indexWhere((song) => song.id == focusId);
      if (index >= 0) {
        _setInitialFocusIndex(index);
      } else if (playlist.songCount > 0) {
        _loadFocusPage(playlist, focusId);
      }
      return;
    }

    if (playerService.currentLazyPlaylistId != playlist.id) return;
    final index = playerService.mediaItem?.extras?['_lazyPlaylistIndex'];
    if (index is int && index >= 0 && index < playlist.songCount) {
      _setInitialFocusIndex(index);
    }
  }

  void _setInitialFocusIndex(int index) {
    _pageIndex = PageRange.pageForItem(index: index);
    _pendingCenteredSongIndex = index;
  }

  Future<void> _loadFocusPage(Playlist playlist, String focusId) async {
    try {
      final songs = await ref
          .read(playlistServiceProvider)
          .getAllSongs(playlist.id);
      final index = songs.indexWhere((song) => song.id == focusId);
      if (!mounted || index < 0) return;
      setState(() => _setInitialFocusIndex(index));
    } catch (error) {
      if (mounted) _showMutationError(S.of(context).locateFailed, error);
    }
  }

  void _centerInitialSong(PageRange range) {
    final pageToReset = _pendingPageScrollReset;
    if (pageToReset == range.pageIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        _scrollController.jumpTo(0);
        _pendingPageScrollReset = null;
      });
      return;
    }

    final index = _pendingCenteredSongIndex;
    if (index == null ||
        PageRange.pageForItem(index: index, pageSize: range.pageSize) !=
            range.pageIndex) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final isDesktop = DesktopShellScope.isDesktopOf(context);
      final columns = isDesktop ? 1 : _lastListColumns.clamp(1, 3);
      final itemExtent = isDesktop
          ? DesktopSongTable.rowExtent
          : (columns > 1 ? AppSong.rowExtent + 12 : AppSong.rowExtent);
      final position = _scrollController.position;
      final row = (index % range.pageSize) ~/ columns;
      final itemTop = row * itemExtent;
      final offset = (itemTop - (position.viewportDimension - itemExtent) / 2)
          .clamp(0.0, position.maxScrollExtent);
      _scrollController.jumpTo(offset);
      _pendingCenteredSongIndex = null;
    });
  }

  /// 列表顶部要让出的高度。
  ///
  /// 所有歌单现在都开着 `extendBodyBehindAppBar`，列表从屏幕最顶开始画，
  /// 所以统一让出一个状态栏 + 工具栏。以前收藏 / 最近 / 本地这三个只让 4pt
  /// （它们那时没有磨砂栏、body 也不延伸到栏下），现在并入同一套。
  double _listTopInset(BuildContext context) {
    return koyzeAppBarExtent(
      context,
      toolbarHeight: songListToolbarHeight(context),
    );
  }

  PageRange _pageRangeFor(int itemCount) {
    return PageRange(itemCount: itemCount, pageIndex: _pageIndex);
  }

  void _setPage(int pageIndex, int itemCount) {
    _pageFocus.prepare(context);
    final targetPage = PageRange(
      itemCount: itemCount,
      pageIndex: pageIndex,
    ).pageIndex;
    setState(() {
      _pendingCenteredSongIndex = null;
      _pendingPageScrollReset = targetPage;
      _resetSelection();
      _swipeController.close();
      _pageIndex = targetPage;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) _scrollController.jumpTo(0);
    });
  }

  void _checkLocalArtworkCoverage(Playlist playlist) {
    if (playlist.id != 'local' ||
        playlist.songCount == 0 ||
        _localArtworkPromptCheckStarted) {
      return;
    }
    _localArtworkPromptCheckStarted = true;
    unawaited(_maybeShowLocalArtworkPrompt(playlist));
  }

  Future<void> _maybeShowLocalArtworkPrompt(Playlist playlist) async {
    try {
      final storage = await ref.read(localArtworkPromptStorageProvider);
      if (!mounted ||
          storage.getBool(_localArtworkPromptDismissedKey) == true) {
        return;
      }

      final songs = await ref
          .read(playlistServiceProvider)
          .getAllSongs(playlist.id);
      if (!mounted || songs.isEmpty) return;
      final missingArtwork = songs
          .where((song) => song.artwork?.trim().isNotEmpty != true)
          .length;
      if (missingArtwork * 10 < songs.length * 3 || _localArtworkPromptShown) {
        return;
      }

      _localArtworkPromptShown = true;
      final action = await showKoyzeDialog<String>(
        context: context,
        builder: (dialogContext) => KoyzeDialog(
          icon: const KoyzeIcon(CupertinoIcons.photo),
          title: Text(S.of(dialogContext).localArtworkMissingTitle),
          content: Text(S.of(dialogContext).localArtworkMissingBody),
          actions: [
            TvFocusable(
              borderRadius: BorderRadius.circular(12),
              onTap: () => Navigator.pop(dialogContext, 'dismiss'),
              child: IgnorePointer(
                child: CupertinoButton(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  onPressed: () {},
                  child: Text(S.of(dialogContext).dontRemindAgain),
                ),
              ),
            ),
            TvFocusable(
              borderRadius: BorderRadius.circular(12),
              onTap: () => Navigator.pop(dialogContext, 'open'),
              child: IgnorePointer(
                child: CupertinoButton.filled(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  onPressed: () {},
                  child: Text(S.of(dialogContext).goToLocalMusic),
                ),
              ),
            ),
          ],
        ),
      );

      if (!mounted) return;
      if (action == 'dismiss') {
        await storage.setBool(_localArtworkPromptDismissedKey, true);
      } else if (action == 'open') {
        await context.push('/local-music');
      }
    } catch (error) {
      if (mounted) _showMutationError(S.of(context).loadSongsFailed, error);
    }
  }

  Widget _buildPageNavigation(PageRange range) {
    return PageNavigationBar(
      inline: DesktopShellScope.isDesktopOf(context),
      pageIndex: range.pageIndex,
      pageCount: range.pageCount,
      onPageChanged: (pageIndex) => _setPage(pageIndex, range.itemCount),
    );
  }

  @override
  Widget build(BuildContext context) {
    final playlist = _resolvePlaylist();
    final playerService = ref.watch(playerServiceProvider);
    final focusId = widget.focusSongId;

    if (playlist == null) {
      return CupertinoPageScaffold(
        backgroundColor: AppColors.scaffold(context),
        navigationBar: KoyzePageAppBar(title: S.of(context).playlists),
        child: Center(
          child: Text(
            S.of(context).playlistMissing,
            style: TextStyle(color: AppColors.mutedText(context)),
          ),
        ),
      );
    }

    if (_reorderedPlaylistId != playlist.id) {
      _syncReorderedSongs(playlist, force: true);
    }
    _prepareInitialFocus(playlist, playerService);
    _checkLocalArtworkCoverage(playlist);
    final range = _pageRangeFor(playlist.songCount);
    final isFavorites = playlist.id == 'favorites';
    final isSelectionMode = isFavorites &&
        (_desktopSelecting || _selectedFavoriteIds.isNotEmpty);
    // 表头排序作用于整张歌单，仅在显式排序时读取全量数据。
    final sorting = DesktopShellScope.isDesktopOf(context) && _desktopSort != null;
    final songsRequest = PlaylistSongsPageRequest(
      playlistId: playlist.id,
      pageIndex: sorting ? 0 : range.pageIndex,
      pageSize: sorting && playlist.songCount > 0 ? playlist.songCount : range.pageSize,
    );
    // 先要同步页：列表必须和页面一起出现在第一帧，不能等异步 provider
    // 补上来——那一下会落在入场动画放到一半的位置，看起来就是卡一下。
    final cachedSongsPage = !_isEditing && playlist.songCount > 0
        ? ref.watch(playlistSongsPageCacheProvider(songsRequest))
        : null;
    final songsPage = !_isEditing && playlist.songCount > 0
        ? cachedSongsPage != null
              ? AsyncData(cachedSongsPage)
              : ref.watch(playlistSongsPageProvider(songsRequest))
        : null;
    final optimisticFavorites = isFavorites
        ? ref.watch(optimisticFavoritePageProvider)
        : null;
    final visibleSongsPage = songsPage == null || optimisticFavorites == null
        ? songsPage
        : AsyncData(
            PlaylistSongPage(
              total: optimisticFavorites.total,
              offset:
                  songsPage.valueOrNull?.offset ?? optimisticFavorites.offset,
              songs: [
                for (final song
                    in songsPage.valueOrNull?.songs ?? const <MusicItem>[])
                  if (optimisticFavorites.songs.any(
                    (item) => item.isSameCatalogTrack(song),
                  ))
                    song,
              ],
            ),
          );
    final available = visibleSongsPage?.valueOrNull?.songs ?? const <MusicItem>[];
    final sorted = sorting
        ? _sortDesktopEntries(available, _desktopSort, ref.watch(platformDisplayNamesProvider))
        : null;
    final currentPageSongs = sorted == null
        ? available
        : sorted.skip(range.start).take(range.length).map((e) => e.song).toList();
    final currentPageIds = currentPageSongs
        .map((song) => song.identityKey)
        .toSet();
    final isAllFavoritesSelected =
        isSelectionMode &&
        currentPageIds.isNotEmpty &&
        currentPageIds.every(_selectedFavoriteIds.contains);

    return PopScope(
      canPop: !isSelectionMode && !_isEditing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (isSelectionMode) {
          setState(_resetSelection);
        } else if (_isEditing) {
          setState(() {
            _isEditing = false;
            _syncReorderedSongs(playlist, force: true);
          });
        }
      },
      child: CupertinoPageScaffold(
        backgroundColor: AppColors.scaffold(context),
        navigationBar: KoyzePageAppBar(
            toolbarHeight: songListToolbarHeight(context),
            showDesktopDivider: _isEditing,
            // 普通浏览态不传 leading，直接使用 KoyzePageAppBar 默认返回键；
            // 桌面端多选/编辑态传 FxIconButton（避免被 KoyzePageAppBar 过滤掉 GlassButton），
            // 移动端保持圆形液态玻璃 × 键。
            leading: isSelectionMode || _isEditing
                ? (DesktopShellScope.isDesktopOf(context)
                      ? FxIconButton(
                          tooltip: isSelectionMode
                              ? S.of(context).exitMultiSelect
                              : S.of(context).cancelEdit,
                          onPressed: () {
                            if (isSelectionMode) {
                              setState(_resetSelection);
                            } else if (_isEditing) {
                              setState(() {
                                _isEditing = false;
                                _syncReorderedSongs(playlist, force: true);
                              });
                            }
                          },
                          icon: const KoyzeIcon(CupertinoIcons.xmark, size: 17),
                        )
                      : GlassButton(
                          icon: KoyzeIcon(
                            SFIcons.sf_xmark,
                            size: 16,
                            fontWeight: FontWeight.w600,
                            color: AppColors.onScaffold(context),
                          ),
                          label: isSelectionMode
                              ? S.of(context).exitMultiSelect
                              : S.of(context).cancelEdit,
                          width: 36,
                          height: 36,
                          iconSize: 16,
                          iconColor: AppColors.onScaffold(context),
                          useOwnLayer: true,
                          stretch: 0.15,
                          onTap: () {
                            if (isSelectionMode) {
                              setState(_resetSelection);
                            } else if (_isEditing) {
                              setState(() {
                                _isEditing = false;
                                _syncReorderedSongs(playlist, force: true);
                              });
                            }
                          },
                        ))
                : null,
            centerTitle: !isSelectionMode,
            desktopTitleSize: !DesktopShellScope.isTvOf(context) &&
                    const {'favorites', 'recent', 'local'}.contains(playlist.id)
                ? 17
                : 20,
            title: isSelectionMode
                ? S.of(context).selectedCount(_selectedFavoriteIds.length)
                : _isEditing
                ? S.of(context).editPlaylist
                : S
                      .of(context)
                      .playlistTitleCount(
                        S
                            .of(context)
                            .builtinPlaylistName(playlist.id, playlist.name),
                        playlist.songCount,
                      ),
            actions: [
              if (isFavorites &&
                  DesktopShellScope.isDesktopOf(context) &&
                  !isSelectionMode &&
                  !_isEditing &&
                  currentPageSongs.isNotEmpty)
                FxIconButton(
                  tooltip: S.of(context).enterMultiSelect,
                  onPressed: () => setState(() => _desktopSelecting = true),
                  icon: const KoyzeIcon(CupertinoIcons.checkmark_circle),
                ),
              if (isSelectionMode) ...[
                FxIconButton(
                  tooltip: isAllFavoritesSelected
                      ? S.of(context).deselectAll
                      : S.of(context).selectAll,
                  onPressed: _selectionBusy || currentPageSongs.isEmpty
                      ? null
                      : () => _toggleAllFavoriteSelection(
                          currentPageSongs,
                          allSelected: isAllFavoritesSelected,
                        ),
                  icon: KoyzeIcon(
                    isAllFavoritesSelected
                        ? CupertinoIcons.xmark_square
                        : CupertinoIcons.checkmark_square,
                    color: AppColors.accentOf(context),
                  ),
                ),
                FxIconButton(
                  tooltip: S.of(context).downloadSelected,
                  onPressed: _selectionBusy || _selectedFavoriteIds.isEmpty
                      ? null
                      : () => _downloadSelectedFavorites(playlist),
                  icon: KoyzeIcon(
                    CupertinoIcons.arrow_down_to_line,
                    color: AppColors.accentOf(context),
                  ),
                ),
              ],
              if (!isSelectionMode && _isEditing)
                TvFocusable(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () async {
                    try {
                      await ref
                          .read(playlistServiceProvider)
                          .updatePlaylist(
                            id: playlist.id,
                            songs: _reorderedSongs
                                .map((entry) => entry.song)
                                .toList(),
                          );
                      if (mounted) setState(() => _isEditing = false);
                    } catch (error) {
                      if (!context.mounted) return;
                      _showMutationError(S.of(context).saveFailed, error);
                    }
                  },
                  child: IgnorePointer(
                    child: CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      onPressed: () {},
                      child: Text(
                        S.of(context).save,
                        style: TextStyle(color: AppColors.accentOf(context)),
                      ),
                    ),
                  ),
                )
              else if (!isSelectionMode)
                KoyzePopupMenuButton<String>(
                  tooltip: S.of(context).more,
                  iconSize: 19,
                  icon: KoyzeIcon(
                    CupertinoIcons.ellipsis,
                    size: 19,
                    fontWeight: FontWeight.w600,
                    color: AppColors.onScaffold(context),
                  ),
                  color: AppColors.dialogBg(context),
                  onSelected: (value) async {
                    try {
                      switch (value) {
                        case 'play_all':
                          if (playlist.songCount > 0) {
                            await _playSong(playerService, playlist, 0);
                          }
                        case 'favorite_all':
                          final added = await ref
                              .read(playlistServiceProvider)
                              .addAllSongsToFavorites(playlist.id);
                          if (context.mounted) {
                            showAppNotification(
                              added > 0
                                  ? S.of(context).favoritedSongs(added)
                                  : S.of(context).alreadyFavorited,
                              type: AppNotificationType.success,
                            );
                          }
                        case 'duplicates':
                          await context.push('/duplicates');
                        case 'clear_favorites':
                          await _showClearFavoritesDialog(
                            context,
                            ref,
                            playlist,
                          );
                        case 'edit':
                          _showEditDialog(context, ref, playlist);
                        case 'sort_name':
                          await ref
                              .read(playlistServiceProvider)
                              .sortSongsByName(playlist.id);
                          if (!mounted) return;
                          setState(() {
                            _desktopSort = null;
                            final latest = ref
                                .read(playlistServiceProvider)
                                .getPlaylist(playlist.id);
                            if (latest != null) {
                              _syncReorderedSongs(latest, force: true);
                            }
                          });
                        case 'sort_artist':
                          await ref
                              .read(playlistServiceProvider)
                              .sortSongsByArtist(playlist.id);
                          if (!mounted) return;
                          setState(() {
                            _desktopSort = null;
                            final latest = ref
                                .read(playlistServiceProvider)
                                .getPlaylist(playlist.id);
                            if (latest != null) {
                              _syncReorderedSongs(latest, force: true);
                            }
                          });
                        case 'sort_duration':
                          await ref
                              .read(playlistServiceProvider)
                              .sortSongsByDuration(playlist.id);
                          if (!mounted) return;
                          setState(() {
                            _desktopSort = null;
                            final latest = ref
                                .read(playlistServiceProvider)
                                .getPlaylist(playlist.id);
                            if (latest != null) {
                              _syncReorderedSongs(latest, force: true);
                            }
                          });
                        case 'reorder':
                          final songs = await ref
                              .read(playlistServiceProvider)
                              .getAllSongs(playlist.id);
                          if (!mounted) return;
                          setState(() {
                            _isEditing = true;
                            _syncReorderedSongs(
                              playlist.copyWith(songs: songs),
                              force: true,
                            );
                          });
                        case 'export_m3u':
                          await _exportM3u(context, ref, playlist);
                        case 'delete':
                          _showDeleteDialog(context, ref, playlist);
                      }
                    } catch (error) {
                      if (!context.mounted) return;
                      _showMutationError(
                        S.of(context).actionFailedShort,
                        error,
                      );
                    }
                  },
                  itemBuilder: (context) {
                    final on = AppColors.onScaffold(context);
                    return [
                      PopupMenuItem(
                        value: 'play_all',
                        child: Text(
                          S.of(context).playAll,
                          style: TextStyle(color: on),
                        ),
                      ),
                      if (playlist.id == 'local')
                        PopupMenuItem(
                          value: 'favorite_all',
                          child: Text(
                            S.of(context).favoriteAll,
                            style: TextStyle(color: on),
                          ),
                        ),
                      if (playlist.id != 'recent')
                        PopupMenuItem(
                          value: 'edit',
                          child: Text(
                            S.of(context).editInfo,
                            style: TextStyle(color: on),
                          ),
                        ),
                      PopupMenuItem(
                        value: 'reorder',
                        child: Text(
                          S.of(context).manualSort,
                          style: TextStyle(color: on),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'sort_name',
                        child: Text(
                          S.of(context).sortByTitle,
                          style: TextStyle(color: on),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'sort_artist',
                        child: Text(
                          S.of(context).sortByArtist,
                          style: TextStyle(color: on),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'sort_duration',
                        child: Text(
                          S.of(context).sortByDuration,
                          style: TextStyle(color: on),
                        ),
                      ),
                      if (playlist.id != 'favorites' &&
                          playlist.id != 'recent' &&
                          playlist.id != 'local')
                        PopupMenuItem(
                          value: 'export_m3u',
                          child: Text(
                            S.of(context).exportM3u,
                            style: TextStyle(color: on),
                          ),
                        ),
                      if (playlist.id != 'favorites' &&
                          playlist.id != 'recent' &&
                          playlist.id != 'local')
                        PopupMenuItem(
                          value: 'delete',
                          child: Text(
                            S.of(context).deletePlaylist,
                            style: TextStyle(color: on),
                          ),
                        ),
                      if (playlist.id == 'favorites')
                        PopupMenuItem(
                          value: 'duplicates',
                          child: Text(
                            S.of(context).duplicateSongs,
                            style: TextStyle(color: on),
                          ),
                        ),
                      if (playlist.id == 'favorites' && playlist.songCount > 0)
                        PopupMenuItem(
                          value: 'clear_favorites',
                          child: Text(
                            S.of(context).clearFavorites,
                            style: const TextStyle(color: AppColors.error),
                          ),
                        ),
                    ];
                  },
                ),
            ],
          ),
          child: playlist.songCount == 0
              ? playlist.id == 'local'
                    ? EmptyWidget(
                        icon: CupertinoIcons.folder_open,
                        iconColor: const Color(0xFFAF6BFF),
                        message: S.of(context).localMusic,
                        subtitle: S.of(context).chooseFolderToScan,
                        actionText: S.of(context).addLocalMusicFolder,
                        onAction: () => context.push('/local-music'),
                      )
                    : EmptyWidget(
                        icon: playlist.id == 'favorites'
                            ? CupertinoIcons.heart_fill
                            : playlist.id == 'recent'
                            ? CupertinoIcons.clock
                            : CupertinoIcons.list_bullet,
                        iconColor: playlist.id == 'favorites'
                            ? const Color(0xFFFF453A)
                            : playlist.id == 'recent'
                            ? const Color(0xFF3E8BFF)
                            : null,
                        message: S.of(context).noSongs,
                      )
              : _isEditing
              ? _buildEditableList(playlist)
              : visibleSongsPage!.when(
                  skipLoadingOnRefresh: true,
                  data: (page) => _buildNormalList(
                    playerService,
                    playlist,
                    sorted == null ? page.songs : currentPageSongs,
                    range,
                    focusId,
                    sorted: sorted,
                    isFavorites: isFavorites,
                    isSelectionMode: isSelectionMode,
                  ),
                  loading: () => _buildPageLoading(range),
                  error: (error, _) => Center(
                    child: Text('${S.of(context).loadSongsFailed}: $error'),
                  ),
                ),
      ),
    );
  }

  Widget _buildEditableList(Playlist playlist) {
    final range = _pageRangeFor(_reorderedSongs.length);
    final songs = pageSlice(_reorderedSongs, range);
    final inline = DesktopShellScope.isDesktopOf(context) && range.pageCount > 1;
    // 列表可滚动到栏内部；顶部/底部预留栏空间，避免内容被栏遮挡。
    final topInset = _listTopInset(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return Stack(
      children: [
        Positioned.fill(
          child: ShellContentFrame(
            child: ReorderableList(
              key: ValueKey(range.pageIndex),
              itemCount: songs.length + (inline ? 1 : 0),
              padding: EdgeInsets.only(
                top: topInset,
                // 页码栏是悬浮控件，列表继续延伸到屏幕底部；
                // 不再按页码栏整块高度扣除，避免胶囊下方出现空白。
                bottom:
                    bottomInset +
                    (range.pageCount > 1 && !inline
                        ? PageNavigationBar.listBottomPaddingOf(context)
                        : 0),
              ),
              onReorderItem: (oldIndex, newIndex) {
                setState(() {
                  final item = _reorderedSongs.removeAt(range.start + oldIndex);
                  _reorderedSongs.insert(range.start + newIndex.clamp(0, songs.length - 1), item);
                });
              },
              itemBuilder: (context, index) {
                if (index == songs.length) {
                  return SizedBox(
                    key: const ValueKey('edit-pager'),
                    height: 64,
                    child: _buildPageNavigation(range),
                  );
                }
                final entry = songs[index];
                final song = entry.song;
                return Padding(
                  key: ValueKey(entry.key),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.pageHorizontal,
                    vertical: 4,
                  ),
                  child: GlassSurface(
                    style: AppGlassStyle.regular,
                    backdrop: false,
                    solidBehind: true,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.fromBorderSide(
                      AppGlass.hairline(context, emphasized: false),
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 62),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Row(
                          children: [
                            ReorderableDragStartListener(
                              index: index,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                  horizontal: 2,
                                ),
                                child: KoyzeIcon(
                                  CupertinoIcons.line_horizontal_3,
                                  color: AppColors.mutedText(context),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            SizedBox(
                              width: 28,
                              child: Center(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    '${range.start + index + 1}',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.mutedText(context),
                                      fontFeatures: AppText.tabular,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(
                                AppSong.coverRadius,
                              ),
                              child: SizedBox(
                                width: AppSong.coverExtent,
                                height: AppSong.coverExtent,
                                child: SongArtwork(
                                  song,
                                  width: AppSong.coverExtent,
                                  height: AppSong.coverExtent,
                                  cacheWidth: 96,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: KoyzeCoverAlignedText(
                                title: Text(
                                  song.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textHeightBehavior:
                                      koyzeFlushTextHeightBehavior,
                                  style: TextStyle(
                                    color: AppColors.onScaffold(context),
                                    fontSize: 14.5,
                                    height: 1.18,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: Text(
                                  song.singer,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textHeightBehavior:
                                      koyzeFlushTextHeightBehavior,
                                  style: TextStyle(
                                    color: AppColors.mutedText(context),
                                    fontSize: 12,
                                    height: 1.2,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        if (!DesktopShellScope.isDesktopOf(context)) Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _buildPageNavigation(range),
        ),
      ],
    );
  }

  Widget _buildNormalList(
    dynamic playerService,
    Playlist playlist,
    List<MusicItem> songs,
    PageRange range,
    String? focusId, {
    required bool isFavorites,
    required bool isSelectionMode,
    required List<({int origIndex, MusicItem song})>? sorted,
  }) {
    _centerInitialSong(range);
    // 页面级一次性读取收藏集合，行内直接查 Set，避免滚动时每行创建异步查询。
    final favoriteSongs = isFavorites
        ? const <MusicItem>[]
        : ref.watch(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];
    // 列表全屏可滚动到栏内部；顶部/底部预留栏空间，滚动时才进入渐变区。
    final topInset = _listTopInset(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final listBottomPad =
        bottomInset +
        (range.pageCount > 1
            ? PageNavigationBar.listBottomPaddingOf(context)
            : 16);

    final isDesktop = DesktopShellScope.isDesktopOf(context);
    if (isDesktop) {
      return _buildDesktopTableList(
        playerService,
        playlist,
        songs,
        range,
        focusId,
        sorted: sorted,
        favoriteSongs: favoriteSongs,
        isFavorites: isFavorites,
        isSelectionMode: isSelectionMode,
      );
    }

    Widget buildSongList(BuildContext context, BoxConstraints constraints) {
      final columns = AdaptiveSongList.columnCountFor(constraints.maxWidth);
      _lastListColumns = columns;
      final multiCol = columns > 1;
      final compactMultiCol = multiCol && constraints.maxWidth < 680;
      return NotificationListener<ScrollStartNotification>(
        onNotification: (_) {
          _swipeController.close();
          return false;
        },
        child: AdaptiveSongList.builder(
          key: PageStorageKey('playlist-${playlist.id}-${range.pageIndex}'),
          controller: _scrollController,
          itemExtent: AppSong.rowExtent,
          landscapeItemExtent: AppSong.rowExtent + 4,
          crossAxisSpacing: compactMultiCol ? 10 : 12,
          mainAxisSpacing: 8,
          itemCount: songs.length,
          padding: EdgeInsets.only(
            left: multiCol ? AppSpace.pageHorizontal : 0,
            right: multiCol ? AppSpace.pageHorizontal : 0,
            top: topInset,
            // 页码栏是悬浮控件，列表继续延伸到屏幕底部。
            bottom: listBottomPad,
          ),
          itemBuilder: (context, index) {
            final song = songs[index];
            final songIndex = range.start + index;
            final focused = focusId != null && song.id == focusId;
            final selected = _selectedFavoriteIds.contains(song.identityKey);
            final margin = multiCol
                ? EdgeInsets.zero
                : const EdgeInsets.symmetric(
                    horizontal: AppSpace.pageHorizontal,
                    vertical: 4,
                  );
            final tile = KoyzeSongTile(
              song: song,
              index: isSelectionMode ? null : songIndex,
              focused: focused,
              selected: selected,
              showAlbum: true,
              showDuration: !isSelectionMode && !compactMultiCol,
              playFeedbackOnTap: !isSelectionMode,
              onLongPress: isFavorites
                  ? () => _toggleFavoriteSelection(song)
                  : null,
              onTap: isSelectionMode
                  ? () => _toggleFavoriteSelection(song)
                  : () => _playSong(playerService, playlist, songIndex),
              leadingOverride: isSelectionMode
                  ? SizedBox(
                      width: AppSong.coverExtent,
                      height: AppSong.coverExtent,
                      child: Center(
                        child: CupertinoCheckbox(
                          value: selected,
                          activeColor: AppColors.accentOf(context),
                          onChanged: (_) => _toggleFavoriteSelection(song),
                        ),
                      ),
                    )
                  : null,
              // 所有歌单歌曲行统一去掉右侧三点菜单：右侧仅保留简洁的时长 + 收藏心形，
              trailing: isSelectionMode
                  ? null
                  : FavoriteButton(
                      song: song,
                      isFavorite: isFavorites
                          ? true
                          : isFavoriteMusic(song, favoriteSongs),
                    ),
            );
            if (isFavorites) {
              return swipeToAddSong(
                context: context,
                controller: _swipeController,
                song: song,
                index: songIndex,
                enabled: !isSelectionMode,
                margin: margin,
                child: tile,
              );
            }
            return KoyzeSwipeActionTile(
              itemKey: '${playlist.id}:$songIndex:${song.identityKey}',
              controller: _swipeController,
              margin: margin,
              actionLabel: S.of(context).remove,
              onAction: () => _removeSongFromPlaylist(playlist.id, songIndex),
              child: tile,
            );
          },
        ),
      );
    }

    return Stack(
      children: [
        Positioned.fill(
          child: ShellContentFrame(
            maxWidth: 1180,
            child: RepaintBoundary(
              child: LayoutBuilder(builder: buildSongList),
            ),
          ),
        ),
        // 底栏悬浮在列表之上（栏高度不变），列表可滚动到栏内部。
        if (!DesktopShellScope.isDesktopOf(context)) Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _buildPageNavigation(range),
        ),
      ],
    );
  }

  /// 按桌面表头选中的属性列对整张歌单做非破坏性视图排序（保留原始下标映射）。
  List<({int origIndex, MusicItem song})> _sortDesktopEntries(
    List<MusicItem> songs,
    DesktopSongSort? sort,
    Map<String, String> platformNames,
  ) {
    final entries = [
      for (var i = 0; i < songs.length; i++) (origIndex: i, song: songs[i]),
    ];
    if (sort == null) return entries;
    final dir = sort.ascending ? 1 : -1;

    int compareOptionalText(String a, String b, String fallbackA, String fallbackB) {
      final aEmpty = a.trim().isEmpty;
      final bEmpty = b.trim().isEmpty;
      if (aEmpty && bEmpty) return PinyinText.compare(fallbackA, fallbackB);
      if (aEmpty) return 1;
      if (bEmpty) return -1;
      final primary = PinyinText.compare(a, b) * dir;
      if (primary != 0) return primary;
      return PinyinText.compare(fallbackA, fallbackB);
    }

    String sourceLabelOf(MusicItem song) {
      final key = song.platform.isNotEmpty ? song.platform : song.source;
      return platformNames[key] ?? key.toUpperCase();
    }

    entries.sort((left, right) {
      final a = left.song;
      final b = right.song;
      switch (sort.column) {
        case DesktopSongSortColumn.title:
          final cmp = PinyinText.compare(a.name, b.name) * dir;
          return cmp != 0 ? cmp : left.origIndex.compareTo(right.origIndex);
        case DesktopSongSortColumn.artist:
          final cmp = compareOptionalText(a.singer, b.singer, a.name, b.name);
          return cmp != 0 ? cmp : left.origIndex.compareTo(right.origIndex);
        case DesktopSongSortColumn.album:
          final cmp = compareOptionalText(a.album, b.album, a.name, b.name);
          return cmp != 0 ? cmp : left.origIndex.compareTo(right.origIndex);
        case DesktopSongSortColumn.source:
          final cmp = compareOptionalText(
            sourceLabelOf(a),
            sourceLabelOf(b),
            a.name,
            b.name,
          );
          return cmp != 0 ? cmp : left.origIndex.compareTo(right.origIndex);
        case DesktopSongSortColumn.duration:
          final da = a.effectiveDuration;
          final db = b.effectiveDuration;
          if (da <= Duration.zero && db <= Duration.zero) {
            return left.origIndex.compareTo(right.origIndex);
          }
          if (da <= Duration.zero) return 1;
          if (db <= Duration.zero) return -1;
          final cmp = da.compareTo(db) * dir;
          return cmp != 0 ? cmp : left.origIndex.compareTo(right.origIndex);
      }
    });
    return entries;
  }

  /// 桌面端歌单详情单列歌曲表格（我喜欢的音乐 / 最近播放 / 自建歌单通用）。
  Widget _buildDesktopTableList(
    dynamic playerService,
    Playlist playlist,
    List<MusicItem> songs,
    PageRange range,
    String? focusId, {
    required List<MusicItem> favoriteSongs,
    required List<({int origIndex, MusicItem song})>? sorted,
    required bool isFavorites,
    required bool isSelectionMode,
  }) {
    _lastListColumns = 1;
    final topInset = _listTopInset(context);
    final obscuredBottom = RootShellLayout.obscuredBottomOf(context);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final listBottomPad =
        (obscuredBottom > bottomInset ? obscuredBottom : bottomInset) + 16;
    final displayedSongs = songs;

    Future<void> playAtDisplayIndex(int displayIndex) async {
      if (sorted == null) {
        await _playSong(
          playerService,
          playlist,
          range.start + displayIndex,
        );
        return;
      }
      if (displayedSongs.isEmpty) return;
      try {
        await playerService.setQueue(
          [for (final entry in sorted) entry.song],
          startIndex: range.start + displayIndex,
          manualPlayName: displayedSongs[displayIndex].name,
        );
      } catch (error) {
        if (!mounted) return;
        _showMutationError(S.of(context).loadSongsFailed, error);
      }
    }

    return Stack(
      children: [
        Positioned.fill(
          child: DesktopSongTable(
            songs: displayedSongs,
            topInset: topInset,
            scrollController: _scrollController,
            storageKey: PageStorageKey(
              'desktop-playlist-${playlist.id}-${range.pageIndex}',
            ),
            bottomPadding: listBottomPad,
            rankOffset: range.start,
            firstRowBuilder: _pageFocus.firstRow,
            footer: range.pageCount > 1 ? _buildPageNavigation(range) : null,
            focusedSongId: focusId,
            isSelectionMode: isSelectionMode,
            selectedIds: _selectedFavoriteIds,
            allFavorited: isFavorites,
            favoriteSongs: favoriteSongs,
            sort: _desktopSort,
            onSortChanged: (next) => setState(() => _desktopSort = next),
            onTapSong: (index) {
              final song = displayedSongs[index];
              if (isSelectionMode) {
                _toggleFavoriteSelection(song);
              } else {
                unawaited(playAtDisplayIndex(index));
              }
            },
            onPlayFromContextMenu: (index) =>
                unawaited(playAtDisplayIndex(index)),
            onRemoveSong: isFavorites
                ? null
                : (index) => _removeSongFromPlaylist(
                    playlist.id,
                    sorted?[range.start + index].origIndex ?? range.start + index,
                  ),
          ),
        ),
      ],
    );
  }

  Widget _buildPageLoading(PageRange range) {
    return Stack(
      children: [
        Positioned.fill(
          child: ShellContentFrame(
            maxWidth: 1180,
            child: SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              padding: koyzeAppBarContentPadding(
                context,
                toolbarHeight: songListToolbarHeight(context),
                extra: 12,
                bottom: 88,
              ),
              child: const KoyzeSongListSkeleton(showIndex: true),
            ),
          ),
        ),
        if (!DesktopShellScope.isDesktopOf(context)) Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _buildPageNavigation(range),
        ),
      ],
    );
  }

  void _resetSelection() {
    _desktopSelecting = false;
    _selectedFavoriteIds.clear();
  }

  void _toggleFavoriteSelection(MusicItem song) {
    _swipeController.close();
    setState(() {
      if (!_selectedFavoriteIds.add(song.identityKey)) {
        _selectedFavoriteIds.remove(song.identityKey);
      }
    });
  }

  Future<void> _removeSongFromPlaylist(String playlistId, int songIndex) async {
    try {
      await ref
          .read(playlistServiceProvider)
          .removeSongOccurrence(playlistId, songIndex);
    } catch (error) {
      if (!mounted) return;
      _showMutationError(S.of(context).removeFailed, error);
    }
  }

  void _toggleAllFavoriteSelection(
    List<MusicItem> currentPageSongs, {
    required bool allSelected,
  }) {
    if (_selectionBusy) return;
    if (allSelected) {
      final currentPageIds = currentPageSongs.map((song) => song.identityKey);
      setState(() => _selectedFavoriteIds.removeAll(currentPageIds));
      return;
    }

    setState(() {
      _selectedFavoriteIds
        ..clear()
        ..addAll(currentPageSongs.map((song) => song.identityKey));
    });
  }

  Future<List<MusicItem>> _selectedFavoriteSongs(Playlist playlist) async {
    final selectedIds = Set<String>.from(_selectedFavoriteIds);
    if (selectedIds.isEmpty) return const [];
    final songs = await ref
        .read(playlistServiceProvider)
        .getAllSongs(playlist.id);
    return songs
        .where((song) => selectedIds.contains(song.identityKey))
        .toList(growable: false);
  }

  Future<void> _downloadSelectedFavorites(Playlist playlist) async {
    if (_selectedFavoriteIds.isEmpty || _selectionBusy) return;
    setState(() => _selectionBusy = true);
    try {
      final songs = await _selectedFavoriteSongs(playlist);
      final download = ref.read(downloadSongProvider);
      for (final song in songs) {
        await download(song);
      }
      if (!mounted) return;
      showAppNotification(
        songs.isEmpty
            ? S.of(context).nothingSelectedToDownload
            : S.of(context).queuedDownloads(songs.length),
        type: songs.isEmpty
            ? AppNotificationType.info
            : AppNotificationType.success,
      );
    } catch (error) {
      _showMutationError(S.of(context).downloadFailed, error);
    } finally {
      if (mounted) setState(() => _selectionBusy = false);
    }
  }

  Future<void> _playSong(
    dynamic playerService,
    Playlist playlist,
    int index,
  ) async {
    try {
      if (playlist.songCount <= 0) return;
      final library = ref.read(playlistServiceProvider);
      await playerService.playPagedPlaylist(
        songCount: playlist.songCount,
        startIndex: index,
        playlistId: playlist.id,
        manual: true,
        loadPage: (offset, limit) async {
          final page = await library.getSongsPage(
            playlist.id,
            offset: offset,
            limit: limit,
          );
          return page.songs;
        },
      );
    } catch (error) {
      // State.context 需用 State 自身的 mounted 守护（见 linter 说明）。
      if (!mounted) return;
      _showMutationError(S.of(context).loadSongsFailed, error);
    }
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
                  color: AppColors.fill(ctx),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              const SizedBox(height: 10),
              CupertinoTextField(
                controller: descController,
                focusNode: descFocus,
                textInputAction: TextInputAction.done,
                style: TextStyle(color: AppColors.onScaffold(ctx)),
                placeholder: S.of(context).descriptionLabel,
                placeholderStyle: TextStyle(color: AppColors.mutedText(ctx)),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: AppColors.fill(ctx),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ],
          ),
          actions: [
            TvFocusable(
              borderRadius: BorderRadius.circular(12),
              onTap: () => Navigator.pop(ctx),
              child: IgnorePointer(
                child: CupertinoButton(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  onPressed: () {},
                  child: Text(
                    S.of(context).cancel,
                    style: TextStyle(color: AppColors.mutedText(ctx)),
                  ),
                ),
              ),
            ),
            TvFocusable(
              borderRadius: BorderRadius.circular(12),
              onTap: () async {
                try {
                  await ref
                      .read(playlistServiceProvider)
                      .updatePlaylist(
                        id: playlist.id,
                        name: nameController.text,
                        description: descController.text,
                      );
                } catch (error) {
                  if (context.mounted) {
                    _showMutationError(S.of(context).saveFailed, error);
                  }
                  return;
                }
                if (!ctx.mounted) return;
                Navigator.pop(ctx);
              },
              child: IgnorePointer(
                child: CupertinoButton.filled(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  onPressed: () {},
                  child: Text(S.of(context).save),
                ),
              ),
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

  Future<void> _showClearFavoritesDialog(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) async {
    final confirmed = await showKoyzeDialog<bool>(
      context: context,
      builder: (ctx) => KoyzeDialog(
        backgroundColor: AppColors.dialogBg(context),
        title: Text(
          S.of(context).clearFavoritesTitle,
          style: TextStyle(color: AppColors.onScaffold(context)),
        ),
        content: Text(
          S.of(context).clearFavoritesBody(playlist.songCount),
          style: TextStyle(color: AppColors.secondaryText(context)),
        ),
        actions: [
          TvFocusable(
            borderRadius: BorderRadius.circular(12),
            onTap: () => Navigator.pop(ctx, false),
            child: IgnorePointer(
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                onPressed: () {},
                child: Text(
                  S.of(context).cancel,
                  style: TextStyle(color: AppColors.mutedText(context)),
                ),
              ),
            ),
          ),
          TvFocusable(
            borderRadius: BorderRadius.circular(12),
            onTap: () => Navigator.pop(ctx, true),
            child: IgnorePointer(
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                color: AppColors.error,
                borderRadius: BorderRadius.circular(12),
                onPressed: () {},
                child: Text(
                  S.of(context).confirmClear,
                  style: const TextStyle(color: CupertinoColors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final playlistService = ref.read(playlistServiceProvider);
      final songs = await playlistService.getAllSongs('favorites');
      final removed = await playlistService.removeSongsFromPlaylist(
        'favorites',
        songs.map((song) => song.identityKey),
      );
      if (!mounted) return;
      setState(() {
        _pageIndex = 0;
        _pendingCenteredSongIndex = null;
        _syncReorderedSongs(
          playlist.copyWith(songs: const <MusicItem>[]),
          force: true,
        );
      });
      if (!context.mounted) return;
      showAppNotification(
        removed > 0
            ? S.of(context).unfavoritedSongs(removed)
            : S.of(context).favoritesAlreadyEmpty,
        type: AppNotificationType.success,
      );
    } catch (error) {
      if (!context.mounted) return;
      _showMutationError(S.of(context).unfavoriteFailed, error);
    }
  }

  /// 把歌单写成 M3U8 交给系统的「另存为」。
  ///
  /// 本地曲目导出真实文件路径（换到 foobar2000 / 车机都能直接用）；网络
  /// 曲目导出它当前的直链，虽然会过期，但至少保留了标题歌手，重新导入时
  /// 还能按名字匹配。
  Future<void> _exportM3u(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) async {
    final s = S.of(context);
    final full =
        ref.read(playlistServiceProvider).getPlaylist(playlist.id) ?? playlist;
    if (full.songs.isEmpty) {
      showAppNotification(s.exportM3uEmpty, type: AppNotificationType.info);
      return;
    }
    final entries = <M3uEntry>[];
    for (final song in full.songs) {
      final filePath = song.meta?['filePath']?.toString();
      final location = (filePath != null && filePath.isNotEmpty)
          ? filePath
          : (song.url ?? '');
      if (location.isEmpty) continue;
      entries.add(
        M3uEntry(
          location: location,
          title: song.name,
          artist: song.singer,
          duration: song.duration,
        ),
      );
    }
    final bytes = Uint8List.fromList(utf8.encode(buildM3u(entries)));
    final fileName = '${_safeFileName(full.name)}.m3u8';
    try {
      final path = await FilePicker.saveFile(
        dialogTitle: s.exportM3u,
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: const ['m3u8', 'm3u'],
        // 移动端（含鸿蒙）的 saveFile 由原生侧落盘，字节必须一起传；
        // 桌面端只返回路径，内容要自己写。判据见 save_file_target.dart。
        bytes: saveFileNeedsBytes ? bytes : null,
      );
      if (path == null) return;
      if (callerWritesSavedFile) {
        await File(path).writeAsBytes(bytes);
      }
      if (!context.mounted) return;
      showAppNotification(s.exportM3uSaved, type: AppNotificationType.success);
    } catch (error) {
      if (!context.mounted) return;
      showAppNotification(
        s.exportM3uFailed('$error'),
        type: AppNotificationType.error,
      );
    }
  }

  /// 去掉文件名里不能出现的字符。歌单名常带 `/` 和 `:`（「周杰伦: 精选」）。
  static String _safeFileName(String name) {
    final cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    return cleaned.isEmpty ? 'playlist' : cleaned;
  }

  void _showDeleteDialog(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) {
    showKoyzeDialog(
      context: context,
      builder: (ctx) => KoyzeDialog(
        backgroundColor: AppColors.dialogBg(context),
        title: Text(
          S.of(context).deletePlaylist,
          style: TextStyle(color: AppColors.onScaffold(context)),
        ),
        content: Text(
          S.of(context).deletePlaylistConfirm(playlist.name),
          style: TextStyle(color: AppColors.secondaryText(context)),
        ),
        actions: [
          TvFocusable(
            borderRadius: BorderRadius.circular(12),
            onTap: () => Navigator.pop(ctx),
            child: IgnorePointer(
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                onPressed: () {},
                child: Text(
                  S.of(context).cancel,
                  style: TextStyle(color: AppColors.mutedText(context)),
                ),
              ),
            ),
          ),
          TvFocusable(
            borderRadius: BorderRadius.circular(12),
            onTap: () async {
              try {
                await ref
                    .read(playlistServiceProvider)
                    .deletePlaylist(playlist.id);
              } catch (error) {
                if (context.mounted) {
                  _showMutationError(S.of(context).deleteFailed, error);
                }
                return;
              }
              if (!ctx.mounted || !context.mounted) return;
              Navigator.pop(ctx);
              Navigator.pop(context);
            },
            child: IgnorePointer(
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                color: AppColors.error,
                borderRadius: BorderRadius.circular(12),
                onPressed: () {},
                child: Text(
                  S.of(context).delete,
                  style: const TextStyle(color: CupertinoColors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _showMutationError(String action, Object error) {
    if (!mounted) return;
    showAppNotification('$action: $error', type: AppNotificationType.error);
  }
}
