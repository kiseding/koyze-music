import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/card_expand.dart';
import 'package:koyze/core/player_route_progress.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/theme/cover_palette_provider.dart';
import 'package:koyze/core/widgets/artwork_image.dart';
import 'package:koyze/features/lyric/domain/lyric.dart';
import 'package:koyze/features/lyric/presentation/lyric_provider.dart';
import 'package:koyze/features/lyric/presentation/lyric_view.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/player/domain/player_service.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/player/presentation/player_screen.dart';
import 'package:koyze/features/player/presentation/widgets/cover_transition.dart';
import 'package:koyze/features/player/presentation/widgets/player_cover_frame.dart';
import 'package:koyze/features/settings/presentation/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SkipPlayer extends PlayerService {
  _SkipPlayer(this.onPrevious);

  final VoidCallback onPrevious;

  @override
  Future<void> previous() async => onPrevious();
}

/// 全屏播放器转场的三处回归护栏：
/// 1. 竖屏大封面必须始终正方形并水平居中（矮屏不能压成扁长方形）。
/// 2. 切到歌词页后标题与返回箭头要跟着页码更新。
/// 3. 关闭时封面缩小的过程中，其它元素（标题/歌名/歌词/按钮/背景）
///    要整体淡出，而不是只有封面在动。
void main() {
  tearDown(() {
    playerRouteProgress.value = 0;
    playerRouteDismissLocked = false;
    edgeDragActive = false;
  });

  Widget harness({
    StorageService? storage,
    StateProvider<MusicItem>? track,
    PlayerService? service,
  }) {
    final music = MusicItem(
      id: 't1',
      name: '测试歌曲名称',
      singer: '测试歌手',
      duration: const Duration(seconds: 200),
      source: 'local',
    );
    return ProviderScope(
      overrides: [
        if (storage != null)
          playerCoverStyleProvider.overrideWith(
            () => PlayerCoverStyleNotifier(storage: () async => storage),
          ),
        if (storage != null)
          coverTransitionProvider.overrideWith(
            () => CoverTransitionNotifier(storage: () async => storage),
          ),
        if (track == null)
          currentMusicProvider.overrideWithValue(music)
        else ...[
          currentMusicProvider.overrideWith((ref) => ref.watch(track)),
          coverPaletteProvider.overrideWith((ref) async => null),
        ],
        playerServiceProvider.overrideWithValue(service ?? PlayerService()),
        currentMediaItemProvider.overrideWith((ref) => Stream.value(null)),
        playbackStateProvider.overrideWith(
          (ref) => Stream.value(
            PlaybackState(
              playing: false,
              processingState: AudioProcessingState.idle,
              controls: const [],
              systemActions: const {},
            ),
          ),
        ),
        durationProvider.overrideWithValue(
          const AsyncValue.data(Duration(seconds: 200)),
        ),
        playModeProvider.overrideWithValue(PlayMode.sequential),
        playerPositionProvider.overrideWith(PositionNotifier.new),
        beginScrubProvider.overrideWithValue(() async => 0),
        finishScrubProvider.overrideWithValue(
          (int gen, Duration target, {required bool resumeAfter}) async {},
        ),
        cancelScrubProvider.overrideWithValue((int gen) async {}),
        currentLyricProvider.overrideWithValue(Lyrics.empty()),
        currentLineIndexProvider.overrideWithValue(-1),
      ],
      child: MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFF111111),
            brightness: Brightness.light,
          ),
          scaffoldBackgroundColor: Colors.white,
        ),
        home: const Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: Color(0xFFB8D4FF)),
              PlayerScreen(),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> settleSnapshot(WidgetTester tester) async {
    // 让首帧抓图走到「失败 / 完成」的稳定态（测试环境抓不到 layer，
    // 很快会翻成 snapshotCaptureFailed）。
    for (var i = 0; i < 20; i++) {
      await tester.pump();
    }
  }

  testWidgets('新封面就绪才开始转场，快速切回后丢弃迟到的图片', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final first = MusicItem(
      id: 'a',
      name: 'A',
      singer: 'Singer',
      source: 'local',
      artwork: 'https://example.com/a.jpg',
    );
    final second = first.copyWith(
      id: 'b',
      name: 'B',
      artwork: 'https://example.com/b.jpg',
    );
    final track = StateProvider<MusicItem>((_) => first);
    // 用受控的解码结果模拟慢图，两个分辨率分别供正文与背景使用。
    final slow = Completer<void>();
    for (final song in [first, second]) {
      for (final width in [160, kPlayerArtworkDecodeWidth]) {
        final provider = ResizeImage.resizeIfNeeded(
          width,
          null,
          ArtworkNetworkImage(song.artwork!),
        );
        final key = await provider.obtainKey(ImageConfiguration.empty);
        final ready = song == second ? slow.future : Future<void>.value();
        imageCache.putIfAbsent(
          key,
          () => OneFrameImageStreamCompleter(
            ready.then((_) {
              final recorder = ui.PictureRecorder();
              Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
              final picture = recorder.endRecording();
              final image = picture.toImageSync(8, 8);
              picture.dispose();
              return ImageInfo(image: image);
            }),
          ),
        );
        addTearDown(() => imageCache.evict(key));
      }
    }
    playerRouteProgress.value = 1;
    late StateController<MusicItem> music;
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    await tester.pumpWidget(
      harness(
        storage: storage,
        track: track,
        service: _SkipPlayer(() => music.state = first),
      ),
    );
    await settleSnapshot(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(PlayerScreen)),
      listen: false,
    );
    final frame = find.byType(PlayerCoverFrame);
    final images = find.descendant(
      of: frame,
      matching: find.byType(ArtworkImage),
    );
    List<String> covers() =>
        tester.widgetList<ArtworkImage>(images).map((w) => w.url).toList();
    final original = tester.getRect(frame);
    music = container.read(track.notifier);
    music.state = second;
    await tester.pump();
    expect(covers(), [first.artwork]);
    music.state = first;
    await tester.pump();
    slow.complete();
    await tester.pumpAndSettle();
    expect(covers(), [first.artwork]);
    music.state = second;
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final transition = tester.widget<CoverTransitionView>(
      find.byType(CoverTransitionView),
    );
    expect(transition.effect, CoverTransition.zoom);
    expect(transition.animation.value, inExclusiveRange(0, 1));
    expect(covers(), [first.artwork, second.artwork]);
    expect(tester.getRect(frame), original);
    await tester.pumpAndSettle();
    expect(covers(), [second.artwork]);
    expect(find.byType(CoverTransitionView), findsNothing);
    await container
        .read(coverTransitionProvider.notifier)
        .setTransition(CoverTransition.slide);
    await tester.pump();
    await tester.tap(find.byIcon(Icons.skip_previous_rounded));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(covers(), [second.artwork, first.artwork]);
    expect(tester.getRect(images.last).left, lessThan(original.left));
    await tester.pumpAndSettle();
    expect(covers(), [first.artwork]);
    await container
        .read(coverTransitionProvider.notifier)
        .setTransition(CoverTransition.none);
    music.state = second;
    await tester.pump();
    await tester.pump();
    expect(covers(), [second.artwork]);
    expect(find.byType(CoverTransitionView), findsNothing);
    await tester.pumpAndSettle();
  });

  testWidgets('唱片盒与叠放相片在展开时保留方形内页，收起时还原迷你栏尺寸', (tester) async {
    const image = ValueKey('cover-image');
    for (final style in [
      PlayerCoverStyle.cdCase,
      PlayerCoverStyle.photoStack,
    ]) {
      var previous = 0.0;
      for (final progress in [1.0, 0.5, 0.0]) {
        await tester.pumpWidget(
          ProviderScope(
            child: Center(
              child: SizedBox.square(
                dimension: 300,
                child: PlayerCoverFrame(
                  previewStyle: style,
                  progress: progress,
                  child: const ColoredBox(key: image, color: Colors.blue),
                ),
              ),
            ),
          ),
        );
        final frame = tester.getRect(find.byType(PlayerCoverFrame));
        final rect = tester.getRect(find.byKey(image));
        expect(rect.width, closeTo(rect.height, 0.01));
        expect(rect.width, greaterThan(previous));
        expect(rect.center.dy, closeTo(frame.center.dy, 0.01));
        if (progress == 0) {
          expect(rect, frame);
        } else if (style == PlayerCoverStyle.cdCase) {
          expect(rect.center.dx, greaterThan(frame.center.dx));
        } else {
          expect(rect.center.dx, closeTo(frame.center.dx, 0.01));
        }
        previous = rect.width;
      }
    }
  });

  testWidgets('大封面只用淡黑阴影，切换圆形后各布局和转场都沿用同一外形', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    playerRouteProgress.value = 1;
    await tester.pumpWidget(harness(storage: storage));
    await settleSnapshot(tester);

    double frameRadius(Finder parent) {
      final frame = find.descendant(
        of: parent,
        matching: find.byType(PlayerCoverFrame),
      );
      final box = find
          .descendant(of: frame, matching: find.byType(DecoratedBox))
          .first;
      final decoration =
          tester.widget<DecoratedBox>(box).decoration as BoxDecoration;
      final shadow = decoration.boxShadow!.single;
      expect(shadow.color.withAlpha(255), Colors.black);
      expect(shadow.color.a, inInclusiveRange(0.01, 0.10));
      return (decoration.borderRadius! as BorderRadius).topLeft.x;
    }

    final body = find.byKey(const ValueKey('full-player-artwork-reveal'));
    final original = tester.getRect(find.byType(PlayerCoverFrame));
    expect(frameRadius(body), 22);
    final provider = ProviderScope.containerOf(
      tester.element(body),
      listen: false,
    );
    await provider
        .read(playerCoverStyleProvider.notifier)
        .setStyle(PlayerCoverStyle.circle);
    await tester.pump();
    expect(tester.getRect(find.byType(PlayerCoverFrame)), original);
    for (final size in [
      const Size(390, 844),
      const Size(1024, 700),
      const Size(1280, 480),
    ]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(
        frameRadius(body),
        closeTo(tester.getSize(find.byType(PlayerCoverFrame)).width / 2, 0.01),
      );
      playerRouteProgress.value = 0.999;
      await tester.pump();
      final flight = find.byKey(const ValueKey('full-player-flight-artwork'));
      expect(
        frameRadius(flight),
        closeTo(tester.getSize(flight).width / 2, 0.1),
      );
      playerRouteProgress.value = 1;
      await tester.pump();
    }
  });

  testWidgets('竖屏大封面在各屏高下都保持正方形并水平居中', (tester) async {
    for (final height in <double>[900, 700, 667, 640, 568]) {
      tester.view.physicalSize = Size(375, height);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      playerRouteProgress.value = 1.0;
      await tester.pumpWidget(harness());
      await settleSnapshot(tester);

      final reveal = find.byKey(const ValueKey('full-player-artwork-reveal'));
      final clip = find
          .descendant(of: reveal, matching: find.byType(ClipRRect))
          .first;
      final rect = tester.getRect(clip);

      expect(
        rect.width,
        closeTo(rect.height, 0.5),
        reason: '屏高 $height：封面必须是正方形，不能是长方形',
      );
      expect(
        rect.center.dx,
        closeTo(375 / 2, 0.5),
        reason: '屏高 $height：封面必须水平居中',
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('切到歌词页后标题与返回箭头同步更新', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    playerRouteProgress.value = 1.0;
    await tester.pumpWidget(harness());
    await settleSnapshot(tester);

    // 缓存正文必须随页码更新标题（封面页 = 正在播放）。
    expect(find.text('Now playing'), findsOneWidget);

    // 横滑切到歌词页。
    await tester.drag(find.byType(PageView), const Offset(-360, 0));
    await tester.pumpAndSettle();

    // 标题跟着变成「歌词」，内容也确实是歌词视图。
    expect(find.text('Lyrics'), findsOneWidget);
    expect(find.text('Now playing'), findsNothing);
    expect(find.byType(LyricView), findsOneWidget);

    // 返回箭头在歌词页要转 90°（朝左返回封面）。
    final rotation = tester.widget<AnimatedRotation>(
      find.byType(AnimatedRotation).first,
    );
    expect(rotation.turns, 0.25, reason: '歌词页返回箭头应为返回朝左');
    expect(tester.takeException(), isNull);
  });

  testWidgets('关闭时非封面元素随进度整体淡出', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    playerRouteProgress.value = 1.0;
    await tester.pumpWidget(harness());
    await settleSnapshot(tester);

    // 关闭进行中，进度到 0.85：正文（含歌名）应已完全透明，
    // 只剩飞行封面继续收向迷你栏。
    edgeDragActive = true;
    playerRouteProgress.value = 0.85;
    await tester.pump();
    await tester.pump();

    final opacities = find
        .ancestor(of: find.text('测试歌曲名称'), matching: find.byType(Opacity))
        .evaluate()
        .map((element) => (element.widget as Opacity).opacity)
        .toList();
    expect(opacities, contains(0.0), reason: '关闭到 0.85 时正文必须整体淡出，不能只有封面在动');

    // 飞行封面仍在场（负责从大封面收向迷你栏）。
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget.runtimeType.toString() == '_RouteArtworkMorphOverlay',
      ),
      findsOneWidget,
    );

    edgeDragActive = false;
    expect(tester.takeException(), isNull);
  });

  testWidgets('打开时位图接管不把整页压暗再淡入', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 打开到 0.4 就停住：此时实时正文已被位图接管压到 1%，位图必须是全亮的。
    playerRouteProgress.value = 0.4;
    await tester.pumpWidget(harness());
    for (var i = 0; i < 20; i++) {
      await tester.pump();
    }

    final snapshot = tester
        .widgetList<RawImage>(
          find.descendant(
            of: find.byType(PlayerScreen),
            matching: find.byType(RawImage),
          ),
        )
        .where((widget) => widget.image != null);
    if (snapshot.isEmpty) return; // 测试环境抓不到 layer 时走实时正文，跳过
    final opacity = tester
        .widget<Opacity>(
          find
              .ancestor(
                of: find.byWidget(snapshot.first),
                matching: find.byType(Opacity),
              )
              .first,
        )
        .opacity;
    expect(opacity, 1.0, reason: '位图接管时必须全亮；跟着 contentOpacity 会是 0，整页闪一下再淡回来');

    // 交错淡入也不该在抓图后回退：标题/歌名要一直处在终态。
    final stagger = find.ancestor(
      of: find.text('测试歌曲名称'),
      matching: find.byType(Opacity),
    );
    final staggerOpacities = tester
        .widgetList<Opacity>(stagger)
        .map((widget) => widget.opacity)
        .toList();
    expect(staggerOpacities, isNot(contains(0.0)), reason: '打开阶段控件不能先消失再淡入');
    expect(tester.takeException(), isNull);
  });

  testWidgets('打开时无位图正文随进度淡入，不首帧落位', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 慢回读设备（真机常见）：抓图迟迟不回或翻成 failed，打开全程没有位图，
    // 实时正文是唯一画面。旧代码这一支写死 1.0，首帧整页就全亮落位——顶栏
    // 「正在播放」先于 morph 成形出现。现在正文应随进度淡入。
    playerRouteProgress.value = 0.2;
    await tester.pumpWidget(harness());
    await settleSnapshot(tester);

    // 若意外抓到了位图，说明走的是位图接管路径，本测试前提（无位图）不成立。
    final hasBitmap = tester
        .widgetList<RawImage>(
          find.descendant(
            of: find.byType(PlayerScreen),
            matching: find.byType(RawImage),
          ),
        )
        .any((widget) => widget.image != null);
    if (hasBitmap) return;

    double minBodyOpacity() => find
        .ancestor(of: find.text('测试歌曲名称'), matching: find.byType(Opacity))
        .evaluate()
        .map((element) => (element.widget as Opacity).opacity)
        .reduce((a, b) => a < b ? a : b);

    expect(
      minBodyOpacity(),
      lessThanOrEqualTo(0.05),
      reason: '进度 0.2 时正文应几乎不可见（淡入下限 1%），不能首帧全亮落位',
    );

    // 进度走完：正文应已浮现。
    playerRouteProgress.value = 0.95;
    await tester.pump();
    await tester.pump();
    expect(
      minBodyOpacity(),
      greaterThanOrEqualTo(0.9),
      reason: '进度 0.95 时正文应基本浮现',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('关到一半时位图与 chrome 一起淡出', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    playerRouteProgress.value = 1.0;
    await tester.pumpWidget(harness());
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }

    edgeDragActive = true;
    playerRouteProgress.value = 0.5;
    await tester.pump();
    await tester.pump();

    final opacities = find
        .ancestor(of: find.text('测试歌曲名称'), matching: find.byType(Opacity))
        .evaluate()
        .map((element) => (element.widget as Opacity).opacity)
        .toList();
    expect(opacities, contains(0.0), reason: '关闭中正文应已淡出');
    edgeDragActive = false;
    expect(tester.takeException(), isNull);
  });

  testWidgets('首次下滑关闭时飞行封面全程留在屏幕内', (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    playerRouteProgress.value = 1.0;
    await tester.pumpWidget(harness());
    await settleSnapshot(tester);

    // 先从左缘起手右滑（EdgeSwipeDismiss 也在监听横向手势），
    // 再垂直往下拖：这是「首次下滑」最容易撞上 morph 记账错位的路径。
    edgeDragActive = true;
    await tester.pump();
    edgeDragActive = false;
    await tester.pump();

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PlayerScreen)),
    );
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, 36));
      await tester.pump(const Duration(milliseconds: 16));

      final flight = find.byKey(const ValueKey('full-player-flight-artwork'));
      if (flight.evaluate().isEmpty) continue;
      final box = tester.renderObject<RenderBox>(flight);
      final rect = box.localToGlobal(Offset.zero) & box.size;
      expect(
        rect.left,
        greaterThanOrEqualTo(-1),
        reason: '关闭过程中封面不能跑到屏幕左侧之外（rect=$rect）',
      );
      expect(
        rect.right,
        lessThanOrEqualTo(420 + 1),
        reason: '关闭过程中封面不能跑到屏幕右侧之外（rect=$rect）',
      );
    }
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
  });

  test('飞行封面终点不用屏幕外的记录值', () {
    // `_recordMorphTargets` 只在封面页可见时记录 `_artworkKey`；切到歌词页
    // 后 PageView 会把封面页平移到屏幕左侧，坐标变负。源码护栏：两条规则
    // 都必须在，否则首次下滑关闭会让封面飞出屏幕左边。
    final source = File(
      'lib/features/player/presentation/player_screen.dart',
    ).readAsStringSync();
    final start = source.indexOf('void _recordMorphTargets()');
    expect(start, greaterThan(0));
    final end = source.indexOf('bool _isSaneArtworkRect', start);
    final block = source.substring(start, end);
    expect(block, contains('if (_currentPage == 0)'), reason: '只在封面页记录封面矩形');
    expect(block, contains('_isSaneArtworkRect'), reason: '记录到的矩形必须过屏内与正方形校验');
  });

  test('播放队列面板用弹层档模糊，并单独采样背景', () {
    final source = File(
      'lib/features/player/presentation/player_screen.dart',
    ).readAsStringSync();
    final start = source.indexOf('void showPlaybackQueue(');
    expect(start, greaterThan(0));
    final end = source.indexOf('class _PlaybackQueueSheet ', start);
    final block = source.substring(start, end < 0 ? source.length : end);

    expect(block, contains('style: AppGlassStyle.sheet'));
    expect(block, contains('blurBehind: true'));
    expect(block, contains('shareBackdrop: false'));
    expect(block, isNot(contains('style: AppGlassStyle.regular')));
  });
}
