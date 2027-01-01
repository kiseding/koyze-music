import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:koyze/core/card_expand.dart';
import 'package:koyze/core/page_transition_style.dart';
import 'package:koyze/core/player_route_progress.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';

/// 打开全屏播放器时，进度桥不允许被"提前宣布已经全屏"。
///
/// HeroController 每次 push 都会把目标路由临时 offstage 一帧去量 Hero 位置，
/// 这期间 `ModalRoute` 的动画代理被换成 `kAlwaysCompleteAnimation`
/// （value 恒为 1.0）。如果进度桥把这一帧的 1.0 当真写进
/// [playerRouteProgress]，播放器正文的 morph 会瞬间跳到全屏态再被拉回，
/// 展开途中闪一下。进度必须等路由真实动画代理回来再同步。
void main() {
  tearDown(() {
    playerRouteProgress.value = 0;
    playerRouteDismissLocked = false;
  });

  const shell = Color(0xFFB8D4FF);

  testWidgets('收回迷你播放器时，毛玻璃底页和遮罩的四角一起裁剪', (tester) async {
    await tester.binding.setSurfaceSize(const Size(400, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final key = GlobalKey();
    for (final depth in [0.9, 0.5, 0.2, 0.0]) {
      await tester.pumpWidget(
        Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 400,
              height: 860,
              child: playerUnderlaySurface(
                depth: depth,
                targetRadius: kClosingCornerRadius,
                desktopWindow: false,
                background: const Color(0xffffffff),
                scrim: Color.fromRGBO(0, 0, 0, depth * .14),
                child: BackdropFilter(
                  filter: ui.ImageFilter.blur(sigmaX: 4, sigmaY: 4),
                  child: const ColoredBox(color: shell),
                ),
              ),
            ),
          ),
        ),
      );
      final clip = tester.widget<ClipRRect>(
        find.byKey(const ValueKey('player-underlay-window')),
      );
      expect(
        clip.clipBehavior,
        depth == 0 ? Clip.none : Clip.antiAliasWithSaveLayer,
      );
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final pixels = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        return data!;
      });
      int red(int x, int y) => pixels!.getUint8((y * 400 + x) * 4);
      // 取缩放矩形内侧第一颗完整像素，避开圆弧的抗锯齿过渡带。
      final dx = (400 * .03 * depth).ceil();
      final dy = (860 * .03 * depth).ceil();
      for (final x in [dx, 399 - dx]) {
        for (final y in [dy, 859 - dy]) {
          expect(red(x, y), depth == 0 ? 184 : 255, reason: '$depth ($x,$y)');
        }
      }
      expect(red(200, dy), lessThan(200));
    }
  });

  test('player underlay depth follows route progress in both directions', () {
    expect(playerUnderlayDepth(0), 0);
    expect(playerUnderlayDepth(0.5), 0.5);
    expect(playerUnderlayDepth(1), 1);
    expect(playerUnderlayDepth(-1), 0);
    expect(playerUnderlayDepth(2), 1);
  });

  testWidgets(
    'route progress bridge synchronizes after an offstage first frame',
    (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final navigatorKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        CupertinoApp(
          navigatorKey: navigatorKey,
          home: const CupertinoPageScaffold(child: ColoredBox(color: shell)),
        ),
      );
      await tester.pump();

      unawaited(navigatorKey.currentState!.push(_PlayerLikeRoute()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 240));
      expect(playerRouteProgress.value, 1.0);
      expect(tester.takeException(), isNull);
    },
  );

  test('根壳层不跟随播放器进度移动或淡出 Tab 栏', () {
    // Tab 栏曾在进度最后 8% 里被上移并淡出：220ms 的转场只留约两帧给这段，
    // 看起来就是顶部 Tab 栏「唰」地闪一下消失。主壳不能用播放器进度驱动
    // 顶栏的位移或透明度，展开/收拢交给播放器路由自己。
    final source = File(
      'lib/features/home/presentation/main_scaffold.dart',
    ).readAsStringSync();
    expect(
      source,
      isNot(contains('playerRouteProgress')),
      reason: '主壳仍在监听播放器进度',
    );
    expect(
      source,
      isNot(contains('chromeOpacity')),
      reason: '主壳仍在按进度淡出 chrome',
    );
    expect(source, isNot(contains('tabPush')), reason: '主壳仍在按进度上移 Tab 栏');
  });

  for (final style in PageTransitionStyle.values) {
    testWidgets(
      'pushing and popping a subpage ($style) above player keeps playerRouteProgress at 1.0',
      (tester) async {
        final previousStyle = activePageTransitionStyle;
        activePageTransitionStyle = style;
        addTearDown(() {
          activePageTransitionStyle = previousStyle;
          debugResetCardExpandOrigins();
        });

        final navKey = GlobalKey<NavigatorState>();
        final router = GoRouter(
          navigatorKey: navKey,
          initialLocation: '/',
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) => CupertinoPageScaffold(
                child: Center(
                  child: CupertinoButton(
                    onPressed: () => context.push('/player'),
                    child: const Text('OPEN_PLAYER'),
                  ),
                ),
              ),
            ),
            GoRoute(
              path: '/player',
              parentNavigatorKey: navKey,
              pageBuilder: (context, state) => _PlayerTestPage(
                key: state.pageKey,
                child: Builder(
                  builder: (context) => CupertinoPageScaffold(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Text('PLAYER_SCREEN'),
                          CupertinoButton(
                            onPressed: () => context.push('/artist?name=Jay'),
                            child: const Text('OPEN_ARTIST'),
                          ),
                          CupertinoButton(
                            onPressed: () => Navigator.maybePop(context),
                            child: const Text('CLOSE_PLAYER'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            GoRoute(
              path: '/artist',
              parentNavigatorKey: navKey,
              pageBuilder: (context, state) => expandablePage(
                state.pageKey,
                Builder(
                  builder: (context) => CupertinoPageScaffold(
                    child: Center(
                      child: CupertinoButton(
                        onPressed: () => Navigator.maybePop(context),
                        child: const Text('BACK_FROM_ARTIST'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );

        await tester.pumpWidget(
          CupertinoApp.router(
            routerConfig: router,
            builder: (context, child) =>
                DesktopShellScope(isDesktopShell: false, child: child!),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('OPEN_PLAYER'));
        await tester.pumpAndSettle();
        expect(playerRouteProgress.value, 1.0);

        await tester.tap(find.text('OPEN_ARTIST'));
        await tester.pumpAndSettle();
        expect(playerRouteProgress.value, 1.0);
        expect(find.text('BACK_FROM_ARTIST'), findsOneWidget);

        await tester.tap(find.text('BACK_FROM_ARTIST'));
        await tester.pumpAndSettle();
        expect(playerRouteProgress.value, 1.0);
        expect(find.text('PLAYER_SCREEN'), findsOneWidget);

        await tester.tap(find.text('CLOSE_PLAYER'));
        await tester.pumpAndSettle();
        expect(playerRouteProgress.value, 0.0);
        expect(find.text('OPEN_PLAYER'), findsOneWidget);
      },
    );
  }
}

class _PlayerTestPage extends Page<void> {
  const _PlayerTestPage({required this.child, super.key});

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) => _PlayerTestRoute(this);
}

class _PlayerTestRoute extends PageRoute<void> {
  _PlayerTestRoute(_PlayerTestPage page) : super(settings: page);

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => true;

  @override
  Color? get barrierColor => const Color(0x00000000);

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  bool get allowSnapshotting => false;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return (settings as _PlayerTestPage).child;
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return PlayerRouteProgressBridge(animation: animation, child: child);
  }
}

/// 复刻 app_router 里的播放器路由：透明、不 snapshot、220ms。
/// 正文换成纯色块——这一帧的问题出在进度回写，与播放器内容无关。
class _PlayerLikeRoute extends PageRoute<void> {
  _PlayerLikeRoute() : super(settings: const RouteSettings(name: '/player'));

  @override
  bool get opaque => false;

  @override
  bool get barrierDismissible => true;

  @override
  Color? get barrierColor => const Color(0x00000000);

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  bool get allowSnapshotting => false;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return const ColoredBox(color: Color(0xFF20242A));
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    return PlayerRouteProgressBridge(animation: curved, child: child);
  }
}
