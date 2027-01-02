import 'package:flutter/cupertino.dart';
import 'package:flutter/scheduler.dart';
import 'dart:async';

import 'package:go_router/go_router.dart';
import 'app_routes.dart';
import '../core/logging/app_log.dart';
import '../core/card_expand.dart';
import '../core/player_route_progress.dart';
import '../core/motion/motion_tokens.dart';
import '../core/motion/transition_snapshot.dart';
import '../core/performance/low_memory.dart';
import '../core/theme/app_colors.dart';
import '../core/widgets/root_shell_layout.dart';
import '../l10n/app_strings.dart';
import '../features/home/presentation/home_screen.dart';
import '../features/home/presentation/main_scaffold.dart';
import '../features/player/presentation/player_screen.dart';
import '../features/search/presentation/search_screen.dart';
import '../features/search/presentation/artist_detail_screen.dart';
import '../features/search/presentation/album_detail_screen.dart';
import '../features/search/presentation/song_list_detail_screen.dart';
import '../features/player/domain/music_item.dart';
import '../features/playlist/presentation/playlist_screen.dart';
import '../features/playlist/presentation/playlist_detail_screen.dart';
import '../features/settings/presentation/settings_screen.dart';
import '../features/settings/presentation/platform_api_edit_screen.dart';
import '../features/settings/presentation/platform_api_screen.dart';
import '../features/settings/presentation/terms_screen.dart';
import '../features/download/presentation/download_screen.dart';
import '../features/download/presentation/download_folder_screen.dart';
import '../features/custom_source/presentation/custom_source_screen.dart';
import '../features/ai/presentation/ai_assistant_screen.dart';
import '../features/ai/presentation/ai_schedules_screen.dart';
import '../features/ai/presentation/ai_settings_screen.dart';
import '../features/equalizer/presentation/equalizer_screen.dart';
import '../features/leaderboard/presentation/leaderboard_screen.dart';
import '../features/leaderboard/presentation/leaderboard_settings_screen.dart';
import '../features/sync/presentation/sync_screen.dart';
import '../features/stats/presentation/stats_screen.dart';
import '../features/playlist/presentation/duplicate_screen.dart';
import '../features/recommend/presentation/recommendation_screen.dart';
import '../features/local_music/presentation/local_music_screen.dart';
import '../features/local_music/presentation/local_file_manager_screen.dart';
import '../features/nas/domain/nas_kind.dart';
import '../features/nas/domain/self_hosted_kind.dart';
import '../features/nas/presentation/nas_library_screen.dart';
import '../features/nas/presentation/nas_playlist_detail_screen.dart';
import '../features/nas/presentation/nas_settings_screen.dart';
import '../features/nas/domain/nas_library_groups.dart';
import '../features/nas/presentation/nas_collection_screen.dart';
import '../features/subsonic/presentation/subsonic_library_screen.dart';
import '../features/subsonic/presentation/subsonic_playlist_detail_screen.dart';
import '../features/subsonic/presentation/subsonic_settings_screen.dart';
import '../features/lyric/presentation/lyric_display_screen.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();
final GlobalKey<SwipeBranchContainerState> _swipeBranchKey =
    GlobalKey<SwipeBranchContainerState>();

int _lastPlayerPushMs = 0;
String? _lastSafePushLocation;
int _lastSafePushMs = 0;
const int _kPushDebounceMs = 280;

/// 左缘右滑收拢成型后锁定播放器路由反向动画：pop 后进度保持、
/// 迷你栏无缝接管，避免先弹回全屏再播放关闭动效。
void _lockPlayerRouteDismiss() {
  playerRouteDismissLocked = true;
}

bool _isCurrentRoute(String path) => routerMatchIs(path);

/// `push` puts the player on the root navigator as an imperative match.
/// [GoRouterState.uri] ignores those matches, so the shell path stays `/`.
bool routerHasFullscreenPlayer() => routerMatchIs(AppRoutes.player);

/// 返回当前栈顶真正可见的 URI（穿透 [ImperativeRouteMatch]），
/// 避免 `currentConfiguration.uri` 在 `push` 二级页后仍停留在底层壳层路径。
Uri currentRouterUri() => _topMostUri(appRouter.routerDelegate.currentConfiguration);

Uri _topMostUri(RouteMatchList list) {
  for (var i = list.matches.length - 1; i >= 0; i--) {
    final match = list.matches[i];
    if (match is ImperativeRouteMatch) {
      return _topMostUri(match.matches);
    }
  }
  return list.uri;
}

