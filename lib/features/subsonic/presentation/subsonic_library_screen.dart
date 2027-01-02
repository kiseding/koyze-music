import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../router/app_routes.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/artwork_image.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_song_table.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/empty_widget.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/koyze_song_tile.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/pressable.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../leaderboard/presentation/leaderboard_provider.dart'
    show platformDisplayNamesProvider;
import '../../local_music/domain/local_music_scraper.dart';
import '../../local_music/presentation/local_music_provider.dart';
import '../../local_music/presentation/scrape_provider.dart';
import '../../nas/domain/nas_kind.dart';
import '../../nas/domain/nas_library_groups.dart';
import '../../nas/domain/self_hosted_kind.dart';
import '../../nas/presentation/nas_library_screen.dart';
import '../../nas/presentation/nas_provider.dart';
import '../../player/domain/music_item.dart';
import '../../player/presentation/player_provider.dart';
import 'subsonic_provider.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
class SubsonicLibraryScreen extends ConsumerStatefulWidget {
  const SubsonicLibraryScreen({super.key});

  @override
  ConsumerState<SubsonicLibraryScreen> createState() =>
      _SubsonicLibraryScreenState();
}

class _SubsonicLibraryScreenState extends ConsumerState<SubsonicLibraryScreen> {
  final TextEditingController _searchController = TextEditingController();
  bool _scraping = false;
  bool _refreshing = false;
  int _scrapeDone = 0;
  int _scrapeTotal = 0;
  int _tabIndex = 0;
  String _query = '';
  DesktopSongSort? _desktopSort;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _invalidateSongs(SelfHostedKind kind) {
    final nasKind = kind.nasKind;
    if (nasKind == null) {
      ref.invalidate(subsonicLibrarySongsProvider);
    } else {
      ref.invalidate(nasLibrarySongsProvider(nasKind));
    }
  }

