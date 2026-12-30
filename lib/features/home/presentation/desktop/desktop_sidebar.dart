import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_tokens.dart';
import '../../../../core/widgets/app_notification.dart';
import '../../../../core/widgets/cupertino_kit.dart';
import '../../../../core/widgets/koyze_brand_icon.dart';
import '../../../../core/widgets/koyze_icon.dart';
import '../../../../core/widgets/root_shell_layout.dart';
import '../../../../core/widgets/tv_focusable.dart';
import '../../../../router/app_router.dart';
import '../../../../router/app_routes.dart';
import '../../../download/presentation/download_provider.dart';
import '../../../playlist/domain/playlist.dart';
import '../../../playlist/presentation/playlist_provider.dart';
import '../../../playlist/presentation/playlist_screen.dart';
import '../../../sync/presentation/cloud_sync_provider.dart';

/// 桌面端左侧常驻导航栏（直通窗口顶部，支持展开态与紧凑图标模式切换）：
/// - 顶栏：Koyze 品牌 + 侧栏展开/收起按钮
/// - 发现：首页 / 搜索 / 排行榜 / 猜你喜欢 / AI 音乐助手
/// - 库：我喜欢的音乐 / 最近播放 / 本地与 NAS / 下载管理
/// - 自建歌单：支持导入与新建，直接展开用户歌单树
/// - 底部固定：云同步 / 设置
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
  });

  static const double expandedWidth = 220;
  static const double compactExpandedWidth = 188;
  static const double collapsedWidth = 60;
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

  static const Set<String> _builtInIds = {'favorites', 'recent', 'local'};

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = AppColors.isDark(context);
    final playlists = ref.watch(playlistsProvider);
    final downloadCount = ref.watch(downloadCountProvider);
    final syncState = ref.watch(cloudSyncProvider);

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

    final bgColor = isDark
        ? const Color(0xFF141416)
        : const Color(0xFFF7F7FA);

    final bool onRootOverlay =
        currentPath == AppRoutes.home ||
        currentPath == AppRoutes.leaderboard ||
        currentPath == AppRoutes.playlist ||
        currentPath == AppRoutes.settings;

    final Color? syncDotColor = switch (syncState.phase) {
      CloudSyncPhase.syncing => AppColors.accentOf(context),
      CloudSyncPhase.error || CloudSyncPhase.conflict => AppColors.error,
      CloudSyncPhase.retryScheduled => AppColors.warning,
      CloudSyncPhase.idle => null,
    };

    void openImport() {
      final navContext = rootNavigatorKey.currentContext ?? context;
      unawaited(PlaylistScreen.showImportPlaylistDialog(navContext, ref));
    }

    final isWindowsCaptionHost =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

    Widget buildColumn({required bool isCollapsed}) {
      return Column(
        children: [
          // 直通窗口顶部的品牌与折叠开关栏（Windows 顶栏已展示 Koyze 品牌标，避免双排重复）
          Container(
            height: isWindowsCaptionHost ? 42 : headerHeight,
            padding: EdgeInsets.symmetric(horizontal: isCollapsed ? 0 : 14),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: AppColors.hairline(context),
                  width: 0.7,
                ),
              ),
            ),
            child: isCollapsed
                ? Center(
                    child: _SidebarIconToggleButton(
                      icon: CupertinoIcons.sidebar_left,
                      tooltip: '展开侧边栏',
                      onTap: onToggleCollapse,
                    ),
                  )
                : Row(
                    children: [
                      if (isWindowsCaptionHost)
                        Text(
                          '导航',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.2,
                            color: AppColors.mutedText(context),
                          ),
                        )
                      else
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => onSelectBranch(0),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const KoyzeBrandIcon(size: 24),
                                const SizedBox(width: 8),
                                Text(
                                  'Koyze',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.3,
                                    color: AppColors.onScaffold(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      const Spacer(),
                      _SidebarIconToggleButton(
                        icon: CupertinoIcons.sidebar_left,
                        tooltip: '收起为图标模式',
                        onTap: onToggleCollapse,
                      ),
                    ],
                  ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                isCollapsed ? 8 : 10,
                12,
                isCollapsed ? 8 : 10,
                12,
              ),
              children: [
                if (!isCollapsed) const _SidebarSectionHeader(title: '发现'),
                _SidebarNavItem(
                  icon: CupertinoIcons.house,
                  activeIcon: CupertinoIcons.house_fill,
                  label: '首页',
                  collapsed: isCollapsed,
                  autofocus: DesktopShellScope.isTvOf(context),
                  active: onRootOverlay && selectedBranch == 0,
                  onTap: () => onSelectBranch(0),
                ),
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
                  const SizedBox(height: 16),
                  const _SidebarSectionHeader(title: '库'),
                ],
                _SidebarNavItem(
                  icon: CupertinoIcons.heart,
                  activeIcon: CupertinoIcons.heart_fill,
                  label: '我喜欢的音乐',
                  collapsed: isCollapsed,
                  count: favorites?.songCount,
                  active:
                      currentPath == AppRoutes.playlistDetailUri('favorites'),
                  onTap: () =>
                      onPushLocation(AppRoutes.playlistDetailUri('favorites')),
                ),
                _SidebarNavItem(
                  icon: CupertinoIcons.clock,
                  activeIcon: CupertinoIcons.clock_fill,
                  label: '最近播放',
                  collapsed: isCollapsed,
                  count: recent?.songCount,
                  active: currentPath == AppRoutes.playlistDetailUri('recent'),
                  onTap: () =>
                      onPushLocation(AppRoutes.playlistDetailUri('recent')),
                ),
                _SidebarNavItem(
                  icon: CupertinoIcons.music_note_list,
                  label: '本地与 NAS',
                  collapsed: isCollapsed,
                  count: local?.songCount,
                  active:
                      currentPath == AppRoutes.localMusic ||
                      currentPath == AppRoutes.subsonic,
                  onTap: () => onPushLocation(AppRoutes.localMusic),
                ),
                _SidebarNavItem(
                  icon: CupertinoIcons.arrow_down_circle,
                  activeIcon: CupertinoIcons.arrow_down_circle_fill,
                  label: '下载管理',
                  collapsed: isCollapsed,
                  count: downloadCount > 0 ? downloadCount : null,
                  active: currentPath == AppRoutes.download,
                  onTap: () => onPushLocation(AppRoutes.download),
                ),
                if (isCollapsed) ...[
                  const _CollapsedDivider(),
                  _SidebarNavItem(
                    icon: CupertinoIcons.square_arrow_down,
                    label: '导入歌单',
                    collapsed: true,
                    active: false,
                    onTap: openImport,
                  ),
                  _SidebarNavItem(
                    icon: CupertinoIcons.add,
                    label: '新建歌单',
                    collapsed: true,
                    active: false,
                    onTap: () => _showCreatePlaylistDialog(context, ref),
                  ),
                ] else ...[
                  const SizedBox(height: 16),
                  _SidebarSectionHeader(
                    title: '自建歌单',
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _SidebarHeaderAction(
                          label: '导入',
                          icon: CupertinoIcons.square_arrow_down,
                          onTap: openImport,
                        ),
                        const SizedBox(width: 2),
                        _SidebarAddButton(
                          onTap: () => _showCreatePlaylistDialog(context, ref),
                        ),
                      ],
                    ),
                  ),
                  if (customPlaylists.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      child: Text(
                        '点击右上角导入或新建歌单',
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
                        count: playlist.songCount,
                        compact: true,
                        active:
                            currentPath ==
                            AppRoutes.playlistDetailUri(playlist.id),
                        onTap: () => onPushLocation(
                          AppRoutes.playlistDetailUri(playlist.id),
                        ),
                      ),
                ],
              ],
            ),
          ),
          // 侧栏底部固定：云同步 + 设置入口
          Container(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: AppColors.hairline(context), width: 0.6),
              ),
            ),
            padding: EdgeInsets.fromLTRB(
              isCollapsed ? 8 : 10,
              8,
              isCollapsed ? 8 : 10,
              10,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _SidebarNavItem(
                  icon: CupertinoIcons.cloud,
                  activeIcon: CupertinoIcons.cloud_fill,
                  label: '云同步',
                  collapsed: isCollapsed,
                  statusDotColor: syncDotColor,
                  active: currentPath == AppRoutes.sync,
                  onTap: () => onPushLocation(AppRoutes.sync),
                ),
                _SidebarNavItem(
                  icon: CupertinoIcons.gear,
                  activeIcon: CupertinoIcons.gear_alt_fill,
                  label: '设置',
                  collapsed: isCollapsed,
                  active:
                      (onRootOverlay && selectedBranch == 3) ||
                      currentPath == AppRoutes.settings,
                  onTap: () => onSelectBranch(3),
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
        border: Border(
          right: BorderSide(color: AppColors.hairline(context), width: 0.7),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (!constraints.maxWidth.isFinite) {
            return buildColumn(isCollapsed: collapsed);
          }
          final span = (expandedLayoutWidth - collapsedWidth).clamp(1.0, 400.0);
          final t = ((constraints.maxWidth - collapsedWidth) / span).clamp(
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
                      minWidth: collapsedWidth,
                      maxWidth: collapsedWidth,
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

  Future<void> _showCreatePlaylistDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final controller = TextEditingController();
    final navContext = rootNavigatorKey.currentContext ?? context;
    final name = await showCupertinoDialog<String>(
      context: navContext,
      builder: (dialogContext) {
        return CupertinoAlertDialog(
          title: const Text('新建歌单'),
          content: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: CupertinoTextField(
              controller: controller,
              autofocus: true,
              placeholder: '输入歌单名称',
              onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
            ),
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            CupertinoDialogAction(
              isDefaultAction: true,
              onPressed: () =>
                  Navigator.of(dialogContext).pop(controller.text),
              child: const Text('创建'),
            ),
          ],
        );
      },
    );
    controller.dispose();
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty) return;
    await ref.read(createPlaylistProvider)(trimmed);
    showAppNotification('已创建歌单「$trimmed」');
  }
}