/// 当前根导航器上是否存在通过 `push` 叠在主壳之上的二级页或全屏页。
bool routerHasImperativeOverlay() =>
    _hasImperative(appRouter.routerDelegate.currentConfiguration.matches);

bool _hasImperative(List<RouteMatchBase> matches) {
  for (final match in matches) {
    if (match is ImperativeRouteMatch) return true;
    if (match is ShellRouteMatch && _hasImperative(match.matches)) {
      return true;
    }
  }
  return false;
}

bool routerMatchIs(String path) {
  final configuration = appRouter.routerDelegate.currentConfiguration;
  if (_topMostUri(configuration).path == path) return true;
  if (configuration.uri.path == path) return true;
  return _matchesLocation(configuration.matches, path);
}

bool _matchesLocation(List<RouteMatchBase> matches, String path) {
  for (final match in matches) {
    final location = match.matchedLocation;
    if (location == path || (path != '/' && location.startsWith('$path/'))) {
      return true;
    }
    if (match is ImperativeRouteMatch &&
        _matchesLocation(match.matches.matches, path)) {
      return true;
    }
    if (match is ShellRouteMatch && _matchesLocation(match.matches, path)) {
      return true;
    }
  }
  return false;
}

const _rootBranchLocations = AppRoutes.rootBranchLocations;

/// 防抖且去重的路由 push：阻止连点同一入口在同帧或 280ms 内叠加多份相同页面。
Future<T?> safePush<T extends Object?>(
  BuildContext context,
  String location, {
  Object? extra,
}) {
  final now = DateTime.now().millisecondsSinceEpoch;
  if (location == _lastSafePushLocation && now - _lastSafePushMs < _kPushDebounceMs) {
    return Future<T?>.value(null);
  }
  if (currentRouterUri().toString() == location) {
    return Future<T?>.value(null);
  }
  _lastSafePushLocation = location;
  _lastSafePushMs = now;
  return context.push<T>(location, extra: extra);
}

/// Switch tabs from the side rail. A page covering the right pane is closed
/// first, so the rail never has to draw that page itself.
void selectRootBranch(int index) {
  if (index < 0 || index >= _rootBranchLocations.length) return;
  if (rootPopupRouteCount.value > 0) {
    rootNavigatorKey.currentState?.popUntil((route) => route is! PopupRoute);
  }
  final location = _rootBranchLocations[index];
  final topPath = currentRouterUri().path;
  if (routerHasImperativeOverlay() || !_rootBranchLocations.contains(topPath)) {
    appRouter.go(location);
    return;
  }
  final state = _swipeBranchKey.currentState;
  if (state != null) {
    state.select(index);
  } else {
    appRouter.go(location);
  }
}

Future<void> pushPlayerRoute(
  BuildContext context, {
  required bool hasSong,
  bool openLyrics = false,
}) async {
  if (!hasSong || _isCurrentRoute(AppRoutes.player)) return;
  final now = DateTime.now().millisecondsSinceEpoch;
  if (now - _lastPlayerPushMs < _kPushDebounceMs) return;
  _lastPlayerPushMs = now;
  await context.push(AppRoutes.playerUri(openLyrics: openLyrics));
}

/// 处理小组件 / 深链打开播放器的请求。
/// 支持 `koyze://nowplaying`、`koyze://search` 等意图。
void routeWidgetLaunch(Uri? uri) {
  if (uri == null) return;
  final host = uri.host.toLowerCase();
  if (host == 'nowplaying') {
    if (_isCurrentRoute(AppRoutes.player)) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastPlayerPushMs < _kPushDebounceMs) return;
    _lastPlayerPushMs = now;
    unawaited(appRouter.push(AppRoutes.player));
    return;
  }
  final mapped = _mapDeepLinkHost(host);
  if (mapped != null) appRouter.go(mapped);
}

String? _mapDeepLinkHost(String host) => switch (host) {
  'home' => AppRoutes.home,
  'leaderboard' => AppRoutes.leaderboard,
  'playlist' => AppRoutes.playlist,
  'settings' => AppRoutes.settings,
  'search' => AppRoutes.search,
  _ => null,
};

