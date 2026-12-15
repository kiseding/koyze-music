import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/app_version.dart';
import 'package:koyze/features/updates/domain/update_service.dart';
import 'package:koyze/features/updates/presentation/update_sheet.dart';
import 'package:koyze/l10n/app_strings.dart';

void main() {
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
        child: const MaterialApp(home: Scaffold(body: Text('home'))),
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
        child: MaterialApp(
          home: Scaffold(
            body: UpdateSheet(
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
    expect(find.textContaining(' → '), findsNothing);
  });
}
