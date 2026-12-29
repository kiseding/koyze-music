import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/theme/glass_config.dart';
import 'package:koyze/core/widgets/compact_high_resolution_scale.dart';
import 'package:koyze/core/widgets/favorite_button.dart';
import 'package:koyze/core/widgets/koyze_icon.dart';
import 'package:koyze/core/widgets/koyze_song_tile.dart';
import 'package:koyze/core/widgets/koyze_swipe_action_tile.dart';
import 'package:koyze/core/widgets/pressable.dart';
import 'package:koyze/core/widgets/route_entrance_gate.dart';
import 'package:koyze/features/home/presentation/independent_side_rail.dart';
import 'package:koyze/features/player/domain/music_item.dart';

class _StateIdentityProbe extends StatefulWidget {
  const _StateIdentityProbe({required this.onInit});

  final VoidCallback onInit;

  @override
  State<_StateIdentityProbe> createState() => _StateIdentityProbeState();
}

class _StateIdentityProbeState extends State<_StateIdentityProbe> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

void main() {
  final sampleSong = MusicItem(
    id: 'perf-song-1',
    name: '晴天',
    singer: '周杰伦',
    album: '叶惠美',
    duration: const Duration(minutes: 4, seconds: 29),
    source: 'test',
  );

  testWidgets('KoyzeSongTile 未点击时不挂载脉冲动画层，按下松开不重建行内子内容', (
    tester,
  ) async {
    var titleBuilds = 0;
    var tapped = 0;

    await tester.pumpWidget(
      ProviderScope(
        child: CupertinoApp(
          home: CupertinoPageScaffold(
            child: KoyzeSongTile(
              song: sampleSong,
              isPlaying: false,
              showArtwork: false,
              titleWidget: Builder(
                builder: (context) {
                  titleBuilds++;
                  return const Text('晴天');
                },
              ),
              onTap: () => tapped++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(titleBuilds, 1);
    expect(find.byKey(const ValueKey('song-play-feedback-flash')), findsNothing);

    // 模拟手指按下后拖拽（列表起滚）：不应触发整个 KoyzeSongTile 重建。
    final gesture = await tester.startGesture(tester.getCenter(find.text('晴天')));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(titleBuilds, 1);

    // 真正点击播放后，按需创建脉冲控制器并显示反馈层。
    await tester.tap(find.text('晴天'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(tapped, 1);
    expect(
      find.byKey(const ValueKey('song-play-feedback-flash')),
      findsOneWidget,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('song-play-feedback-flash')), findsNothing);
  });

  testWidgets('FavoriteButton 未点击时不额外包一层 ScaleTransition', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: CupertinoApp(
          home: CupertinoPageScaffold(
            child: FavoriteButton(song: sampleSong, isFavorite: false),
          ),
        ),
      ),
    );
    await tester.pump();

    // KoyzeIcon 自身未再被 FavoriteButton 额外包裹 ScaleTransition。
    final iconFinder = find.descendant(
      of: find.byType(FavoriteButton),
      matching: find.byType(KoyzeIcon),
    );
    expect(iconFinder, findsOneWidget);
    final scales = tester
        .widgetList<ScaleTransition>(
          find.ancestor(of: iconFinder, matching: find.byType(ScaleTransition)),
        )
        .length;
    expect(scales, lessThanOrEqualTo(1));
  });

  testWidgets('KoyzeSwipeActionTile 水平拖动时不重建 child 子树', (tester) async {
    var childBuilds = 0;
    await tester.pumpWidget(
      CupertinoApp(
        home: CupertinoPageScaffold(
          child: SizedBox(
            width: 360,
            height: 68,
            child: KoyzeSwipeActionTile(
              itemKey: 'row-1',
              actionLabel: '移除',
              onAction: () {},
              child: Builder(
                builder: (context) {
                  childBuilds++;
                  return const ColoredBox(
                    color: CupertinoColors.systemGrey5,
                    child: Center(child: Text('歌曲行')),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(childBuilds, 1);

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('歌曲行')),
    );
    await gesture.moveBy(const Offset(-50, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-30, 0));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(childBuilds, 1);
    expect(
      find.byKey(const ValueKey('koyze-swipe-action-button')),
      findsOneWidget,
    );
  });

  testWidgets('Pressable 按下与取消不重建 child 子树', (tester) async {
    var childBuilds = 0;
    await tester.pumpWidget(
      CupertinoApp(
        home: CupertinoPageScaffold(
          child: Pressable(
            onTap: () {},
            child: Builder(
              builder: (context) {
                childBuilds++;
                return const SizedBox(
                  width: 120,
                  height: 44,
                  child: Center(child: Text('按钮')),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(childBuilds, 1);

    final gesture = await tester.startGesture(tester.getCenter(find.text('按钮')));
    await tester.pump();
    await gesture.cancel();
    await tester.pumpAndSettle();

    expect(childBuilds, 1);
  });

  testWidgets('RouteEntranceGate 对已落定路由中新挂载的列表行同步放行', (tester) async {
    final showSecond = ValueNotifier<bool>(false);
    addTearDown(showSecond.dispose);
    bool? secondFirstBuildSettled;

    await tester.pumpWidget(
      CupertinoApp(
        home: CupertinoPageScaffold(
          child: Column(
            children: [
              RouteEntranceGate(
                builder: (context, settled) => Text('first:$settled'),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: showSecond,
                builder: (context, visible, _) {
                  if (!visible) return const SizedBox.shrink();
                  return RouteEntranceGate(
                    builder: (context, settled) {
                      secondFirstBuildSettled ??= settled;
                      return Text('second:$settled');
                    },
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('first:true'), findsOneWidget);

    showSecond.value = true;
    await tester.pump();
    expect(secondFirstBuildSettled, isTrue);
    expect(find.text('second:true'), findsOneWidget);
  });

  test('GlassEffectConfig 复用静态合并 Listenable 实例', () {
    expect(
      identical(
        GlassEffectConfig.opacityBlurListenable,
        GlassEffectConfig.opacityBlurListenable,
      ),
      isTrue,
    );
    expect(
      identical(
        GlassEffectConfig.opacityBlurLiquidScrollListenable,
        GlassEffectConfig.opacityBlurLiquidScrollListenable,
      ),
      isTrue,
    );
  });

  testWidgets('CompactHighResolutionFrame 切换缩放倍率时不卸载重建子树状态', (tester) async {
    tester.view.physicalSize = const Size(1920, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var initCount = 0;
    Widget buildApp(LandscapeUiScale scale) => CupertinoApp(
      home: CompactHighResolutionFrame(
        landscapeScale: scale,
        child: _StateIdentityProbe(onInit: () => initCount++),
      ),
    );

    await tester.pumpWidget(buildApp(LandscapeUiScale.x10));
    await tester.pump();
    expect(initCount, 1);

    await tester.pumpWidget(buildApp(LandscapeUiScale.x15));
    await tester.pump();
    expect(initCount, 1);

    await tester.pumpWidget(buildApp(LandscapeUiScale.x10));
    await tester.pump();
    expect(initCount, 1);
  });

  testWidgets('IndependentSideRail 横竖屏旋转时保留内容子树状态并平滑过渡', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    var initCount = 0;
    await tester.pumpWidget(
      ProviderScope(
        child: CupertinoApp(
          builder: (context, child) =>
              IndependentSideRail(child: child ?? const SizedBox.shrink()),
          home: _StateIdentityProbe(onInit: () => initCount++),
        ),
      ),
    );
    await tester.pump();
    expect(initCount, 1);
    expect(find.text('Koyze'), findsNothing);

    // 旋转到横屏：保留内容状态，并在过渡过程中平滑显示侧栏。
    tester.view.physicalSize = const Size(844, 390);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(initCount, 1);
    expect(find.text('Koyze'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(initCount, 1);

    // 旋转回竖屏：同样不重建内容子树。
    tester.view.physicalSize = const Size(390, 844);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(initCount, 1);
  });
}
