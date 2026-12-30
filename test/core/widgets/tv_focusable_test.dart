import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/koyze_menu.dart';
import 'package:koyze/core/widgets/pressable.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';
import 'package:koyze/core/widgets/tv_focusable.dart';

void main() {
  testWidgets('TvFocusable responds to remote select, enter, and context menu', (
    tester,
  ) async {
    var tapped = 0;
    Offset? contextPos;

    await tester.pumpWidget(
      CupertinoApp(
        home: DesktopShellScope(
          isDesktopShell: true,
          isTv: true,
          child: Center(
            child: TvFocusable(
              autofocus: true,
              onTap: () => tapped++,
              onContextMenu: (pos) => contextPos = pos,
              child: const SizedBox(width: 120, height: 48, child: Text('Item')),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(tapped, 1);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(tapped, 2);

    await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonA);
    await tester.pump();
    expect(tapped, 3);

    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pump();
    expect(contextPos, isNotNull);
  });

  testWidgets('TvFocusable hides TV focus ring in desktop non-TV mode', (
    tester,
  ) async {
    final node = FocusNode();
    addTearDown(node.dispose);

    await tester.pumpWidget(
      CupertinoApp(
        home: DesktopShellScope(
          isDesktopShell: true,
          isTv: false,
          child: Center(
            child: TvFocusable(
              focusNode: node,
              onTap: () {},
              child: const SizedBox(width: 100, height: 40),
            ),
          ),
        ),
      ),
    );
    node.requestFocus();
    await tester.pump();

    final box = tester.widget<DecoratedBox>(
      find.descendant(
        of: find.byType(TvFocusable),
        matching: find.byType(DecoratedBox),
      ),
    );
    expect(box.decoration, const BoxDecoration());
  });

  testWidgets('Pressable fires on first click in desktop mode without swallowing tap', (
    tester,
  ) async {
    var tapped = 0;

    await tester.pumpWidget(
      CupertinoApp(
        home: DesktopShellScope(
          isDesktopShell: true,
          isTv: false,
          child: Center(
            child: Pressable(
              onTap: () => tapped++,
              child: const SizedBox(width: 48, height: 48, child: Text('Close')),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Close'));
    await tester.pump();
    expect(tapped, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('showKoyzeMenu propagates isTv and activates menu tile via select', (
    tester,
  ) async {
    String? picked;

    await tester.pumpWidget(
      CupertinoApp(
        home: DesktopShellScope(
          isDesktopShell: true,
          isTv: true,
          child: Builder(
            builder: (context) => Center(
              child: CupertinoButton(
                onPressed: () async {
                  picked = await showKoyzeMenu<String>(
                    context: context,
                    anchor: const Rect.fromLTWH(200, 120, 40, 40),
                    items: const [
                      PopupMenuItem<String>(value: 'play', child: Text('立即播放')),
                      PopupMenuItem<String>(value: 'fav', child: Text('收藏')),
                    ],
                  );
                },
                child: const Text('Open Menu'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Menu'));
    await tester.pumpAndSettle();

    expect(find.text('立即播放'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    expect(picked, 'play');
  });
}
