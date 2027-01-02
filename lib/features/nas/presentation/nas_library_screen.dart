import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:koyze/l10n/app_strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_song_table.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/empty_widget.dart';
import '../../../core/widgets/favorite_button.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/koyze_song_tile.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/route_entrance_gate.dart';
import '../../leaderboard/presentation/leaderboard_provider.dart'
    show platformDisplayNamesProvider;
import '../../local_music/domain/local_music_scraper.dart';
import '../../local_music/presentation/local_music_provider.dart';
import '../../local_music/presentation/scrape_provider.dart';
import '../../player/domain/music_item.dart';
import '../../player/presentation/player_provider.dart';
import '../../playlist/presentation/playlist_provider.dart';
import '../domain/nas_kind.dart';
import 'nas_provider.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
class NasLibraryScreen extends ConsumerStatefulWidget {
  const NasLibraryScreen({super.key, required this.kind});

  final NasKind kind;

  @override
  ConsumerState<NasLibraryScreen> createState() => _NasLibraryScreenState();
}

class _NasLibraryScreenState extends ConsumerState<NasLibraryScreen> {
  bool _scraping = false;
  int _scrapeDone = 0;
  int _scrapeTotal = 0;
  DesktopSongSort? _desktopSort;

  NasKind get kind => widget.kind;

