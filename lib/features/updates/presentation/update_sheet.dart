import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_version.dart';
import '../../../core/platform/app_clipboard.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/koyze_modal.dart';
import '../../../l10n/app_strings.dart';
import '../domain/hot_update_service.dart';
import '../domain/source_updates.dart';
import '../domain/update_service.dart';
import 'hot_update_dialog.dart';
import 'hot_update_provider.dart';
import 'release_notes.dart';

final updateServiceProvider = Provider<UpdateService>((ref) => UpdateService());

Future<void> openProject(BuildContext context, {String? tag}) async {
  final url = tag == null
      ? projectUrl
      : '$projectUrl/releases/tag/${Uri.encodeComponent(tag)}';
  try {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final command = Platform.isWindows
          ? 'explorer.exe'
          : Platform.isMacOS
          ? 'open'
          : 'xdg-open';
      await Process.start(command, [url], mode: ProcessStartMode.detached);
      return;
    }
    final channel = MethodChannel(
      Platform.isAndroid
          ? 'koyze/android_file_access'
          : 'koyze/local_file_system',
    );
    if (await channel.invokeMethod<bool>('openProject', {'url': url}) == true) {
      return;
    }
  } catch (_) {
    // 没有可用浏览器时提供可复制的项目地址。
  }
  if (!context.mounted) return;
  await setClipboardText(url);
  if (context.mounted) showAppNotification(S.of(context).platformApiCopied);
}

bool _showing = false;
bool get updateSheetShowing => _showing;
int _shownCount = 0;
int get updateSheetShownCount => _shownCount;

Future<void> showUpdateSheet(
  BuildContext context, {
  AppUpdate? update,
  bool checked = false,
}) async {
  if (_showing) return;
  _showing = true;
  _shownCount++;
  try {
    await showKoyzeDialog<void>(
      context: context,
      builder: (_) => UpdateSheet(update: update, checked: checked),
    );
  } finally {
    _showing = false;
  }
}

class UpdateSheet extends ConsumerStatefulWidget {
  const UpdateSheet({super.key, this.update, this.checked = false});
  final AppUpdate? update;
  final bool checked;