class _CollapsedDivider extends StatelessWidget {
  const _CollapsedDivider();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: SizedBox(
        height: 0.6,
        child: ColoredBox(color: AppColors.hairline(context)),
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
        borderRadius: BorderRadius.circular(7),
        builder: (context, focused, hovered) {
          final highlighted = (focused || hovered) && enabled;
          return Container(
            width: 28,
            height: 28,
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

class _SidebarSectionHeader extends StatelessWidget {
  const _SidebarSectionHeader({required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 6, 6),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
              color: AppColors.mutedText(context),
            ),
          ),
          const Spacer(),
          ?trailing,
        ],
      ),
    );
  }
}

class _SidebarAddButton extends StatefulWidget {
  const _SidebarAddButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_SidebarAddButton> createState() => _SidebarAddButtonState();
}

class _SidebarAddButtonState extends State<_SidebarAddButton> {
  @override
  Widget build(BuildContext context) {
    return CupertinoTooltip(
      message: '新建歌单',
      child: TvFocusable(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(6),
        builder: (context, focused, hovered) {
          final highlighted = focused || hovered;
          return Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: highlighted
                  ? AppColors.fill(context)
                  : const Color(0x00000000),
              borderRadius: BorderRadius.circular(6),
            ),
            alignment: Alignment.center,
            child: KoyzeIcon(
              CupertinoIcons.add,
              size: 14,
              color: highlighted
                  ? AppColors.onScaffold(context)
                  : AppColors.mutedText(context),
            ),
          );
        },
      ),
    );
  }
}

