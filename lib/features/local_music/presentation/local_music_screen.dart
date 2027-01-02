import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:koyze/core/card_expand.dart';
import 'package:koyze/core/theme/app_colors.dart';
import 'package:koyze/core/theme/app_tokens.dart';
import 'package:koyze/core/widgets/artwork_disk_cache.dart';
import 'package:koyze/core/widgets/app_notification.dart';
import 'package:koyze/features/download/presentation/export_downloads_card.dart';
import 'package:koyze/features/local_music/domain/local_file_system.dart';
import 'package:koyze/features/local_music/domain/local_music_library.dart';
import 'package:koyze/features/local_music/domain/local_music_scanner.dart';
import 'package:koyze/features/local_music/domain/local_music_scraper.dart';
import 'package:koyze/features/local_music/domain/local_metadata_writer.dart';
import 'package:koyze/features/local_music/domain/android_directory_access.dart';
import 'package:koyze/features/local_music/domain/local_music_debug_log.dart';
import 'package:koyze/features/local_music/domain/security_scoped_directory.dart';
import 'package:koyze/features/local_music/presentation/local_file_manager_provider.dart';
import 'package:koyze/features/local_music/presentation/local_music_provider.dart';
import 'package:koyze/features/local_music/presentation/local_music_settings_row.dart';
import 'package:koyze/features/local_music/presentation/scan_rules_sheet.dart';
import 'package:koyze/features/playlist/presentation/playlist_provider.dart';
import 'package:koyze/features/settings/presentation/settings_section_card.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:koyze/router/app_routes.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../core/logging/app_log.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// 本地音乐管理页：选择文件夹 → 扫描 → 刮削 → 写入「本地音乐」歌单。
class LocalMusicScreen extends ConsumerStatefulWidget {
  const LocalMusicScreen({super.key});

  @override
  ConsumerState<LocalMusicScreen> createState() => _LocalMusicScreenState();
}

class _LocalMusicScreenState extends ConsumerState<LocalMusicScreen> {
  bool _scanning = false;
  bool _scraping = false;
  bool _tagWriting = false;
  int _scanned = 0;
  int _total = 0;
  String _status = '';
  String? _lastResult;
  AppNotificationType _resultType = AppNotificationType.info;
  bool _showAllSources = false;

  bool get _busy => _scanning || _scraping || _tagWriting;

  /// 已经点了移除、但还在等落库的目录。
  ///
  /// 目录行必须跟着点击立刻消失：落库要写共享偏好与索引，等它完成再刷新
  /// 的话，用户会看到「点了删除却还留在那里」。失败时再把这行放回来。
  final Set<String> _pendingDirectoryRemovals = <String>{};

  /// 文件管理入口的转场起点。
  final GlobalKey _fileManagerAnchorKey = GlobalKey();
  final GlobalKey _downloadAnchorKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final fs = ref.watch(localFileSystemProvider);
    final state = ref.watch(localMusicLibraryProvider);
    final library = state.asData?.value;
    // 删除目录改的是同一个 library 实例，FutureProvider 不会自己失效。
    // 监听变更版本，落库完成后重新读一遍目录、歌数和下载目录。
    ref.watch(localMusicRevisionProvider);
    // 下载目录和仍在库里的导入目录优先显示。计数和列表共用去重结果。
    final paths = library?.directories ?? const <String>[];
    final imported = library?.importedFilesDirectory;
    final dirs = <String>{
      ?library?.downloadDirectory,
      if (imported != null && paths.contains(imported)) imported,
      ...paths,
    }..removeAll(_pendingDirectoryRemovals);
    final songCount = library?.fileCount ?? 0;
    final summary = [
      if (state.hasError)
        s.loadFailed
      else if (library == null)
        s.loading
      else ...[
        s.localSongCount(songCount),
        if (dirs.isNotEmpty) s.mediaStoreHint(dirs.length),
      ],
    ].join(' · ');