  @override
  ConsumerState<UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends ConsumerState<UpdateSheet> {
  AppUpdate? _update;
  bool _checking = false;
  bool _ignoring = false;
  bool _failed = false;
  String? _path;
  double? _progress;
  final _cancel = CancelToken();

  @override
  void initState() {
    super.initState();
    _update = widget.update;
    final patch = ref.read(hotUpdateProvider);
    if (_update == null &&
        !widget.checked &&
        patch.phase != HotUpdatePhase.downloading) {
      _check();
    }
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _failed = false;
      _update = null;
    });
    final patch = ref.read(hotUpdateProvider.notifier).check();
    try {
      final release = ref
          .read(updateServiceProvider)
          .check(includeCurrent: true);
      // 已下载的补丁可以离线生效，避免 GitHub 超时一直挡着重启操作。
      _update = await (ref.read(hotUpdateProvider).needsRestart
          ? release.timeout(const Duration(seconds: 3))
          : release);
    } catch (_) {
      _failed = true;
    } finally {
      if (_update == null || _update!.isCurrent) await patch;
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _ignoreVersion(AppUpdate update) async {
    if (_ignoring || _progress != null) return;
    setState(() => _ignoring = true);
    try {
      await ref.read(updateServiceProvider).ignoreVersion(update);
    } catch (_) {
      if (!mounted) return;
      setState(() => _ignoring = false);
      showAppNotification(
        S.of(context).saveFailed,
        type: AppNotificationType.error,
      );
      return;
    }
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

  Future<void> _install() async {
    final service = ref.read(updateServiceProvider);
    setState(() {
      _progress = 0;
      _failed = false;
    });
    try {
      _path ??= await service.download(
        _update!,
        cancelToken: _cancel,
        onProgress: (received, total) {
          if (mounted && total > 0) {
            setState(() => _progress = (received / total).clamp(0, 1));
          }
        },
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final opened = await service.install(_path!);
      if (!mounted) return;
      if (opened) {
        Navigator.pop(context);
      } else {
        _failed = true;
      }
    } catch (_) {
      _failed = true;
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final update = _update;
    final patch = ref.watch(hotUpdateProvider);
    final hasNewRelease = update != null && !update.isCurrent;
    if (!_checking && !hasNewRelease && patch.actionable) {
      return HotUpdateDialog(patch: patch, release: update);
    }
    final patchFailed =
        !hasNewRelease && patch.phase == HotUpdatePhase.checkFailed;
    final latest = patch.phase == HotUpdatePhase.current
        ? s.hotUpdateNoPatch
        : s.updateLatest;
    final progress = _progress;
    final bytes = update?.delta?.size ?? update?.sizeBytes ?? 0;
    const secondaryPadding = EdgeInsets.symmetric(horizontal: 9, vertical: 9);
    const secondaryMinSize = Size(48, 38);
    return KoyzeDialog(
      scrollable: true,
      maxWidth: 500,
      title: Text(
        _checking || update == null || patchFailed
            ? s.checkUpdates
            : update.isCurrent
            ? latest
            : s.updateAvailable(update.tag),
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            [
              s.checkUpdatesSubtitle(kAppVersion),
              if (patch.current case final current?) s.hotUpdatePatch(current),
            ].join(' · '),
          ),
          const SizedBox(height: 14),
          if (patchFailed && !_checking) Text(s.hotUpdateCheckFailed),
          if (_checking)
            const CupertinoLinearProgress()
          else if (update == null) ...[
            if (_failed)
              Text(s.updateCheckFailed)
            else if (!patchFailed)
              Text(latest),
          ] else ...[
            Text(
              s.updateNotes,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            if (update.notes.trim().isNotEmpty)
              ReleaseNotes(update.notes)
            else ...[
              Text(s.updateNotesUnavailable),
              if (update.hasAsset)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: CupertinoButton(
                    padding: secondaryPadding,
                    minimumSize: secondaryMinSize,
                    onPressed: () => openProject(context, tag: update.tag),
                    child: Text(s.openRelease),
                  ),
                ),
            ],
            if (update.hasAsset) ...[
              const SizedBox(height: 14),
              Text(
                '${update.delta != null ? '${s.deltaUpdate} · ' : ''}${(bytes / 1048576).toStringAsFixed(1)} MB',
              ),
            ],
            if (progress != null) ...[
              const SizedBox(height: 8),
              CupertinoLinearProgress(value: progress == 0 ? null : progress),
              Text(s.updateDownloading((progress * 100).round())),
            ],
            if (_failed)
              Text(_path == null ? s.updateDownloadFailed : s.installRetry),
          ],
        ],
      ),
      actions: [
        CupertinoButton(
          padding: secondaryPadding,
          minimumSize: secondaryMinSize,
          onPressed: _ignoring ? null : () => Navigator.pop(context),
          child: Text(progress == null ? s.close : s.cancel),
        ),
        if (update != null && !update.isCurrent && progress == null)
          CupertinoButton(
            padding: secondaryPadding,
            minimumSize: secondaryMinSize,
            onPressed: _ignoring ? null : () => _ignoreVersion(update),
            child: Text(s.updateIgnoreVersion),
          ),
        if (!_checking && ((update == null && _failed) || patchFailed))
          CupertinoButton(
            padding: secondaryPadding,
            minimumSize: secondaryMinSize,
            onPressed: _check,
            child: Text(s.retry),
          ),
        if (update != null && progress == null)
          CupertinoButton.filled(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            onPressed: _ignoring
                ? null
                : update.hasAsset
                ? _install
                : () => openProject(context, tag: update.tag),
            child: Text(
              !update.hasAsset
                  ? s.openRelease
                  : _failed
                  ? s.retry
                  : s.updateDownloadInstall,
            ),
          ),
      ],
    );
  }
}

Future<void> showSourceUpdates(
  BuildContext context,
  List<SourceUpdate> updates,
) async {
  final selected = updates.toSet();
  final confirmed = await showKoyzeDialog<bool>(
    context: context,
    builder: (context) {
      final s = S.of(context);
      return StatefulBuilder(
        builder: (context, change) => KoyzeDialog(
          title: Text(s.sourceUpdates),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in updates)
                CupertinoListTile(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  title: Text(
                    '${item.fields.isEmpty ? s.customSources : s.platform} · ${item.name}',
                  ),
                  subtitle: Text(
                    [
                      if (item.needsDownload)
                        s.sourcePendingDownload
                      else if (item.fields.isNotEmpty)
                        '${s.configChanged} · ${item.fields.join(', ')}'
                      else
                        s.scriptChanged,
                      if (item.notes.isNotEmpty) item.notes,
                    ].join('\n'),
                  ),
                  trailing: CupertinoCheckbox(
                    value: selected.contains(item),
                    onChanged: (value) => change(() {
                      if (value == true) {
                        selected.add(item);
                      } else {
                        selected.remove(item);
                      }
                    }),
                  ),
                  onTap: () => change(() {
                    if (selected.contains(item)) {
                      selected.remove(item);
                    } else {
                      selected.add(item);
                    }
                  }),
                ),
            ],
          ),
          actions: [
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              onPressed: () => Navigator.pop(context),
              child: Text(s.cancel),
            ),
            CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(context, true),
              child: Text(s.update),
            ),
          ],
        ),
      );
    },
  );
  if (confirmed != true || !context.mounted) return;
  final s = S.of(context);
  for (final item in selected) {
    try {
      await item.apply();
      showAppNotification(s.sourceUpdateOk(item.name));
    } catch (_) {
      showAppNotification(
        '${item.name} · ${s.sourceUpdateFailed}',
        type: AppNotificationType.error,
      );
    }
  }
}
