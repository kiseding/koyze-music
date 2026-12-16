import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_version.dart';
import '../../../core/widgets/koyze_modal.dart';
import '../../../l10n/app_strings.dart';
import '../../download/presentation/download_provider.dart';
import '../../player/presentation/player_provider.dart';
import '../../sync/presentation/cloud_sync_provider.dart';
import '../domain/hot_update_service.dart';
import '../domain/update_service.dart';
import 'hot_update_provider.dart';
import 'release_notes.dart';

enum PatchRestart { started, busy, failed }

final patchHostProvider = Provider<PatchHost>((ref) => PatchHost.current);

final patchRestartProvider = Provider<Future<PatchRestart> Function()>((ref) {
  bool busy() =>
      (ref.exists(downloadServiceProvider) &&
          ref.read(downloadServiceProvider).activeTaskIds.isNotEmpty) ||
      (ref.exists(cloudSyncProvider) &&
          ref.read(cloudSyncProvider.notifier).isSyncing);

  return () async {
    final channelName = ref.read(patchHostProvider).restartChannel;
    if (channelName == null || !ref.read(hotUpdateProvider).needsRestart) {
      return PatchRestart.failed;
    }
    if (busy()) return PatchRestart.busy;
    // 不释放整个 ProviderContainer，系统拒绝重启时仍可继续使用应用。
    if (ref.exists(playerServiceProvider)) {
      await ref
          .read(playerServiceProvider)
          .stop()
          .timeout(const Duration(seconds: 10));
    }
    await Future.wait([
      if (ref.exists(playbackSessionStoreProvider))
        ref.read(playbackSessionStoreProvider).persistenceIdle,
      if (ref.exists(downloadServiceProvider))
        ref.read(downloadServiceProvider).persistenceIdle,
    ]).timeout(const Duration(seconds: 10));
    if (busy()) return PatchRestart.busy;
    final started = await MethodChannel(channelName)
        .invokeMethod<bool>('restartForPatch')
        .timeout(const Duration(seconds: 15));
    return started == true ? PatchRestart.started : PatchRestart.failed;
  };
});

class HotUpdateDialog extends ConsumerStatefulWidget {
  const HotUpdateDialog({super.key, required this.patch, this.release});

  final HotUpdate patch;
  final AppUpdate? release;

  @override
  ConsumerState<HotUpdateDialog> createState() => _HotUpdateDialogState();
}

class _HotUpdateDialogState extends ConsumerState<HotUpdateDialog> {
  bool _restarting = false;
  PatchRestart? _result;

  Future<void> _restart() async {
    if (_restarting) return;
    setState(() {
      _restarting = true;
      _result = null;
    });
    try {
      _result = await ref.read(patchRestartProvider)();
    } catch (_) {
      _result = PatchRestart.failed;
    }
    if (mounted) setState(() => _restarting = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final patch = widget.patch;
    final release = widget.release;
    final downloading = patch.phase == HotUpdatePhase.downloading;
    final manualRestart =
        patch.needsRestart &&
        ref.watch(patchHostProvider).restartChannel == null;
    final failed = patch.phase == HotUpdatePhase.downloadFailed;
    final title = switch (patch.phase) {
      HotUpdatePhase.ready => s.hotUpdateReady,
      HotUpdatePhase.rollback => s.hotUpdateRollback,
      _ => s.hotUpdateTitle,
    };
    return PopScope(
      canPop: !_restarting,
      child: KoyzeDialog(
        scrollable: true,
        maxWidth: 500,
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              [
                s.checkUpdatesSubtitle(kAppVersion),
                if (patch.current case final current?)
                  s.hotUpdatePatch(current),
              ].join(' · '),
            ),
            const SizedBox(height: 14),
            if (patch.needsRestart) ...[
              if (patch.next case final next?)
                Text(
                  s.hotUpdatePatch(next),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              Text(
                manualRestart
                    ? s.hotUpdateIosRestartHint
                    : s.hotUpdateRestartHint,
              ),
              if (_result == PatchRestart.failed)
                Text(s.hotUpdateRestartFailed),
              if (_result == PatchRestart.busy) Text(s.hotUpdateRestartBusy),
            ] else if (downloading) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 10),
              Text(s.hotUpdateDownloading),
            ] else
              Text(failed ? s.hotUpdateDownloadFailed : s.hotUpdateAvailable),
            if (release != null &&
                release.isCurrent &&
                release.notes.trim().isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(s.hotUpdateReleaseNotes(release.tag)),
                children: [ReleaseNotes(release.notes)],
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _restarting ? null : () => Navigator.pop(context),
            child: Text(
              downloading || manualRestart ? s.close : s.hotUpdateLater,
            ),
          ),
          if (patch.canDownload)
            FilledButton(
              onPressed: () => ref.read(hotUpdateProvider.notifier).download(),
              child: Text(failed ? s.retry : s.hotUpdateDownload),
            ),
          if (patch.needsRestart && !manualRestart)
            FilledButton(
              onPressed: _restarting ? null : _restart,
              child: Text(s.hotUpdateRestart),
            ),
        ],
      ),
    );
  }
}
