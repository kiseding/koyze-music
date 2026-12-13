import 'dart:async';
import 'package:koyze/l10n/app_strings.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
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
import 'package:koyze/features/local_music/presentation/scan_rules_sheet.dart';
import 'package:koyze/features/playlist/presentation/playlist_provider.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/logging/app_log.dart';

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

  bool get _busy => _scanning || _scraping || _tagWriting;

  /// 已经点了移除、但还在等落库的目录。
  ///
  /// 目录行必须跟着点击立刻消失：落库要写共享偏好与索引，等它完成再刷新
  /// 的话，用户会看到「点了删除却还留在那里」。失败时再把这行放回来。
  final Set<String> _pendingDirectoryRemovals = <String>{};

  /// 文件管理入口卡片的锚点，用来记录转场起点（见 `_buildFileManagerEntry`）。
  final GlobalKey _fileManagerAnchorKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final library = ref.watch(localMusicLibraryProvider).asData?.value;
    // 删除目录改的是同一个 library 实例，FutureProvider 不会自己失效。
    // 监听变更版本，落库完成后重新读一遍目录、歌数和下载目录。
    ref.watch(localMusicRevisionProvider);
    final libraryDirs = library?.directories ?? const <String>[];
    final dirs = _pendingDirectoryRemovals.isEmpty
        ? libraryDirs
        : libraryDirs
              .where((dir) => !_pendingDirectoryRemovals.contains(dir))
              .toList(growable: false);
    final downloadDir = library?.downloadDirectory;
    final mediaStoreEnabled = library?.androidMediaStoreEnabled ?? false;
    final songCount = library?.fileCount ?? 0;

    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: KoyzePageAppBar(title: S.of(context).localMusicSettings),
        extendBodyBehindAppBar: true,
        // 卡片会越加越多（目录、导出、写标签、文件管理），固定 Column 在小屏
        // 上必然溢出。整页可滚，歌数提示跟在卡片后面。
        body: ShellContentFrame(
          child: ListView(
            padding: koyzeAppBarContentPadding(
              context,
              extra: 0,
              horizontal: 0,
              bottom: MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              _buildRescanEntry(context, hasSongs: songCount > 0),
              _buildScanRulesEntry(context),
              _buildHeader(
                context,
                dirs,
                downloadDir,
                mediaStoreEnabled,
                library?.importedFilesDirectory,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 28),
                child: Center(
                  child: Text(
                    songCount == 0
                        ? S.of(context).noLocalSongs
                        : S.of(context).localSongCount(songCount),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.mutedText(context),
                      fontSize: 13.5,
                      fontFeatures: AppText.tabular,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRescanEntry(BuildContext context, {required bool hasSongs}) {
    final accent = AppColors.accentOf(context);
    final busy = _busy;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: GlassSurface(
        style: AppGlassStyle.regular,
        solidBehind: true,
        borderRadius: BorderRadius.circular(18),
        border: Border.fromBorderSide(
          AppGlass.hairline(context, emphasized: false),
        ),
        padding: EdgeInsets.zero,
        child: Material(
          color: Colors.transparent,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: busy ? null : () => _rescan(),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(Icons.refresh_rounded, color: accent),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              S.of(context).rescanEntryTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AppColors.onScaffold(context),
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              busy
                                  ? _status
                                  : _lastResult ??
                                        S.of(context).rescanEntrySubtitle,
                              maxLines: busy || _lastResult != null ? null : 1,
                              overflow: busy || _lastResult != null
                                  ? TextOverflow.visible
                                  : TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AppColors.mutedText(context),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (busy)
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: AppLoadingIndicator(
                            strokeWidth: 2,
                            color: accent,
                          ),
                        )
                      else
                        Icon(
                          Icons.chevron_right_rounded,
                          color: AppColors.mutedText(context),
                        ),
                    ],
                  ),
                ),
              ),
              if (busy)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: LinearProgressIndicator(
                    value: _total > 0 ? _scanned / _total : null,
                    minHeight: 4,
                    borderRadius: BorderRadius.circular(4),
                    backgroundColor: AppColors.fill2(context),
                  ),
                ),
              if (hasSongs) ...[
                Divider(
                  height: 1,
                  thickness: 0.6,
                  color: AppColors.hairline(context),
                ),
                TextButton.icon(
                  onPressed: busy ? null : () => _rescan(scrapeOnly: true),
                  icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                  label: Text(S.of(context).scrapeArtworkLyrics),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// 「扫描规则」：扫描时过滤时长/体积/重复曲目。从设置页搬进来——它和上面
  /// 的「重新扫描」是同一件事的两面（一个定规则、一个动手扫），也都属于
  /// 「本地音乐设置」这个入口。
  Widget _buildScanRulesEntry(BuildContext context) {
    final accent = AppColors.accentOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, AppSpace.cardGap, 16, 0),
      child: GlassSurface(
        style: AppGlassStyle.regular,
        solidBehind: true,
        borderRadius: BorderRadius.circular(18),
        border: Border.fromBorderSide(
          AppGlass.hairline(context, emphasized: false),
        ),
        padding: EdgeInsets.zero,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => showScanRulesSheet(context, ref),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(Icons.tune_rounded, color: accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          S.of(context).scanRules,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppColors.onScaffold(context),
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          S.of(context).scanRulesSubtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: AppColors.mutedText(context),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.mutedText(context),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    List<String> directories,
    String? downloadDirectory,
    bool mediaStoreEnabled,
    String? importedFilesDirectory,
  ) {
    final accent = AppColors.accentOf(context);
    final fileSystem = ref.watch(localFileSystemProvider);
    final hasSources =
        mediaStoreEnabled ||
        directories.isNotEmpty ||
        downloadDirectory != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, AppSpace.cardGap, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 目录就是「本地音乐库」的内容，必须长在卡片肚子里。之前它们是卡片
          // 外面平级的几行 + 独立小卡，读起来像「库」和「目录」两个互不相干
          // 的设置项，用户得自己猜两者的关系。
          GlassSurface(
            style: AppGlassStyle.regular,
            solidBehind: true,
            borderRadius: BorderRadius.circular(18),
            border: Border.fromBorderSide(
              AppGlass.hairline(context, emphasized: false),
            ),
            // 分隔线要通栏，内边距交给每一段自己给。
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(Icons.library_music_rounded, color: accent),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              S.of(context).localLibraryTitle,
                              style: TextStyle(
                                color: AppColors.onScaffold(context),
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              hasSources
                                  ? S
                                        .of(context)
                                        .mediaStoreHint(directories.length)
                                  : S.of(context).folderPickerHint,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AppColors.mutedText(context),
                                fontSize: 12,
                                fontFeatures: AppText.tabular,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      FilledButton.icon(
                        onPressed: _busy ? null : () => _pickDirectory(),
                        style: FilledButton.styleFrom(
                          backgroundColor: accent,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          minimumSize: const Size(0, 42),
                        ),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: Text(S.of(context).add),
                      ),
                    ],
                  ),
                ),
                if (fileSystem is AppleFileSystem)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: OutlinedButton.icon(
                      onPressed: _busy ? null : _importAudioFiles,
                      icon: const Icon(Icons.audio_file_outlined, size: 18),
                      label: Text(S.of(context).importAudioFiles),
                    ),
                  ),
                if (hasSources) ...[
                  Divider(
                    height: 1,
                    thickness: 0.6,
                    color: AppColors.hairline(context),
                  ),
                  if (mediaStoreEnabled)
                    _buildSourceRow(
                      context,
                      icon: Icons.album_rounded,
                      title: S.of(context).androidMediaStore,
                    ),
                  if (downloadDirectory != null)
                    _buildSourceRow(
                      context,
                      icon: Icons.download_rounded,
                      title: S.of(context).downloadFolder,
                      subtitle: downloadDirectory,
                      // 下载目录是唯一能点的来源行：它由下载功能托管，改它的
                      // 地方在下载目录那一页（当前路径、默认位置、导出都摆
                      // 在那儿）。这里直接跳过去，而不是再弹一个弹窗。
                      onTap: () => context.push('/download-folder'),
                    ),
                  // 下载目录已经单独成行，这里跳过它，否则同一个路径出现两次。
                  for (final dir in directories.where(
                    (dir) => dir != downloadDirectory,
                  ))
                    _buildSourceRow(
                      context,
                      icon: Icons.folder_rounded,
                      title: dir == importedFilesDirectory
                          ? S.of(context).importedFiles
                          : dir,
                      onRemove: () => _removeDirectory(dir),
                    ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
          // 导出处理的是「已经下好的歌」，跟本地音乐库是同一批文件的两端，
          // 所以紧跟在库卡下面。桌面端不会走到这里——那边下载直接落公共目录，
          // 没有「导出」这一步。
          if (fileSystem.supportsPublicDownloadsExport)
            const ExportDownloadsCard(),
          if (hasSources)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.cardGap),
              child: GlassSurface(
                style: AppGlassStyle.regular,
                solidBehind: true,
                borderRadius: BorderRadius.circular(18),
                border: Border.fromBorderSide(
                  AppGlass.hairline(context, emphasized: false),
                ),
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(Icons.edit_note_rounded, color: accent),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            S.of(context).writeTags,
                            style: TextStyle(
                              color: AppColors.onScaffold(context),
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            S.of(context).writeTagsHint,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppColors.mutedText(context),
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
                      onPressed: _busy ? null : () => _writeScrapedTags(),
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        minimumSize: const Size(0, 42),
                      ),
                      child: Text(S.of(context).start),
                    ),
                  ],
                ),
              ),
            ),
          _buildFileManagerEntry(context),
        ],
      ),
    );
  }

  /// 「本地音乐库」卡片里的一行来源。
  ///
  /// 一律排在同一张卡内、用通栏分隔线隔开：它们描述的是「这个库由哪些目录
  /// 组成」，不是一个平级的独立设置项。
  ///
  /// [onTap] 只有下载目录那一行给：它由下载功能托管，能改它的地方在下载目录
  /// 页面。给了 [onTap] 才会变成可点的行，并在右侧补一个箭头——没有箭头的
  /// 可点区域用户是不会去点的。
  Widget _buildSourceRow(
    BuildContext context, {
    required IconData icon,
    required String title,
    String? subtitle,
    VoidCallback? onRemove,
    VoidCallback? onTap,
  }) {
    final accentText = AppColors.accentTextOf(context);
    final row = Padding(
      // 右侧留白跟着有没有尾部控件走，否则路径文字会和卡片边缘贴太紧。
      padding: EdgeInsets.fromLTRB(
        16,
        8,
        onRemove != null ? 4 : (onTap != null ? 12 : 16),
        8,
      ),
      child: Row(
        children: [
          Icon(icon, size: 17, color: accentText),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.onScaffold(context),
                    fontSize: 13,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.mutedText(context),
                      fontSize: 11,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (onRemove != null)
            FxIconButton(
              tooltip: S.of(context).remove,
              icon: Icon(
                Icons.close,
                size: 16,
                color: AppColors.mutedText(context),
              ),
              onPressed: _busy ? null : onRemove,
            ),
          if (onTap != null)
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: AppColors.mutedText(context),
            ),
        ],
      ),
    );
    if (onTap == null) return row;
    // 用行自己的矩形做转场原点：路由那边是 expandablePage，拿不到源矩形就
    // 退化成上滑淡入，和设置页打开子页面的手感不一致。
    return Builder(
      builder: (rowContext) => RepaintBoundary(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () {
              unawaited(captureCardExpandOrigin(rowContext).catchError((_) {}));
              onTap();
            },
            child: row,
          ),
        ),
      ),
    );
  }

  /// 「文件管理」入口。
  ///
  /// 单独拎出来放在页面末尾，因为它的目的和上面几块不一样：上面是「让曲库
  /// 看见文件」，它是「把文件搬到曲库看不见的地方」。移动端应用私有目录在系统
  /// 文件管理器里摸不到，用户要拿歌出来只能靠这里。
  ///
  /// 浏览器里没有可写的文件系统，所以 Web 上整块不出现——摆一个点了就说
  /// 「不支持」的入口比没有更糟。
  Widget _buildFileManagerEntry(BuildContext context) {
    if (kIsWeb) return const SizedBox.shrink();
    final accent = AppColors.accentOf(context);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.cardGap),
      // 和其它设置页同一套转场：先记住这张卡片在屏幕上的矩形，路由据此
      // 做「卡片长成整页 / 收回卡片」的 morph。少了这一步，expandablePage
      // 拿不到源矩形，就退化成上滑淡入——这就是这一页打开/关闭和设置页
      // 手感不一致的原因。
      child: CardExpandSourceVisibility(
        sourceKey: _fileManagerAnchorKey,
        child: RepaintBoundary(
          key: _fileManagerAnchorKey,
          child: GlassSurface(
            style: AppGlassStyle.regular,
            solidBehind: true,
            borderRadius: BorderRadius.circular(18),
            border: Border.fromBorderSide(
              AppGlass.hairline(context, emphasized: false),
            ),
            padding: EdgeInsets.zero,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () {
                  final anchor = _fileManagerAnchorKey.currentContext;
                  if (anchor != null) {
                    unawaited(
                      captureCardExpandOrigin(anchor).catchError((_) {}),
                    );
                  }
                  unawaited(context.push('/local-file-manager'));
                },
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Icon(Icons.folder_copy_rounded, color: accent),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              S.of(context).fileManagerEntry,
                              style: TextStyle(
                                color: AppColors.onScaffold(context),
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              S.of(context).fileManagerEntrySubtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AppColors.mutedText(context),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: AppColors.mutedText(context),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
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
      final imported = await library.importAudioFiles(
        paths,
        onCopyProgress: (done, total) => _progress(
          s.copyingAudioFiles(done, total),
          done: done,
          total: total,
        ),
        onProgress: (done, total) =>
            _progress(s.readingMetadata(done, total), done: done, total: total),
      );
      final summary = s.importM3uResult(
        imported.length,
        paths.length - imported.length,
      );
      if (imported.isEmpty) {
        _finishUpdate(summary, AppNotificationType.warning);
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
      if (mounted) {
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
