import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/koyze_icon.dart';
import '../../../core/widgets/koyze_menu.dart';
import '../../../core/widgets/koyze_modal.dart';
import '../../../core/widgets/koyze_song_tile.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/song_artwork.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../l10n/app_strings.dart';
import '../../../router/app_routes.dart';
import '../domain/download_task.dart';
import 'download_provider.dart';

/// 桌面端专属「下载管理」工作台：
/// - 顶部标题行（下载目录快捷入口 + 播放全部 / 全部暂停 / 全部继续 / 全部重试 / 清空菜单）
/// - 紧凑 4 指标概览条（当前速率 / 已下载体量 / 总体进度 / 异常与暂停状态）
/// - 筛选分段胶囊 + 实时搜索框
/// - 与桌面曲库统一风格的表格化任务列表（真实封面、音质徽章、行内进度/大小、悬停操作）
class DesktopDownloadView extends ConsumerStatefulWidget {
  const DesktopDownloadView({
    super.key,
    required this.tasks,
    required this.tabIndex,
    required this.onTabChanged,
    required this.onPlayTask,
    required this.onPauseAll,
    required this.onClearCompleted,
    required this.onClearFailed,
    required this.formatSpeed,
    required this.formatSize,
  });

  final List<DownloadTask> tasks;
  final int tabIndex;
  final ValueChanged<int> onTabChanged;
  final ValueChanged<DownloadTask> onPlayTask;
  final VoidCallback onPauseAll;
  final VoidCallback onClearCompleted;
  final VoidCallback onClearFailed;
  final String Function(int bytesPerSecond) formatSpeed;
  final String Function(int bytes) formatSize;

  @override
  ConsumerState<DesktopDownloadView> createState() =>
      _DesktopDownloadViewState();
}