/// 桌面播放条位于根 Navigator 下方。播放器铺满窗口时，CupertinoPage 默认的
/// 黑色遮罩也会扩大到底栏，直到路由移除才消失。桌面根页交由播放器管理景深。
/// 始终返回同一 [Page] 子类，避免 Web 缩放跨 720px 或切换 TV 模式时触发
/// `Page.canUpdate == false` 导致根路由替换和 `Duplicate GlobalKey` 崩溃。
class _RootShellPage extends Page<void> {
  const _RootShellPage({
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
    required this.child,
  });

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) =>
      _RootShellRoute(page: this);
}

class _RootShellRoute extends CupertinoPageRoute<void> {
  _RootShellRoute({required _RootShellPage page})
    : super(settings: page, builder: (_) => page.child);

  // 根壳永远是栈底路由，不需要 CupertinoPageRoute 默认的 0x18000000 遮罩，
  // 否则桌面播放器展开/收起时黑色遮罩会盖到底部播放条上。
  @override
  Color? get barrierColor => null;

  @override
  DelegatedTransitionBuilder? get delegatedTransition {
    final base = super.delegatedTransition;
    if (base == null) return null;
    return (
      BuildContext context,
      Animation<double> animation,
      Animation<double> secondaryAnimation,
      bool allowSnapshotting,
      Widget? child,
    ) {
      if (DesktopShellScope.isDesktopOf(context)) return child;
      return base(
        context,
        animation,
        secondaryAnimation,
        allowSnapshotting,
        child,
      );
    };
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (DesktopShellScope.isDesktopOf(context)) return child;
    return super.buildTransitions(context, animation, secondaryAnimation, child);
  }
}

Page<void> buildRootShellPage(
  BuildContext context,
  GoRouterState state,
  Widget child,
) {
  final arguments = {...state.pathParameters, ...state.uri.queryParameters};
  return _RootShellPage(
    key: state.pageKey,
    name: state.name ?? state.path,
    arguments: arguments,
    restorationId: state.pageKey.value,
    child: child,
  );
}

