import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_version.dart';
import '../../../core/platform/app_clipboard.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/koyze_modal.dart';
import '../../../l10n/app_strings.dart';
import '../domain/source_updates.dart';
import '../domain/update_service.dart';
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
Future<void> showUpdateSheet(BuildContext context, {AppUpdate? update}) async {
  if (_showing) return;
  _showing = true;
  try {
    await showKoyzeDialog<void>(
      context: context,
      builder: (_) => UpdateSheet(update: update),
    );
  } finally {
    _showing = false;
  }
}

class UpdateSheet extends ConsumerStatefulWidget {
  const UpdateSheet({super.key, this.update});
  final AppUpdate? update;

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
    if (_update == null) _check();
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
    });
    try {
      _update = await ref
          .read(updateServiceProvider)
          .check(includeCurrent: true);
    } catch (_) {
      _failed = true;
    } finally {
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
    final progress = _progress;
    final bytes = update?.delta?.size ?? update?.sizeBytes ?? 0;
    final secondaryStyle = TextButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
      minimumSize: const Size(48, 38),
    );
    return KoyzeDialog(
      scrollable: true,
      maxWidth: 500,
      title: Text(
        update == null
            ? s.checkUpdates
            : update.isCurrent
            ? s.updateLatest
            : s.updateAvailable(update.tag),
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(s.checkUpdatesSubtitle(kAppVersion)),
          const SizedBox(height: 14),
          if (_checking)
            const LinearProgressIndicator()
          else if (update == null)
            Text(_failed ? s.updateCheckFailed : s.updateLatest)
          else ...[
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
                  child: TextButton(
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
              LinearProgressIndicator(value: progress == 0 ? null : progress),
              Text(s.updateDownloading((progress * 100).round())),
            ],
            if (_failed)
              Text(_path == null ? s.updateDownloadFailed : s.installRetry),
          ],
        ],
      ),
      actions: [
        TextButton(
          style: secondaryStyle,
          onPressed: _ignoring ? null : () => Navigator.pop(context),
          child: Text(progress == null ? s.close : s.cancel),
        ),
        if (update != null && !update.isCurrent && progress == null)
          TextButton(
            style: secondaryStyle,
            onPressed: _ignoring ? null : () => _ignoreVersion(update),
            child: Text(s.updateIgnoreVersion),
          ),
        if (update == null && _failed)
          TextButton(onPressed: _check, child: Text(s.retry)),
        if (update != null && progress == null)
          FilledButton(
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
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: selected.contains(item),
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
                  onChanged: (value) => change(() {
                    if (value == true) {
                      selected.add(item);
                    } else {
                      selected.remove(item);
                    }
                  }),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(s.cancel),
            ),
            FilledButton(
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
