import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logging/app_log.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../l10n/app_strings.dart';
import '../../local_music/domain/local_file_system.dart';
import '../../local_music/presentation/local_file_manager_provider.dart';
import '../../local_music/presentation/local_music_settings_row.dart';
import '../domain/download_task.dart';
import 'download_provider.dart';

/// 「导出已下载的歌」：把私有目录里已经下好的歌，往系统公共「下载」放一份副本。
///
/// 只有移动端需要这一步。桌面端本来就直接写在公共下载目录里，
/// [LocalFileSystem.supportsPublicDownloadsExport] 为 false 时隐藏这一行。
class ExportDownloadsCard extends ConsumerStatefulWidget {
  const ExportDownloadsCard({super.key});

  @override
  ConsumerState<ExportDownloadsCard> createState() =>
      _ExportDownloadsCardState();
}

class _ExportDownloadsCardState extends ConsumerState<ExportDownloadsCard> {
  bool _exporting = false;
  String? _error;

  LocalFileSystem get _fs => ref.read(localFileSystemProvider);

  /// 已下载完成、且有落盘路径的任务。
  List<DownloadTask> get _exportable => ref
      .read(downloadTasksProvider)
      .where(
        (task) =>
            task.status == DownloadStatus.completed &&
            (task.savePath?.isNotEmpty ?? false),
      )
      .toList(growable: false);

  Future<void> _export() async {
    if (_exporting) return;
    final s = S.of(context);
    final tasks = _exportable;
    if (tasks.isEmpty) return;
    setState(() {
      _exporting = true;
      _error = null;
    });
    var done = 0;
    var failed = 0;
    var cancelled = false;
    for (final task in tasks) {
      if (!mounted) return;
      try {
        final landed = await _fs.exportToPublicDownloads(task.savePath!);
        // null = 用户在系统对话框里点了取消。这时候继续问下一首只会更烦，
        // 直接停下来，已经导出去的照常算数。
        if (landed == null) {
          cancelled = true;
          break;
        }
        done++;
      } catch (error) {
        failed++;
        AppLog.instance.record(
          'download.export',
          'export ${task.name} failed: $error',
          level: AppLogLevel.warning,
        );
      }
    }
    if (!mounted) return;
    setState(() => _exporting = false);
    if (cancelled && done == 0) {
      setState(() => _error = s.downloadLocationCancelled);
      return;
    }
    if (failed > 0) {
      setState(() => _error = s.downloadLocationPartial(done, failed));
      return;
    }
    showAppNotification(
      s.downloadLocationExported(done),
      type: AppNotificationType.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    // watch 而不是 read：下载完成后数量要跟着变，否则用户下完新歌回到这页
    // 还看到「10 首可导出」。
    final count = ref
        .watch(downloadTasksProvider)
        .where(
          (task) =>
              task.status == DownloadStatus.completed &&
              (task.savePath?.isNotEmpty ?? false),
        )
        .length;
    final enabled = count > 0 && !_exporting;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CupertinoTooltip(
          message: exportDownloadsExplanation(s),
          child: LocalFileActionRow(
            icon: CupertinoIcons.square_arrow_down,
            title: s.downloadLocationExport,
            subtitle: _exporting
                ? s.downloadLocationExporting
                : count == 0
                ? s.downloadLocationEmpty
                : s.downloadLocationExportCount(count),
            label: s.export,
            onPressed: enabled ? _export : null,
          ),
        ),
        if (_exporting) const CupertinoLinearProgress(),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(_error!, style: AppText.caption(AppColors.error)),
          ),
      ],
    );
  }
}

/// 移动端为什么要先落私有目录，以及导出到底往哪放。
///
/// 各平台的墙不一样，说对了才有用：Android 是分区存储、iOS 是应用沙盒、
/// 其余平台给一句通用说明。
String exportDownloadsExplanation(S s) {
  if (Platform.isAndroid) return s.downloadLocationBodyAndroid;
  if (Platform.isIOS) return s.downloadLocationBodyIos;
  return s.downloadLocationBody;
}
