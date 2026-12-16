import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/buildless_notifier.dart';
import '../domain/hot_update_service.dart';

final hotUpdateProvider = NotifierProvider<HotUpdateNotifier, HotUpdate>(
  () => HotUpdateNotifier(HotUpdateService.forPlatform()),
);

/// 由应用持有下载任务。关闭弹窗不会取消下载，重新打开可直接看进度。
class HotUpdateNotifier extends BuildlessNotifier<HotUpdate> {
  HotUpdateNotifier(this._service)
    : super(const HotUpdate(HotUpdatePhase.unavailable));

  final HotUpdateService _service;
  Future<void>? _check;
  Future<void>? _download;

  Future<void> check() {
    if (_download != null || value.needsRestart) return Future.value();
    return _check ??= _service
        .check()
        .timeout(
          const Duration(seconds: 15),
          onTimeout: () => const HotUpdate(HotUpdatePhase.checkFailed),
        )
        .then(_publishResult)
        .whenComplete(() => _check = null);
  }

  Future<void> download() {
    if (_download != null) return _download!;
    if (_check != null || !value.canDownload) return Future.value();
    publish(HotUpdate(HotUpdatePhase.downloading, current: value.current));
    return _download = _service
        .download()
        .then(_publishResult)
        .whenComplete(() => _download = null);
  }

  void _publishResult(HotUpdate result) {
    // 本次进程加载的补丁不会因检查或下载失败而改变。
    if (result.phase == HotUpdatePhase.checkFailed ||
        result.phase == HotUpdatePhase.downloadFailed) {
      publish(
        HotUpdate(result.phase, current: value.current ?? result.current),
      );
    } else {
      publish(result);
    }
  }
}
