import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/app_notification.dart';
import '../../../l10n/app_strings.dart';
import '../../custom_source/presentation/custom_source_provider.dart';
import '../../settings/presentation/imported_platform_provider.dart';
import '../../sync/presentation/cloud_sync_provider.dart';
import '../domain/hot_update_service.dart';
import '../domain/source_updates.dart';
import 'hot_update_provider.dart';
import 'update_sheet.dart';

class StartupUpdates extends ConsumerStatefulWidget {
  const StartupUpdates({
    super.key,
    required this.navigatorKey,
    required this.builder,
  });
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget Function(VoidCallback onReady) builder;

  @override
  ConsumerState<StartupUpdates> createState() => _StartupUpdatesState();
}

class _StartupUpdatesState extends ConsumerState<StartupUpdates>
    with WidgetsBindingObserver {
  bool _ready = false;
  bool _running = false;
  bool _backgrounded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _backgrounded = true;
    } else if (state == AppLifecycleState.resumed && _backgrounded) {
      _backgrounded = false;
      if (_ready) unawaited(_check());
    }
  }

  BuildContext? get _overlay => mounted && !_backgrounded
      ? widget.navigatorKey.currentState?.overlay?.context
      : null;

  Future<void> _check({bool app = false}) async {
    if (_running || _backgrounded || !mounted) return;
    _running = true;
    try {
      // 启动时等本轮云端恢复完成，避免用旧配置覆盖刚收到的链接。
      final shownCount = updateSheetShownCount;
      final checkVersion = app && !updateSheetShowing;
      final patchCheck = checkVersion
          ? ref.read(hotUpdateProvider.notifier).check()
          : null;
      final checkApp = checkVersion
          ? ref.read(updateServiceProvider).check().catchError((_) => null)
          : null;
      if (ref.read(cloudSyncProvider).phase == CloudSyncPhase.syncing) {
        await ref.read(cloudSyncProvider.notifier).sync();
      }
      if (!mounted) return;
      final checks = checkSourceUpdates(
        ref.read(customSourceServiceProvider),
        ref.read(importedPlatformStoreProvider),
        ref.read(platformApiImportSourceProvider),
      ).catchError((_) => <SourceUpdate>[]);
      final update = await checkApp;
      if (update == null) await patchCheck;
      final overlay = _overlay;
      // 手动检查如果抢先打开过，就不再追着弹一次。新正式版优先于旧版补丁。
      if (checkVersion &&
          overlay != null &&
          overlay.mounted &&
          shownCount == updateSheetShownCount &&
          (update != null || ref.read(hotUpdateProvider).actionable)) {
        await showUpdateSheet(overlay, update: update, checked: true);
      }
      final changes = await checks;
      final current = _overlay;
      if (current != null && current.mounted && changes.isNotEmpty) {
        await showSourceUpdates(current, changes);
      }
    } finally {
      _running = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(hotUpdateProvider, (previous, next) {
      if (previous?.phase != HotUpdatePhase.downloading || updateSheetShowing) {
        return;
      }
      final s = S.of(context);
      if (next.needsRestart) {
        showAppNotification(
          next.phase == HotUpdatePhase.rollback
              ? s.hotUpdateRollback
              : s.hotUpdateReady,
        );
      } else if (next.phase == HotUpdatePhase.downloadFailed) {
        showAppNotification(
          s.hotUpdateDownloadFailed,
          type: AppNotificationType.error,
        );
      }
    });
    return widget.builder(() {
      if (_ready) return;
      _ready = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _check(app: true));
    });
  }
}