final appRouter = GoRouter(
  navigatorKey: rootNavigatorKey,
  initialLocation: AppRoutes.home,
  observers: [appLogNavigationObserver, _RootPopupObserver()],
  redirect: (context, state) {
    final uri = state.uri;
    if (uri.scheme.toLowerCase() == 'koyze') {
      final host = uri.host.toLowerCase();
      if (host == 'nowplaying') return AppRoutes.player;
      return _mapDeepLinkHost(host) ?? AppRoutes.home;
    }
    return null;
  },
  errorBuilder: (context, state) => _RouteNotFoundScreen(uri: state.uri),
  routes: [
    StatefulShellRoute(
      pageBuilder: (context, state, navigationShell) {
        final shell = MainScaffold(
          navigationShell: navigationShell,
          onBranchTap: (index) {
            // 点击也走 [selectRootBranch]：页面沿最短方向滑到目标页（一次
            // 一屏的位移，方向由前后关系决定），tab 条与手势滑动共用同一
            // 套进度。直接 goBranch 是硬切，页面上没有连续的位移可看。
            AppLog.instance.record('navigation', 'select branch=$index');
            selectRootBranch(index);
          },
        );
        return buildRootShellPage(context, state, shell);
      },
      navigatorContainerBuilder: (context, navigationShell, children) {
        return SwipeBranchContainer(
          key: _swipeBranchKey,
          currentIndex: navigationShell.currentIndex,
          onSelect: (index) {
            AppLog.instance.record('navigation', 'select branch=$index');
            navigationShell.goBranch(index);
          },
          children: children,
        );
      },
      branches: [
        // 四个分支全部 preload。
        //
        // go_router 默认只在「第一次切过去」时才建这条分支的 Navigator，
        // 在此之前 navigatorContainerBuilder 拿到的 children 里那一项是
        // SizedBox.shrink()。横滑是两页同时在屏上的：一边滑走、一边滑入，
        // 而滑入的那页此刻还是个空盒子——手指拖到哪都只看得到一片白，
        // 等松手 goBranch 之后页面才被创建、才去请求数据，于是"滑过去了
        // 还是没加载好"。
        //
        // preload 让四条分支在壳层第一次 build 时就全部建好：页面、列表、
        // 图片请求都在启动阶段（还有启动画面挡着）跑完。之后无论往哪边滑，
        // 邻页从第一像素起就是完整内容，落地即成品。
        StatefulShellBranch(
          preload: true,
          routes: [
            GoRoute(path: '/', builder: (context, state) => const HomeScreen()),
          ],
        ),
        StatefulShellBranch(
          preload: true,
          routes: [
            GoRoute(
              path: '/leaderboard',
              builder: (context, state) => const LeaderboardScreen(),
            ),
          ],
        ),
        StatefulShellBranch(
          preload: true,
          routes: [
            GoRoute(
              path: '/playlist',
              builder: (context, state) => const PlaylistScreen(),
              routes: [
                GoRoute(
                  name: 'playlistDetail',
                  path: 'detail/:playlistId',
                  parentNavigatorKey: rootNavigatorKey,
                  pageBuilder: (context, state) => expandablePage(
                    state.pageKey,
                    PlaylistDetailScreen(
                      playlistId: state.pathParameters['playlistId']!,
                      focusSongId: state.uri.queryParameters['focusSongId'],
                    ),
                    applyDesktopDensity: false,
                  ),
                ),
              ],
            ),
          ],
        ),
        StatefulShellBranch(
          preload: true,
          routes: [
            GoRoute(
              path: '/settings',
              builder: (context, state) => SettingsScreen(
                initialAction: state.uri.queryParameters['action'],
              ),
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: '/search',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        SearchScreen(
          fromHomeSearchBar: state.uri.queryParameters['entry'] == 'home',
        ),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/artist',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        ArtistDetailScreen(
          artistName: state.uri.queryParameters['name'] ?? '',
          platform: state.uri.queryParameters['platform'] ?? '',
          source: state.uri.queryParameters['source'] ?? '',
        ),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/album',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        AlbumDetailScreen(
          albumName: state.uri.queryParameters['album'] ?? '',
          artistName: state.uri.queryParameters['artist'] ?? '',
          albumId: state.uri.queryParameters['albumId'] ?? '',
          platform: state.uri.queryParameters['platform'] ?? '',
          source: state.uri.queryParameters['source'] ?? '',
          year: int.tryParse(state.uri.queryParameters['year'] ?? ''),
        ),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/songlist',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        SongListDetailScreen(
          songList: MusicItem(
            id: state.uri.queryParameters['id'] ?? '',
            name: state.uri.queryParameters['name'] ?? '',
            singer: state.uri.queryParameters['singer'] ?? '',
            source: state.uri.queryParameters['source'] ?? '',
            platform: state.uri.queryParameters['platform'] ?? '',
            isPlayable: false,
          ),
        ),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/quick/leaderboard',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const LeaderboardScreen(standalone: true),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/quick/playlist',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) =>
          expandablePage(state.pageKey, const PlaylistScreen(standalone: true)),
    ),
    GoRoute(
      path: '/quick/settings',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        SettingsScreen(
          initialAction: state.uri.queryParameters['action'],
          standalone: true,
        ),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/player',
      parentNavigatorKey: rootNavigatorKey,
      // 透明但不使用系统 route snapshot，避免打开/关闭时快照层闪成半透明浅色幕。
      pageBuilder: (context, state) => _PlayerTransitionPage(
        key: state.pageKey,
        child: EdgeSwipeDismiss(
          // 左缘右滑直接驱动播放器 morph 进度，全屏界面整体跟手收拢；
          // 播放器进度语义为 1=全屏，与拖动手势相反需取反。
          progress: playerRouteProgress,
          invertProgress: true,
          onDismissCommit: _lockPlayerRouteDismiss,
          child: PlayerScreen(
            openLyrics: state.uri.queryParameters['lyrics'] == '1',
          ),
        ),
      ),
    ),
    GoRoute(
      path: '/local-music',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const LocalMusicScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/local-file-manager',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const LocalFileManagerScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/download',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const DownloadScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      // 由「本地音乐目录」页面里那一行下载目录进入：它列的是"这个库由哪些
      // 目录组成"，下载目录本来就是不可手动移除的那一条。
      path: '/download-folder',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const DownloadFolderScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/custom-source',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const CustomSourceScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      // 只读接口一览：内置平台的地址、参数与响应字段。
      path: '/platform-apis',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const PlatformApiScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      // 内置平台（酷狗）的接口编辑页。
      path: '/platform-apis/edit',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        PlatformApiEditScreen(
          platformId: state.uri.queryParameters['id'] ?? '',
        ),
        applyDesktopDensity: false,
      ),
    ),
    // AI 三个页面都有输入框和可滚动的聊天/列表内容。这里刻意不用
    // fullWidthSwipe：整页手势会把「按住一拖」判成右滑返回，输入框里
    // 选字或轻点一下都能把页面关掉。回到和其它二级页一致的左缘手势。
    GoRoute(
      path: '/ai-assistant',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const AiAssistantScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/ai-schedules',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const AiSchedulesScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/ai-settings',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const AiSettingsScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/equalizer',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const EqualizerScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/subsonic-settings',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        SubsonicSettingsScreen(
          initialKind:
              SelfHostedKind.tryParse(state.uri.queryParameters['kind']) ??
              (state.extra is SelfHostedKind
                  ? state.extra as SelfHostedKind
                  : null),
        ),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/subsonic',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const SubsonicLibraryScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/subsonic/collection',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) {
        final collection = state.extra;
        return expandablePage(
          state.pageKey,
          NasCollectionScreen(
            collection: collection is NasCollection
                ? collection
                : const NasCollection(
                    key: '',
                    title: '',
                    subtitle: '',
                    songs: [],
                  ),
          ),
          applyDesktopDensity: false,
        );
      },
    ),
    GoRoute(
      path: '/subsonic/playlist/:id',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        SubsonicPlaylistDetailScreen(
          playlistId: state.pathParameters['id'] ?? '',
          playlistName: state.extra is String ? state.extra as String : null,
        ),
        applyDesktopDensity: false,
      ),
    ),
    ...[
      for (final kind in NasKind.values) ...[
        GoRoute(
          path: kind.settingsRoute,
          parentNavigatorKey: rootNavigatorKey,
          pageBuilder: (context, state) => expandablePage(
            state.pageKey,
            NasSettingsScreen(kind: kind),
            applyDesktopDensity: false,
          ),
        ),
        GoRoute(
          path: kind.routePrefix,
          parentNavigatorKey: rootNavigatorKey,
          pageBuilder: (context, state) => expandablePage(
            state.pageKey,
            NasLibraryScreen(kind: kind),
            applyDesktopDensity: false,
          ),
        ),
        GoRoute(
          path: '${kind.routePrefix}/playlist/:id',
          parentNavigatorKey: rootNavigatorKey,
          pageBuilder: (context, state) => expandablePage(
            state.pageKey,
            NasPlaylistDetailScreen(
              kind: kind,
              playlistId: state.pathParameters['id'] ?? '',
              playlistName: state.extra is String
                  ? state.extra as String
                  : null,
            ),
            applyDesktopDensity: false,
          ),
        ),
      ],
    ],
    GoRoute(
      path: '/leaderboard-settings',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const LeaderboardSettingsScreen(),
        // 页面内容为纯纵向列表，支持整页任意位置右滑返回。
        fullWidthSwipe: true,
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/leaderboard/detail',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        LeaderboardDetailScreenById(
          id: state.uri.queryParameters['id'] ?? '',
          name: state.uri.queryParameters['name'] ?? '',
        ),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/sync',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const SyncScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/stats',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const StatsScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/terms',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const TermsScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/lyric-display',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const LyricDisplayScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/duplicates',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const DuplicateScreen(),
        applyDesktopDensity: false,
      ),
    ),
    GoRoute(
      path: '/recommend',
      parentNavigatorKey: rootNavigatorKey,
      pageBuilder: (context, state) => expandablePage(
        state.pageKey,
        const RecommendationScreen(),
        applyDesktopDensity: false,
      ),
    ),
  ],
);

