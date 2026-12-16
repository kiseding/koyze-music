import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

enum PatchHost {
  android('koyze/android_file_access'),
  desktop('koyze/window'),
  ios(null),
  unsupported(null);

  const PatchHost(this.restartChannel);

  // iOS 由用户从多任务界面退出。鸿蒙使用独立的 Flutter 引擎。
  final String? restartChannel;

  static PatchHost fromOS(String os) => switch (os) {
    'android' => android,
    'ios' => ios,
    'windows' || 'macos' || 'linux' => desktop,
    _ => unsupported,
  };

  static PatchHost get current =>
      kIsWeb ? unsupported : fromOS(Platform.operatingSystem);
}

enum HotUpdatePhase {
  unavailable,
  current,
  available,
  downloading,
  ready,
  rollback,
  checkFailed,
  downloadFailed,
}

class HotUpdate {
  const HotUpdate(this.phase, {this.current, this.next});

  final HotUpdatePhase phase;
  final int? current;
  final int? next;

  bool get needsRestart =>
      phase == HotUpdatePhase.ready || phase == HotUpdatePhase.rollback;

  bool get canDownload =>
      phase == HotUpdatePhase.available ||
      phase == HotUpdatePhase.downloadFailed;

  bool get actionable =>
      needsRestart || canDownload || phase == HotUpdatePhase.downloading;
}

/// 普通 Flutter 引擎不提供补丁接口，仅在支持的平台上探测正式包。
class HotUpdateService {
  HotUpdateService(this._updater);

  factory HotUpdateService.forPlatform() {
    if (!kReleaseMode || PatchHost.current == PatchHost.unsupported) {
      return HotUpdateService(null);
    }
    return HotUpdateService(ShorebirdUpdater());
  }

  final ShorebirdUpdater? _updater;
  static const _unavailable = HotUpdate(HotUpdatePhase.unavailable);

  // 检查也可能撤回当前补丁。始终读取引擎下次将加载的版本，包括退回基础包。
  Future<HotUpdate> _read(
    ShorebirdUpdater updater,
    HotUpdatePhase fallback,
  ) async {
    final (current, next) = await (
      updater.readCurrentPatch(),
      updater.readNextPatch(),
    ).wait;
    final running = current?.number;
    final pending = next?.number;
    final phase = running == pending
        ? fallback
        : (pending ?? 0) < (running ?? 0)
        ? HotUpdatePhase.rollback
        : HotUpdatePhase.ready;
    return HotUpdate(phase, current: running, next: pending);
  }

  Future<HotUpdate> check() async {
    final updater = _updater;
    if (updater == null || !updater.isAvailable) return _unavailable;
    try {
      final status = await updater.checkForUpdate();
      if (status == UpdateStatus.unavailable) return _unavailable;
      return await _read(updater, switch (status) {
        UpdateStatus.outdated => HotUpdatePhase.available,
        UpdateStatus.upToDate => HotUpdatePhase.current,
        _ => HotUpdatePhase.checkFailed,
      });
    } catch (_) {
      return const HotUpdate(HotUpdatePhase.checkFailed);
    }
  }

  Future<HotUpdate> download() async {
    final updater = _updater;
    if (updater == null || !updater.isAvailable) return _unavailable;
    try {
      // update() 在没有补丁或另一个下载已开始时也会正常返回。
      // 只在下次加载的补丁确实不同于运行中版本时允许重启。
      await updater.update();
      return await _read(updater, HotUpdatePhase.downloadFailed);
    } catch (_) {
      return const HotUpdate(HotUpdatePhase.downloadFailed);
    }
  }
}
