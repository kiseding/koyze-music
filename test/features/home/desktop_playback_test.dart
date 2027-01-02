import 'package:koyze/features/playlist/data/playlist_repository.dart';
import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/cupertino_kit.dart';
import 'package:koyze/core/widgets/play_pulse_button.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/features/home/presentation/desktop/desktop_playback_bar.dart';
import 'package:koyze/features/home/presentation/desktop/desktop_right_drawer.dart';
import 'package:koyze/features/home/presentation/desktop/desktop_shell_state.dart';
import 'package:koyze/features/leaderboard/presentation/leaderboard_provider.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/player/domain/player_service.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/playlist/presentation/playlist_provider.dart';
import 'package:koyze/features/settings/presentation/settings_provider.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _QueuePlayer extends PlayerService {
  final jumps = <int>[];
  @override
  List<MediaItem> get queue => const [
    MediaItem(id: '0', title: '甲'),
    MediaItem(id: '1', title: '乙'),
    MediaItem(id: '2', title: '丙'),
  ];
  @override
  int get currentIndex => 1;
  @override
  Future<void> playQueueItemAt(int index, MediaItem expected) async {
    expect(queue[index], same(expected));
    jumps.add(index);
  }
}

MusicItem _track(int i) =>
    MusicItem(id: '$i', name: '曲目$i', singer: '歌手', source: 'test');

class _PagedPlayer extends _QueuePlayer {
  _PagedPlayer() {
    currentLazyPlaylistId = 'favorites';
    currentLazyPlaylistSongCount = 896;
  }
  @override
  int get currentIndex => 0;
  @override
  List<MediaItem> get queue => [
    for (final i in [893, 894, 895])
      MediaItem(
        id: '$i',
        title: '曲目$i',
        extras: {..._track(i).toJson(), '_lazyPlaylistIndex': i},
      ),
  ];
  @override
  Future<void> playPagedQueueItem(String playlistId, int index) async {
    expect(playlistId, 'favorites');
    jumps.add(index);
  }
}