    if (DesktopShellScope.isDesktopOf(context)) {
      return _buildDesktopView(
        context,
        s: s,
        fs: fs,
        library: library,
        dirs: dirs,
        songCount: songCount,
        summary: summary,
      );
    }

    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(title: s.localMusicSettings),
      child: ShellContentFrame(
        child: ListView(
          padding: koyzeAppBarContentPadding(
            context,
            horizontal: AppSpace.pageHorizontal,
            bottom: MediaQuery.paddingOf(context).bottom + 24,
          ),
          children: [
            _buildLibraryCard(
              context,
              summary: summary,
              hasSongs: songCount > 0,
              canImport: fs is AppleFileSystem,
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                // 宽屏并排放来源和文件操作，收窄窗口时保留导出行的状态。
                final width = constraints.maxWidth;
                final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                final twoColumns = fs.isSupported && width >= 660 * scale;
                final columnWidth = twoColumns
                    ? (width - AppSpace.cardGap) / 2
                    : width;
                return Wrap(
                  spacing: AppSpace.cardGap,
                  children: [
                    SizedBox(
                      width: columnWidth,
                      child: _buildSources(context, library, dirs),
                    ),
                    if (fs.isSupported)
                      SizedBox(
                        width: columnWidth,
                        child: _buildFileActions(
                          context,
                          fs,
                          hasSongs: songCount > 0,
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopView(
    BuildContext context, {
    required S s,
    required LocalFileSystem fs,
    required LocalMusicLibrary? library,
    required Set<String> dirs,
    required int songCount,
    required String summary,
  }) {
    final canImport = fs is AppleFileSystem;
    final hasSongs = songCount > 0;
    final download = library?.downloadDirectory;
    final imported = library?.importedFilesDirectory;
    final mediaStore = library?.androidMediaStoreEnabled ?? false;

    return DesktopSubpageScaffold(
      title: s.localMusicSettings,
      subtitle: summary,
      badge: DesktopStatusPill(
        label: s.localSongCount(songCount),
        color: hasSongs ? AppColors.accentOf(context) : null,
      ),
      actions: [
        if (hasSongs)
          DesktopActionButton(
            icon: CupertinoIcons.music_albums_fill,
            label: s.openLocalPlaylist,
            onTap: () => context.push(AppRoutes.playlistDetailUri('local')),
          ),
        DesktopActionButton(
          icon: CupertinoIcons.refresh,
          label: s.rescanEntryTitle,
          loading: _scanning,
          onTap: _busy ? null : _rescan,
        ),
        if (canImport) ...[
          DesktopActionButton(
            icon: CupertinoIcons.folder_badge_plus,
            label: s.addLocalMusicFolder,
            onTap: _busy ? null : _pickDirectory,
          ),
          DesktopActionButton(
            icon: CupertinoIcons.music_note_2,
            label: s.importAudioFiles,
            primary: true,
            onTap: _busy ? null : _importAudioFiles,
          ),
        ] else
          DesktopActionButton(
            icon: CupertinoIcons.folder_badge_plus,
            label: s.addLocalMusicFolder,
            primary: true,
            onTap: _busy ? null : _pickDirectory,
          ),
      ],
      topBanner: (_busy || _lastResult != null)
          ? DesktopWorkbenchCard(
              padding: const EdgeInsets.fromLTRB(0, 12, 0, 0),
              child: _buildFeedback(context),
            )
          : null,
      body: DesktopSplitWorkbench(
        breakpoint: 800,
        leftFlex: 6,
        rightFlex: 6,
        left: DesktopWorkbenchCard(
          title: s.localMusicSources,
          icon: CupertinoIcons.folder_fill,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              LocalMusicSettingsRow(
                icon: CupertinoIcons.slider_horizontal_3,
                title: s.scanRules,
                subtitle: s.scanRulesSubtitle,
                onTap: () => showScanRulesSheet(context, ref),
              ),
              if (mediaStore) ...[
                CupertinoDivider(
                  height: 1,
                  indent: 58,
                  endIndent: 12,
                  color: AppColors.hairline(context),
                ),
                LocalMusicSettingsRow(
                  icon: CupertinoIcons.music_albums_fill,
                  title: s.androidMediaStore,
                ),
              ],
              for (final path in dirs) ...[
                CupertinoDivider(
                  height: 1,
                  indent: 58,
                  endIndent: 12,
                  color: AppColors.hairline(context),
                ),
                if (path == download)
                  LocalMusicSettingsRow(
                    icon: CupertinoIcons.arrow_down_to_line,
                    title: s.downloadFolder,
                    subtitle: path,
                    isPath: true,
                    onTap: () => context.push(AppRoutes.downloadFolder),
                  )
                else
                  _buildDesktopFolderRow(
                    context,
                    path,
                    imported: path == imported,
                  ),
              ],
            ],
          ),
        ),
        right: DesktopWorkbenchCard(
          title: s.localFileActions,
          icon: CupertinoIcons.wrench,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (hasSongs) ...[
                LocalMusicSettingsRow(
                  icon: CupertinoIcons.sparkles,
                  title: s.scrapeArtworkLyrics,
                  subtitle: s.localScrapeSubtitle,
                  enabled: !_busy,
                  onTap: () => _rescan(scrapeOnly: true),
                ),
                CupertinoDivider(
                  height: 1,
                  indent: 58,
                  endIndent: 12,
                  color: AppColors.hairline(context),
                ),
              ],
              if (fs.isSupported)
                LocalMusicSettingsRow(
                  icon: CupertinoIcons.folder_fill,
                  title: s.fileManagerEntry,
                  subtitle: s.fileManagerEntrySubtitle,
                  onTap: () =>
                      unawaited(context.push(AppRoutes.localFileManager)),
                ),
              if (fs.isSupported && fs.supportsPublicDownloadsExport) ...[
                CupertinoDivider(
                  height: 1,
                  indent: 58,
                  endIndent: 12,
                  color: AppColors.hairline(context),
                ),
                const ExportDownloadsCard(),
              ],
              if (fs.isSupported && hasSongs) ...[
                CupertinoDivider(
                  height: 1,
                  indent: 58,
                  endIndent: 12,
                  color: AppColors.hairline(context),
                ),
                LocalFileActionRow(
                  icon: CupertinoIcons.pencil_ellipsis_rectangle,
                  title: s.writeTags,
                  subtitle: _tagWriting ? _status : s.writeTagsHint,
                  label: s.writeTagsAction,
                  onPressed: _busy ? null : _writeScrapedTags,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopFolderRow(
    BuildContext context,
    String path, {
    required bool imported,
  }) {
    final s = S.of(context);
    final title = imported ? s.importedFiles : _folderName(path);
    return LocalMusicSettingsRow(
      key: ValueKey(path),
      icon: imported ? CupertinoIcons.music_note_2 : CupertinoIcons.folder_fill,
      title: title,
      subtitle: imported || title == path ? null : path,
      isPath: true,
      trailing: TvFocusable(
        semanticLabel: '${s.remove} · $title',
        borderRadius: BorderRadius.circular(8),
        onTap: _busy ? null : () => _removeDirectory(path),
        builder: (context, focused, hovered) => Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: (hovered || focused) ? AppColors.fill(context) : null,
            borderRadius: BorderRadius.circular(8),
          ),
          child: KoyzeIcon(
            CupertinoIcons.xmark,
            size: 15,
            color: AppColors.mutedText(context),
          ),
        ),
      ),
    );
  }

  Widget _buildLibraryCard(
    BuildContext context, {
    required String summary,
    required bool hasSongs,
    required bool canImport,
  }) {
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    final heading = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: hasSongs
          ? () => context.push(AppRoutes.playlistDetailUri('local'))
          : null,
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
            ),
            child: KoyzeIcon(
              CupertinoIcons.music_albums_fill,
              color: AppColors.accentTextOf(context),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.localLibraryTitle,
                  style: AppText.cardTitle(
                    AppColors.onScaffold(context),
                  ).copyWith(fontSize: 17),
                ),
                const SizedBox(height: 4),
                Text(
                  summary,
                  style: AppText.caption(
                    AppColors.secondaryText(context),
                  ).copyWith(fontFeatures: AppText.tabular),
                ),
              ],
            ),
          ),
          if (hasSongs)
            KoyzeIcon(
              CupertinoIcons.chevron_right,
              color: AppColors.mutedText(context),
              semanticLabel: s.openLocalPlaylist,
            ),
        ],
      ),
    );
    return GlassSurface(
      solidBehind: true,
      backdrop: false,
      borderRadius: kSettingsCardRadius,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final actions = _buildImportActions(context, canImport);
                final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
                final width = (canImport ? 340.0 : 168.0) * scale;
                if (constraints.maxWidth >= width + 300 * scale) {
                  return Row(
                    children: [
                      Expanded(child: heading),
                      const SizedBox(width: 16),
                      SizedBox(width: width, child: actions),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [heading, const SizedBox(height: 12), actions],
                );
              },
            ),
          ),
          if (_busy || _lastResult != null) _buildFeedback(context),
          CupertinoDivider(height: 1, color: AppColors.hairline(context)),
          LocalMusicSettingsRow(
            icon: CupertinoIcons.refresh,
            title: s.rescanEntryTitle,
            subtitle: s.rescanEntrySubtitle,
            enabled: !_busy,
            onTap: _rescan,
            borderRadius: BorderRadius.zero,
          ),
          if (hasSongs) ...[
            CupertinoDivider(
              height: 1,
              indent: 58,
              endIndent: 16,
              color: AppColors.hairline(context),
            ),
            LocalMusicSettingsRow(
              icon: CupertinoIcons.sparkles,
              title: s.scrapeArtworkLyrics,
              subtitle: s.localScrapeSubtitle,
              enabled: !_busy,
              onTap: () => _rescan(scrapeOnly: true),
              borderRadius: BorderRadius.zero,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildImportActions(BuildContext context, bool canImport) {
    final s = S.of(context);
    const padding = EdgeInsets.symmetric(horizontal: 10, vertical: 10);
    const size = Size(0, 44);
    const textStyle = TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600);
    final primary = CupertinoButton.filled(
      onPressed: _busy
          ? null
          : canImport
          ? _importAudioFiles
          : _pickDirectory,
      padding: padding,
      minimumSize: size,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          KoyzeIcon(
            canImport
                ? CupertinoIcons.music_note_2
                : CupertinoIcons.folder_badge_plus,
            size: 18,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              canImport ? s.importAudioFiles : s.addLocalMusicFolder,
              textAlign: TextAlign.center,
              style: textStyle,
            ),
          ),
        ],
      ),
    );
    if (!canImport) return primary;
    final folder = CupertinoButton(
      onPressed: _busy ? null : _pickDirectory,
      padding: EdgeInsets.zero,
      minimumSize: size,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.cardBorder(context)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            KoyzeIcon(
              CupertinoIcons.folder_badge_plus,
              size: 18,
              color: AppColors.accentTextOf(context),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                s.addLocalMusicFolder,
                textAlign: TextAlign.center,
                style: textStyle.copyWith(
                  color: AppColors.accentTextOf(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // 两个图标、内边距、间隔占约 100，余下的空间随字号分配给标签。
        if (constraints.maxWidth <
            100 + MediaQuery.textScalerOf(context).scale(13.5) * 14) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [primary, const SizedBox(height: 6), folder],
          );
        }
        return Row(
          children: [
            Expanded(flex: 6, child: primary),
            const SizedBox(width: 10),
            Expanded(flex: 5, child: folder),
          ],
        );
      },
    );
  }

  Widget _buildFeedback(BuildContext context) {
    final (icon, color) = switch (_resultType) {
      AppNotificationType.info => (
        CupertinoIcons.info_circle,
        AppColors.accentTextOf(context),
      ),
      AppNotificationType.success => (
        CupertinoIcons.checkmark_circle,
        AppColors.success,
      ),
      AppNotificationType.warning => (
        CupertinoIcons.exclamationmark_triangle_fill,
        AppColors.warning,
      ),
      AppNotificationType.error => (
        CupertinoIcons.exclamationmark_circle,
        AppColors.error,
      ),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        children: [
          Row(
            children: [
              if (_busy)
                const SizedBox.square(
                  dimension: 16,
                  child: AppLoadingIndicator(strokeWidth: 2),
                )
              else
                KoyzeIcon(icon, size: 18, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _busy ? _status : _lastResult!,
                  style: AppText.caption(
                    AppColors.secondaryText(context),
                  ).copyWith(fontFeatures: AppText.tabular),
                ),
              ),
              if (!_busy)
                FxIconButton(
                  tooltip: S.of(context).close,
                  icon: const KoyzeIcon(CupertinoIcons.xmark, size: 18),
                  onPressed: () => setState(() => _lastResult = null),
                ),
            ],
          ),
          if (_busy) ...[
            const SizedBox(height: 10),
            CupertinoLinearProgress(
              value: _total > 0 ? _scanned / _total : null,
              borderRadius: BorderRadius.circular(4),
              backgroundColor: AppColors.fill2(context),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSources(
    BuildContext context,
    LocalMusicLibrary? library,
    Set<String> dirs,
  ) {
    const previewCount = 2;
    final s = S.of(context);
    final download = library?.downloadDirectory;
    final imported = library?.importedFilesDirectory;
    final mediaStore = library?.androidMediaStoreEnabled ?? false;
    final sourceCount = dirs.length + (mediaStore ? 1 : 0);
    final visible = _showAllSources ? sourceCount : previewCount;
    return SettingsSectionCard(
      title: s.localMusicSources,
      horizontalMargin: 0,
      children: [
        LocalMusicSettingsRow(
          icon: CupertinoIcons.slider_horizontal_3,
          title: s.scanRules,
          subtitle: s.scanRulesSubtitle,
          onTap: () => showScanRulesSheet(context, ref),
        ),
        if (mediaStore)
          LocalMusicSettingsRow(
            icon: CupertinoIcons.music_albums_fill,
            title: s.androidMediaStore,
          ),
        for (final path in dirs.take(visible - (mediaStore ? 1 : 0)))
          if (path == download)
            CardExpandSourceVisibility(
              sourceKey: _downloadAnchorKey,
              child: RepaintBoundary(
                key: _downloadAnchorKey,
                child: LocalMusicSettingsRow(
                  icon: CupertinoIcons.arrow_down_to_line,
                  title: s.downloadFolder,
                  subtitle: path,
                  isPath: true,
                  onTap: () {
                    final anchor = _downloadAnchorKey.currentContext;
                    if (anchor != null) {
                      unawaited(
                        captureCardExpandOrigin(anchor).catchError((_) {}),
                      );
                    }
                    context.push(AppRoutes.downloadFolder);
                  },
                ),
              ),
            )
          else
            _buildFolder(context, path, imported: path == imported),
        if (sourceCount > previewCount)
          SizedBox(
            width: double.infinity,
            child: CupertinoButton(
              onPressed: () =>
                  setState(() => _showAllSources = !_showAllSources),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  KoyzeIcon(
                    _showAllSources
                        ? CupertinoIcons.chevron_up
                        : CupertinoIcons.chevron_down,
                    size: 16,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _showAllSources
                        ? s.collapseMusicSources
                        : s.showAllMusicSources(sourceCount),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildFolder(
    BuildContext context,
    String path, {
    required bool imported,
  }) {
    final s = S.of(context);
    final title = imported ? s.importedFiles : _folderName(path);
    return LocalMusicSettingsRow(
      key: ValueKey(path),
      icon: imported ? CupertinoIcons.music_note_2 : CupertinoIcons.folder_fill,
      title: title,
      subtitle: imported || title == path ? null : path,
      isPath: true,
      trailing: FxIconButton(
        tooltip: '${s.remove} · $title',
        icon: KoyzeIcon(CupertinoIcons.xmark, size: 18, color: AppColors.mutedText(context)),
        onPressed: _busy ? null : () => _removeDirectory(path),
      ),
    );
  }

  // Android SAF 把卷名和路径编码在同一段，例如 primary%3AMusic%2FLive。
  static String _folderName(String path) {
    var displayPath = path;
    if (path.startsWith('content://')) {
      final document = Uri.tryParse(path)?.pathSegments.lastOrNull;
      if (document != null) displayPath = document.split(':').last;
    }
    return displayPath
            .split(RegExp(r'[/\\]'))
            .where((part) => part.isNotEmpty)
            .lastOrNull ??
        path;
  }

  Widget _buildFileActions(
    BuildContext context,
    LocalFileSystem fs, {
    required bool hasSongs,
  }) {
    final s = S.of(context);
    return SettingsSectionCard(
      title: s.localFileActions,
      horizontalMargin: 0,
      children: [
        CardExpandSourceVisibility(
          sourceKey: _fileManagerAnchorKey,
          child: RepaintBoundary(
            key: _fileManagerAnchorKey,
            child: LocalMusicSettingsRow(
              icon: CupertinoIcons.folder_fill,
              title: s.fileManagerEntry,
              subtitle: s.fileManagerEntrySubtitle,
              onTap: () {
                final anchor = _fileManagerAnchorKey.currentContext;
                if (anchor != null) {
                  unawaited(captureCardExpandOrigin(anchor).catchError((_) {}));
                }
                unawaited(context.push(AppRoutes.localFileManager));
              },
            ),
          ),
        ),
        if (fs.supportsPublicDownloadsExport) const ExportDownloadsCard(),
        if (hasSongs)
          LocalFileActionRow(
            icon: CupertinoIcons.pencil_ellipsis_rectangle,
            title: s.writeTags,
            subtitle: _tagWriting ? _status : s.writeTagsHint,
            label: s.writeTagsAction,
            onPressed: _busy ? null : _writeScrapedTags,
          ),
      ],
    );
  }

  void _progress(
    String status, {
    int done = 0,
    int total = 0,
    bool scraping = false,
  }) {
    if (!mounted) return;
    setState(() {
      _scanning = !scraping;
      _scraping = scraping;
      _status = status;
      _scanned = done;
      _total = total;
    });
  }

  void _finishUpdate(String message, AppNotificationType type) {
    if (!mounted) return;
    setState(() {
      _scanning = false;
      _scraping = false;
      _lastResult = message;
      _resultType = type;
    });
    showAppNotification(message, type: type);
  }

  Future<void> _importAudioFiles() async {
    if (_busy) return;
    final s = S.of(context);
    _progress(s.importAudioFiles);
    try {
      final paths = await SecurityScopedDirectory.selectAudioFiles(
        kLocalAudioExtensions,
      );
      if (paths == null || paths.isEmpty || !mounted) return;
      final library = await ref.read(localMusicLibraryProvider.future);
      await library.init();
      if (!mounted) return;
      final playlistService = ref.read(playlistServiceProvider);
      final revision = ref.read(localMusicRevisionProvider.notifier);
      _progress(s.copyingAudioFiles(0, paths.length), total: paths.length);
      var duplicates = 0;
      final imported = await library.importAudioFiles(
        paths,
        onDuplicate: () => duplicates++,
        onCopyProgress: (done, total) => _progress(
          s.copyingAudioFiles(done, total),
          done: done,
          total: total,
        ),
        onProgress: (done, total) =>
            _progress(s.readingMetadata(done, total), done: done, total: total),
      );
      final summary = [
        if (duplicates < paths.length)
          s.importM3uResult(imported.length, paths.length - imported.length),
        if (duplicates > 0) s.duplicateAudioSkipped(duplicates),
      ].join('\n');
      if (imported.isEmpty && duplicates == 0) {
        _finishUpdate(summary, AppNotificationType.warning);
        return;
      }
      final duplicateResult = duplicates == paths.length
          ? AppNotificationType.info
          : AppNotificationType.warning;
      // 旧版歌单可能仍有多份，或上次复制成功后同步中断。仅选中重复文件时
      // 也要能恢复数量不符的歌单，数量一致时保留用户的排序。
      if (imported.isEmpty &&
          playlistService.local?.songCount == library.fileCount) {
        _finishUpdate(summary, duplicateResult);
        return;
      }
      // 先同步可播放的本地歌曲，在线匹配仅处理这次新入库的文件。
      _progress(s.syncing);
      try {
        await playlistService.replaceLocalSongs(library.songs);
      } catch (error) {
        _finishUpdate(
          '$summary\n${s.syncFailed(error)}',
          AppNotificationType.error,
        );
        return;
      } finally {
        revision.state++;
      }
      if (imported.isEmpty) {
        _finishUpdate(summary, duplicateResult);
      } else if (mounted) {
        await _scrapeAndSync(library, summary: summary, onlyPaths: imported);
      }
    } catch (error, stackTrace) {
      LocalMusicDebugLog.error(
        'ui.import_audio.error',
        error,
        stackTrace: stackTrace,
      );
      _finishUpdate(
        _scraping ? s.scrapeFailed(error) : '${s.importAudioFailed}: $error',
        AppNotificationType.error,
      );
    } finally {
      if (mounted && _busy) _resetProgress();
    }
  }

  void _resetProgress() {
    setState(() {
      _scanning = false;
      _scraping = false;
    });
  }

  Future<void> _pickDirectory() async {
    if (Platform.isAndroid) {
      try {
        LocalMusicDebugLog.info(
          'ui.android_saf_picker.start',
          'source=add_button',
        );
        final path = await AndroidDirectoryAccess.select();
        if (path != null && path.isNotEmpty && mounted) {
          await _scanAndroidSafDirectory(path);
        }
      } catch (error, stackTrace) {
        LocalMusicDebugLog.error(
          'ui.android_saf_picker.error',
          'error=$error',
          stackTrace: stackTrace,
        );
        if (mounted) _showError(S.of(context).pickFolderFailed, error);
      }
      return;
    }
    if (Platform.isIOS) {
      try {
        final path = await SecurityScopedDirectory.select();
        if (path != null && mounted) await _scan(path);
      } catch (error) {
        if (mounted) _showError(S.of(context).pickFolderFailed, error);
      }
      return;
    }
    try {
      final path = await FilePicker.getDirectoryPath(
        dialogTitle: S.of(context).chooseMusicFolder,
      );
      if (path == null || !mounted) return;
      await _scan(path);
    } catch (error) {
      if (mounted) _showError(S.of(context).chooseFolderFailed, error);
    }
  }

  Future<void> _scanAndroidSafDirectory(String directoryPath) async {
    final library = await ref.read(localMusicLibraryProvider.future);
    if (!mounted) return;
    setState(() {
      _scanning = true;
      _scraping = false;
      _scanned = 0;
      _total = 0;
      _status = S.of(context).safImporting;
    });
    LocalMusicDebugLog.info(
      'ui.android_saf.start',
      'directory=${LocalMusicDebugLog.quote(directoryPath)}',
    );
    try {
      await library.addAndroidSafDirectory(
        directoryPath,
        onProgress: (scanned, total) {
          if (!mounted) return;
          setState(() {
            _scanned = scanned;
            _total = total;
            _status = S.of(context).importingCount(_scanned, _total);
          });
        },
      );
      await _finishAndroidScan(library);
    } catch (error, stackTrace) {
      LocalMusicDebugLog.error(
        'ui.android_saf.error',
        'directory=${LocalMusicDebugLog.quote(directoryPath)} error=$error',
        stackTrace: stackTrace,
      );
      if (mounted) {
        setState(() {
          _scanning = false;
          _scraping = false;
        });
        _showError(S.of(context).scanAndroidFailed, error);
      }
    }
  }

  Future<void> _scanAndroidPreferred() async {
    final library = await ref.read(localMusicLibraryProvider.future);
    if (!mounted) return;
    setState(() {
      _scanning = true;
      _scraping = false;
      _scanned = 0;
      _total = 0;
      _status = S.of(context).mediaStoreScanning;
    });
    LocalMusicDebugLog.info('ui.android_access.start', 'priority=MediaStore');
    Object? lastError;
    try {
      final audioGranted = await _requestAndroidAudioAccess();
      if (audioGranted) {
        try {
          final before = library.fileCount;
          final scanned = await library.enableAndroidMediaStore(
            onProgress: (scanned, total) {
              if (!mounted) return;
              setState(() {
                _scanned = scanned;
                _total = total;
                _status = S.of(context).mediaStoreImporting(_scanned, _total);
              });
            },
          );
          LocalMusicDebugLog.info(
            'ui.android_mediastore.finish',
            'scanned=$scanned before=$before files=${library.fileCount}',
          );
          if (scanned > 0 || library.fileCount > before) {
            await _finishAndroidScan(library);
            return;
          }
          if (!mounted) return;
          lastError = StateError(S.of(context).mediaStoreEmpty);
        } catch (error, stackTrace) {
          lastError = error;
          LocalMusicDebugLog.warning(
            'ui.android_mediastore.error',
            'error=$error',
            stackTrace: stackTrace,
          );
        }
      }

      if (!mounted) return;
      setState(() {
        _status = S.of(context).tryingAllFiles;
      });
      final allFilesGranted = await _requestAndroidAllFilesAccess();
      if (allFilesGranted) {
        final root = await AndroidDirectoryAccess.externalStorageRoot();
        if (root != null && root.isNotEmpty) {
          LocalMusicDebugLog.info(
            'ui.android_manage_external.start',
            'root=${LocalMusicDebugLog.quote(root)}',
          );
          await library.addDirectory(
            root,
            onProgress: (scanned, total) {
              if (!mounted) return;
              setState(() {
                _scanned = scanned;
                _total = total;
                _status = S.of(context).allFilesScanning(_scanned, _total);
              });
            },
          );
          await _finishAndroidScan(library);
          return;
        }
      }

      if (!mounted) return;
      setState(() {
        _status = S.of(context).openingSaf;
      });
      final path = await AndroidDirectoryAccess.select();
      if (path != null && path.isNotEmpty) {
        await _scanAndroidSafDirectory(path);
        return;
      }
      if (!mounted) return;
      throw lastError ?? StateError(S.of(context).androidAccessDenied);
    } catch (error, stackTrace) {
      LocalMusicDebugLog.error(
        'ui.android_access.error',
        'error=$error',
        stackTrace: stackTrace,
      );
      if (mounted) {
        setState(() {
          _scanning = false;
          _scraping = false;
        });
        _showError(S.of(context).androidAuthFailed, error);
      }
    }
  }

  Future<void> _finishAndroidScan(LocalMusicLibrary library) async {
    if (!mounted) return;
    await _scrapeAndSync(library);
  }

  Future<bool> _requestAndroidAudioAccess() async {
    final audio = await Permission.audio.request();
    if (audio.isGranted || audio.isLimited) {
      LocalMusicDebugLog.info('ui.permission.audio', 'status=$audio');
      return true;
    }
    final storage = await Permission.storage.request();
    final granted = storage.isGranted || storage.isLimited;
    LocalMusicDebugLog.warning(
      'ui.permission.audio_denied',
      'audio=$audio storage=$storage granted=$granted',
    );
    return granted;
  }

  Future<bool> _requestAndroidAllFilesAccess() async {
    if (await AndroidDirectoryAccess.isExternalStorageManager()) {
      LocalMusicDebugLog.info('ui.permission.manage_external', 'already=true');
      return true;
    }
    final status = await Permission.manageExternalStorage.request();
    final nativeGranted =
        await AndroidDirectoryAccess.isExternalStorageManager();
    final granted = status.isGranted || nativeGranted;
    LocalMusicDebugLog.warning(
      'ui.permission.manage_external',
      'status=$status native=$nativeGranted granted=$granted',
    );
    return granted;
  }

  Future<void> _scan(String directoryPath) async {
    final s = S.of(context);
    _progress(s.scanningPath(directoryPath));
    LocalMusicDebugLog.info(
      'ui.scan.start',
      'directory=${LocalMusicDebugLog.quote(directoryPath)}',
    );
    try {
      final library = await ref.read(localMusicLibraryProvider.future);
      await library.init();
      if (!mounted) return;
      await library.addDirectory(
        directoryPath,
        onProgress: (done, total) =>
            _progress(s.readingMetadata(done, total), done: done, total: total),
      );
      LocalMusicDebugLog.info(
        'ui.scan.metadata.finish',
        'directory=${LocalMusicDebugLog.quote(directoryPath)} files=${library.fileCount}',
      );
      if (!mounted) return;
      await _scrapeAndSync(library);
    } catch (error, stackTrace) {
      LocalMusicDebugLog.error(
        'ui.scan.error',
        'directory=${LocalMusicDebugLog.quote(directoryPath)} error=$error',
        stackTrace: stackTrace,
      );
      _finishUpdate(
        _scraping ? s.scrapeFailed(error) : '${s.scanFailed}: $error',
        AppNotificationType.error,
      );
    }
  }

  Future<void> _rescan({bool scrapeOnly = false}) async {
    if (_busy) return;
    final s = S.of(context);
    _progress(
      scrapeOnly ? s.matchingOnline : s.rescanning,
      scraping: scrapeOnly,
    );
    try {
      final library = await ref.read(localMusicLibraryProvider.future);
      await library.init();
      if (!mounted) return;
      LocalMusicDebugLog.info(
        'ui.rescan.start',
        'scrapeOnly=$scrapeOnly directories=${library.directories.length} files=${library.fileCount}',
      );
      var failedSources = 0;
      if (!scrapeOnly && library.hasConfiguredSources) {
        await library.rescanAll(
          onProgress: (done, total) => _progress(
            s.readingMetadata(done, total),
            done: done,
            total: total,
          ),
          onSourceError: (_, _) => failedSources++,
        );
      } else if (library.fileCount == 0) {
        if (!scrapeOnly && Platform.isAndroid) {
          await _scanAndroidPreferred();
        } else {
          _finishUpdate(s.noLocalSources, AppNotificationType.info);
        }
        return;
      }
      if (!mounted) return;
      await _scrapeAndSync(library, failedSources: failedSources);
    } catch (error, stackTrace) {
      LocalMusicDebugLog.error(
        'ui.rescan.error',
        'error=$error',
        stackTrace: stackTrace,
      );
      _finishUpdate(
        _scraping ? s.scrapeFailed(error) : '${s.rescanFailed}: $error',
        AppNotificationType.error,
      );
    } finally {
      if (mounted && _busy) _resetProgress();
    }
  }

  Future<void> _scrapeAndSync(
    LocalMusicLibrary library, {
    int failedSources = 0,
    String? summary,
    Set<String>? onlyPaths,
  }) async {
    final s = S.of(context);
    final playlistService = ref.read(playlistServiceProvider);
    final revision = ref.read(localMusicRevisionProvider.notifier);
    final songs = library.songs;
    if (onlyPaths != null) {
      songs.retainWhere((song) => onlyPaths.contains(song.meta?['filePath']));
    }
    final files = library.files;
    final results = <String>[
      ?summary,
      if (failedSources > 0) s.scanSourcesFailed(failedSources),
    ];
    _progress(
      s.scrapingCount(0, songs.length),
      total: songs.length,
      scraping: true,
    );
    late final LocalMusicScraper scraper;
    LocalMusicDebugLog.info(
      'ui.scrape_sync.start',
      'songs=${songs.length} files=${library.fileCount}',
    );
    var matched = 0;
    var unmatched = 0;
    var failed = 0;
    var lyrics = 0;
    var artworkEmbedded = 0;
    var artworkCached = 0;
    var artworkMissing = 0;
    Future<void> scrapeOne(int index) async {
      final song = songs[index];
      final path = song.meta?['filePath']?.toString();
      if (path == null || path.isEmpty) {
        failed++;
        LocalMusicDebugLog.warning(
          'ui.scrape.skip_missing_path',
          'index=${index + 1}/${songs.length} name=${LocalMusicDebugLog.quote(song.name)} singer=${LocalMusicDebugLog.quote(song.singer)}',
        );
        return;
      }
      final entry = files[path];
      if (entry == null) {
        LocalMusicDebugLog.warning(
          'ui.scrape.index_entry_missing',
          'path=${LocalMusicDebugLog.quote(path)} song=${LocalMusicDebugLog.quote(song.name)}',
        );
      }
      final bitrate = entry?['bitrate'];
      final track = LocalTrack(
        path: path,
        fileName: entry?['fileName']?.toString() ?? path,
        extension: entry?['extension']?.toString() ?? '',
        size: entry?['size'] ?? 0,
        modifiedAt: DateTime.now(),
        title: song.name,
        artist: song.singer,
        album: song.album,
        duration: song.duration,
        bitrate: bitrate is int ? bitrate : null,
        hasEmbeddedTags: entry?['hasEmbeddedTags'] == true,
        hasEmbeddedArtwork: entry?['hasEmbeddedArtwork'] == true,
        contentUri: entry?['contentUri']?.toString(),
        androidSource: entry?['androidSource']?.toString(),
        safRoot: entry?['safRoot']?.toString(),
        mimeType: entry?['mimeType']?.toString(),
      );
      LocalMusicDebugLog.info(
        'ui.scrape.track',
        'index=${index + 1}/${songs.length} ${LocalMusicDebugLog.track(track)}',
      );
      final identity = await scraper.scrapeTrack(track);
      if (identity != null) {
        final identityJson = identity.toJson();
        final previous = library.scrapedIdentity(path);
        if (identity.lyrics?.trim().isNotEmpty != true &&
            previous?['platform'] == identity.platform &&
            previous?['songmid'] == identity.songmid) {
          identityJson['lyrics'] = previous?['lyrics'];
        }
        LocalMusicDebugLog.info(
          'ui.scrape.identity.raw',
          'path=${LocalMusicDebugLog.quote(path)} ${LocalMusicDebugLog.identity(identityJson)}',
        );
        // Never persist an unverified remote artwork URL for local music.
        identityJson.remove('artwork');
        LocalMusicDebugLog.info(
          'ui.scrape.artwork.remote_removed',
          'path=${LocalMusicDebugLog.quote(path)} remoteArtwork=${LocalMusicDebugLog.present(identity.artwork)}',
        );
        // Embedded artwork is authoritative. Keep the local file and never
        // replace it with a remote thumbnail from the scraper.
        final existingArtwork = song.artwork;
        final existingArtworkUri = existingArtwork == null
            ? null
            : Uri.tryParse(existingArtwork);
        final embeddedArtworkPath = existingArtworkUri?.scheme == 'file'
            ? existingArtworkUri!.toFilePath()
            : null;
        final hasEmbeddedArtwork =
            embeddedArtworkPath != null &&
            await File(embeddedArtworkPath).exists();
        final artwork = identity.artwork;
        if (hasEmbeddedArtwork) {
          artworkEmbedded++;
          identityJson['artwork'] = embeddedArtworkPath;
          LocalMusicDebugLog.info(
            'ui.scrape.artwork.embedded_keep',
            'path=${LocalMusicDebugLog.quote(path)} artwork=${LocalMusicDebugLog.quote(embeddedArtworkPath)}',
          );
        } else if (artwork != null && artwork.isNotEmpty) {
          // Remote artwork must be downloaded successfully before it enters
          // the local identity; a failed CDN request must not leave a broken
          // HTTP URL that the local list cannot render.
          final candidates = scraper.artworkCandidates(
            identity.platform,
            artwork,
          );
          LocalMusicDebugLog.info(
            'ui.scrape.artwork.candidates',
            'path=${LocalMusicDebugLog.quote(path)} count=${candidates.length}',
          );
          for (final candidate in candidates) {
            try {
              LocalMusicDebugLog.info(
                'ui.scrape.artwork.cache_try',
                'path=${LocalMusicDebugLog.quote(path)} url=${LocalMusicDebugLog.quote(candidate)}',
              );
              final localFile = await ArtworkDiskCache.instance
                  .ensureLocalFile(candidate)
                  .timeout(const Duration(seconds: 10));
              if (localFile != null && await localFile.exists()) {
                artworkCached++;
                identityJson['artwork'] = localFile.path;
                LocalMusicDebugLog.info(
                  'ui.scrape.artwork.cache_hit',
                  'path=${LocalMusicDebugLog.quote(path)} local=${LocalMusicDebugLog.quote(localFile.path)}',
                );
                break;
              }
              LocalMusicDebugLog.warning(
                'ui.scrape.artwork.cache_empty',
                'path=${LocalMusicDebugLog.quote(path)} url=${LocalMusicDebugLog.quote(candidate)}',
              );
            } catch (error, stackTrace) {
              LocalMusicDebugLog.warning(
                'ui.scrape.artwork.cache_error',
                'path=${LocalMusicDebugLog.quote(path)} url=${LocalMusicDebugLog.quote(candidate)} error=$error',
                stackTrace: stackTrace,
              );
              // Try the next CDN rendition.
            }
          }
        } else {
          LocalMusicDebugLog.info(
            'ui.scrape.artwork.none',
            'path=${LocalMusicDebugLog.quote(path)} reason=noRemoteArtworkAndNoEmbeddedArtwork',
          );
        }
        if (identityJson['artwork'] == null ||
            identityJson['artwork']?.toString().isEmpty == true) {
          artworkMissing++;
          LocalMusicDebugLog.warning(
            'ui.scrape.artwork.unresolved',
            'path=${LocalMusicDebugLog.quote(path)}',
          );
        }
        LocalMusicDebugLog.info(
          'ui.scrape.identity.persist',
          'path=${LocalMusicDebugLog.quote(path)} ${LocalMusicDebugLog.identity(identityJson)}',
        );
        await library.applyScrapedIdentity(path, identityJson);
        matched++;
        if (identityJson['lyrics']?.toString().trim().isNotEmpty == true) {
          lyrics++;
        }
      } else {
        unmatched++;
        LocalMusicDebugLog.warning(
          'ui.scrape.identity.none',
          'path=${LocalMusicDebugLog.quote(path)} ${LocalMusicDebugLog.track(track)}',
        );
      }
    }

    var nextIndex = 0;
    var completed = 0;
    Future<void> worker() async {
      while (true) {
        final index = nextIndex++;
        if (index >= songs.length) return;
        try {
          await scrapeOne(index);
        } catch (error, stackTrace) {
          failed++;
          LocalMusicDebugLog.error(
            'ui.scrape.track_failed',
            'index=$index error=$error',
            stackTrace: stackTrace,
          );
        } finally {
          completed++;
          _progress(
            s.scrapingCount(completed, songs.length),
            done: completed,
            total: songs.length,
            scraping: true,
          );
        }
      }
    }

    var type = AppNotificationType.info;
    if (songs.isEmpty) {
      results.add(s.noLocalSongs);
    } else {
      // 平台初始化也可能失败。已经扫描到的本地歌曲仍要写入歌单。
      try {
        scraper = ref.read(localMusicScraperProvider);
        if (scraper.hasPlatforms) {
          await Future.wait([worker(), worker(), worker(), worker(), worker()]);
        } else {
          results.add(s.scrapeNoPlatforms);
          type = AppNotificationType.warning;
        }
      } catch (error, stackTrace) {
        LocalMusicDebugLog.error(
          'ui.scrape.error',
          error,
          stackTrace: stackTrace,
        );
        results.add(s.scrapeFailed(error));
        type = AppNotificationType.error;
      }
    }
    if (matched > 0) {
      results.add(
        s.localMatchResult(
          matched,
          songs.length,
          artworkEmbedded + artworkCached,
          lyrics,
        ),
      );
      type = AppNotificationType.success;
    } else if (unmatched > 0 && failed == 0) {
      results.add(s.noOnlineMatch);
    }
    if (failed > 0) {
      results.add(s.localMatchErrors(failed));
      type = failed == songs.length
          ? AppNotificationType.error
          : AppNotificationType.warning;
    }

    _progress(s.syncing, scraping: true);
    final syncedSongs = library.songs;
    LocalMusicDebugLog.info(
      'ui.playlist_sync.start',
      'songs=${syncedSongs.length} matched=$matched unmatched=$unmatched artworkEmbedded=$artworkEmbedded artworkCached=$artworkCached artworkMissing=$artworkMissing',
    );
    try {
      await playlistService.replaceLocalSongs(syncedSongs);
    } catch (error, stackTrace) {
      LocalMusicDebugLog.error(
        'ui.playlist_sync.error',
        error,
        stackTrace: stackTrace,
      );
      results.add(s.syncFailed(error));
      _finishUpdate(results.join('\n'), AppNotificationType.error);
      return;
    } finally {
      revision.state++;
    }
    LocalMusicDebugLog.info(
      'ui.playlist_sync.finish',
      'songs=${syncedSongs.length}',
    );
    if (failedSources > 0 && type != AppNotificationType.error) {
      type = AppNotificationType.warning;
    }
    _finishUpdate(results.join('\n'), type);
  }

  Future<void> _writeScrapedTags() async {
    final library = await ref.read(localMusicLibraryProvider.future);
    await _requestTagWritePermissions();
    final songs = library.songs;
    if (songs.isEmpty) {
      if (mounted) {
        _showError(S.of(context).noWritableSongs, StateError('empty'));
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _tagWriting = true;
      _scanned = 0;
      _total = songs.length;
      _status = S.of(context).writingTags;
    });
    var attempted = 0;
    var written = 0;
    LocalMusicDebugLog.info('ui.tag_write.start', 'songs=${songs.length}');
    try {
      for (var index = 0; index < songs.length; index++) {
        final song = songs[index];
        final path = song.meta?['filePath']?.toString();
        if (path == null || path.isEmpty) {
          LocalMusicDebugLog.warning(
            'ui.tag_write.skip_missing_path',
            'index=${index + 1}/${songs.length} name=${LocalMusicDebugLog.quote(song.name)}',
          );
          continue;
        }
        final identity = library.scrapedIdentity(path);
        if (identity == null) {
          LocalMusicDebugLog.info(
            'ui.tag_write.skip_no_identity',
            'path=${LocalMusicDebugLog.quote(path)}',
          );
          continue;
        }
        final title = identity['name']?.toString();
        final artist = identity['singer']?.toString();
        if (title == null ||
            title.isEmpty ||
            artist == null ||
            artist.isEmpty) {
          LocalMusicDebugLog.warning(
            'ui.tag_write.skip_incomplete_identity',
            'path=${LocalMusicDebugLog.quote(path)} ${LocalMusicDebugLog.identity(identity)}',
          );
          continue;
        }
        attempted++;
        final artworkBytes = await _localArtworkBytes(
          identity['artwork']?.toString() ?? song.artwork,
        );
        LocalMusicDebugLog.info(
          'ui.tag_write.attempt',
          'path=${LocalMusicDebugLog.quote(path)} title=${LocalMusicDebugLog.quote(title)} artist=${LocalMusicDebugLog.quote(artist)} album=${LocalMusicDebugLog.quote(identity['album']?.toString() ?? song.album)} artworkBytes=${artworkBytes?.length ?? 0}',
        );
        final success = await writeScrapedMetadata(
          path,
          title: title,
          artist: artist,
          album: identity['album']?.toString() ?? song.album,
          artwork: artworkBytes,
        );
        LocalMusicDebugLog.info(
          success ? 'ui.tag_write.success' : 'ui.tag_write.failed',
          'path=${LocalMusicDebugLog.quote(path)}',
        );
        if (success) {
          written++;
        }
        if (!mounted) return;
        setState(() {
          _scanned = index + 1;
          _status = S.of(context).writingTagsCount(_scanned, _total);
        });
      }
      if (!mounted) return;
      setState(() {
        _tagWriting = false;
      });
      LocalMusicDebugLog.info(
        'ui.tag_write.finish',
        'attempted=$attempted written=$written',
      );
      showAppNotification(
        attempted == 0
            ? S.of(context).noTagsToWrite
            : S.of(context).tagsWritten(written, attempted),
        type: written == attempted && attempted > 0
            ? AppNotificationType.success
            : AppNotificationType.info,
      );
    } catch (error, stackTrace) {
      LocalMusicDebugLog.error(
        'ui.tag_write.error',
        'attempted=$attempted written=$written error=$error',
        stackTrace: stackTrace,
      );
      if (mounted) {
        setState(() {
          _tagWriting = false;
        });
        _showError(S.of(context).writeTagsFailed, error);
      }
    }
  }

  Future<void> _requestTagWritePermissions() async {
    if (!Platform.isAndroid) return;
    try {
      await Permission.audio.request();
      await Permission.storage.request();
      await Permission.manageExternalStorage.request();
    } catch (error) {
      AppLog.instance.record(
        'local_music',
        'broad storage permission unavailable, SAF may still work: $error',
        level: AppLogLevel.warning,
      );
      // SAF tree grants may still allow writing even when broad storage
      // permissions are unavailable on newer Android versions.
    }
  }

  Future<Uint8List?> _localArtworkBytes(String? artwork) async {
    if (artwork == null || artwork.isEmpty) {
      LocalMusicDebugLog.info(
        'ui.tag_write.artwork_bytes.skip',
        'artwork=empty',
      );
      return null;
    }
    try {
      final uri = Uri.tryParse(artwork);
      final file = uri?.scheme == 'file'
          ? File(uri!.toFilePath())
          : (uri?.scheme.isNotEmpty == true ? null : File(artwork));
      if (file == null) {
        LocalMusicDebugLog.warning(
          'ui.tag_write.artwork_bytes.skip',
          'unsupportedUri=${LocalMusicDebugLog.quote(artwork)}',
        );
        return null;
      }
      if (!await file.exists()) {
        LocalMusicDebugLog.warning(
          'ui.tag_write.artwork_bytes.missing',
          'path=${LocalMusicDebugLog.quote(file.path)}',
        );
        return null;
      }
      final bytes = await file.readAsBytes();
      LocalMusicDebugLog.info(
        'ui.tag_write.artwork_bytes.read',
        'path=${LocalMusicDebugLog.quote(file.path)} bytes=${bytes.length}',
      );
      return bytes.isEmpty ? null : bytes;
    } catch (error, stackTrace) {
      LocalMusicDebugLog.warning(
        'ui.tag_write.artwork_bytes.error',
        'artwork=${LocalMusicDebugLog.quote(artwork)} error=$error',
        stackTrace: stackTrace,
      );
      return null;
    }
  }

  Future<void> _removeDirectory(String directoryPath) async {
    // 先撤下这一行，再去做落库和歌单同步。后两步都比一次点击慢得多。
    setState(() => _pendingDirectoryRemovals.add(directoryPath));
    try {
      final library = await ref.read(localMusicLibraryProvider.future);
      await library.removeDirectory(directoryPath);
      // library 是单例：自增版本让 build 重新读取目录、歌数和下载目录。
      ref.read(localMusicRevisionProvider.notifier).state++;
      final playlistService = ref.read(playlistServiceProvider);
      await playlistService.replaceLocalSongs(library.songs);
      if (mounted) {
        setState(() => _pendingDirectoryRemovals.remove(directoryPath));
        showAppNotification(
          S.of(context).folderRemoved,
          type: AppNotificationType.info,
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() => _pendingDirectoryRemovals.remove(directoryPath));
        _showError(S.of(context).removeFailed, error);
      }
    }
  }

  void _showError(String action, Object error) {
    showAppNotification('$action: $error', type: AppNotificationType.error);
  }
}
