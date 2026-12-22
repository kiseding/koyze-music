import 'package:dio/dio.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/app_version.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/widgets/app_notification.dart';
import 'package:koyze/features/updates/domain/update_service.dart';
import 'package:koyze/features/updates/presentation/update_sheet.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('关闭只撤掉本次弹窗，忽略则重启后跳过此版本，手动检查与下一版仍可用', (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    StorageService.resetInstanceForTesting();
    addTearDown(StorageService.resetInstanceForTesting);
    var tag = 'v1.2.3';
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response(
              requestOptions: options,
              data: {'tag_name': tag, 'body': '### 播放与歌词\n- 修复进度回跳'},
            ),
          );
        },
      ),
    );
    UpdateService service() => UpdateService(dio: dio, currentVersion: '1.2.2');
    final updater = service();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [updateServiceProvider.overrideWithValue(updater)],
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CupertinoPageScaffold(child: Text('home')),
        ),
      ),
    );
    final context = tester.element(find.text('home'));
    final s = S.of(context);
    // Dio 用事件队列分发拦截器，独立的启动检查要在真实异步环境中等待。
    final first = await tester.runAsync(() => updater.check());
    expect(first?.version, '1.2.3');
    if (!context.mounted) fail('Missing page');
    final dialog = showUpdateSheet(context, update: first);
    await tester.pumpAndSettle();
    expect(find.text('忽略本次').hitTestable(), findsOneWidget);
    await tester.tap(find.text(s.close));
    await tester.pumpAndSettle();
    await dialog;
    final again = await tester.runAsync(() => updater.check());
    expect(again?.version, '1.2.3');
    if (!context.mounted) fail('Missing page');
    final prompt = showUpdateSheet(context, update: again);
    await tester.pumpAndSettle();
    await tester.tap(find.text('忽略本次'));
    await tester.pumpAndSettle();
    expect(find.byType(UpdateSheet), findsNothing);
    await prompt;

    StorageService.resetInstanceForTesting();
    await (await SharedPreferences.getInstance()).reload();
    expect(await tester.runAsync(() => service().check()), isNull);
    if (!context.mounted) fail('Missing page');
    final manual = showUpdateSheet(context);
    await tester.pumpAndSettle();
    expect(find.text(s.updateAvailable(tag)), findsOneWidget);
    expect(find.text('修复进度回跳'), findsOneWidget);
    expect(find.text(s.openRelease).hitTestable(), findsOneWidget);
    await tester.tap(find.text(s.close));
    await tester.pumpAndSettle();
    await manual;
    tag = 'v1.2.4';
    expect((await tester.runAsync(() => service().check()))?.tag, tag);
  });

  testWidgets('忽略版本写入失败时提示保存失败并保留弹窗供重试', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
      writeOverride: (_, _, _) async => false,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          updateServiceProvider.overrideWithValue(
            UpdateService(storage: () async => storage),
          ),
        ],
        child: CupertinoApp(
          builder: (_, child) => AppNotificationHost(child: child!),
          home: const CupertinoPageScaffold(child: Text('home')),
        ),
      ),
    );
    final context = tester.element(find.text('home'));
    final s = S.of(context);
    final prompt = showUpdateSheet(
      context,
      update: const AppUpdate(
        version: '1.2.3',
        tag: 'v1.2.3',
        notes: 'Update',
        downloadUrl: null,
        sizeBytes: 0,
        publishedAt: null,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(s.updateIgnoreVersion));
    await tester.pumpAndSettle();
    expect(find.text(s.saveFailed), findsOneWidget);
    expect(find.byType(UpdateSheet), findsOneWidget);
    await tester.tap(find.text(s.close));
    await tester.pumpAndSettle();
    await prompt;
  });

  testWidgets('已是最新版时可阅读发布页的分组列表，长说明能滚动到最后一项', (tester) async {
    tester.view.physicalSize = const Size(375, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final dio = Dio();
    final requests = <String>[];
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options.path);
          handler.resolve(
            Response(
              requestOptions: options,
              data: {
                'tag_name': kAppVersionLabel,
                'body':
                    '''### 播放与歌词
- **逐字歌词**支持智能补全。
${'- 支持自定义迷你播放器。\n' * 18}
### Android 升级
- `.kzd` 差分包不能直接安装。''',
              },
            ),
          );
        },
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          updateServiceProvider.overrideWithValue(UpdateService(dio: dio)),
        ],
        child: const CupertinoApp(home: CupertinoPageScaffold(child: Text('home'))),
      ),
    );
    final context = tester.element(find.text('home'));
    final s = S.of(context);
    final dialog = showUpdateSheet(context);
    await tester.pumpAndSettle();
    expect(requests, [
      'https://api.github.com/repos/kiseding/koyze-music/releases/latest',
    ]);
    expect(find.text(s.updateLatest), findsOneWidget);
    expect(find.text(s.updateAvailable(kAppVersionLabel)), findsNothing);
    expect(find.text(s.updateDownloadInstall), findsNothing);
    expect(find.text(s.updateIgnoreVersion), findsNothing);
    expect(find.text('播放与歌词'), findsOneWidget);
    expect(find.text('逐字歌词支持智能补全。'), findsOneWidget);
    expect(find.textContaining('### '), findsNothing);
    final last = find.text('.kzd 差分包不能直接安装。');
    expect(last.hitTestable(), findsNothing);
    await tester.drag(find.text('播放与歌词'), const Offset(0, -650));
    await tester.pumpAndSettle();
    expect(last.hitTestable(), findsOneWidget);
    expect(find.text(s.openRelease).hitTestable(), findsOneWidget);
    await tester.tap(find.text(s.close));
    await tester.pumpAndSettle();
    await dialog;
  });

  testWidgets('无可用说明时仍可打开 GitHub 及下载已匹配的安装包', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: CupertinoApp(
          home: CupertinoPageScaffold(child: UpdateSheet(
              update: AppUpdate(
                version: '1.2.3',
                tag: 'v1.2.3',
                notes: '',
                downloadUrl:
                    '$projectUrl/releases/download/v1.2.3/Koyze-1.2.3-arm64-v8a.apk',
                sizeBytes: 1048576,
                publishedAt: null,
              ),
            ),
          ),
        ),
      ),
    );
    final s = S.of(tester.element(find.byType(UpdateSheet)));
    expect(find.text(s.updateNotesUnavailable), findsOneWidget);
    expect(find.text(s.openRelease), findsOneWidget);
    expect(find.text(s.updateDownloadInstall), findsOneWidget);
    expect(find.text(s.updateIgnoreVersion), findsOneWidget);
    expect(find.textContaining(' → '), findsNothing);
  });
}