class _RootPopupObserver extends NavigatorObserver {
  int _count = 0;

  void _delta(int delta) {
    final next = (_count + delta).clamp(0, 999);
    if (next == _count) return;
    _count = next;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        rootPopupRouteCount.value = _count;
      });
    } else {
      rootPopupRouteCount.value = _count;
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) _delta(1);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) _delta(-1);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PopupRoute) _delta(-1);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final removed = oldRoute is PopupRoute ? 1 : 0;
    final added = newRoute is PopupRoute ? 1 : 0;
    if (added != removed) _delta(added - removed);
  }
}

class _RouteNotFoundScreen extends StatelessWidget {
  const _RouteNotFoundScreen({required this.uri});

  final Uri uri;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accent.withValues(alpha: 0.12),
                ),
                child: KoyzeIcon(
                  CupertinoIcons.compass,
                  size: 30,
                  color: accent,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                uri.path.isEmpty ? '/' : uri.path,
                style: TextStyle(
                  fontSize: 13,
                  color: AppColors.mutedText(context),
                ),
              ),
              const SizedBox(height: 18),
              CupertinoButton(
                onPressed: () => context.go(AppRoutes.home),
                color: accent,
                borderRadius: BorderRadius.circular(999),
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 12,
                ),
                child: Text(
                  s.home,
                  style: TextStyle(
                    color: AppColors.onAccentOf(context),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 全屏播放器专用透明路由。Flutter 的默认 route snapshotting 在透明路由 +
/// 深/浅色主题快速切换首尾帧时可能短暂合成一层浅色快照，表现成全屏半透明白闪。
/// 播放器本身已有基于 [playerRouteProgress] 的元素 morph，所以这里强制实时绘制。
class _PlayerTransitionPage extends Page<void> {
  const _PlayerTransitionPage({required this.child, super.key});

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) =>
      _PlayerTransitionRoute(page: this);
}

// 桌面底栏由外层主壳绘制。只裁掉底页遮罩，播放器与飞行封面仍使用整窗。
class _PlayerUnderlayClipper extends CustomClipper<Rect> {
  const _PlayerUnderlayClipper(this.bottom);
  final double bottom;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width, (size.height - bottom).clamp(0.0, size.height));

  @override
  bool shouldReclip(_PlayerUnderlayClipper oldClipper) => bottom != oldClipper.bottom;
}

