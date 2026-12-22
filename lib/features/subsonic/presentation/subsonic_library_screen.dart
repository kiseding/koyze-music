import 'package:flutter/cupertino.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../router/app_routes.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/artwork_image.dart';
import '../../../core/widgets/empty_widget.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/koyze_song_tile.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/pressable.dart';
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

class SubsonicLibraryScreen extends ConsumerStatefulWidget {
  const SubsonicLibraryScreen({super.key});

  @override
  ConsumerState<SubsonicLibraryScreen> createState() =>
      _SubsonicLibraryScreenState();
}

class _SubsonicLibraryScreenState extends ConsumerState<SubsonicLibraryScreen> {
  bool _scraping = false;
  bool _refreshing = false;
  int _scrapeDone = 0;
  int _scrapeTotal = 0;
  int _tabIndex = 0;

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

    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(
        title: S.of(context).nasLibrary,
        actions: [
          FxIconButton(
            tooltip: S.of(context).connectionSettings,
            icon: Icon(CupertinoIcons.gear, color: on),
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
                      icon: Icon(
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
                  : Icon(CupertinoIcons.refresh, color: on),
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
                    child: CupertinoSlidingSegmentedControl<int>(
                      groupValue: activeTab,
                      children: {
                        for (var i = 0; i < tabLabels.length; i++)
                          i: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: Text(
                              tabLabels[i],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: activeTab == i
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: activeTab == i ? on : muted,
                              ),
                            ),
                          ),
                      },
                      onValueChanged: (value) {
                        if (value != null) {
                          setState(() => _tabIndex = value);
                        }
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
                                          child: Icon(
                                            icon,
                                            color: muted,
                                            size: 22,
                                          ),
                                        )
                                      : ArtworkImage(
                                          collection.artwork!,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) => Icon(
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
                              Icon(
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
