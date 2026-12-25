import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_sficon/flutter_sficon.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/theme/app_colors.dart';
import 'package:koyze/core/widgets/koyze_icon.dart';
import 'package:koyze/core/widgets/koyze_sheet.dart';
import 'package:koyze/features/lyric/domain/lyric.dart';
import 'package:koyze/features/lyric/presentation/lyric_provider.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/player/domain/player_service.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/player/presentation/widgets/mini_player.dart';
import 'package:koyze/features/playlist/presentation/playlist_provider.dart';
import 'package:koyze/features/settings/presentation/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Player extends PlayerService {
  final calls = <String>[];
  @override
  Future<void> next() async => calls.add('next');
  @override
  Future<void> previous() async => calls.add('previous');
  @override
  Future<void> togglePlay() async => calls.add('play');
  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode mode) async =>
      calls.add(mode.name);
  @override
  Future<void> setShuffleMode(bool enabled) async =>
      calls.add('shuffle:$enabled');
  @override
  List<MediaItem> get queue => const [MediaItem(id: 'track', title: 'Title')];
  @override
  int get currentIndex => 0;
}

void main() {
  late _Player player;
  late ProviderContainer container;

  Future<void> mount(
    WidgetTester tester, {
    bool idle = false,
    Brightness brightness = Brightness.light,
  }) async {
    SharedPreferences.setMockInitialValues({});
    StorageService.resetInstanceForTesting();
    player = _Player();
    final song = MusicItem(
      id: 'track',
      name: 'Title',
      singer: 'Artist',
      album: 'Album',
      source: 'local',
    );
    container = ProviderContainer(
      overrides: [
        currentMusicProvider.overrideWithValue(idle ? null : song),
        playerServiceProvider.overrideWithValue(player),
        isPlayingProvider.overrideWithValue(const AsyncData(false)),
        playModeProvider.overrideWithValue(PlayMode.sequential),
        currentMediaItemProvider.overrideWith((ref) => Stream.value(null)),
        favoriteSongsProvider.overrideWith((ref) async => [song]),
        durationProvider.overrideWithValue(
          const AsyncData(Duration(seconds: 100)),
        ),
        playerPositionProvider.overrideWith(PositionNotifier.new),
        currentLyricProvider.overrideWithValue(
          const Lyrics(
            raw: 'line',
            lines: [LyricLine(time: Duration.zero, text: 'Line')],
          ),
        ),
        currentLineIndexProvider.overrideWithValue(0),
      ],
    );
    addTearDown(container.dispose);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const CupertinoPageScaffold(
            child: Center(
              child: SizedBox(width: 296, child: MiniPlayer(alwaysShow: true)),
            ),
          ),
        ),
        GoRoute(
          path: '/player',
          builder: (_, _) =>
              const CupertinoPageScaffold(child: Text('Full player')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: CupertinoApp.router(
          theme: CupertinoThemeData(
            brightness: brightness,
            primaryColor: const Color(0xFF007AFF),
          ),
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> update(
    WidgetTester tester,
    MiniPlayerSettings Function(MiniPlayerSettings) change,
  ) async {
    await container.read(miniPlayerSettingsProvider.notifier).update(change);
    await tester.pumpAndSettle();
  }

  Finder findKoyzeIcon(IconData icon) =>
      find.byWidgetPredicate((w) => w is KoyzeIcon && w.icon == icon);

  for (final brightness in Brightness.values) {
    for (final idle in [false, true]) {
      testWidgets('迷你播放器三个按键随主题反色，切歌符号减细 $brightness idle=$idle', (
        tester,
      ) async {
        await mount(tester, idle: idle, brightness: brightness);
        final expected = brightness == Brightness.dark
            ? AppColors.playbackLightInk
            : AppColors.playbackDarkInk;
        for (final symbol in [
          CupertinoIcons.backward_end_fill,
          CupertinoIcons.forward_end_fill,
        ]) {
          final skip = tester.widget<KoyzeIcon>(findKoyzeIcon(symbol));
          expect(skip.color, expected);
          expect(skip.fontWeight, FontWeight.w100);
          expect(skip.size, 22);
        }
        final play = find.descendant(
          of: find.byKey(const ValueKey(MiniControl.playPause)),
          matching: find.byType(SFIcon),
        );
        expect(tester.widget<SFIcon>(play).color, expected);
        if (idle) {
          await tester.tap(play);
          expect(player.calls, isEmpty);
        }
      });
    }
  }

  testWidgets('只在没有歌曲时隐藏空态', (tester) async {
    await mount(tester, idle: true);
    expect(findKoyzeIcon(CupertinoIcons.forward_end_fill), findsOneWidget);
    await update(tester, (p) => p.copyWith(hideIdle: true));
    expect(findKoyzeIcon(CupertinoIcons.forward_end_fill), findsNothing);
  });

  testWidgets('暂停时保留播放条，实时切换副标题、底部进度和六个按钮', (tester) async {
    await mount(tester);
    expect(find.text('Line'), findsOneWidget);
    final progress = find.descendant(
      of: find.byType(MiniPlayer),
      matching: find.byType(FractionallySizedBox),
    );
    expect(progress, findsOneWidget);
    await update(
      tester,
      (p) => p.copyWith(
        hideIdle: true,
        progress: false,
        subtitle: MiniSubtitle.album,
        enabled: MiniControl.values.toSet(),
      ),
    );
    expect(progress, findsNothing);
    expect(find.text('Album'), findsOneWidget);
    for (final button in MiniControl.values) {
      expect(find.byKey(ValueKey(button)), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey(MiniControl.mode)));
    await tester.pumpAndSettle();
    expect(player.calls, ['none', 'shuffle:true']);
    await update(tester, (p) => p.copyWith(subtitle: MiniSubtitle.alternate));
    expect(find.text('Artist'), findsOneWidget);
    container
        .read(playerPositionProvider.notifier)
        .update(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text('Line'), findsOneWidget);
    await update(
      tester,
      (p) => p.copyWith(
        subtitle: MiniSubtitle.artist,
        enabled: {MiniControl.queue},
      ),
    );
    expect(find.text('Artist'), findsOneWidget);
    expect(findKoyzeIcon(CupertinoIcons.forward_end_fill), findsNothing);
    await tester.tap(findKoyzeIcon(CupertinoIcons.list_bullet));
    await tester.pumpAndSettle();
    expect(find.byType(KoyzeSheetTitle), findsOneWidget);
  });

  testWidgets('手势开关即时控制切歌、长按队列和上滑展开', (tester) async {
    await mount(tester);
    final title = find.text('Title');
    await tester.drag(title, const Offset(-85, 0));
    await tester.drag(title, const Offset(85, 0));
    expect(player.calls, ['next', 'previous']);
    await tester.longPress(title);
    await tester.pumpAndSettle();
    expect(find.byType(KoyzeSheetTitle), findsOneWidget);
    Navigator.pop(tester.element(find.byType(KoyzeSheetTitle)));
    await tester.pumpAndSettle();
    await update(
      tester,
      (p) =>
          p.copyWith(swipeTrack: false, swipeExpand: false, holdQueue: false),
    );
    await tester.drag(title, const Offset(-85, 0));
    await tester.drag(title, const Offset(0, -85));
    await tester.pumpAndSettle();
    expect(player.calls, ['next', 'previous']);
    expect(find.text('Full player'), findsNothing);
    await update(tester, (p) => p.copyWith(swipeExpand: true));
    await tester.drag(title, const Offset(0, -85));
    await tester.pumpAndSettle();
    expect(find.text('Full player'), findsOneWidget);
  });
}