class _PlayerTransitionRoute extends PageRoute<void> {
  _PlayerTransitionRoute({required _PlayerTransitionPage page})
    : super(settings: page);

  _PlayerTransitionPage get _page => settings as _PlayerTransitionPage;

  Animation<double>? _cachedParent;
  CurvedAnimation? _cachedCurved;

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => true;

  @override
  Color? get barrierColor => const Color(0x00000000);

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  bool get fullscreenDialog => false;

  @override
  bool get allowSnapshotting => false;

  @override
  DelegatedTransitionBuilder get delegatedTransition => _buildUnderlay;

  Widget? _buildUnderlay(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    bool allowSnapshotting,
    Widget? child,
  ) {
    if (child == null) return null;
    final railScope = SideRailTransitionScope.maybeOf(context);
    final pinRightPane =
        railScope != null && railScope.active && railScope.fullRailWidth > 0;
    final media = MediaQuery.of(context);
    final pinLeft = pinRightPane ? railScope.fullRailWidth : 0.0;
    final pinTop = pinRightPane ? railScope.desktopTopInset : 0.0;
    final pinBottom = pinRightPane ? railScope.desktopBottomInset : 0.0;
    final pinRight = pinRightPane ? railScope.desktopRightInset : 0.0;
    // 窄横屏或桌面三栏壳下全屏播放器接管整窗时，底层主壳仍锁定在原有中间窗格
    // 的四边及安全区，避免收起时重新布局。
    final desktopWindow = pinRightPane &&
        DesktopShellScope.isDesktopOf(context) &&
        !DesktopShellScope.isTvOf(context);
    // 展开第一帧接管主面板裁剪，露出原来的窗口边框。
    final pane = desktopWindow
        ? ClipRRect(
            borderRadius: desktopPaneCorners(
              hasToolbar: pinTop > media.viewPadding.top + kDesktopFrameGap,
              hasDrawer: pinRight > kDesktopFrameGap,
            ),
            child: child,
          )
        : child;
    final Widget pinnedChild = pinRightPane
        ? ColoredBox(
            color: desktopWindow
                ? const Color(0x00000000)
                : AppColors.scaffold(context),
            child: Padding(
              padding: EdgeInsets.fromLTRB(pinLeft, pinTop, pinRight, pinBottom),
              child: MediaQuery(
                data: media.copyWith(
                  size: Size(
                    (media.size.width - pinLeft - pinRight).clamp(
                      0.0,
                      media.size.width,
                    ),
                    (media.size.height - pinTop - pinBottom)
                        .clamp(0.0, media.size.height),
                  ),
                  padding: media.padding.copyWith(
                    left: 0,
                    top: pinTop > 0 ? 0 : media.padding.top,
                    right: pinRight > 0 ? 0 : media.padding.right,
                    bottom: pinBottom > 0 ? 0 : media.padding.bottom,
                  ),
                  viewPadding: media.viewPadding.copyWith(
                    left: 0,
                    top: pinTop > 0 ? 0 : media.viewPadding.top,
                    right: pinRight > 0 ? 0 : media.viewPadding.right,
                    bottom: pinBottom > 0 ? 0 : media.viewPadding.bottom,
                  ),
                ),
                child: pane,
              ),
            ),
          )
        : child;
    final isDark = AppColors.isDark(context);
    final scaffoldBg = AppColors.scaffold(context);
    final hasSideRail = railScope != null && railScope.fullRailWidth > 0;
    final targetRadius = hasSideRail ? 24.0 : kClosingCornerRadius;
    final scrimColor = isDark
        ? const Color(0xff000000)
        : const Color(0xFF11131A);
    final scrimAlpha = isDark ? 0.42 : 0.14;
    final useSaveLayer = !LowMemory.active && !reduceMotion(context);
    final underlay = AnimatedBuilder(
      animation: Listenable.merge([secondaryAnimation, playerRouteProgress]),
      child: pinnedChild,
      builder: (context, child) {
        // Player route progress is already the amount of depth applied to
        // the shell: 0 before opening, 1 while fully covered, then back to 0
        // while closing or dragging. Interpolate the underlay corner radius
        // continuously with depth so it never snaps from rounded to square.
        final p = playerUnderlayDepth(playerRouteProgress.value);
        return playerUnderlaySurface(
          depth: p,
          targetRadius: targetRadius,
          desktopWindow: desktopWindow,
          useSaveLayer: useSaveLayer,
          background: scaffoldBg,
          scrim: scrimColor.withValues(alpha: scrimAlpha * p),
          child: child!,
        );
      },
    );
    return pinBottom > 0
        ? ClipRect(clipper: _PlayerUnderlayClipper(pinBottom), child: underlay)
        : underlay;
  }