class _DesktopDownloadViewState extends ConsumerState<DesktopDownloadView> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<DownloadTask> _applyFilters(List<DownloadTask> tasks) {
    final Iterable<DownloadTask> byTab = switch (widget.tabIndex) {
      0 => tasks.where((t) => t.status != DownloadStatus.completed),
      1 => tasks.where((t) => t.status == DownloadStatus.completed),
      _ => tasks,
    };
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return byTab.toList(growable: false);
    return byTab
        .where(
          (t) =>
              t.name.toLowerCase().contains(q) ||
              t.singer.toLowerCase().contains(q) ||
              (t.album?.toLowerCase().contains(q) ?? false),
        )
        .toList(growable: false);
  }

  void _resumeAllPaused() {
    final action = ref.read(downloadActionProvider);
    for (final task in widget.tasks) {
      if (task.status == DownloadStatus.paused) {
        action('resume', task.id);
      }
    }
  }

  void _retryAllFailed() {
    final action = ref.read(downloadActionProvider);
    for (final task in widget.tasks) {
      if (task.status == DownloadStatus.failed) {
        action('retry', task.id);
      }
    }
  }

  Future<void> _confirmDeleteSingle(DownloadTask task) async {
    final s = S.of(context);
    final isCompleted = task.status == DownloadStatus.completed;
    final confirmed = await showKoyzeDialog<bool>(
      context: context,
      builder: (ctx) => KoyzeDialog(
        backgroundColor: AppColors.dialogBg(context),
        title: Text(
          isCompleted ? '删除已下载文件' : '移除下载任务',
          style: TextStyle(color: AppColors.onScaffold(context)),
        ),
        content: Text(
          isCompleted
              ? '确定删除「${task.name}」的本地音频文件吗？此操作不可撤销。'
              : '确定移除「${task.name}」的下载任务吗？',
          style: TextStyle(color: AppColors.mutedText(context)),
        ),
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              s.cancel,
              style: TextStyle(color: AppColors.mutedText(context)),
            ),
          ),
          CupertinoButton(
            color: AppColors.error,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              isCompleted ? s.deleteFiles : '移除',
              style: const TextStyle(color: CupertinoColors.white),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final action = ref.read(downloadActionProvider);
    action(isCompleted ? 'delete' : 'cancel', task.id);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final tasks = widget.tasks;
    final filtered = _applyFilters(tasks);
    final dirInfo = ref.watch(downloadDirectoryInfoProvider).valueOrNull;
    final bottomInset = RootShellLayout.obscuredBottomOf(context);

    final completedTasks = tasks
        .where((t) => t.status == DownloadStatus.completed)
        .toList(growable: false);
    final downloadingTasks = tasks
        .where((t) => t.status == DownloadStatus.downloading)
        .toList(growable: false);
    final pendingTasks = tasks
        .where((t) => t.status == DownloadStatus.pending)
        .toList(growable: false);
    final pausedTasks = tasks
        .where((t) => t.status == DownloadStatus.paused)
        .toList(growable: false);
    final failedTasks = tasks
        .where((t) => t.status == DownloadStatus.failed)
        .toList(growable: false);

    final totalCount = tasks.length;
    final completedCount = completedTasks.length;
    final activeCount = totalCount - completedCount;
    final runningCount = downloadingTasks.length + pendingTasks.length;
    final totalSpeed = downloadingTasks.fold<int>(0, (sum, t) => sum + t.speed);
    final totalDownloaded = completedTasks.fold<int>(
      0,
      (sum, t) => sum + t.fileSize,
    );
    final overallProgress = totalCount > 0 ? completedCount / totalCount : 0.0;

    return Container(
      color: AppColors.scaffold(context),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxW = constraints.maxWidth;
          final hPad = maxW >= 1040 ? 32.0 : (maxW >= 680 ? 24.0 : 16.0);
          final contentW = (maxW.clamp(0.0, 1320.0) - hPad * 2).clamp(
            0.0,
            1320.0,
          );
          final wideStats = contentW >= 740;
          final showQualityCol = contentW >= 620;
          final showProgressCol = contentW >= 720;

          return ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: CustomScrollView(
              slivers: [
                // 顶部标题与全局操作栏
                SliverToBoxAdapter(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1320),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 22, hPad, 16),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 14,
                          runSpacing: 12,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      s.downloadsTitle,
                                      style: TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: -0.4,
                                        color: AppColors.onScaffold(context),
                                      ),
                                    ),
                                    if (totalCount > 0) ...[
                                      const SizedBox(width: 10),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 2.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.fill(context),
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                        child: Text(
                                          '$totalCount 项',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            fontFeatures: AppText.tabular,
                                            color: AppColors.mutedText(context),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                if (dirInfo != null &&
                                    dirInfo.current.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  _DirectoryPathLink(
                                    path: dirInfo.current,
                                    onTap: () =>
                                        context.push(AppRoutes.downloadFolder),
                                  ),
                                ],
                              ],
                            ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (completedTasks.isNotEmpty)
                                  _DesktopActionPill(
                                    icon: CupertinoIcons.play_fill,
                                    label: '播放全部',
                                    primary: true,
                                    onTap: () =>
                                        widget.onPlayTask(completedTasks.first),
                                  ),
                                if (runningCount > 0)
                                  _DesktopActionPill(
                                    icon: CupertinoIcons.pause_fill,
                                    label: s.pauseAll,
                                    onTap: widget.onPauseAll,
                                  ),
                                if (pausedTasks.isNotEmpty)
                                  _DesktopActionPill(
                                    icon: CupertinoIcons.play_arrow_solid,
                                    label: '全部继续',
                                    onTap: _resumeAllPaused,
                                  ),
                                if (failedTasks.isNotEmpty)
                                  _DesktopActionPill(
                                    icon: CupertinoIcons.refresh,
                                    label: '重试失败 (${failedTasks.length})',
                                    tone: AppColors.warning,
                                    onTap: _retryAllFailed,
                                  ),
                                if (completedCount > 0 ||
                                    failedTasks.isNotEmpty)
                                  _ManageMenuButton(
                                    hasRunning: runningCount > 0,
                                    hasCompleted: completedCount > 0,
                                    hasFailed: failedTasks.isNotEmpty,
                                    onPauseAll: widget.onPauseAll,
                                    onClearCompleted: widget.onClearCompleted,
                                    onClearFailed: widget.onClearFailed,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // 顶部 4 指标概览条（仅存在任务时展示，紧凑不挤占列表视野）
                if (totalCount > 0)
                  SliverToBoxAdapter(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1320),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 18),
                          child: _DesktopStatsStrip(
                            wide: wideStats,
                            speedText: widget.formatSpeed(totalSpeed),
                            isDownloading: downloadingTasks.isNotEmpty,
                            activeCount: activeCount,
                            completedCount: completedCount,
                            totalCount: totalCount,
                            downloadedText: widget.formatSize(totalDownloaded),
                            progress: overallProgress,
                            pausedCount: pausedTasks.length,
                            failedCount: failedTasks.length,
                          ),
                        ),
                      ),
                    ),
                  ),

                // 空任务态
                if (tasks.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        hPad,
                        8,
                        hPad,
                        bottomInset + 32,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 460),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 32,
                              vertical: 36,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.card(context),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: AppColors.hairline(
                                  context,
                                ).withValues(alpha: 0.78),
                                width: 0.75,
                              ),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 52,
                                  height: 52,
                                  decoration: BoxDecoration(
                                    color: AppColors.accentOf(
                                      context,
                                    ).withValues(alpha: 0.12),
                                    shape: BoxShape.circle,
                                  ),
                                  alignment: Alignment.center,
                                  child: KoyzeIcon(
                                    CupertinoIcons.arrow_down_circle,
                                    size: 26,
                                    color: AppColors.accentOf(context),
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  s.noDownloadTasks,
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.onScaffold(context),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  '在任意歌曲右键菜单或全屏播放器中点击下载，离线音频会统一保存在这里',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.45,
                                    color: AppColors.mutedText(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                else ...[
                  // 分段筛选 + 搜索框
                  SliverToBoxAdapter(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1320),
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 12),
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 12,
                            runSpacing: 10,
                            children: [
                              _FilterTabBar(
                                selectedIndex: widget.tabIndex,
                                activeCount: activeCount,
                                completedCount: completedCount,
                                totalCount: totalCount,
                                onSelect: widget.onTabChanged,
                              ),
                              SizedBox(
                                width: contentW >= 620 ? 236 : contentW,
                                height: 32,
                                child: CupertinoTextField(
                                  controller: _searchController,
                                  onChanged: (v) => setState(() => _query = v),
                                  placeholder: '筛选歌名 / 歌手 / 专辑…',
                                  placeholderStyle: TextStyle(
                                    fontSize: 12.5,
                                    color: AppColors.mutedText(context),
                                  ),
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: AppColors.onScaffold(context),
                                  ),
                                  prefix: Padding(
                                    padding: const EdgeInsets.only(left: 10),
                                    child: KoyzeIcon(
                                      CupertinoIcons.search,
                                      size: 14,
                                      color: AppColors.mutedText(context),
                                    ),
                                  ),
                                  suffix: _query.isEmpty
                                      ? null
                                      : GestureDetector(
                                          behavior: HitTestBehavior.opaque,
                                          onTap: () {
                                            _searchController.clear();
                                            setState(() => _query = '');
                                          },
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                              right: 8,
                                            ),
                                            child: KoyzeIcon(
                                              CupertinoIcons
                                                  .xmark_circle_fill,
                                              size: 14,
                                              color: AppColors.mutedText(
                                                context,
                                              ),
                                            ),
                                          ),
                                        ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.card(context),
                                    borderRadius: BorderRadius.circular(9),
                                    border: Border.all(
                                      color: AppColors.hairline(
                                        context,
                                      ).withValues(alpha: 0.8),
                                      width: 0.75,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // 筛选后为空态或统一桌面任务表格
                  if (filtered.isEmpty)
                    SliverToBoxAdapter(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1320),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              hPad,
                              4,
                              hPad,
                              bottomInset + 28,
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 24,
                                vertical: 44,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.card(context),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: AppColors.hairline(
                                    context,
                                  ).withValues(alpha: 0.78),
                                  width: 0.75,
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  KoyzeIcon(
                                    _query.isNotEmpty
                                        ? CupertinoIcons.search
                                        : CupertinoIcons.tray,
                                    size: 26,
                                    color: AppColors.mutedText(context),
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    _query.isNotEmpty
                                        ? '没有匹配「$_query」的下载记录'
                                        : s.noTasks,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.secondaryText(context),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                  else
                    SliverToBoxAdapter(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1320),
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              hPad,
                              0,
                              hPad,
                              bottomInset + 28,
                            ),
                            child: Container(
                              decoration: BoxDecoration(
                                color: AppColors.card(context),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: AppColors.hairline(
                                    context,
                                  ).withValues(alpha: 0.78),
                                  width: 0.75,
                                ),
                              ),
                              padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
                              child: Column(
                                children: [
                                  // 表头
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      10,
                                      6,
                                      10,
                                      8,
                                    ),
                                    child: Row(
                                      children: [
                                        SizedBox(
                                          width: 30,
                                          child: Center(
                                            child: Text(
                                              '#',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.mutedText(
                                                  context,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          flex: 5,
                                          child: Text(
                                            '歌曲 / 歌手',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.mutedText(
                                                context,
                                              ),
                                            ),
                                          ),
                                        ),
                                        if (showQualityCol) ...[
                                          const SizedBox(width: 12),
                                          SizedBox(
                                            width: 78,
                                            child: Text(
                                              '音质',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.mutedText(
                                                  context,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                        if (showProgressCol) ...[
                                          const SizedBox(width: 12),
                                          SizedBox(
                                            width: 156,
                                            child: Text(
                                              '进度 / 大小',
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: AppColors.mutedText(
                                                  context,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                        const SizedBox(width: 12),
                                        SizedBox(
                                          width: 124,
                                          child: Text(
                                            '状态 / 操作',
                                            textAlign: TextAlign.right,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w600,
                                              color: AppColors.mutedText(
                                                context,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  SizedBox(
                                    height: 0.5,
                                    child: ColoredBox(
                                      color: AppColors.hairline(
                                        context,
                                      ).withValues(alpha: 0.7),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  for (var i = 0; i < filtered.length; i++)
                                    _DesktopDownloadTaskRow(
                                      index: i + 1,
                                      task: filtered[i],
                                      showQualityCol: showQualityCol,
                                      showProgressCol: showProgressCol,
                                      formatSpeed: widget.formatSpeed,
                                      formatSize: widget.formatSize,
                                      onPlay: () =>
                                          widget.onPlayTask(filtered[i]),
                                      onAction: (cmd) => ref.read(
                                        downloadActionProvider,
                                      )(cmd, filtered[i].id),
                                      onDelete: () => unawaited(
                                        _confirmDeleteSingle(filtered[i]),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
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

class _DirectoryPathLink extends StatelessWidget {
  const _DirectoryPathLink({required this.path, required this.onTap});

  final String path;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      builder: (context, focused, hovered) {
        final active = focused || hovered;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KoyzeIcon(
                CupertinoIcons.folder,
                size: 12.5,
                color: active
                    ? AppColors.accentOf(context)
                    : AppColors.mutedText(context),
              ),
              const SizedBox(width: 5),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Text(
                  path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: active
                        ? AppColors.accentOf(context)
                        : AppColors.mutedText(context),
                  ),
                ),
              ),
              const SizedBox(width: 3),
              KoyzeIcon(
                CupertinoIcons.chevron_right,
                size: 10.5,
                color: active
                    ? AppColors.accentOf(context)
                    : AppColors.mutedText(context),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DesktopActionPill extends StatelessWidget {
  const _DesktopActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
    this.tone,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool primary;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final accent = tone ?? AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      builder: (context, focused, hovered) {
        final active = focused || hovered;
        final bg = primary
            ? accent.withValues(alpha: active ? 0.90 : 1.0)
            : (tone != null
                  ? tone!.withValues(alpha: active ? 0.18 : 0.12)
                  : (active
                        ? AppColors.fill(context)
                        : AppColors.card(context)));
        final fg = primary
            ? CupertinoColors.white
            : (tone ?? AppColors.onScaffold(context));
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(9),
            border: primary
                ? null
                : Border.all(
                    color: tone != null
                        ? tone!.withValues(alpha: 0.30)
                        : AppColors.hairline(
                            context,
                          ).withValues(alpha: isDark ? 0.8 : 0.95),
                    width: 0.75,
                  ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KoyzeIcon(icon, size: 13, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12.5,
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

class _ManageMenuButton extends StatelessWidget {
  const _ManageMenuButton({
    required this.hasRunning,
    required this.hasCompleted,
    required this.hasFailed,
    required this.onPauseAll,
    required this.onClearCompleted,
    required this.onClearFailed,
  });

  final bool hasRunning;
  final bool hasCompleted;
  final bool hasFailed;
  final VoidCallback onPauseAll;
  final VoidCallback onClearCompleted;
  final VoidCallback onClearFailed;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Container(
      height: 32,
      width: 32,
      decoration: BoxDecoration(
        color: AppColors.card(context),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(
          color: AppColors.hairline(context).withValues(alpha: 0.85),
          width: 0.75,
        ),
      ),
      alignment: Alignment.center,
      child: KoyzePopupMenuButton<String>(
        tooltip: s.more,
        icon: KoyzeIcon(
          CupertinoIcons.ellipsis,
          size: 16,
          color: AppColors.secondaryText(context),
        ),
        color: AppColors.card(context),
        onSelected: (value) {
          if (value == 'pause_all') onPauseAll();
          if (value == 'clear_completed') onClearCompleted();
          if (value == 'clear_failed') onClearFailed();
        },
        itemBuilder: (_) => [
          if (hasRunning)
            PopupMenuItem(
              value: 'pause_all',
              child: Text(
                s.pauseAll,
                style: TextStyle(color: AppColors.onScaffold(context)),
              ),
            ),
          if (hasCompleted)
            PopupMenuItem(
              value: 'clear_completed',
              child: Text(
                s.deleteFinishedDownloads,
                style: const TextStyle(color: AppColors.error),
              ),
            ),
          if (hasFailed)
            PopupMenuItem(
              value: 'clear_failed',
              child: Text(
                s.clearFailedTasks,
                style: const TextStyle(color: AppColors.error),
              ),
            ),
        ],
      ),
    );
  }
}

class _DesktopStatsStrip extends StatelessWidget {
  const _DesktopStatsStrip({
    required this.wide,
    required this.speedText,
    required this.isDownloading,
    required this.activeCount,
    required this.completedCount,
    required this.totalCount,
    required this.downloadedText,
    required this.progress,
    required this.pausedCount,
    required this.failedCount,
  });

  final bool wide;
  final String speedText;
  final bool isDownloading;
  final int activeCount;
  final int completedCount;
  final int totalCount;
  final String downloadedText;
  final double progress;
  final int pausedCount;
  final int failedCount;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    final cards = [
      _StatTile(
        icon: CupertinoIcons.arrow_down_circle_fill,
        iconColor: isDownloading ? accent : AppColors.mutedText(context),
        label: s.downloadSpeed,
        value: speedText,
        footnote: activeCount > 0 ? '队列中 $activeCount 项' : '当前空闲',
        valueColor: isDownloading ? accent : null,
      ),
      _StatTile(
        icon: CupertinoIcons.checkmark_seal_fill,
        iconColor: AppColors.success,
        label: s.downloaded,
        value: '$completedCount 首',
        footnote: '共占 $downloadedText',
      ),
      _StatTile(
        icon: CupertinoIcons.chart_bar_fill,
        iconColor: accent,
        label: '总体进度',
        value: '${(progress * 100).round()}%',
        progress: progress,
        footnote: '$completedCount / $totalCount ${s.done}',
      ),
      _StatTile(
        icon: failedCount > 0
            ? CupertinoIcons.exclamationmark_triangle_fill
            : (pausedCount > 0
                  ? CupertinoIcons.pause_circle_fill
                  : CupertinoIcons.shield_lefthalf_fill),
        iconColor: failedCount > 0
            ? AppColors.error
            : (pausedCount > 0 ? AppColors.warning : AppColors.success),
        label: '任务状态',
        value: failedCount > 0
            ? '$failedCount 项失败'
            : (pausedCount > 0 ? '$pausedCount 项已暂停' : '全部正常'),
        footnote: failedCount > 0 && pausedCount > 0
            ? '另有 $pausedCount 项已暂停'
            : (failedCount > 0
                  ? '可点击右上角一键重试'
                  : (pausedCount > 0 ? '可一键恢复下载' : '无异常任务')),
        valueColor: failedCount > 0
            ? AppColors.error
            : (pausedCount > 0 ? AppColors.warning : null),
      ),
    ];

    if (wide) {
      return Row(
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            if (i > 0) const SizedBox(width: 12),
            Expanded(child: cards[i]),
          ],
        ],
      );
    }

    return Column(
      children: [
        Row(
          children: [
            Expanded(child: cards[0]),
            const SizedBox(width: 10),
            Expanded(child: cards[1]),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: cards[2]),
            const SizedBox(width: 10),
            Expanded(child: cards[3]),
          ],
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
    required this.footnote,
    this.progress,
    this.valueColor,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final String footnote;
  final double? progress;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: AppColors.card(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.hairline(context).withValues(alpha: 0.78),
          width: 0.75,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              KoyzeIcon(icon, size: 13.5, color: iconColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.mutedText(context),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              fontFeatures: AppText.tabular,
              letterSpacing: -0.3,
              color: valueColor ?? AppColors.onScaffold(context),
            ),
          ),
          const SizedBox(height: 6),
          if (progress != null) ...[
            CupertinoLinearProgress(
              value: progress!,
              backgroundColor: AppColors.fill2(context),
              color: accent,
              minHeight: 4,
              borderRadius: BorderRadius.circular(3),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            footnote,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontFeatures: AppText.tabular,
              color: AppColors.mutedText(context),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterTabBar extends StatelessWidget {
  const _FilterTabBar({
    required this.selectedIndex,
    required this.activeCount,
    required this.completedCount,
    required this.totalCount,
    required this.onSelect,
  });

  final int selectedIndex;
  final int activeCount;
  final int completedCount;
  final int totalCount;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final items = [
      (s.activeHeader(activeCount), activeCount),
      (s.finishedHeader(completedCount), completedCount),
      ('${s.all} ($totalCount)', totalCount),
    ];

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.card(context),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: AppColors.hairline(context).withValues(alpha: 0.78),
          width: 0.75,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < items.length; i++)
            TvFocusable(
              onTap: () => onSelect(i),
              selected: selectedIndex == i,
              borderRadius: BorderRadius.circular(7.5),
              builder: (context, focused, hovered) {
                final selected = selectedIndex == i;
                final highlighted = focused || hovered;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  height: 26,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: selected
                        ? accent.withValues(alpha: isDark ? 0.22 : 0.14)
                        : (highlighted
                              ? AppColors.fill(context)
                              : const Color(0x00000000)),
                    borderRadius: BorderRadius.circular(7.5),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    items[i].$1,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      fontFeatures: AppText.tabular,
                      color: selected
                          ? (isDark ? AppColors.white : accent)
                          : AppColors.secondaryText(context),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _DesktopDownloadTaskRow extends ConsumerWidget {
  const _DesktopDownloadTaskRow({
    required this.index,
    required this.task,
    required this.showQualityCol,
    required this.showProgressCol,
    required this.formatSpeed,
    required this.formatSize,
    required this.onPlay,
    required this.onAction,
    required this.onDelete,
  });

  final int index;
  final DownloadTask task;
  final bool showQualityCol;
  final bool showProgressCol;
  final String Function(int) formatSpeed;
  final String Function(int) formatSize;
  final VoidCallback onPlay;
  final ValueChanged<String> onAction;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final musicItem = task.toMusicItem();
    final isCompleted = task.status == DownloadStatus.completed;
    final isDownloading = task.status == DownloadStatus.downloading;
    final isPaused = task.status == DownloadStatus.paused;
    final isFailed = task.status == DownloadStatus.failed;
    final isPlaying = isCompleted && watchIsCurrentSong(ref, musicItem);
    final qualityLabel = _formatQuality(task.quality);
    final isLossless = _isLosslessQuality(task.quality);
    final subtitleText = isFailed
        ? (task.errorMsg ?? s.linkExpired)
        : (task.album != null && task.album!.trim().isNotEmpty
              ? '${task.singer} · ${task.album}'
              : task.singer);

    return TvFocusable(
      onTap: isCompleted ? onPlay : null,
      borderRadius: BorderRadius.circular(10),
      builder: (context, focused, hovered) {
        final active = focused || hovered;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          height: 58,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: isPlaying
                ? accent.withValues(alpha: isDark ? 0.14 : 0.08)
                : (active
                      ? AppColors.fill(context).withValues(alpha: 0.72)
                      : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              // 序号 / 播放态
              SizedBox(
                width: 30,
                child: Center(
                  child: isPlaying
                      ? KoyzeIcon(
                          CupertinoIcons.waveform,
                          size: 14,
                          color: accent,
                        )
                      : (active && isCompleted
                            ? KoyzeIcon(
                                CupertinoIcons.play_fill,
                                size: 13.5,
                                color: accent,
                              )
                            : Text(
                                '$index',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  fontFeatures: AppText.tabular,
                                  color: AppColors.mutedText(context),
                                ),
                              )),
                ),
              ),
              const SizedBox(width: 10),
              // 真实封面 + 歌名/歌手
              Expanded(
                flex: 5,
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SongArtwork(
                        musicItem,
                        width: 40,
                        height: 40,
                        deferDuringEntrance: false,
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            task.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: isFailed
                                  ? AppColors.error
                                  : (isPlaying
                                        ? accent
                                        : AppColors.onScaffold(context)),
                            ),
                          ),
                          const SizedBox(height: 2.5),
                          Text(
                            subtitleText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: isFailed
                                  ? AppColors.error.withValues(alpha: 0.85)
                                  : AppColors.mutedText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // 音质徽章
              if (showQualityCol) ...[
                const SizedBox(width: 12),
                SizedBox(
                  width: 78,
                  child: qualityLabel.isEmpty
                      ? Text(
                          '—',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.mutedText(context),
                          ),
                        )
                      : Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2.5,
                            ),
                            decoration: BoxDecoration(
                              color: isLossless
                                  ? const Color(
                                      0xFFF59E0B,
                                    ).withValues(alpha: isDark ? 0.18 : 0.12)
                                  : AppColors.fill(context),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              qualityLabel,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                fontFeatures: AppText.tabular,
                                color: isLossless
                                    ? (isDark
                                          ? const Color(0xFFFBBF24)
                                          : const Color(0xFFB45309))
                                    : AppColors.secondaryText(context),
                              ),
                            ),
                          ),
                        ),
                ),
              ],
              // 进度 / 文件大小
              if (showProgressCol) ...[
                const SizedBox(width: 12),
                SizedBox(
                  width: 156,
                  child: isDownloading || isPaused
                      ? Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  '${(task.progress * 100).round()}%',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: AppText.tabular,
                                    color: isDownloading
                                        ? accent
                                        : AppColors.mutedText(context),
                                  ),
                                ),
                                Text(
                                  isDownloading
                                      ? formatSpeed(task.speed)
                                      : '已暂停',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontFeatures: AppText.tabular,
                                    color: AppColors.mutedText(context),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 5),
                            CupertinoLinearProgress(
                              value: task.progress,
                              backgroundColor: AppColors.fill2(context),
                              color: isDownloading
                                  ? accent
                                  : AppColors.mutedText(context),
                              minHeight: 4,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ],
                        )
                      : Text(
                          isCompleted
                              ? (task.fileSize > 0
                                    ? formatSize(task.fileSize)
                                    : '已落盘')
                              : (isFailed ? '下载失败' : s.waiting),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontFeatures: AppText.tabular,
                            color: isFailed
                                ? AppColors.error
                                : AppColors.mutedText(context),
                          ),
                        ),
                ),
              ],
              const SizedBox(width: 12),
              // 右侧状态与操作按钮
              SizedBox(
                width: 124,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: _buildRowActions(context, active),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _buildRowActions(BuildContext context, bool rowActive) {
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    switch (task.status) {
      case DownloadStatus.completed:
        return [
          if (rowActive) ...[
            _RowIconAction(
              icon: CupertinoIcons.play_fill,
              tooltip: s.play,
              color: accent,
              onTap: onPlay,
            ),
            const SizedBox(width: 4),
            _RowIconAction(
              icon: CupertinoIcons.trash,
              tooltip: s.deleteFiles,
              color: AppColors.error,
              onTap: onDelete,
            ),
          ] else
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const KoyzeIcon(
                  CupertinoIcons.checkmark_circle_fill,
                  size: 14,
                  color: AppColors.success,
                ),
                const SizedBox(width: 5),
                Text(
                  s.done,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: AppColors.mutedText(context),
                  ),
                ),
              ],
            ),
        ];
      case DownloadStatus.downloading:
        return [
          _RowIconAction(
            icon: CupertinoIcons.pause_fill,
            tooltip: '暂停',
            color: AppColors.onScaffold(context),
            onTap: () => onAction('pause'),
          ),
          const SizedBox(width: 4),
          _RowIconAction(
            icon: CupertinoIcons.xmark,
            tooltip: '取消',
            color: AppColors.mutedText(context),
            onTap: onDelete,
          ),
        ];
      case DownloadStatus.paused:
        return [
          _RowIconAction(
            icon: CupertinoIcons.play_fill,
            tooltip: '继续下载',
            color: AppColors.success,
            onTap: () => onAction('resume'),
          ),
          const SizedBox(width: 4),
          _RowIconAction(
            icon: CupertinoIcons.xmark,
            tooltip: '移除任务',
            color: AppColors.mutedText(context),
            onTap: onDelete,
          ),
        ];
      case DownloadStatus.pending:
        return [
          _RowIconAction(
            icon: CupertinoIcons.pause_fill,
            tooltip: '暂停',
            color: AppColors.secondaryText(context),
            onTap: () => onAction('pause'),
          ),
          const SizedBox(width: 4),
          _RowIconAction(
            icon: CupertinoIcons.xmark,
            tooltip: '取消',
            color: AppColors.mutedText(context),
            onTap: onDelete,
          ),
        ];
      case DownloadStatus.failed:
        return [
          TvFocusable(
            onTap: () => onAction('retry'),
            borderRadius: BorderRadius.circular(999),
            builder: (context, focused, hovered) => Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: accent.withValues(
                  alpha: (focused || hovered) ? 0.22 : 0.14,
                ),
                borderRadius: BorderRadius.circular(999),
              ),
              alignment: Alignment.center,
              child: Text(
                s.retry,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.accentTextOf(context),
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          _RowIconAction(
            icon: CupertinoIcons.trash,
            tooltip: '移除',
            color: AppColors.error,
            onTap: onDelete,
          ),
        ];
    }
  }

  static String _formatQuality(String? raw) {
    final q = raw?.trim().toLowerCase() ?? '';
    return switch (q) {
      '' => '',
      '128k' => '128K',
      '320k' => '320K',
      'flac' => 'FLAC',
      'flac24bit' => '24-bit',
      'hires' => 'Hi-Res',
      _ => q.toUpperCase(),
    };
  }

  static bool _isLosslessQuality(String? raw) {
    final q = raw?.trim().toLowerCase() ?? '';
    return q == 'flac' || q == 'flac24bit' || q == 'hires';
  }
}

class _RowIconAction extends StatelessWidget {
  const _RowIconAction({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CupertinoTooltip(
      message: tooltip,
      child: TvFocusable(
        onTap: onTap,
        isCircle: true,
        semanticLabel: tooltip,
        builder: (context, focused, hovered) => Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: (focused || hovered)
                ? AppColors.fill(context)
                : const Color(0x00000000),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: KoyzeIcon(icon, size: 14, color: color),
        ),
      ),
    );
  }
}
