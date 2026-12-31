import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/theme/app_tokens.dart';
import 'package:koyze/core/widgets/koyze_modal.dart';
import 'package:koyze/core/widgets/koyze_sheet.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/playlist/domain/playlist.dart';
import 'package:koyze/features/playlist/presentation/playlist_picker.dart';
import 'package:koyze/features/playlist/presentation/playlist_provider.dart';
import 'package:koyze/features/stats/data/play_history_store.dart';
import 'package:koyze/features/stats/presentation/listening_report_poster.dart';

Future<void> _open(
  WidgetTester tester,
  void Function(BuildContext, WidgetRef) open, {
  bool tv = false,
  Size size = const Size(880, 480),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playlistsProvider.overrideWithValue([
          for (var i = 0; i < 60; i++)
            Playlist(
              id: 'p$i',
              name: 'Playlist $i',
              createdAt: DateTime(2026),
              updatedAt: DateTime(2026),
            ),
        ]),
      ],
      child: CupertinoApp(
        home: DesktopShellScope(
          isDesktopShell: true,
          isTv: tv,
          child: Consumer(
            builder: (context, ref, _) => Center(
              child: CupertinoButton(
                onPressed: () => open(context, ref),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('桌面长表单保留宽度，正文滚动时按钮和标题保持可见', (tester) async {
    await _open(
      tester,
      (context, _) => showKoyzeDialog<void>(
        context: context,
        builder: (context) {
          expect(DesktopShellScope.isDesktopOf(context), isTrue);
          return KoyzeDialog(
            maxWidth: 500,
            title: const Text('Details'),
            content: Column(
              children: [
                for (var i = 0; i < 30; i++)
                  SizedBox(height: 42, child: Text('Row $i')),
              ],
            ),
            actions: [
              CupertinoButton.filled(
                onPressed: () => Navigator.pop(context),
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
    final panel = find.byType(GlassSurface);
    expect(tester.getSize(panel).width, 500);
    final header = tester.getRect(find.text('Details'));
    final footer = tester.getRect(find.text('Save'));
    expect(find.text('Save').hitTestable(), findsOneWidget);
    await tester.drag(find.text('Row 1'), const Offset(0, -1350));
    await tester.pumpAndSettle();
    expect(find.text('Row 29').hitTestable(), findsOneWidget);
    expect(tester.getRect(find.text('Details')), header);
    expect(tester.getRect(find.text('Save')), footer);
    await tester.tap(find.byType(KoyzeSheetClose));
    await tester.pumpAndSettle();
    expect(find.byType(KoyzeDialog), findsNothing);
  });

  testWidgets('不可点遮罩关闭的弹窗没有额外关闭入口，极矮窗口下多行操作可滚动到', (tester) async {
    await _open(
      tester,
      (context, _) => showKoyzeDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) => KoyzeDialog(
          title: const Text('Confirm deletion'),
          content: const SizedBox(height: 150),
          actions: [
            for (final label in [
              'Cancel',
              'Remove from this device',
              'Delete everywhere',
            ])
              CupertinoButton(
                onPressed: () => Navigator.pop(context),
                child: Text(label),
              ),
          ],
        ),
      ),
      size: const Size(330, 238),
    );
    expect(find.byType(KoyzeSheetClose), findsNothing);
    await tester.ensureVisible(find.text('Delete everywhere'));
    await tester.pumpAndSettle();
    expect(find.text('Delete everywhere').hitTestable(), findsOneWidget);
  });

  testWidgets('面板随窗口变化，虚拟键盘空间只扣一次，保留电视模式', (tester) async {
    await _open(
      tester,
      (context, _) => showKoyzeSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (context) {
          expect(DesktopShellScope.isTvOf(context), isTrue);
          expect(MediaQuery.viewInsetsOf(context).bottom, 0);
          return const SizedBox(height: 800);
        },
      ),
      tv: true,
    );
    final panel = find.byType(GlassSurface);
    expect(tester.getSize(panel).width, 560);
    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    await tester.pumpAndSettle();
    expect(tester.getRect(panel).bottom, lessThanOrEqualTo(300));
    expect(tester.getSize(panel).height, greaterThanOrEqualTo(260));
    tester.view.resetViewInsets();
    tester.view.physicalSize = const Size(380, 760);
    await tester.pumpAndSettle();
    expect(tester.getSize(panel).height, 680);
    expect(tester.getSize(panel).width, 356);
  });

  testWidgets('添加到歌单的长列表可滚动，新建和关闭按钮留在标题栏', (tester) async {
    await _open(
      tester,
      (context, ref) => showPlaylistPicker(
        context: context,
        ref: ref,
        song: MusicItem(
          id: '1',
          name: 'Example',
          singer: 'Example',
          source: 'local',
        ),
      ),
    );
    final header = tester.getRect(find.byType(KoyzeSheetTitle));
    await tester.scrollUntilVisible(find.text('Playlist 59'), 280);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(KoyzeSheetTitle)), header);
    expect(find.byType(KoyzeSheetClose).hitTestable(), findsOneWidget);
    expect(find.text('Playlist 59').hitTestable(), findsOneWidget);
  });

  testWidgets('矮窗口下报告预览缩放，导出尺寸和保存按钮保持可用', (tester) async {
    await _open(
      tester,
      (context, _) => showListeningReportSheet(
        context,
        ListeningReportData(
          range: StatsRange.week,
          totalPlays: 12,
          totalSec: 3600,
          activeDays: 5,
          uniqueSongs: 8,
          topSongs: const [],
          topArtist: null,
          hourlySeconds: List.filled(24, 60),
          favoriteHour: 1,
        ),
      ),
      size: const Size(660, 420),
    );
    final poster = find.byType(ListeningReportPoster);
    expect(tester.getSize(poster), const Size(360, 640));
    expect(
      tester.getBottomLeft(poster).dy,
      lessThan(tester.getTopLeft(find.byType(KoyzeDialogActions)).dy),
    );
    expect(find.byType(CupertinoButton).hitTestable(), findsNWidgets(2));
  });
}