  @override
  Simulation? createSimulation({required bool forward}) {
    if (!forward || transitionDuration <= Duration.zero) return null;
    return TransitionStart.deferredSimulation(transitionDuration);
  }

  @override
  TickerFuture didPush() {
    setPlayerRouteMounted(true);
    TransitionStart.hold();
    return super.didPush();
  }

  @override
  Duration get transitionDuration =>
      effectsDuration(const Duration(milliseconds: 360));

  @override
  Duration get reverseTransitionDuration =>
      effectsDuration(const Duration(milliseconds: 280));

  /// 拖拽/左缘手势已把界面收拢到位后再 pop：反向动画清零，路由与屏障
  /// 立即移除，迷你栏无需等一段不可见的过渡时间才能点击。
  @override
  bool didPop(void result) {
    if (playerRouteDismissLocked) {
      controller?.reverseDuration = Duration.zero;
      setPlayerRouteMounted(false);
    } else {
      // Flutter 在反向动画到零的同一帧撤销底页的 delegatedTransition。
      // 等 dispose 才恢复外层窗格会让底页短暂占满全窗。
      controller?.addStatusListener(_onClosingStatus);
    }
    return super.didPop(result);
  }

  void _onClosingStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed) {
      setPlayerRouteMounted(false);
    }
  }

  @override
  void dispose() {
    controller?.removeStatusListener(_onClosingStatus);
    setPlayerRouteMounted(false);
    if (!playerRouteDismissLocked) {
      if (SchedulerBinding.instance.schedulerPhase !=
          SchedulerPhase.persistentCallbacks) {
        playerRouteProgress.value = 0;
      } else {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!playerRouteMounted.value && !playerRouteDismissLocked) {
            playerRouteProgress.value = 0;
          }
        });
      }
    }
    _cachedCurved?.dispose();
    _cachedCurved = null;
    _cachedParent = null;
    super.dispose();
  }

  CurvedAnimation _curvedFor(Animation<double> parent) {
    if (identical(_cachedParent, parent) && _cachedCurved != null) {
      return _cachedCurved!;
    }
    _cachedCurved?.dispose();
    _cachedParent = parent;
    return _cachedCurved = CurvedAnimation(
      parent: parent,
      curve: MotionCurve.iosSpring,
      // Flutter 的 CurvedAnimation 在反向（1→0）时直接计算 reverseCurve.transform(t)，
      // 必须使用 `.flipped` 才能在收尾接近 0 时平滑减速落入小封面，避免末段高速撞停。
      reverseCurve: Curves.easeOutCubic.flipped,
    );
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: _page.child,
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return PlayerRouteProgressBridge(
      animation: _curvedFor(TransitionStart.of(animation)),
      child: child,
    );
  }
}
