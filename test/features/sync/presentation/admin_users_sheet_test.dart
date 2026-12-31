import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/koyze_sheet.dart';
import 'package:koyze/features/sync/presentation/admin_users_sheet.dart';

import '../../../test_helpers/icon_finder.dart';

// FxIconButton exposes its tooltip through Semantics on Cupertino.
Finder _tooltip(String label) => find.byWidgetPredicate(
  (widget) => widget is Semantics && widget.properties.tooltip == label,
);

Future<void> _open(
  WidgetTester tester, {
  int count = 2,
  Future<void> Function(int)? onDelete,
  Future<void> Function(String, String)? onCreate,
}) async {
  await tester.pumpWidget(
    CupertinoApp(
      home: Builder(
        builder: (context) => CupertinoButton(
          onPressed: () => showKoyzeSheet<String>(
            context: context,
            isScrollControlled: true,
            builder: (_) => AdminUsersSheet(
              users: [
                for (var i = 1; i <= count; i++)
                  {
                    'id': i,
                    'username': 'name$i',
                    'role': i == 1 ? 'admin' : 'user',
                  },
              ],
              onCreate: onCreate ?? (_, _) async {},
              onDelete: onDelete ?? (_) async {},
            ),
          ),
          child: const Text('Open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('短列表按内容撑高，管理员没有删除入口，普通用户可以删除', (tester) async {
    final deleted = <int>[];
    await _open(tester, onDelete: (id) async => deleted.add(id));
    expect(tester.getSize(find.byType(AdminUsersSheet)).height, lessThan(250));
    expect(find.text('Admin · id=1'), findsOneWidget);
    expect(_tooltip('Delete name1'), findsNothing);
    expect(findKoyzeIcon(CupertinoIcons.trash), findsOneWidget);
    await tester.tap(find.text('name1'));
    await tester.pumpAndSettle();
    expect(deleted, isEmpty);
    await tester.tap(_tooltip('Delete name2'));
    await tester.pumpAndSettle();
    expect(deleted, [2]);
    expect(find.byType(AdminUsersSheet), findsNothing);
  });

  testWidgets('横屏长列表滚动时保留标题和新建入口', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(740, 320);
    addTearDown(tester.view.reset);
    await _open(tester, count: 40);
    final title = tester.getRect(find.text('Users'));
    await tester.scrollUntilVisible(find.text('name40'), 220);
    await tester.pumpAndSettle();
    expect(_tooltip('Delete name40').hitTestable(), findsOneWidget);
    expect(tester.getRect(find.text('Users')), title);
    expect(_tooltip('New user').hitTestable(), findsOneWidget);
  });

  testWidgets('空列表仍可从标题栏新建用户', (tester) async {
    final created = <String>[];
    await _open(
      tester,
      count: 0,
      onCreate: (name, _) async => created.add(name),
    );
    expect(find.text('No data'), findsOneWidget);
    await tester.tap(_tooltip('New user'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(CupertinoTextField).first, '  melody  ');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pump();
    tester.testTextInput.enterText('example');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(created, ['melody']);
    expect(find.byType(AdminUsersSheet), findsNothing);
  });
}