class _SidebarHeaderAction extends StatefulWidget {
  const _SidebarHeaderAction({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_SidebarHeaderAction> createState() => _SidebarHeaderActionState();
}

class _SidebarHeaderActionState extends State<_SidebarHeaderAction> {
  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      onTap: widget.onTap,
      borderRadius: BorderRadius.circular(6),
      builder: (context, focused, hovered) {
        final highlighted = focused || hovered;
        final fg = highlighted
            ? AppColors.onScaffold(context)
            : AppColors.mutedText(context);
        return Container(
          height: 22,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: highlighted
                ? AppColors.fill(context)
                : const Color(0x00000000),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KoyzeIcon(widget.icon, size: 12.5, color: fg),
              const SizedBox(width: 3),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        );
      },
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
    this.statusDotColor,
    this.compact = false,
    this.collapsed = false,
    this.autofocus = false,
  });

  final IconData icon;
  final IconData? activeIcon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final int? count;
  final Color? statusDotColor;
  final bool compact;
  final bool collapsed;
  final bool autofocus;

  @override
  State<_SidebarNavItem> createState() => _SidebarNavItemState();
}

class _SidebarNavItemState extends State<_SidebarNavItem> {
  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final fg = widget.active
        ? (isDark ? AppColors.white : accent)
        : AppColors.onScaffold(context);
    final iconColor = widget.active
        ? accent
        : AppColors.secondaryText(context);

    if (widget.collapsed) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: CupertinoTooltip(
          message: widget.label,
          child: TvFocusable(
            autofocus: widget.autofocus,
            onTap: widget.onTap,
            selected: widget.active,
            semanticLabel: widget.label,
            borderRadius: BorderRadius.circular(9),
            builder: (context, focused, hovered) {
              final bg = widget.active
                  ? accent.withValues(alpha: isDark ? 0.22 : 0.14)
                  : ((focused || hovered)
                        ? AppColors.fill(context)
                        : const Color(0x00000000));
              return AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                height: 36,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(9),
                ),
                alignment: Alignment.center,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    KoyzeIcon(
                      widget.active
                          ? (widget.activeIcon ?? widget.icon)
                          : widget.icon,
                      size: 17,
                      color: iconColor,
                    ),
                    if (widget.statusDotColor != null)
                      Positioned(
                        right: -3,
                        top: -2,
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: widget.statusDotColor,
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
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 1.5),
      child: TvFocusable(
        autofocus: widget.autofocus,
        onTap: widget.onTap,
        selected: widget.active,
        semanticLabel: widget.label,
        borderRadius: BorderRadius.circular(8),
        builder: (context, focused, hovered) {
          final bg = widget.active
              ? accent.withValues(alpha: isDark ? 0.22 : 0.14)
              : ((focused || hovered)
                    ? AppColors.fill(context)
                    : const Color(0x00000000));
          return AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: widget.compact ? 29 : 31,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                KoyzeIcon(
                  widget.active
                      ? (widget.activeIcon ?? widget.icon)
                      : widget.icon,
                  size: widget.compact ? 13.5 : 14.5,
                  color: iconColor,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: widget.active
                          ? FontWeight.w600
                          : FontWeight.w500,
                      color: fg,
                    ),
                  ),
                ),
                if (widget.statusDotColor != null) ...[
                  const SizedBox(width: 6),
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: widget.statusDotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                ] else if (widget.count != null && widget.count! > 0) ...[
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
          );
        },
      ),
    );
  }
}