  /// 刷新按钮：绕过缓存整库重扫。以前这里只是 invalidate，重新进页面还是走
  /// 缓存，用户会以为「刷新没反应」。
  Future<void> _refreshSongs(SelfHostedKind kind) async {
    final nasKind = kind.nasKind;
    if (nasKind == null) {
      ref.invalidate(subsonicLibrarySongsProvider);
      return;
    }
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      await refreshNasLibrary(ref, nasKind);
    } catch (error) {
      if (mounted) {
        showAppNotification(
          '${S.of(context).loadSongsFailed}: $error',
          type: AppNotificationType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final kind = ref.watch(selfHostedKindProvider);
    final nasKind = kind.nasKind;
    final subsonicConnected = ref.watch(subsonicConnectedProvider);
    final nasConnected = nasKind == null
        ? false
        : ref.watch(nasConnectedProvider(nasKind));
    final connected = nasKind == null ? subsonicConnected : nasConnected;
    final configHost = nasKind == null
        ? ref.watch(subsonicConfigProvider).hostLabel
        : ref.watch(nasConfigProvider(nasKind)).hostLabel;
    final songsAsync = nasKind == null
        ? ref.watch(subsonicLibrarySongsProvider)
        : ref.watch(nasLibrarySongsProvider(nasKind));
    final on = AppColors.onScaffold(context);
    final muted = AppColors.mutedText(context);
    final accent = AppColors.accentOf(context);
    final showFolders = nasKind == NasKind.webdav;
    final tabLabels = <String>[
      S.of(context).songs,
      S.of(context).albums,
      S.of(context).artists,
      if (showFolders) S.of(context).folders,
    ];
    final tabCount = tabLabels.length;
    final activeTab = _tabIndex.clamp(0, tabCount - 1);

    if (DesktopShellScope.isDesktopOf(context)) {
      return _buildDesktopView(
        context,
        kind: kind,
        connected: connected,
        configHost: configHost,
        songsAsync: songsAsync,
        tabLabels: tabLabels,
        activeTab: activeTab,
      );
    }

    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(
        title: S.of(context).nasLibrary,
        actions: [
          FxIconButton(
            tooltip: S.of(context).connectionSettings,
            icon: KoyzeIcon(CupertinoIcons.gear, color: on),
            onPressed: () =>
                context.push(AppRoutes.subsonicSettingsUri(kind: kind)),
          ),
          if (connected)
            songsAsync.maybeWhen(
              data: (songs) => songs.isEmpty
                  ? const SizedBox.shrink()
                  : FxIconButton(
                      tooltip: _scraping
                          ? S.of(context).scraping
                          : S.of(context).scrapeArtworkLyrics,
                      icon: KoyzeIcon(
                        CupertinoIcons.wand_stars,
                        color: _scraping ? accent : on,
                      ),
                      onPressed: _scraping
                          ? null
                          : () => _scrape(songs, kind),
                    ),
              orElse: () => const SizedBox.shrink(),
            ),
          if (connected)
            FxIconButton(
              tooltip: S.of(context).refresh,
              icon: _refreshing
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: AppLoadingIndicator(
                        strokeWidth: 2,
                        color: accent,
                      ),
                    )
                  : KoyzeIcon(CupertinoIcons.refresh, color: on),
              onPressed: _scraping || _refreshing
                  ? null
                  : () => _refreshSongs(kind),
            ),
        ],
        bottom: connected && tabCount > 1
            ? PreferredSize(
                preferredSize: const Size.fromHeight(44),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: SizedBox(
                    width: double.infinity,
                    child: GlassSegmentedControl(
                      useOwnLayer: true,
                      height: 32,
                      selectedIndex: activeTab,
                      selectedTextStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: on,
                      ),
                      unselectedTextStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: muted,
                      ),
                      segments: [
                        for (final label in tabLabels)
                          GlassSegment(label: label),
                      ],
                      onSegmentSelected: (value) {
                        setState(() => _tabIndex = value);
                      },
                    ),
                  ),
                ),
              )
            : null,
      ),
      child: !connected
          ? _status(
              _empty(
                context,
                icon: CupertinoIcons.wifi_slash,
                title: S.of(context).notConnected(kind.title),
                subtitle: kind.intro,
                actionLabel: S.of(context).goConnect,
                onAction: () =>
                    context.push(AppRoutes.subsonicSettingsUri(kind: kind)),
              ),
            )
          : songsAsync.when(
              loading: () => _status(
                const Padding(
                  padding: EdgeInsets.fromLTRB(
                    AppSpace.pageHorizontal,
                    8,
                    AppSpace.pageHorizontal,
                    24,
                  ),
                  child: KoyzeSongListSkeleton(showIndex: true),
                ),
              ),
              error: (error, _) => _status(
                _empty(
                  context,
                  icon: CupertinoIcons.exclamationmark_circle,
                  title: S.of(context).loadSongsFailed,
                  subtitle: '$error',
                  actionLabel: S.of(context).retry,
                  onAction: () => _invalidateSongs(kind),
                ),
              ),
              data: (songs) {
                if (songs.isEmpty) {
                  return _status(
                    _empty(
                      context,
                      icon: CupertinoIcons.music_albums,
                      title: S.of(context).noSongsOnServer,
                      subtitle: S.of(context).connectedHost(configHost),
                      actionLabel: S.of(context).refresh,
                      onAction: () => _refreshSongs(kind),
                    ),
                  );
                }
                return switch (activeTab) {
                  0 => _songList(songs),
                  1 => _collectionList(context, songs, NasGrouping.album),
                  2 => _collectionList(context, songs, NasGrouping.artist),
                  _ => _collectionList(context, songs, NasGrouping.folder),
                };
              },
            ),
    );
  }

  Widget _buildDesktopView(
    BuildContext context, {
    required SelfHostedKind kind,
    required bool connected,
    required String configHost,
    required AsyncValue<List<MusicItem>> songsAsync,
    required List<String> tabLabels,
    required int activeTab,
  }) {
    final s = S.of(context);
    final rawSongs = songsAsync.valueOrNull ?? const <MusicItem>[];
    final q = _query.trim().toLowerCase();
    final filteredSongs = q.isEmpty
        ? rawSongs
        : rawSongs
              .where(
                (song) =>
                    song.name.toLowerCase().contains(q) ||
                    song.singer.toLowerCase().contains(q) ||
                    song.album.toLowerCase().contains(q),
              )
              .toList(growable: false);
    final platformNames = ref.watch(platformDisplayNamesProvider);
    final sortedSongs = applyDesktopSongSort(
      filteredSongs,
      _desktopSort,
      platformNames: platformNames,
    );

    final actions = <Widget>[
      if (connected && sortedSongs.isNotEmpty && activeTab == 0)
        DesktopActionButton(
          icon: CupertinoIcons.play_fill,
          label: s.playAll,
          primary: true,
          onTap: () => _play(sortedSongs, 0),
        ),
      if (connected && rawSongs.isNotEmpty)
        DesktopActionButton(
          icon: CupertinoIcons.wand_stars,
          label: _scraping ? s.scraping : s.scrapeArtworkLyrics,
          loading: _scraping,
          onTap: _scraping ? null : () => _scrape(rawSongs, kind),
        ),
      if (connected)
        DesktopActionButton(
          icon: CupertinoIcons.refresh,
          label: s.refresh,
          loading: _refreshing,
          onTap: _scraping || _refreshing ? null : () => _refreshSongs(kind),
        ),
      DesktopActionButton(
        icon: CupertinoIcons.gear,
        label: s.connectionSettings,
        primary: !connected,
        onTap: () => context.push(AppRoutes.subsonicSettingsUri(kind: kind)),
      ),
    ];

    final scrapeBanner = !_scraping
        ? null
        : DesktopWorkbenchCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CupertinoLinearProgress(
                  value: _scrapeTotal == 0 ? null : _scrapeDone / _scrapeTotal,
                ),
                const SizedBox(height: 6),
                Text(
                  s.scrapingProgress(_scrapeDone, _scrapeTotal),
                  style: TextStyle(
                    color: AppColors.mutedText(context),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          );

    if (!connected) {
      return DesktopSubpageScaffold(
        title: s.nasLibrary,
        badge: DesktopStatusPill(
          label: s.notConnected(kind.title),
          showDot: true,
        ),
        actions: actions,
        fixedBody: Center(
          child: _empty(
            context,
            icon: CupertinoIcons.wifi_slash,
            title: s.notConnected(kind.title),
            subtitle: kind.intro,
            actionLabel: s.goConnect,
            onAction: () =>
                context.push(AppRoutes.subsonicSettingsUri(kind: kind)),
          ),
        ),
      );
    }

    final toolbar = Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 10,
      children: [
        DesktopFilterPillBar<int>(
          items: [
            for (var i = 0; i < tabLabels.length; i++)
              (value: i, label: tabLabels[i], count: null, icon: null),
          ],
          selected: activeTab,
          onSelected: (value) => setState(() => _tabIndex = value),
        ),
        DesktopSearchField(
          controller: _searchController,
          placeholder: s.en ? 'Filter library…' : '筛选歌曲、歌手或专辑…',
          onChanged: (value) => setState(() => _query = value),
        ),
      ],
    );

    final topBanner = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (scrapeBanner != null) ...[
          scrapeBanner,
          const SizedBox(height: 12),
        ],
        toolbar,
      ],
    );

    return songsAsync.when(
      loading: () => DesktopSubpageScaffold(
        title: s.nasLibrary,
        subtitle: s.connectedHost(configHost),
        maxWidth: 1320,
        badge: DesktopStatusPill(
          label: kind.title,
          color: AppColors.success,
          showDot: true,
        ),
        actions: actions,
        topBanner: topBanner,
        body: const KoyzeSongListSkeleton(showIndex: true),
      ),
      error: (error, _) => DesktopSubpageScaffold(
        title: s.nasLibrary,
        subtitle: s.connectedHost(configHost),
        maxWidth: 1320,
        actions: actions,
        fixedBody: Center(
          child: _empty(
            context,
            icon: CupertinoIcons.exclamationmark_circle,
            title: s.loadSongsFailed,
            subtitle: '$error',
            actionLabel: s.retry,
            onAction: () => _invalidateSongs(kind),
          ),
        ),
      ),
      data: (songs) {
        if (songs.isEmpty) {
          return DesktopSubpageScaffold(
            title: s.nasLibrary,
            subtitle: s.connectedHost(configHost),
            maxWidth: 1320,
            badge: DesktopStatusPill(
              label: kind.title,
              color: AppColors.success,
              showDot: true,
            ),
            actions: actions,
            fixedBody: Center(
              child: _empty(
                context,
                icon: CupertinoIcons.music_albums,
                title: s.noSongsOnServer,
                subtitle: s.connectedHost(configHost),
                actionLabel: s.refresh,
                onAction: () => _refreshSongs(kind),
              ),
            ),
          );
        }

        if (activeTab == 0) {
          return DesktopSubpageScaffold(
            title: s.nasLibrary,
            subtitle: s.connectedHost(configHost),
            maxWidth: 1320,
            badge: DesktopStatusPill(
              label: '${kind.title} · ${filteredSongs.length}',
              color: AppColors.success,
              showDot: true,
            ),
            actions: actions,
            topBanner: topBanner,
            fixedBody: DesktopSongTable(
              songs: sortedSongs,
              topInset: 0,
              bottomPadding: 12,
              sort: _desktopSort,
              onSortChanged: (next) => setState(() => _desktopSort = next),
              onTapSong: (index) => _play(sortedSongs, index),
            ),
          );
        }

        final grouping = switch (activeTab) {
          1 => NasGrouping.album,
          2 => NasGrouping.artist,
          _ => NasGrouping.folder,
        };
        final collections = groupNasSongs(
          filteredSongs,
          grouping,
          unknownAlbum: s.unknownAlbum,
          unknownArtist: s.unknownArtist,
        );
        final icon = switch (grouping) {
          NasGrouping.album => CupertinoIcons.music_albums,
          NasGrouping.artist => CupertinoIcons.person,
          NasGrouping.folder => CupertinoIcons.folder,
        };

        return DesktopSubpageScaffold(
          title: s.nasLibrary,
          subtitle: s.connectedHost(configHost),
          maxWidth: 1320,
          badge: DesktopStatusPill(
            label: '${kind.title} · ${collections.length}',
            color: AppColors.success,
            showDot: true,
          ),
          actions: actions,
          topBanner: topBanner,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 1040
                  ? 4
                  : (constraints.maxWidth >= 720
                        ? 3
                        : (constraints.maxWidth >= 460 ? 2 : 1));
              final gap = 12.0;
              final tileW = (constraints.maxWidth - gap * (cols - 1)) / cols;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final collection in collections)
                    SizedBox(
                      width: tileW,
                      child: TvFocusable(
                        semanticLabel: collection.title,
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => context.push(
                          '/subsonic/collection',
                          extra: collection,
                        ),
                        builder: (context, focused, hovered) =>
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 120),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: (hovered || focused)
                                    ? AppColors.fill(context)
                                    : AppColors.card(context),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: AppColors.hairline(context),
                                  width: 0.6,
                                ),
                              ),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: SizedBox(
                                      width: 48,
                                      height: 48,
                                      child: collection.artwork == null
                                          ? ColoredBox(
                                              color: AppColors.fill(context),
                                              child: Center(
                                                child: KoyzeIcon(
                                                  icon,
                                                  size: 22,
                                                  color: AppColors.mutedText(
                                                    context,
                                                  ),
                                                ),
                                              ),
                                            )
                                          : ArtworkImage(
                                              collection.artwork!,
                                              width: 48,
                                              height: 48,
                                              fit: BoxFit.cover,
                                            ),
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
                                          collection.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.onScaffold(
                                              context,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          collection.subtitle,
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
                                  KoyzeIcon(
                                    CupertinoIcons.chevron_right,
                                    size: 14,
                                    color: AppColors.mutedText(context),
                                  ),
                                ],
                              ),
                            ),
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

  ({int done, int total})? get _scrapeProgress =>
      _scraping ? (done: _scrapeDone, total: _scrapeTotal) : null;

  Widget _status(Widget child) => NasLibraryScrollView(
    scrapeProgress: _scrapeProgress,
    slivers: [SliverFillRemaining(hasScrollBody: false, child: child)],
  );

  Widget _songList(List<MusicItem> songs) => NasLibraryScrollView(
    scrapeProgress: _scrapeProgress,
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
        onPlay: (index) => _play(songs, index),
      ),
    ],
  );

  Widget _collectionList(
    BuildContext context,
    List<MusicItem> songs,
    NasGrouping grouping,
  ) {
    final strings = S.of(context);
    final collections = groupNasSongs(
      songs,
      grouping,
      unknownAlbum: strings.unknownAlbum,
      unknownArtist: strings.unknownArtist,
    );
    final on = AppColors.onScaffold(context);
    final muted = AppColors.mutedText(context);
    final icon = switch (grouping) {
      NasGrouping.album => CupertinoIcons.music_albums,
      NasGrouping.artist => CupertinoIcons.person,
      NasGrouping.folder => CupertinoIcons.folder,
    };
    return NasLibraryScrollView(
      scrapeProgress: _scrapeProgress,
      semanticChildCount: collections.length,
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            AppSpace.pageHorizontal,
            8,
            AppSpace.pageHorizontal,
            32 + MediaQuery.paddingOf(context).bottom,
          ),
          sliver: SliverLayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.crossAxisExtent >= 1320
                  ? 4
                  : (constraints.crossAxisExtent >= 960
                        ? 3
                        : (constraints.crossAxisExtent >= 560 ? 2 : 1));
              final multiCol = columns > 1;
              Widget buildCollectionTile(BuildContext context, int index) {
                final collection = collections[index];
                final coverRadius = BorderRadius.circular(AppSong.coverRadius);
                return Padding(
                  padding: multiCol
                      ? EdgeInsets.zero
                      : const EdgeInsets.only(bottom: 8),
                  child: Pressable(
                    borderRadius: BorderRadius.circular(16),
                    captureExpandRect: true,
                    onTap: () =>
                        context.push('/subsonic/collection', extra: collection),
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
                          padding: const EdgeInsets.fromLTRB(12, 8, 10, 8),
                          child: Row(
                            children: [
                              Container(
                                width: 46,
                                height: 46,
                                foregroundDecoration: BoxDecoration(
                                  borderRadius: coverRadius,
                                  border: Border.all(
                                    color: AppColors.hairline(context),
                                    width: 0.6,
                                  ),
                                ),
                                child: ClipRRect(
                                  borderRadius: coverRadius,
                                  child: collection.artwork == null
                                      ? ColoredBox(
                                          color: AppGlass.fill(
                                            context,
                                            style: AppGlassStyle.regular,
                                          ),
                                          child: KoyzeIcon(
                                            icon,
                                            color: muted,
                                            size: 22,
                                          ),
                                        )
                                      : ArtworkImage(
                                          collection.artwork!,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) => KoyzeIcon(
                                            icon,
                                            color: muted,
                                            size: 22,
                                          ),
                                        ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: KoyzeCoverAlignedText(
                                  title: Text(
                                    collection.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textHeightBehavior:
                                        koyzeFlushTextHeightBehavior,
                                    style: TextStyle(
                                      color: on,
                                      fontSize: 14.5,
                                      height: 1.18,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  subtitle: Text(
                                    [
                                      if (collection.subtitle.trim().isNotEmpty)
                                        collection.subtitle,
                                      S
                                          .of(context)
                                          .songCountValue(
                                            collection.songs.length,
                                          ),
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textHeightBehavior:
                                        koyzeFlushTextHeightBehavior,
                                    style: TextStyle(
                                      color: muted,
                                      fontSize: 12,
                                      height: 1.2,
                                      fontFeatures: AppText.tabular,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              KoyzeIcon(
                                CupertinoIcons.chevron_right,
                                color: muted,
                                size: 20,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }

              if (!multiCol) {
                return SliverList.builder(
                  itemCount: collections.length,
                  itemBuilder: buildCollectionTile,
                );
              }
              return SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: columns,
                  mainAxisExtent: 66,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 8,
                ),
                itemCount: collections.length,
                itemBuilder: buildCollectionTile,
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _scrape(List<MusicItem> songs, SelfHostedKind kind) async {
    if (_scraping || songs.isEmpty) return;
    setState(() {
      _scraping = true;
      _scrapeDone = 0;
      _scrapeTotal = songs.length;
    });
    try {
      final scraper = ref.read(localMusicScraperProvider);
      final store = await ref.read(musicScrapeStoreProvider.future);
      final matched = await scrapeMusicItems(
        scraper: scraper,
        store: store,
        songs: songs,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _scrapeDone = done;
            _scrapeTotal = total;
          });
        },
      );
      if (!mounted) return;
      ref.read(scrapeRevisionProvider.notifier).state++;
      _invalidateSongs(kind);
      showAppNotification(
        matched == 0
            ? S.of(context).noOnlineMatch
            : S.of(context).matchedSongs(matched, songs.length),
      );
    } catch (error) {
      if (!mounted) return;
      showAppNotification(
        S.of(context).scrapeFailed(error),
        type: AppNotificationType.error,
      );
    } finally {
      if (mounted) setState(() => _scraping = false);
    }
  }

  Future<void> _play(List<MusicItem> songs, int index) async {
    if (songs.isEmpty) return;
    try {
      await ref
          .read(playerServiceProvider)
          .playPlaylist(songs, index: index, manualPlayName: songs[index].name);
    } catch (error) {
      if (!mounted) return;
      showAppNotification(
        '${S.of(context).playFailed}: $error',
        type: AppNotificationType.error,
      );
    }
  }

  Widget _empty(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required String actionLabel,
    required VoidCallback onAction,
  }) {
    return EmptyWidget(
      icon: icon,
      iconColor: icon == CupertinoIcons.exclamationmark_circle
          ? AppColors.error
          : const Color(0xFF38BDF8),
      message: title,
      subtitle: subtitle,
      actionText: actionLabel,
      onAction: onAction,
    );
  }
}
