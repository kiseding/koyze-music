import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/desktop_type.dart';
import '../../../../core/windows/windows_caption_bar.dart';
import '../../../../core/widgets/artwork_image.dart';
import '../../../../core/theme/app_tokens.dart';

import '../../../../core/widgets/cupertino_kit.dart';
import '../../../../core/widgets/koyze_brand_icon.dart';
import '../../../../core/widgets/koyze_icon.dart';
import '../../../../core/widgets/root_shell_layout.dart';
import '../../../../core/widgets/tv_focusable.dart';
import '../../../../l10n/app_strings.dart';
import '../../../../router/app_router.dart';
import '../../../../router/app_routes.dart';
import '../../../cloud/presentation/cloud_provider.dart';
import '../../../download/presentation/download_provider.dart';
import '../../../leaderboard/presentation/desktop_chart_cards.dart';
import '../../../playlist/domain/playlist.dart';
import '../../../playlist/presentation/playlist_provider.dart';
import '../../../playlist/presentation/playlist_screen.dart';

import '../../../sync/presentation/cloud_sync_provider.dart';

Color desktopFrameColor(bool dark) => Color(dark ? 0xFF171717 : 0xFFF4F4F4);

/// 桌面导航、用户歌单和底部固定的资料库操作。
class DesktopSidebar extends ConsumerWidget {
  const DesktopSidebar({
    super.key,
    required this.selectedBranch,
    required this.currentPath,
    required this.onSelectBranch,
    required this.onPushLocation,
    this.collapsed = false,
    this.expandedLayoutWidth = expandedWidth,
    this.onToggleCollapse,
    this.onFocusPlayback,
  });

  static const double expandedWidth = 242;
  static const double compactExpandedWidth = 168;
  static const double collapsedWidth = 68;
  static double get railWidth {
    if (WindowsCaptionFrame.enabled) return WindowsCaptionFrame.controlsWidth;
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS
        ? 82
        : collapsedWidth;
  }

  static const double headerHeight = 48;

  /// 向后兼容旧引用名。
  static const double sidebarWidth = expandedWidth;

  final int selectedBranch;
  final String currentPath;
  final ValueChanged<int> onSelectBranch;
  final ValueChanged<String> onPushLocation;
  final bool collapsed;
  final double expandedLayoutWidth;
  final VoidCallback? onToggleCollapse;
  final VoidCallback? onFocusPlayback;

  static const Set<String> _builtInIds = {'favorites', 'recent', 'local'};

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTv = DesktopShellScope.isTvOf(context);
    final isDark = AppColors.isDark(context);
    final playlists = ref.watch(playlistsProvider);
    final downloadCount = ref.watch(downloadCountProvider);
    final chartCount = ref.watch(
      desktopVisibleChartsProvider.select((charts) => charts.length),
    );
    final syncState = ref.watch(cloudSyncProvider);
    final cloudSession = ref.watch(cloudSessionProvider);

    Playlist? findBuiltIn(String id) {
      for (final p in playlists) {
        if (p.id == id) return p;
      }
      return null;
    }

    final favorites = findBuiltIn('favorites');
    final recent = findBuiltIn('recent');
    final local = findBuiltIn('local');
    final customPlaylists = playlists
        .where((p) => !_builtInIds.contains(p.id))
        .toList(growable: false);

    final bgColor = isTv
        ? (isDark ? const Color(0xFF141416) : const Color(0xFFF5F7F8))
        : desktopFrameColor(isDark);

    final bool onRootOverlay =
        currentPath == AppRoutes.home ||
        currentPath == AppRoutes.leaderboard ||
        currentPath == AppRoutes.playlist ||
        currentPath == AppRoutes.settings;

    final isLoggedIn = cloudSession.loggedIn;
    final username = cloudSession.username?.trim();
    final syncCardTitle = isLoggedIn && username != null && username.isNotEmpty
        ? username
        : '云同步';
    final (
      String syncSubtitle,
      Color syncStatusColor,
    ) = switch (syncState.phase) {
      CloudSyncPhase.syncing => ('正在同步…', AppColors.accentOf(context)),
      CloudSyncPhase.error ||
      CloudSyncPhase.conflict => ('同步异常 · 点击处理', AppColors.error),
      CloudSyncPhase.retryScheduled => ('等待重试同步', AppColors.warning),
      CloudSyncPhase.idle =>
        isLoggedIn
            ? ('云端已同步', AppColors.success)
            : ('未登录 · 点击同步', AppColors.mutedText(context)),
    };

