import 'package:koyze/core/widgets/cupertino_kit.dart';
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/app_version.dart';
import 'package:koyze/core/widgets/app_notification.dart';
import 'package:koyze/features/download/domain/download_service.dart';
import 'package:koyze/features/download/presentation/download_provider.dart';
import 'package:koyze/features/player/domain/player_service.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/sync/presentation/cloud_sync_provider.dart';
import 'package:koyze/features/updates/domain/hot_update_service.dart';
import 'package:koyze/features/updates/domain/update_service.dart';
import 'package:koyze/features/updates/presentation/hot_update_dialog.dart';
import 'package:koyze/features/updates/presentation/hot_update_provider.dart';
import 'package:koyze/features/updates/presentation/startup_updates.dart';
import 'package:koyze/features/updates/presentation/update_sheet.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

class _Updater implements ShorebirdUpdater {
  @override
  bool isAvailable = true;
  UpdateStatus status = UpdateStatus.outdated;
  int? running;
  int? pending;
  int checks = 0;
  int downloads = 0;
  Completer<UpdateStatus>? checking;
  Completer<void>? downloading;
  bool failRead = false;

  @override
  Future<UpdateStatus> checkForUpdate({UpdateTrack? track}) async {
    checks++;
    return checking?.future ?? status;
  }

  @override
  Future<void> update({UpdateTrack? track}) async {
    downloads++;
    await downloading?.future;
  }

  @override
  Future<Patch?> readCurrentPatch() async =>
      running == null ? null : Patch(number: running!);

  @override
  Future<Patch?> readNextPatch() async {
    if (failRead) throw const ReadPatchException(message: 'unreadable');
    return pending == null ? null : Patch(number: pending!);
  }
}

class _Releases extends Fake implements UpdateService {
  int checks = 0;
  AppUpdate? release;
  bool offline = false;

  @override
  Future<AppUpdate?> check({bool includeCurrent = false}) async {
    checks++;
    if (offline) throw StateError('offline');
    if (!includeCurrent && release?.isCurrent == true) return null;
    return release;
  }
}

class _Downloads extends Fake implements DownloadService {
  @override
  final activeTaskIds = <String>{};
  final saved = Completer<void>();

  @override
  Future<void> get persistenceIdle => saved.future;
}

class _Player extends Fake implements PlayerService {
  int stops = 0;

