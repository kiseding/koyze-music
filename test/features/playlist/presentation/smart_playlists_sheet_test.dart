import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:koyze/core/widgets/fx_icon_button.dart';
import 'package:koyze/core/widgets/koyze_sheet.dart';
import 'package:koyze/features/nas/domain/nas_kind.dart';
import 'package:koyze/features/nas/presentation/nas_provider.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/player/domain/player_service.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/playlist/data/playlist_repository.dart';
import 'package:koyze/features/playlist/presentation/playlist_provider.dart';
import 'package:koyze/features/playlist/presentation/playlist_screen.dart';
import 'package:koyze/features/playlist/presentation/smart_playlists_sheet.dart';
import 'package:koyze/features/subsonic/presentation/subsonic_provider.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Repository implements PlaylistRepository {
  PlaylistSnapshot snapshot = PlaylistSnapshot(schemaVersion: 1, playlists: []);

  @override
  Future<PlaylistSnapshot> load() async => snapshot;

  @override
  Future<void> save(PlaylistSnapshot value) async => snapshot = value;
}

class _Player extends PlayerService {
  Future<List<MusicItem>> Function(int, int)? page;

  @override
  Future<void> playPagedPlaylist({
    required int songCount,
    required int startIndex,
    required Future<List<MusicItem>> Function(int, int) loadPage,
    String? playlistId,
    bool autoplay = true,
    bool userInitiated = true,
    bool manual = false,
    int? queueGeneration,
  }) async {
    page = loadPage;
  }
}

void main() {
  testWidgets('智能歌单默认收起，原地展开四项，最近播放可刷新、独立播放或进入详情', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final player = _Player();
    final connected = StateProvider<bool>((ref) => false);
    final container = ProviderContainer(
      overrides: [
        subsonicConnectedProvider.overrideWithValue(false),
        nasConnectedProvider.overrideWith(
          (ref, kind) => kind == NasKind.webdav && ref.watch(connected),
        ),
        playlistRepositoryProvider.overrideWithValue(_Repository()),
        playerServiceProvider.overrideWithValue(player),
      ],
    );
    final service = container.read(playlistServiceProvider);
    await service.init();
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const CupertinoPageScaffold(child: PlaylistScreen()),
        ),
        GoRoute(
          path: '/playlist/detail/:playlistId',
          name: 'playlistDetail',
          builder: (_, state) =>
              CupertinoPageScaffold(child: Text('详情：${state.pathParameters['playlistId']}')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: CupertinoApp.router(
          routerConfig: router,
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final smart = find.text('智能歌单');
    final initialTop = tester.getTopLeft(smart).dy;
    expect(find.text('NAS 乐库'), findsNothing);
    container.read(connected.notifier).state = true;
    await tester.pumpAndSettle();
    expect(find.text('NAS 乐库'), findsOneWidget);
    expect(tester.getTopLeft(smart).dy, initialTop + 84);
    container.read(connected.notifier).state = false;
    await tester.pumpAndSettle();
    expect(find.text('NAS 乐库'), findsNothing);
    expect(tester.getTopLeft(smart).dy, initialTop);
    expect(find.text('最近播放'), findsNothing);
    await tester.tap(smart);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(PlaylistScreen),
        matching: find.byType(SmartPlaylistActions),
      ),
      findsOneWidget,
    );
    expect(find.byType(KoyzeSheetTitle), findsNothing);
    final actions = find.byType(KoyzeSheetAction);
    expect(
      tester.widgetList<KoyzeSheetAction>(actions).map((row) => row.label),
      ['最近播放', '最近添加', '最常播放', '从未播放'],
    );
    final play = find.descendant(
      of: actions.first,
      matching: find.byType(FxIconButton),
    );
    expect(tester.widget<FxIconButton>(play).onPressed, isNull);
    await service.addToRecent(
      MusicItem(id: 'online', name: '测试', singer: '歌手', source: 'demo'),
    );
    await tester.pumpAndSettle();
    await tester.tap(play);
    await tester.pumpAndSettle();
    expect(actions, findsNWidgets(4));
    expect((await player.page!(0, 1)).single.id, 'online');
    await tester.tap(find.text('最近播放'));
    await tester.pumpAndSettle();
    expect(find.text('详情：recent'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('智能歌单'), findsOneWidget);
    expect(actions, findsNWidgets(4));
    await tester.tap(smart);
    await tester.pumpAndSettle();
    expect(actions, findsNothing);
    expect(tester.getTopLeft(smart).dy, initialTop);
    // 首页快捷入口仍使用弹窗，选择最近播放后关闭弹窗再进入详情。
    final sheet = showSmartPlaylistsSheet(tester.element(smart));
    await tester.pumpAndSettle();
    expect(find.byType(KoyzeSheetTitle), findsOneWidget);
    await tester.tap(find.text('最近播放'));
    await tester.pumpAndSettle();
    expect(find.text('详情：recent'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    await sheet;
    expect(actions, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
  });
}