    void openImport() {
      final navContext = rootNavigatorKey.currentContext ?? context;
      unawaited(PlaylistScreen.showImportPlaylistDialog(navContext, ref));
    }

    void openCreatePlaylist() {
      final navContext = rootNavigatorKey.currentContext ?? context;
      unawaited(PlaylistScreen.showCreatePlaylistDialog(navContext, ref));
    }

    final syncIsSyncing = syncState.phase == CloudSyncPhase.syncing;
    final syncIsError =
        syncState.phase == CloudSyncPhase.error ||
        syncState.phase == CloudSyncPhase.conflict;
    final syncActive = currentPath == AppRoutes.sync;
    final syncIconColor = syncIsError
        ? AppColors.error
        : (isLoggedIn || syncActive
              ? AppColors.accentOf(context)
              : AppColors.secondaryText(context));
    final syncDotColor = (isLoggedIn || syncIsSyncing || syncIsError)
        ? syncStatusColor
        : null;

    final leftControls =
        WindowsCaptionFrame.enabled ||
        (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS);

    Widget buildColumn({required bool isCollapsed}) {
      final dividerColor = AppColors.hairline(
        context,
      ).withValues(alpha: isDark ? 0.55 : 0.72);
      final gutter = isCollapsed ? 10.0 : 12.0;

      // 矮屏固定四个底部入口会把中间列表挤到不足一行，方向键无法再移到播控。
      final scrollLibrary = isTv && MediaQuery.sizeOf(context).height < 400;
      // TV 没有桌面工具栏，保留遥控器在云同步旁的设置入口。
      final tvSettings = isTv
          ? _SidebarIconToggleButton(
              icon: CupertinoIcons.gear,
              tooltip: S.of(context).settings,
              onTap: () => onSelectBranch(3),
            )
          : null;
      final library = <Widget>[
        if (!kIsWeb)
          _SidebarNavItem(
            icon: CupertinoIcons.arrow_down_circle,
            activeIcon: CupertinoIcons.arrow_down_circle_fill,
            label: '下载管理',
            compact: true,
            collapsed: isCollapsed,
            count: downloadCount > 0 ? downloadCount : null,
            active: currentPath == AppRoutes.download,
            onTap: () => onPushLocation(AppRoutes.download),
          ),
        _SidebarNavItem(
          icon: CupertinoIcons.chart_pie,
          activeIcon: CupertinoIcons.chart_pie_fill,
          label: '听歌统计',
          compact: true,
          collapsed: isCollapsed,
          active: currentPath == AppRoutes.stats,
          onTap: () => onPushLocation(AppRoutes.stats),
        ),
      ];

      return Column(
        children: [
          // 遥控器从「发现音乐」上移一步即可直达播控，不必穿过长歌单。
          if (isTv && WindowsCaptionFrame.enabled)
            const SizedBox(height: WindowsCaptionFrame.controlsHeight),
          if (isTv && onFocusPlayback != null)
            Padding(
              padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 0),
              child: _SidebarNavItem(
                icon: CupertinoIcons.play_circle_fill,
                label: '播放控制',
                active: false,
                collapsed: isCollapsed,
                onTap: onFocusPlayback!,
              ),
            )
          else
            WindowsCaptionDragArea(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  gutter,
                  leftControls ? WindowsCaptionFrame.controlsHeight : 8,
                  gutter,
                  0,
                ),
                child: SizedBox(
                  height: 36,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (!isCollapsed && !isTv)
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: _SidebarHomeButton(
                              onTap: () => onSelectBranch(0),
                            ),
                          ),
                        ),
                      _SidebarIconToggleButton(
                        icon: CupertinoIcons.sidebar_left,
                        tooltip: isCollapsed ? '展开侧边栏' : '收起为图标模式',
                        onTap: onToggleCollapse,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Expanded(
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(scrollbars: false),
              child: ListView(
                padding: EdgeInsets.fromLTRB(gutter, 10, gutter, 10),
                children: [
                  _SidebarNavItem(
                    icon: CupertinoIcons.house,
                    activeIcon: CupertinoIcons.house_fill,
                    label: '发现音乐',
                    collapsed: isCollapsed,
                    autofocus: DesktopShellScope.isTvOf(context),
                    active: onRootOverlay && selectedBranch == 0,
                    onTap: () => onSelectBranch(0),
                  ),
                  if (DesktopShellScope.isTvOf(context) ||
                      MediaQuery.sizeOf(context).height < 450)
                    _SidebarNavItem(
                      icon: CupertinoIcons.search,
                      label: '搜索',
                      collapsed: isCollapsed,
                      active: currentPath == AppRoutes.search,
                      onTap: () =>
                          onPushLocation(AppRoutes.searchUri(fromHome: true)),
                    ),
                  _SidebarNavItem(
                    icon: CupertinoIcons.chart_bar,
                    activeIcon: CupertinoIcons.chart_bar_fill,
                    label: '排行榜',
                    count: chartCount > 0 ? chartCount : null,
                    collapsed: isCollapsed,
                    active:
                        (onRootOverlay && selectedBranch == 1) ||
                        currentPath.startsWith(AppRoutes.leaderboard),
                    onTap: () => onSelectBranch(1),
                  ),
                  _SidebarNavItem(
                    icon: CupertinoIcons.sparkles,
                    label: '猜你喜欢',
                    collapsed: isCollapsed,
                    active: currentPath == AppRoutes.recommend,
                    onTap: () => onPushLocation(AppRoutes.recommend),
                  ),
                  _SidebarNavItem(
                    icon: CupertinoIcons.chat_bubble_2,
                    activeIcon: CupertinoIcons.chat_bubble_2_fill,
                    label: 'AI 音乐助手',
                    collapsed: isCollapsed,
                    active: currentPath.startsWith(AppRoutes.aiAssistant),
                    onTap: () => onPushLocation(AppRoutes.aiAssistant),
                  ),
                  if (isCollapsed)
                    const _CollapsedDivider()
                  else ...[
                    const SizedBox(height: 13),
                    const _SidebarGroupLabel(title: '我的音乐'),
                  ],
                  _SidebarNavItem(
                    icon: CupertinoIcons.heart,
                    activeIcon: CupertinoIcons.heart_fill,
                    label: '收藏列表',
                    collapsed: isCollapsed,
                    count: favorites?.songCount,
                    active:
                        currentPath == AppRoutes.playlistDetailUri('favorites'),
                    onTap: () => onPushLocation(
                      AppRoutes.playlistDetailUri('favorites'),
                    ),
                  ),
                  _SidebarNavItem(
                    icon: CupertinoIcons.clock,
                    activeIcon: CupertinoIcons.clock_fill,
                    label: '最近播放',
                    collapsed: isCollapsed,
                    count: recent?.songCount,
                    active:
                        currentPath == AppRoutes.playlistDetailUri('recent'),
                    onTap: () =>
                        onPushLocation(AppRoutes.playlistDetailUri('recent')),
                  ),
                  if (!kIsWeb)
                    _SidebarNavItem(
                      icon: CupertinoIcons.music_note_list,
                      label: '本地音乐',
                      collapsed: isCollapsed,
                      count: local?.songCount,
                      active:
                          currentPath == AppRoutes.playlistDetailUri('local'),
                      onTap: () =>
                          onPushLocation(AppRoutes.playlistDetailUri('local')),
                    ),
                  Padding(
                    padding: EdgeInsets.only(top: isCollapsed ? 5 : 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (!isCollapsed)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: Text(
                                '我的歌单',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.mutedText(context),
                                ),
                              ),
                            ),
                          ),
                        for (final item in [
                          (
                            CupertinoIcons.square_arrow_down,
                            '导入歌单',
                            openImport,
                          ),
                          (CupertinoIcons.plus, '新建歌单', openCreatePlaylist),
                        ])
                          SizedBox(
                            width: isCollapsed ? 23 : (isTv ? 34 : 27),
                            child: _SidebarIconToggleButton(
                              icon: item.$1,
                              tooltip: item.$2,
                              onTap: item.$3,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (!isCollapsed || isTv) ...[
                    if (customPlaylists.isEmpty && !isCollapsed)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        child: Text(
                          isTv ? '上方可导入或新建歌单' : '点击右上角导入或新建歌单',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.mutedText(context),
                          ),
                        ),
                      )
                    else
                      for (final playlist in customPlaylists)
                        _SidebarNavItem(
                          icon: CupertinoIcons.music_note,
                          label: playlist.name,
                          collapsed: isCollapsed,
                          count: playlist.songCount,
                          compact: true,
                          playlistBadge: true,
                          cover: playlist.coverUrl,
                          active:
                              currentPath ==
                              AppRoutes.playlistDetailUri(playlist.id),
                          onTap: () => onPushLocation(
                            AppRoutes.playlistDetailUri(playlist.id),
                          ),
                        ),
                  ],
                  if (scrollLibrary) ...[
                    const SizedBox(height: 6),
                    ...library,
                  ],
                ],
              ),
            ),
          ),
          // 底部保留云同步，空间充足时一并固定下载管理与听歌统计。
          Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: SizedBox(
              height: 0.6,
              child: ColoredBox(color: dividerColor),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, 7, gutter, 9),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!scrollLibrary) ...[
                  ...library,
                  const SizedBox(height: 6),
                ],
                if (isCollapsed) ...[
                  _SidebarQuickCard(
                    tooltip: '$syncCardTitle · $syncSubtitle',
                    icon: CupertinoIcons.cloud,
                    iconColor: syncIconColor,
                    statusDotColor: syncDotColor,
                    label: '云同步',
                    active: syncActive,
                    collapsed: true,
                    onTap: () => onPushLocation(AppRoutes.sync),
                  ),
                  if (tvSettings != null) tvSettings,
                ] else
                  Row(
                    children: [
                      Expanded(
                        child: CupertinoTooltip(
                          message: '$syncCardTitle · $syncSubtitle',
                          child: TvFocusable(
                            onTap: () => onPushLocation(AppRoutes.sync),
                            semanticLabel: '云同步',
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: 7,
                                horizontal: 4,
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 30,
                                    height: 30,
                                    decoration: BoxDecoration(
                                      color: AppColors.fill(context),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Center(
                                      child: KoyzeIcon(
                                        CupertinoIcons.cloud,
                                        size: 17,
                                        color: syncIconColor,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 7),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          syncCardTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.onScaffold(
                                              context,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          syncSubtitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: syncStatusColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (tvSettings != null) tvSettings,
                    ],
                  ),
              ],
            ),
          ),
        ],
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: bgColor,
        border: isTv
            ? Border(
                right: BorderSide(
                  color: AppColors.hairline(context),
                  width: 0.7,
                ),
              )
            : null,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (!constraints.maxWidth.isFinite) {
            return buildColumn(isCollapsed: collapsed);
          }
          final collapsedExtent = railWidth;
          final span = (expandedLayoutWidth - collapsedExtent).clamp(
            1.0,
            400.0,
          );
          final t = ((constraints.maxWidth - collapsedExtent) / span).clamp(
            0.0,
            1.0,
          );
          if (t <= 0.02) return buildColumn(isCollapsed: true);
          if (t >= 0.98) return buildColumn(isCollapsed: false);
          final expandedOpacity = Curves.easeOut.transform(t);
          final collapsedOpacity = Curves.easeIn.transform(1 - t);
          return ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  ignoring: t < 0.5,
                  child: Opacity(
                    opacity: expandedOpacity,
                    child: OverflowBox(
                      alignment: Alignment.topLeft,
                      minWidth: expandedLayoutWidth,
                      maxWidth: expandedLayoutWidth,
                      minHeight: constraints.maxHeight,
                      maxHeight: constraints.maxHeight,
                      child: buildColumn(isCollapsed: false),
                    ),
                  ),
                ),
                IgnorePointer(
                  ignoring: t >= 0.5,
                  child: Opacity(
                    opacity: collapsedOpacity,
                    child: OverflowBox(
                      alignment: Alignment.topLeft,
                      minWidth: collapsedExtent,
                      maxWidth: collapsedExtent,
                      minHeight: constraints.maxHeight,
                      maxHeight: constraints.maxHeight,
                      child: buildColumn(isCollapsed: true),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SidebarHomeButton extends StatelessWidget {
  const _SidebarHomeButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CupertinoTooltip(
      message: '回到首页',
      child: TvFocusable(
        onTap: onTap,
        semanticLabel: 'Koyze 首页',
        borderRadius: BorderRadius.circular(8),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const KoyzeBrandIcon(size: 19),
                const SizedBox(width: 7),
                Text(
                  'Koyze',
                  style: TextStyle(
                    color: AppColors.onScaffold(context),
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.5,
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

class _SidebarQuickCard extends StatelessWidget {
  const _SidebarQuickCard({
    required this.tooltip,
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.collapsed,
    required this.onTap,
    this.statusDotColor,
    this.active = false,
  });

  final String tooltip;
  final IconData icon;
  final Color iconColor;
  final String label;
  final bool collapsed;
  final VoidCallback onTap;
  final Color? statusDotColor;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final accent = AppColors.accentOf(context);
    final dotBorderColor = isDark
        ? const Color(0xFF1B1B20)
        : CupertinoColors.white;

    Widget buildIcon({required double size}) {
      return Stack(
        clipBehavior: Clip.none,
        children: [
          KoyzeIcon(icon, size: size, color: iconColor),
          if (statusDotColor != null)
            Positioned(
              right: -3,
              top: -2,
              child: Container(
                width: 6.5,
                height: 6.5,
                decoration: BoxDecoration(
                  color: statusDotColor,
                  shape: BoxShape.circle,
                  border: Border.all(color: dotBorderColor, width: 1.1),
                ),
              ),
            ),
        ],
      );
    }

    if (collapsed) {
      return CupertinoTooltip(
        message: tooltip,
        child: Center(
          child: TvFocusable(
            onTap: onTap,
            selected: active,
            semanticLabel: label,
            borderRadius: BorderRadius.circular(10),
            builder: (context, focused, hovered) {
              final highlighted = focused || hovered;
              final cardBg = active
                  ? accent.withValues(alpha: isDark ? 0.18 : 0.12)
                  : (highlighted
                        ? (isDark
                              ? const Color(0xFF25252B)
                              : CupertinoColors.white)
                        : (isDark
                              ? const Color(0xFF1C1C21)
                              : CupertinoColors.white.withValues(alpha: 0.9)));
              return AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: active
                        ? accent.withValues(alpha: 0.45)
                        : AppColors.hairline(
                            context,
                          ).withValues(alpha: isDark ? 0.78 : 0.95),
                    width: 0.75,
                  ),
                ),
                alignment: Alignment.center,
                child: buildIcon(size: 16),
              );
            },
          ),
        ),
      );
    }

    return CupertinoTooltip(
      message: tooltip,
      child: TvFocusable(
        onTap: onTap,
        selected: active,
        semanticLabel: label,
        borderRadius: BorderRadius.circular(10),
        builder: (context, focused, hovered) {
          final highlighted = focused || hovered;
          final cardBg = active
              ? accent.withValues(alpha: isDark ? 0.16 : 0.10)
              : (highlighted
                    ? (isDark ? const Color(0xFF24242A) : CupertinoColors.white)
                    : (isDark
                          ? const Color(0xFF1B1B20)
                          : CupertinoColors.white.withValues(alpha: 0.88)));
          return AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: 35,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: active
                    ? accent.withValues(alpha: 0.45)
                    : AppColors.hairline(
                        context,
                      ).withValues(alpha: isDark ? 0.75 : 0.92),
                width: 0.75,
              ),
              boxShadow: isDark
                  ? null
                  : const [
                      BoxShadow(
                        color: Color(0x09000000),
                        blurRadius: 6,
                        offset: Offset(0, 1.5),
                      ),
                    ],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                buildIcon(size: 14.5),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: active ? accent : AppColors.onScaffold(context),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _CollapsedDivider extends StatelessWidget {
  const _CollapsedDivider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      child: SizedBox(
        height: 0.6,
        child: ColoredBox(
          color: AppColors.hairline(context).withValues(alpha: 0.6),
        ),
      ),
    );
  }
}

class _SidebarIconToggleButton extends StatefulWidget {
  const _SidebarIconToggleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  State<_SidebarIconToggleButton> createState() =>
      _SidebarIconToggleButtonState();
}

class _SidebarIconToggleButtonState extends State<_SidebarIconToggleButton> {
  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    return CupertinoTooltip(
      message: widget.tooltip,
      child: TvFocusable(
        onTap: widget.onTap,
        semanticLabel: widget.tooltip,
        borderRadius: BorderRadius.circular(7),
        builder: (context, focused, hovered) {
          final highlighted = (focused || hovered) && enabled;
          return Container(
            width: DesktopShellScope.isTvOf(context) ? 34 : 28,
            height: DesktopShellScope.isTvOf(context) ? 34 : 28,
            decoration: BoxDecoration(
              color: highlighted
                  ? AppColors.fill(context)
                  : const Color(0x00000000),
              borderRadius: BorderRadius.circular(7),
            ),
            alignment: Alignment.center,
            child: KoyzeIcon(
              widget.icon,
              size: 15.5,
              color: highlighted
                  ? AppColors.onScaffold(context)
                  : AppColors.secondaryText(context),
            ),
          );
        },
      ),
    );
  }
}

class _SidebarGroupLabel extends StatelessWidget {
  const _SidebarGroupLabel({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 4, 5),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: AppColors.mutedText(context).withValues(alpha: 0.85),
            ),
          ),
          const Spacer(),
        ],
      ),
    );
  }
}

class _SidebarNavItem extends StatefulWidget {
  const _SidebarNavItem({
    required this.icon,
    this.activeIcon,
    required this.label,
    required this.active,
    required this.onTap,
    this.count,
    this.compact = false,
    this.playlistBadge = false,
    this.cover,
    this.collapsed = false,
    this.autofocus = false,
  });

  final IconData icon;
  final IconData? activeIcon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final int? count;
  final bool compact;
  final bool playlistBadge;
  final String? cover;
  final bool collapsed;
  final bool autofocus;

  @override
  State<_SidebarNavItem> createState() => _SidebarNavItemState();
}

class _SidebarNavItemState extends State<_SidebarNavItem> {
  late final _labelPortal = OverlayPortalController();
  late final _labelAnchor = LayerLink();

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final isTv = DesktopShellScope.isTvOf(context);
    final desktopType = DesktopType.enabled(context);
    // SF Symbols have different visible bounds at the same font size.
    // Match the sidebar heart while keeping the icon slot and hit area fixed.
    final iconScale = isTv
        ? 1.0
        : switch (widget.icon) {
            CupertinoIcons.house => 0.86,
            CupertinoIcons.chart_bar => 0.82,
            CupertinoIcons.sparkles => 0.90,
            CupertinoIcons.chat_bubble_2 => 0.76,
            _ => 1.0,
          };
    final navIcon = widget.active && iconScale == 1.0
        ? (widget.activeIcon ?? widget.icon)
        : widget.icon;
    final fg = isTv && widget.active
        ? (isDark ? AppColors.white : accent)
        : AppColors.onScaffold(context);
    final iconColor = isTv && widget.active
        ? accent
        : AppColors.onScaffold(context);
    final selectedFill = isTv
        ? accent.withValues(alpha: isDark ? .18 : .12)
        : Color(isDark ? 0xFF303030 : 0xFFE6E6E6);

    if (widget.collapsed) {
      final showName = isTv && widget.playlistBadge;
      final label = widget.count != null && widget.count! > 0
          ? '${widget.label} (${widget.count})'
          : widget.label;
      final item = Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: CupertinoTooltip(
          message: label,
          child: Center(
            child: TvFocusable(
              onFocusChange: showName
                  ? (focused) {
                      if (focused) {
                        _labelPortal.show();
                      } else {
                        _labelPortal.hide();
                      }
                    }
                  : null,
              autofocus: widget.autofocus,
              onTap: widget.onTap,
              selected: widget.active,
              semanticLabel: widget.label,
              borderRadius: BorderRadius.circular(10),
              builder: (context, focused, hovered) {
                final bg = widget.active
                    ? selectedFill
                    : ((focused || hovered)
                          ? AppColors.fill(context)
                          : const Color(0x00000000));
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      if (showName && (widget.cover?.isNotEmpty ?? false))
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: ArtworkImage(
                            widget.cover!,
                            width: 24,
                            height: 24,
                          ),
                        )
                      else
                        KoyzeIcon(
                          navIcon,
                          size: 17.5 * iconScale,
                          color: iconColor,
                        ),
                      if (widget.count != null && widget.count! > 0)
                        Positioned(
                          right: -3,
                          top: -2,
                          child: Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
      if (!showName) return item;
      // 焦点提示跟随滚动，绘制到壳层而非仅有图标宽度的侧栏内。
      return OverlayPortal(
        controller: _labelPortal,
        overlayLocation: OverlayChildLocation.rootOverlay,
        overlayChildBuilder: (context) => Positioned(
          left: 0,
          top: 0,
          child: IgnorePointer(
            child: CompositedTransformFollower(
              link: _labelAnchor,
              showWhenUnlinked: false,
              targetAnchor: Alignment.centerRight,
              followerAnchor: Alignment.centerLeft,
              offset: const Offset(12, 0),
              child: Container(
                constraints: const BoxConstraints(maxWidth: 280),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppColors.onScaffold(context),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    color: AppColors.scaffold(context),
                  ),
                ),
              ),
            ),
          ),
        ),
        child: CompositedTransformTarget(link: _labelAnchor, child: item),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 1.5),
      child: TvFocusable(
        autofocus: widget.autofocus,
        onTap: widget.onTap,
        selected: widget.active,
        semanticLabel: widget.label,
        borderRadius: BorderRadius.circular(8.5),
        builder: (context, focused, hovered) {
          final bg = widget.active
              ? selectedFill
              : ((focused || hovered)
                    ? AppColors.fill(context)
                    : const Color(0x00000000));
          return AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: isTv
                ? (MediaQuery.sizeOf(context).height < 600 ? 38 : 44)
                : MediaQuery.sizeOf(context).height < 740
                ? 32
                : (widget.compact ? 36 : 39),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(8.5),
            ),
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                if (isTv && widget.active)
                  Positioned(
                    left: 0,
                    child: Container(
                      width: 3,
                      height: widget.compact ? 13 : 15,
                      decoration: BoxDecoration(
                        color: accent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      if (widget.cover?.isNotEmpty ?? false)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: ArtworkImage(
                            widget.cover!,
                            width: 25,
                            height: 25,
                          ),
                        )
                      else if (widget.playlistBadge)
                        Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            color: widget.active
                                ? accent.withValues(alpha: isDark ? 0.24 : 0.16)
                                : AppColors.fill(context),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          alignment: Alignment.center,
                          child: KoyzeIcon(
                            widget.icon,
                            size: 11.5,
                            color: iconColor,
                          ),
                        )
                      else
                        SizedBox(
                          width: 20,
                          child: Center(
                            child: KoyzeIcon(
                              navIcon,
                              size: isTv ? 18 : 15.5 * iconScale,
                              color: iconColor,
                            ),
                          ),
                        ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: isTv
                                ? 15
                                : widget.playlistBadge && !desktopType
                                ? 12.5
                                : 13,
                            height: desktopType
                                ? DesktopType.height(context, 13, 1.35)
                                : null,
                            fontWeight: desktopType && !widget.playlistBadge
                                ? (widget.active
                                      ? FontWeight.w700
                                      : FontWeight.w600)
                                : (desktopType || isTv) && widget.active
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: fg,
                          ),
                        ),
                      ),
                      if (widget.count != null && widget.count! > 0) ...[
                        const SizedBox(width: 6),
                        Text(
                          '${widget.count}',
                          style: TextStyle(
                            fontSize: 11,
                            fontFeatures: AppText.tabular,
                            color: widget.active
                                ? accent.withValues(alpha: 0.9)
                                : AppColors.mutedText(context),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