void main() {
  testWidgets('分页队列展示全部收藏，按需加载并使用歌单序号点播', (tester) async {
    final player = _PagedPlayer();
    final pages = <int>{};
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playlistSongsPageProvider.overrideWith((ref, request) async {
            pages.add(request.pageIndex);
            return PlaylistSongPage(
              total: 896,
              offset: request.offset,
              songs: List.generate(
                896,
                _track,
              ).skip(request.offset).take(request.pageSize).toList(),
            );
          }),
          playerServiceProvider.overrideWithValue(player),
          playbackQueueProvider.overrideWith(
            (ref) => Stream.value(player.queue),
          ),
          playbackStateProvider.overrideWith((ref) => const Stream.empty()),
          currentMusicProvider.overrideWithValue(null),
        ],
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CupertinoPageScaffold(
            child: SizedBox(
              width: 240,
              child: DesktopRightDrawer(
                activeTab: DesktopRightDrawerTab.queue,
                onSelectTab: (_) {},
                onClose: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('队列 896'), findsOneWidget);
    expect(find.text('接下来 · 895 首'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('曲目895')).dy,
      lessThan(tester.getTopLeft(find.text('曲目0')).dy),
    );
    expect(pages, {0});
    expect(find.text('1  /  9'), findsNothing);
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    scroll.jumpTo(scroll.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('曲目96'), findsOneWidget);
    expect(find.text('曲目97'), findsNothing);
    await tester.tap(find.text('1  /  9'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('6'));
    await tester.pumpAndSettle();
    expect(find.text('曲目497'), findsOneWidget);
    expect(pages, contains(5));
    expect(pages, isNot(contains(2)));
    await tester.tap(find.text('曲目500'));
    expect(player.jumps, [500]);
  });
  testWidgets('当前歌曲固定在队列上方，点歌沿用原队列序号', (tester) async {
    final player = _QueuePlayer();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerServiceProvider.overrideWithValue(player),
          playbackQueueProvider.overrideWith(
            (ref) => Stream.value(player.queue),
          ),
          playbackStateProvider.overrideWith((ref) => const Stream.empty()),
          currentMusicProvider.overrideWithValue(null),
        ],
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CupertinoPageScaffold(
            child: SizedBox(
              width: 240,
              child: DesktopRightDrawer(
                activeTab: DesktopRightDrawerTab.queue,
                onSelectTab: (_) {},
                onClose: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('队列 3'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('乙')).dy,
      lessThan(tester.getTopLeft(find.text('丙')).dy),
    );
    await tester.tap(find.text('丙'));
    await tester.tap(find.text('甲'));
    expect(player.jumps, [2, 0]);
  });
  testWidgets('有正在播放的歌曲和桌面歌词锁时，播控栏可以随窗口缩放', (tester) async {
    SharedPreferences.setMockInitialValues({
      DesktopLyricEnabledNotifier.storageKey: true,
    });
    StorageService.resetInstanceForTesting();
    final song = MusicItem(
      id: 'track',
      name: '测试歌曲',
      singer: '测试歌手',
      album: '测试专辑',
      source: 'src',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerServiceProvider.overrideWithValue(_QueuePlayer()),
          currentMusicProvider.overrideWithValue(song),
          platformDisplayNamesProvider.overrideWithValue(const {}),
          playModeProvider.overrideWithValue(PlayMode.sequential),
          isPlayingProvider.overrideWithValue(const AsyncData(false)),
          durationProvider.overrideWithValue(
            const AsyncData(Duration(minutes: 3)),
          ),
          favoriteSongsProvider.overrideWith((ref) async => [song]),
        ],
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CupertinoPageScaffold(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                height: DesktopPlaybackBar.barHeight,
                child: DesktopPlaybackBar(
                  drawerOpen: true,
                  drawerTab: DesktopRightDrawerTab.queue,
                  onToggleDrawerTab: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final width in [
      1440.0,
      1088.0,
      848.0,
      740.0,
      652.0,
      612.0,
      492.0,
      420.0,
      320.0,
    ]) {
      await tester.binding.setSurfaceSize(Size(width, 640));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'width $width');
      expect(find.text('测试歌曲'), findsOneWidget);
      if (width >= 652) {
        expect(
          tester.getCenter(find.byType(PlayPulseButton)).dx,
          closeTo(width / 2, 1),
        );
      }
      expect(find.text('测试歌手'), findsOneWidget);
      expect(find.textContaining('测试专辑'), findsNothing);
      if (width >= 652) {
        expect(
          find.byWidgetPredicate(
            (w) => w is CupertinoTooltip && w.message == '锁定桌面歌词',
          ),
          findsOneWidget,
          reason: 'width $width',
        );
      }
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('桌面播控栏连续点击进度条直接走 seekProvider，不触发悬空 scrub', (tester) async {
    SharedPreferences.setMockInitialValues(const {});
    StorageService.resetInstanceForTesting();
    final seeks = <Duration>[];
    var beginScrubCalls = 0;
    final song = MusicItem(
      id: 'track-seek',
      name: '点选进度测试',
      singer: '测试歌手',
      album: '测试专辑',
      source: 'src',
      duration: const Duration(seconds: 200),
    );
    await tester.binding.setSurfaceSize(const Size(1280, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playerServiceProvider.overrideWithValue(_QueuePlayer()),
          currentMusicProvider.overrideWithValue(song),
          platformDisplayNamesProvider.overrideWithValue(const {}),
          playModeProvider.overrideWithValue(PlayMode.sequential),
          isPlayingProvider.overrideWithValue(const AsyncData(true)),
          durationProvider.overrideWithValue(
            const AsyncData(Duration(seconds: 200)),
          ),
          favoriteSongsProvider.overrideWith((ref) async => const []),
          beginScrubProvider.overrideWithValue(() async {
            beginScrubCalls++;
            return beginScrubCalls;
          }),
          seekProvider.overrideWithValue((target) async {
            seeks.add(target);
          }),
        ],
        child: CupertinoApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: CupertinoPageScaffold(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                height: DesktopPlaybackBar.barHeight,
                child: DesktopPlaybackBar(
                  drawerOpen: false,
                  drawerTab: DesktopRightDrawerTab.lyrics,
                  onToggleDrawerTab: (_) {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final barRect = tester.getRect(find.byType(DesktopPlaybackBar));
    // 点击进度条区域（底栏下半部中央）两次，验证均直达 seekProvider 且不走 beginScrub
    final y = barRect.bottom - 14;
    await tester.tapAt(Offset(barRect.center.dx - 40, y));
    await tester.pump();
    await tester.tapAt(Offset(barRect.center.dx + 40, y));
    await tester.pump();

    expect(beginScrubCalls, 0);
    expect(seeks.length, 2);
    expect(seeks[1], greaterThan(seeks[0]));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