  @override
  Widget build(BuildContext context) {
    final connected = ref.watch(nasConnectedProvider(kind));
    final config = ref.watch(nasConfigProvider(kind));
    final songsAsync = ref.watch(nasLibrarySongsProvider(kind));
    if (DesktopShellScope.isDesktopOf(context)) {
      return _buildDesktopView(context, connected, config.hostLabel, songsAsync);
    }
    final on = AppColors.onScaffold(context);
    final accent = AppColors.accentOf(context);

    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(
        title: kind.libraryTitle,
        actions: [
          FxIconButton(
            tooltip: S.of(context).connectionSettings,
            icon: KoyzeIcon(CupertinoIcons.gear, color: on),
            onPressed: () => context.push(kind.settingsRoute),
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
                      onPressed: _scraping ? null : () => _scrape(songs),
                    ),
              orElse: () => const SizedBox.shrink(),
            ),
          if (connected)
            FxIconButton(
              tooltip: S.of(context).refresh,
              icon: KoyzeIcon(CupertinoIcons.refresh, color: on),
              onPressed: _scraping
                  ? null
                  : () => ref.invalidate(nasLibrarySongsProvider(kind)),
            ),
        ],
      ),
      child: NasLibraryScrollView(
        scrapeProgress: _scraping
            ? (done: _scrapeDone, total: _scrapeTotal)
            : null,
        slivers: [
          if (!connected)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _empty(
                context,
                icon: CupertinoIcons.wifi_slash,
                title: S.of(context).notConnected(kind.title),
                subtitle: kind.settingsSubtitle,
                actionLabel: S.of(context).goConnect,
                onAction: () => context.push(kind.settingsRoute),
              ),
            )
          else
            songsAsync.when(
              loading: () => const SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    AppSpace.pageHorizontal,
                    8,
                    AppSpace.pageHorizontal,
                    24,
                  ),
                  child: KoyzeSongListSkeleton(showIndex: true),
                ),
              ),
              error: (error, _) => SliverFillRemaining(
                hasScrollBody: false,
                child: _empty(
                  context,
                  icon: CupertinoIcons.exclamationmark_circle,
                  title: S.of(context).loadSongsFailed,
                  subtitle: '$error',
                  actionLabel: S.of(context).retry,
                  onAction: () => ref.invalidate(nasLibrarySongsProvider(kind)),
                ),
              ),
              data: (songs) {
                if (songs.isEmpty) {
                  return SliverFillRemaining(
                    hasScrollBody: false,
                    child: _empty(
                      context,
                      icon: CupertinoIcons.music_albums,
                      title: S.of(context).noSongsOnServer,
                      subtitle: S.of(context).connectedHost(config.hostLabel),
                      actionLabel: S.of(context).refresh,
                      onAction: () =>
                          ref.invalidate(nasLibrarySongsProvider(kind)),
                    ),
                  );
                }
                return NasSongSliver(
                  padding: EdgeInsets.fromLTRB(
                    AppSpace.pageHorizontal,
                    8,
                    AppSpace.pageHorizontal,
                    32 + MediaQuery.paddingOf(context).bottom,
                  ),
                  songs: songs,
                  onPlay: (index) => _play(songs, index),
                );
              },
            ),
        ],
        semanticChildCount: connected ? songsAsync.valueOrNull?.length : null,
      ),
    );
  }

  Widget _buildDesktopView(
    BuildContext context,
    bool connected,
    String hostLabel,
    AsyncValue<List<MusicItem>> songsAsync,
  ) {
    final s = S.of(context);
    final rawSongs = songsAsync.valueOrNull ?? const <MusicItem>[];
    final platformNames = ref.watch(platformDisplayNamesProvider);
    final sortedSongs = applyDesktopSongSort(
      rawSongs,
      _desktopSort,
      platformNames: platformNames,
    );

    final headerActions = <Widget>[
      if (connected && rawSongs.isNotEmpty) ...[
        DesktopActionButton(
          icon: CupertinoIcons.play_fill,
          label: s.playAll,
          primary: true,
          onTap: () => _play(sortedSongs, 0),
        ),
        DesktopActionButton(
          icon: CupertinoIcons.wand_stars,
          label: _scraping ? s.scraping : s.scrapeArtworkLyrics,
          loading: _scraping,
          onTap: _scraping ? null : () => _scrape(rawSongs),
        ),
      ],
      if (connected)
        DesktopActionButton(
          icon: CupertinoIcons.refresh,
          label: s.refresh,
          onTap: _scraping
              ? null
              : () => ref.invalidate(nasLibrarySongsProvider(kind)),
        ),
      DesktopActionButton(
        icon: CupertinoIcons.gear,
        label: s.connectionSettings,
        primary: !connected,
        onTap: () => context.push(kind.settingsRoute),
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
        title: kind.libraryTitle,
        badge: DesktopStatusPill(
          label: s.notConnected(kind.title),
          showDot: true,
        ),
        actions: headerActions,
        fixedBody: Center(
          child: _empty(
            context,
            icon: CupertinoIcons.wifi_slash,
            title: s.notConnected(kind.title),
            subtitle: kind.settingsSubtitle,
            actionLabel: s.goConnect,
            onAction: () => context.push(kind.settingsRoute),
          ),
        ),
      );
    }

    return songsAsync.when(
      loading: () => DesktopSubpageScaffold(
        title: kind.libraryTitle,
        subtitle: s.connectedHost(hostLabel),
        badge: DesktopStatusPill(
          label: s.en ? 'Connected' : '已连接',
          color: AppColors.success,
          showDot: true,
        ),
        actions: headerActions,
        topBanner: scrapeBanner,
        body: const KoyzeSongListSkeleton(showIndex: true),
      ),
      error: (error, _) => DesktopSubpageScaffold(
        title: kind.libraryTitle,
        subtitle: s.connectedHost(hostLabel),
        actions: headerActions,
        fixedBody: Center(
          child: _empty(
            context,
            icon: CupertinoIcons.exclamationmark_circle,
            title: s.loadSongsFailed,
            subtitle: '$error',
            actionLabel: s.retry,
            onAction: () => ref.invalidate(nasLibrarySongsProvider(kind)),
          ),
        ),
      ),
      data: (songs) {
        if (songs.isEmpty) {
          return DesktopSubpageScaffold(
            title: kind.libraryTitle,
            subtitle: s.connectedHost(hostLabel),
            badge: DesktopStatusPill(
              label: s.en ? 'Connected' : '已连接',
              color: AppColors.success,
              showDot: true,
            ),
            actions: headerActions,
            fixedBody: Center(
              child: _empty(
                context,
                icon: CupertinoIcons.music_albums,
                title: s.noSongsOnServer,
                subtitle: s.connectedHost(hostLabel),
                actionLabel: s.refresh,
                onAction: () => ref.invalidate(nasLibrarySongsProvider(kind)),
              ),
            ),
          );
        }
        return DesktopSubpageScaffold(
          title: kind.libraryTitle,
          subtitle: s.connectedHost(hostLabel),
          maxWidth: 1320,
          badge: DesktopStatusPill(
            label: s.en ? '${songs.length} tracks' : '${songs.length} 首',
            color: AppColors.success,
            showDot: true,
          ),
          actions: headerActions,
          topBanner: scrapeBanner,
          fixedBody: DesktopSongTable(
            songs: sortedSongs,
            topInset: 0,
            bottomPadding: 12,
            sort: _desktopSort,
            onSortChanged: (next) => setState(() => _desktopSort = next),
            onTapSong: (index) => _play(sortedSongs, index),
          ),
        );
      },
    );
  }

  Future<void> _scrape(List<MusicItem> songs) async {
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
      ref.invalidate(nasLibrarySongsProvider(kind));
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

/// 把标题栏留位放进滚动内容，让列表能在标题栏下方经过。
class NasLibraryScrollView extends StatelessWidget {
  const NasLibraryScrollView({
    super.key,
    required this.slivers,
    this.semanticChildCount,
    this.scrapeProgress,
  });

  final List<Widget> slivers;
  final int? semanticChildCount;
  final ({int done, int total})? scrapeProgress;

  @override
  Widget build(BuildContext context) {
    final topInset = koyzeAppBarExtent(context);
    final progress = scrapeProgress;
    return RouteEntranceGate(
      builder: (context, settled) => CustomScrollView(
        semanticChildCount: semanticChildCount,
        scrollCacheExtent: settled ? null : const ScrollCacheExtent.pixels(0),
        slivers: [
          if (progress == null)
            SliverToBoxAdapter(child: SizedBox(height: topInset))
          else
            PinnedHeaderSliver(
              child: Padding(
                padding: EdgeInsets.fromLTRB(16, topInset + 12, 16, 0),
                child: GlassSurface(
                  style: AppGlassStyle.regular,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.fromBorderSide(
                    AppGlass.hairline(context, emphasized: false),
                  ),
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CupertinoLinearProgress(
                        value: progress.total == 0
                            ? null
                            : progress.done / progress.total,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        S
                            .of(context)
                            .scrapingProgress(progress.done, progress.total),
                        style: TextStyle(
                          color: AppColors.mutedText(context),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ...slivers,
        ],
      ),
    );
  }
}

/// 自建音乐库和合集共享的歌曲列表，横屏保持双列、按行排序。
class NasSongSliver extends ConsumerWidget {
  const NasSongSliver({
    super.key,
    required this.padding,
    required this.songs,
    required this.onPlay,
  });

  final EdgeInsets padding;
  final List<MusicItem> songs;
  final ValueChanged<int> onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favoriteSongs =
        ref.watch(favoriteSongsProvider).valueOrNull ?? const <MusicItem>[];
    return SliverPadding(
      padding: padding,
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.crossAxisExtent >= 1320
              ? 4
              : (constraints.crossAxisExtent >= 960
                    ? 3
                    : (constraints.crossAxisExtent >= 560 ? 2 : 1));
          final multiCol = columns > 1;
          Widget buildSong(BuildContext context, int index) {
            final song = songs[index];
            return KoyzeSongTile(
              song: song,
              index: index,
              showAlbum: true,
              showDuration: true,
              margin: multiCol
                  ? EdgeInsets.zero
                  : const EdgeInsets.only(bottom: 8),
              onTap: () => onPlay(index),
              trailing: FavoriteButton(
                song: song,
                isFavorite: isFavoriteMusic(song, favoriteSongs),
              ),
            );
          }

          if (!multiCol) {
            return SliverList.builder(
              itemCount: songs.length,
              itemBuilder: buildSong,
            );
          }
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisExtent: AppSong.rowExtent,
              crossAxisSpacing: 10,
              mainAxisSpacing: 8,
            ),
            itemCount: songs.length,
            itemBuilder: buildSong,
          );
        },
      ),
    );
  }
}
