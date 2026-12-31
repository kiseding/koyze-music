import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';
import 'package:koyze/features/download/domain/download_task.dart';
import 'package:koyze/features/download/presentation/download_provider.dart';
import 'package:koyze/features/download/presentation/download_screen.dart';
import 'package:koyze/features/stats/data/play_history_store.dart';
import 'package:koyze/features/stats/presentation/play_history_provider.dart';
import 'package:koyze/features/stats/presentation/stats_screen.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget desktopPage(Widget page) => CupertinoApp(
  locale: const Locale('zh'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: DesktopShellScope(isDesktopShell: true, child: page),
);

void main() {
  testWidgets('桌面听歌统计展示历史和海报入口，切换排行后可缩小窗口', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = PlayHistoryStore(() async => throw StateError('unused'))
      ..record(
        songId: 'a',
        songTitle: '单曲甲',
        artistName: '歌手乙',
        albumTitle: '专辑丙',
        source: 'source',
        startedAt: DateTime.now(),
        listenedSec: 135,
      );
    addTearDown(store.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [playHistoryStoreProvider.overrideWithValue(store)],
        child: desktopPage(const StatsScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('生成听歌海报'), findsOneWidget);
    expect(find.text('单曲甲'), findsOneWidget);
    expect(find.text('每日播放'), findsOneWidget);
    await tester.tap(find.text('专辑'));
    await tester.pumpAndSettle();
    expect(find.text('专辑丙'), findsOneWidget);
    await tester.tap(find.text('今年'));
    await tester.pumpAndSettle();
    await tester.binding.setSurfaceSize(const Size(395, 650));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面下载默认展示全部，失败与进行中分开筛选', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final tasks = [
      for (final status in DownloadStatus.values)
        DownloadTask(
          id: status.name,
          musicId: status.name,
          name: '歌曲${status.name}',
          singer: '歌手',
          status: status,
          createdAt: DateTime.now(),
        ),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          downloadTasksProvider.overrideWithValue(tasks),
          downloadDirectoryInfoProvider.overrideWith(
            (_) async => const DownloadDirectoryInfo(
              current: '/Music',
              defaultPath: '/Music',
              custom: null,
            ),
          ),
        ],
        child: desktopPage(const DownloadScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('歌曲completed'), findsOneWidget);
    expect(find.text('歌曲failed'), findsOneWidget);
    await tester.tap(find.text('失败 (1)'));
    await tester.pumpAndSettle();
    expect(find.text('歌曲failed'), findsOneWidget);
    expect(find.text('歌曲downloading'), findsNothing);
    await tester.tap(find.text('进行中 (3)'));
    await tester.pumpAndSettle();
    expect(find.text('歌曲failed'), findsNothing);
    expect(find.text('歌曲paused'), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(430, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