  @override
  Future<void> stop() async {
    stops++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Updater updater;
  late _Releases releases;
  late HotUpdateService service;
  late HotUpdateNotifier notifier;

  setUp(() {
    updater = _Updater();
    releases = _Releases();
    service = HotUpdateService(updater);
    notifier = HotUpdateNotifier(service);
  });

  test('普通 Flutter 引擎不检查和下载补丁', () async {
    updater.isAvailable = false;
    for (final backend in [HotUpdateService.forPlatform(), service]) {
      expect((await backend.check()).phase, HotUpdatePhase.unavailable);
      expect((await backend.download()).phase, HotUpdatePhase.unavailable);
    }
    expect(updater.checks, 0);
    expect(updater.downloads, 0);
  });

  test('只有支持的原生平台启用补丁，iOS 由用户手动重启', () {
    expect(PatchHost.fromOS('android'), PatchHost.android);
    expect(PatchHost.fromOS('ios'), PatchHost.ios);
    expect(PatchHost.ios.restartChannel, isNull);
    for (final os in ['windows', 'macos', 'linux']) {
      expect(PatchHost.fromOS(os), PatchHost.desktop, reason: os);
    }
    for (final os in ['ohos', 'web', 'fuchsia']) {
      expect(PatchHost.fromOS(os), PatchHost.unsupported, reason: os);
    }
  });

  test('撤回可以退回更早的补丁或原始安装包，重复检查不覆盖待重启状态', () async {
    updater
      ..status = UpdateStatus.restartRequired
      ..running = 6
      ..pending = 4;
    final rollback = await service.check();
    expect(rollback.phase, HotUpdatePhase.rollback);
    expect(rollback.next, 4);
    updater.pending = null;
    await notifier.check();
    expect(notifier.value.phase, HotUpdatePhase.rollback);
    expect(notifier.value.next, isNull);
    await notifier.check();
    await notifier.download();
    expect(updater.checks, 2);
    expect(updater.downloads, 0);
  });

  test('下载返回成功但编号未变，或无法读取补丁时，不能提示重启', () async {
    updater
      ..running = 2
      ..pending = 2;
    await notifier.check();
    await notifier.download();
    expect(notifier.value.phase, HotUpdatePhase.downloadFailed);
    expect(notifier.value.current, 2);
    updater.failRead = true;
    await notifier.download();
    expect(notifier.value.needsRestart, isFalse);
    await notifier.check();
    expect(notifier.value.phase, HotUpdatePhase.checkFailed);
    expect(notifier.value.current, 2);
    updater
      ..failRead = false
      ..status = UpdateStatus.upToDate;
    await notifier.check();
    expect(notifier.value.phase, HotUpdatePhase.current);
  });

  testWidgets('并发检查复用请求，超时后迟到的响应不会覆盖重试结果', (tester) async {
    final delayed = Completer<UpdateStatus>();
    updater.checking = delayed;
    final check = notifier.check();
    final concurrent = notifier.check();
    await tester.pump(const Duration(seconds: 16));
    await Future.wait([check, concurrent]);
    expect(updater.checks, 1);
    expect(notifier.value.phase, HotUpdatePhase.checkFailed);
    updater.checking = null;
    await notifier.check();
    delayed.complete(UpdateStatus.upToDate);
    await tester.pump();
    expect(notifier.value.phase, HotUpdatePhase.available);
  });

  Future<BuildContext> mount(
    WidgetTester tester, {
    bool startup = false,
    List<Override> overrides = const [],
  }) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          hotUpdateProvider.overrideWith(() => notifier),
          updateServiceProvider.overrideWithValue(releases),
          ...overrides,
        ],
        child: CupertinoApp(
          navigatorKey: navigator,
          builder: (context, child) => AppNotificationHost(
            child: StartupUpdates(
              navigatorKey: navigator,
              builder: (ready) {
                if (startup) ready();
                return child!;
              },
            ),
          ),
          home: const CupertinoPageScaffold(child: Text('home')),
        ),
      ),
    );
    return tester.element(find.text('home'));
  }

  testWidgets('启动时只提示一次，用户手动打开又关闭后不再追着弹', (tester) async {
    SharedPreferences.setMockInitialValues({});
    updater.checking = Completer<UpdateStatus>();
    final context = await mount(tester, startup: true);
    final s = S.of(context);
    final before = updateSheetShownCount;
    final manual = showUpdateSheet(context);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text(s.close));
    await tester.pumpAndSettle();
    await manual;
    updater.checking!.complete(UpdateStatus.outdated);
    await tester.pumpAndSettle();
    expect(releases.checks, 2);
    expect(updater.checks, 1);
    expect(updateSheetShownCount, before + 1);
    expect(find.byType(UpdateSheet), findsNothing);
  });

  testWidgets('启动发现补丁后直接显示下载入口，不重复检查或自动下载', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final context = await mount(tester, startup: true);
    final s = S.of(context);
    await tester.pumpAndSettle();
    expect(find.text(s.hotUpdateDownload), findsOneWidget);
    expect(releases.checks, 1);
    expect(updater.checks, 1);
    expect(updater.downloads, 0);
    await tester.tap(find.text(s.hotUpdateLater));
    await tester.pumpAndSettle();
  });

  testWidgets('正式版优先，不等待没有响应的补丁服务', (tester) async {
    updater.checking = Completer<UpdateStatus>();
    releases.release = const AppUpdate(
      version: '9.0.0',
      tag: 'v9.0.0',
      notes: 'New release',
      downloadUrl: 'https://example.org/koyze.apk',
      sizeBytes: 32,
      publishedAt: null,
    );
    final context = await mount(tester);
    final s = S.of(context);
    final dialog = showUpdateSheet(context);
    await tester.pumpAndSettle();
    expect(find.text(s.updateDownloadInstall), findsOneWidget);
    updater.checking!.complete(UpdateStatus.outdated);
    await tester.pumpAndSettle();
    expect(find.text(s.hotUpdateDownload), findsNothing);
    expect(find.text(s.updateAvailable('v9.0.0')), findsOneWidget);
    await tester.tap(find.text(s.close));
    await tester.pumpAndSettle();
    await dialog;
  });

  testWidgets('关闭后下载继续，重开显示同一任务，后台完成通知并允许稍后重启', (tester) async {
    updater.downloading = Completer<void>();
    releases.release = const AppUpdate(
      version: kAppVersion,
      tag: kAppVersionLabel,
      notes: '### Release notes',
      downloadUrl: null,
      sizeBytes: 0,
      publishedAt: null,
      isCurrent: true,
    );
    final context = await mount(tester);
    final s = S.of(context);
    final dialog = showUpdateSheet(context);
    await tester.pumpAndSettle();
    expect(updater.downloads, 0);
    await tester.tap(find.text(s.hotUpdateReleaseNotes(kAppVersionLabel)));
    await tester.pumpAndSettle();
    expect(find.text('Release notes'), findsOneWidget);
    await tester.tap(find.text(s.hotUpdateDownload));
    await tester.pump();
    expect(find.text(s.hotUpdateDownloading), findsOneWidget);
    expect(
      tester
          .widget<CupertinoLinearProgress>(find.byType(CupertinoLinearProgress))
          .value,
      isNull,
    );
    unawaited(notifier.download());
    await tester.tap(find.text(s.close));
    await tester.pumpAndSettle();
    await dialog;
    if (!context.mounted) fail('Missing page');
    final progress = showUpdateSheet(context);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(s.hotUpdateDownloading), findsOneWidget);
    expect(updater.downloads, 1);
    expect(updater.checks, 1);
    await tester.tap(find.text(s.close));
    await tester.pumpAndSettle();
    await progress;
    updater.pending = 3;
    updater.downloading!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(s.hotUpdateReady), findsOneWidget);
    expect(find.byType(UpdateSheet), findsNothing);
    if (!context.mounted) fail('Missing page');
    final ready = showUpdateSheet(context);
    await tester.pumpAndSettle();
    expect(find.text(s.hotUpdatePatch(3)), findsOneWidget);
    expect(find.text(s.hotUpdateRestart), findsOneWidget);
    expect(find.text(s.updateDownloadInstall), findsNothing);
    await tester.tap(find.text(s.hotUpdateLater));
    await tester.pumpAndSettle();
    await ready;
    expect(notifier.value.needsRestart, isTrue);
  });

  testWidgets('GitHub 不可用仍可下载，校验失败可重试，重启失败可退出', (tester) async {
    releases.offline = true;
    updater.downloading = Completer<void>();
    final context = await mount(
      tester,
      overrides: [
        patchRestartProvider.overrideWithValue(
          () async => throw PlatformException(code: 'rejected'),
        ),
      ],
    );
    final s = S.of(context);
    final dialog = showUpdateSheet(context);
    await tester.pumpAndSettle();
    await tester.tap(find.text(s.hotUpdateDownload));
    updater.downloading!.completeError(
      const UpdateException(
        message: 'failed',
        reason: UpdateFailureReason.installFailed,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(s.hotUpdateDownloadFailed), findsOneWidget);
    expect(find.text(s.hotUpdateRestart), findsNothing);
    updater
      ..pending = 1
      ..downloading = null;
    await tester.tap(find.text(s.retry));
    await tester.pumpAndSettle();
    expect(updater.downloads, 2);
    await tester.tap(find.text(s.hotUpdateRestart));
    await tester.pumpAndSettle();
    expect(find.text(s.hotUpdateRestartFailed), findsOneWidget);
    await tester.tap(find.text(s.hotUpdateLater));
    await tester.pumpAndSettle();
    await dialog;
  });

  testWidgets('iOS 侧载包下载后提示从 App 切换器退出，无自动重启入口', (tester) async {
    final context = await mount(
      tester,
      overrides: [patchHostProvider.overrideWithValue(PatchHost.ios)],
    );
    final scope = ProviderScope.containerOf(context, listen: false);
    final s = S.of(context);
    final dialog = showUpdateSheet(context);
    await tester.pumpAndSettle();
    updater.pending = 7;
    await tester.tap(find.text(s.hotUpdateDownload));
    await tester.pumpAndSettle();
    expect(find.text(s.hotUpdatePatch(7)), findsOneWidget);
    expect(find.text(s.hotUpdateIosRestartHint), findsOneWidget);
    expect(find.text(s.hotUpdateRestart), findsNothing);
    expect(await scope.read(patchRestartProvider)(), PatchRestart.failed);
    await tester.tap(find.text(s.close));
    await tester.pumpAndSettle();
    await dialog;
    expect(notifier.value.needsRestart, isTrue);
  });

  testWidgets('桌面端等待云同步结束，再通过窗口通道重启', (tester) async {
    SharedPreferences.setMockInitialValues({});
    updater
      ..status = UpdateStatus.restartRequired
      ..pending = 4;
    final player = _Player();
    final calls = <String>[];
    const channel = MethodChannel('koyze/window');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final context = await mount(
      tester,
      overrides: [
        patchHostProvider.overrideWithValue(PatchHost.desktop),
        playerServiceProvider.overrideWithValue(player),
      ],
    );
    final scope = ProviderScope.containerOf(context, listen: false);
    scope.read(playerServiceProvider);
    await scope.read(hotUpdateProvider.notifier).check();
    final sync = scope.read(cloudSyncProvider.notifier);
    final restart = scope.read(patchRestartProvider);
    final syncing = sync.fullResync();
    expect(await restart(), PatchRestart.busy);
    await syncing;
    expect(player.stops, 0);
    expect(calls, isEmpty);
    expect(await restart(), PatchRestart.started);
    expect(player.stops, 1);
    expect(calls, ['restartForPatch']);
  });

  testWidgets('Android 撤回时提示重启，正在下载或写入时不调用原生重启', (tester) async {
    updater
      ..status = UpdateStatus.restartRequired
      ..running = 5;
    final downloads = _Downloads();
    final player = _Player();
    final calls = <String>[];
    const channel = MethodChannel('koyze/android_file_access');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final context = await mount(
      tester,
      overrides: [
        patchHostProvider.overrideWithValue(PatchHost.android),
        downloadServiceProvider.overrideWithValue(downloads),
        playerServiceProvider.overrideWithValue(player),
      ],
    );
    final scope = ProviderScope.containerOf(context, listen: false);
    scope.read(downloadServiceProvider);
    scope.read(playerServiceProvider);
    expect(await scope.read(patchRestartProvider)(), PatchRestart.failed);
    if (!context.mounted) fail('Missing page');
    final s = S.of(context);
    final dialog = showUpdateSheet(context);
    await tester.pumpAndSettle();
    expect(find.text(s.hotUpdateRollback), findsOneWidget);
    expect(find.textContaining(s.hotUpdatePatch(5)), findsOneWidget);
    expect(find.text(s.hotUpdateDownload), findsNothing);
    downloads.activeTaskIds.add('song');
    await tester.tap(find.text(s.hotUpdateRestart));
    await tester.pumpAndSettle();
    expect(find.text(s.hotUpdateRestartBusy), findsOneWidget);
    expect(player.stops, 0);
    downloads.activeTaskIds.clear();
    await tester.tap(find.text(s.hotUpdateRestart));
    await tester.pump();
    expect(player.stops, 1);
    expect(calls, isEmpty);
    downloads.saved.complete();
    await tester.pumpAndSettle();
    expect(calls, ['restartForPatch']);
    await tester.tap(find.text(s.hotUpdateLater));
    await tester.pumpAndSettle();
    await dialog;
  });
}
