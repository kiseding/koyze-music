import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/widgets/koyze_menu.dart';
import 'package:koyze/features/sync/presentation/sync_server_field.dart';

void main() {
  testWidgets('bare domain, full URL paste, manual entry and scheme switches', (
    tester,
  ) async {
    var address = '';
    await tester.pumpWidget(
      CupertinoApp(
        home: CupertinoPageScaffold(child: SizedBox(
            width: 255,
            child: SyncServerField(
              initialAddress: '',
              onChanged: (value) => address = value,
              onSubmitted: () {},
            ),
          ),
        ),
      ),
    );
    final field = find.byType(CupertinoTextField);
    Future<void> select(String text) async {
      await tester.tap(find.byType(KoyzePopupMenuButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text).last);
      await tester.pumpAndSettle();
    }

    await tester.enterText(field, 'sync.example.org:8443/base');
    expect(address, 'https://sync.example.org:8443/base');
    await tester.enterText(field, ' HTTP://192.168.1.10:8787/ ');
    await tester.pump();
    expect(address, 'http://192.168.1.10:8787/');
    expect(
      tester.widget<CupertinoTextField>(field).controller!.text,
      '192.168.1.10:8787/',
    );
    await select('None');
    expect(address, '192.168.1.10:8787/');
    await tester.enterText(field, 'https://sync.example.org');
    expect(address, 'https://sync.example.org');
    expect(tester.widget<CupertinoTextField>(field).controller!.text, address);
    await select('http://');
    expect(address, 'http://sync.example.org');
    await tester.enterText(field, '');
    expect(address, isEmpty);
  });
}
