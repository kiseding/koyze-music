import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/features/lyric/domain/lyric.dart';
import 'package:koyze/features/lyric/presentation/lyric_provider.dart';
import 'package:koyze/features/lyric/presentation/lyric_view.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/player/presentation/player_provider.dart';
import 'package:koyze/features/settings/presentation/settings_provider.dart';

void main() {
  testWidgets('shows loading state while the current lyric request is pending',
      (tester) async {
    final pending = Completer<Lyrics>();
    await _pumpView(tester, (_) => pending.future);

    expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
    expect(find.text('Loading lyrics'), findsOneWidget);
    expect(find.text('No lyrics'), findsNothing);
  });

  testWidgets('shows safe actionable error without exposing exception details',
      (tester) async {
    await _pumpView(
      tester,
      (_) => Future<Lyrics>.error(
        StateError('Authorization: Bearer secret-token'),
      ),
    );
    await tester.pump();

    expect(find.text('Could not load lyrics'), findsOneWidget);
    expect(find.text('Check the connection and try again'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
    expect(find.textContaining('secret-token'), findsNothing);
    expect(find.textContaining('Authorization'), findsNothing);
  });

  testWidgets('shows the existing empty state when loading returns no lyrics',
      (tester) async {
    await _pumpView(tester, (_) async => Lyrics.empty());
    await tester.pump();

    expect(find.text('No lyrics'), findsOneWidget);
    expect(find.text('Search lyrics'), findsOneWidget);
    expect(find.text('Could not load lyrics'), findsNothing);
  });

  testWidgets('error retry starts the injected loader and renders its result',
      (tester) async {
    final retried = Completer<Lyrics>();
    var calls = 0;
    await _pumpView(tester, (_) {
      if (calls++ == 0) {
        return Future<Lyrics>.error(StateError('first failure'));
      }
      return retried.future;
    });
    await tester.pump();

    await tester.tap(find.text('Retry'));
    await tester.pump();

    expect(calls, 2);
    expect(find.text('Loading lyrics'), findsOneWidget);

    retried.complete(_lyrics('retry success'));
    await tester.pump();

    expect(find.text('retry success'), findsOneWidget);
    expect(find.text('Could not load lyrics'), findsNothing);
  });

  testWidgets('手动上下滚动歌词时清除景深虚化并提高远行清晰度，点选后恢复', (tester) async {
    final lines = [
      for (var i = 0; i < 16; i++)
        LyricLine(time: Duration(seconds: i * 4), text: '第 $i 行歌词'),
    ];
    final sought = <Duration>[];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentMusicProvider.overrideWithValue(_music('scroll-song')),
          currentLineIndexProvider.overrideWithValue(0),
          timedLineIndexProvider.overrideWithValue(0),
          playerPositionProvider.overrideWith(PositionNotifier.new),
          lyricLoaderProvider.overrideWithValue(
            (_) async => Lyrics(raw: 'scroll-lyrics', lines: lines),
          ),
          lyricBlurProvider.overrideWith(() => _FixedLyricBlurNotifier(1.0)),
          seekProvider.overrideWithValue((position) async {
            sought.add(position);
          }),
        ],
        child: const CupertinoApp(
          home: CupertinoPageScaffold(child: LyricView(isFullScreen: true)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 静止跟唱态：远离当前行的歌词带有 ImageFiltered 景深虚化。
    expect(find.byType(ImageFiltered), findsWidgets);

    // 手动向上拖动歌词列表查看后面的歌词：虚化必须立即清除，远行歌词保持高可读性。
    await tester.drag(find.byType(ListView), const Offset(0, -340));
    await tester.pumpAndSettle();

    expect(
      find.byType(ImageFiltered),
      findsNothing,
      reason: '手动滚动浏览歌词时不应被景深虚化糊住',
    );
    final distantFinder = find.text('第 8 行歌词');
    expect(distantFinder, findsOneWidget);
    final distantStyle = tester
        .widget<AnimatedDefaultTextStyle>(
          find
              .ancestor(
                of: distantFinder,
                matching: find.byType(AnimatedDefaultTextStyle),
              )
              .first,
        )
        .style;
    expect(
      distantStyle.color!.a,
      greaterThanOrEqualTo(0.70),
      reason: '手动滚动时远行歌词也应清晰可见，不能淡到看不清',
    );

    // 点击远行歌词跳转后立刻退出手动浏览态并恢复景深虚化。
    await tester.tap(distantFinder);
    await tester.pumpAndSettle();
    expect(sought, [const Duration(seconds: 32)]);
    expect(find.byType(ImageFiltered), findsWidgets);

    // 显式卸载以取消内部倒计时器。
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('手动滚动歌词时启用 iOS 滚轮选中条、3D 透视变换、磁吸对齐并支持点时间胶囊跳转', (
    tester,
  ) async {
    final lines = [
      for (var i = 0; i < 20; i++)
        LyricLine(time: Duration(seconds: i * 5), text: '滚轮第 $i 行歌词'),
    ];
    final sought = <Duration>[];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          currentMusicProvider.overrideWithValue(_music('wheel-song')),
          currentLineIndexProvider.overrideWithValue(0),
          timedLineIndexProvider.overrideWithValue(0),
          playerPositionProvider.overrideWith(PositionNotifier.new),
          lyricLoaderProvider.overrideWithValue(
            (_) async => Lyrics(raw: 'wheel-lyrics', lines: lines),
          ),
          seekProvider.overrideWithValue((position) async {
            sought.add(position);
          }),
        ],
        child: const CupertinoApp(
          home: CupertinoPageScaffold(child: LyricView(isFullScreen: true)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 静止跟唱态不显示滚轮选中条与跳转胶囊。
    expect(find.byKey(const ValueKey('lyric-wheel-selection-band')), findsNothing);
    expect(find.byKey(const ValueKey('lyric-wheel-seek-chip')), findsNothing);

    // 手动拖动一段非整行高度的距离，松手后应通过
    // _LyricWheelSnapPhysics 自动吸附到最近的整行偏移（itemExtent * k）。
    final listView = tester.widget<ListView>(find.byType(ListView));
    final extent = listView.itemExtent!;
    // 800dp 宽屏下歌词阅读版心应控制在 540dp 内且字号行高阶梯放大。
    expect(tester.getSize(find.byType(ListView)).width, closeTo(540.0, 0.5));
    expect(extent, greaterThan(64.0));

    await tester.drag(find.byType(ListView), const Offset(0, -355));
    await tester.pumpAndSettle();

    final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
    final offset = scrollable.position.pixels;
    final remainder = offset % extent;
    final distanceToGrid = remainder < extent / 2
        ? remainder
        : extent - remainder;
    expect(
      distanceToGrid,
      lessThan(0.5),
      reason: '松手后必须自动磁吸到最近整行歌词，实际 offset=$offset extent=$extent',
    );

    expect(
      find.byKey(const ValueKey('lyric-wheel-selection-band')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('lyric-wheel-seek-chip')),
      findsOneWidget,
    );

    // 至少存在带 3D 透视 entry(3, 2) > 0 的 Transform。
    final wheelTransforms = tester.widgetList<Transform>(find.byType(Transform)).where(
      (t) => t.transform.entry(3, 2) > 0,
    );
    expect(wheelTransforms, isNotEmpty);

    // 点选时间胶囊直接跳转到选中行并退出滚轮态。
    await tester.tap(find.byKey(const ValueKey('lyric-wheel-seek-chip')));
    await tester.pumpAndSettle();
    expect(sought, hasLength(1));
    expect(sought.single, greaterThan(Duration.zero));
    expect(find.byKey(const ValueKey('lyric-wheel-selection-band')), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _FixedLyricBlurNotifier extends LyricBlurNotifier {
  _FixedLyricBlurNotifier(this.initial);

  final double initial;

  @override
  double build() => initial;
}

Future<void> _pumpView(WidgetTester tester, LyricLoader loader) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        currentMusicProvider.overrideWithValue(_music('A')),
        currentLineIndexProvider.overrideWithValue(-1),
        playerPositionProvider.overrideWith(PositionNotifier.new),
        lyricLoaderProvider.overrideWithValue(loader),
      ],
      child: const CupertinoApp(
        home: CupertinoPageScaffold(child: LyricView()),
      ),
    ),
  );
}

MusicItem _music(String id) => MusicItem(
      id: id,
      name: id,
      singer: 'artist',
      source: 'tx',
      platform: 'tx',
    );

Lyrics _lyrics(String value) => Lyrics(
      raw: value,
      lines: [LyricLine(time: Duration.zero, text: value)],
    );
