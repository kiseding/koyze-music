import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/storage/portable_mode.dart';

void main() {
  test('concurrent portable writes keep existing and new preferences', () async {
    final dir = await Directory.systemTemp.createTemp('koyze-prefs');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/config.json';
    await File(path).writeAsString('{"flutter.old":true}');
    final store = PortablePreferencesStore(path);
    await Future.wait([
      for (var i = 0; i < 24; i++) store.setValue('Int', 'flutter.$i', i),
    ]);
    expect(await PortablePreferencesStore(path).getAll(), {
      'flutter.old': true,
      for (var i = 0; i < 24; i++) 'flutter.$i': i,
    });
    expect(File('$path.part').existsSync(), isFalse);
  });

  test('null JSON values do not wipe sibling portable preferences', () async {
    final dir = await Directory.systemTemp.createTemp('koyze-prefs-null');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/config.json';
    await File(path).writeAsString('{"flutter.keep":"ok","flutter.bad":null}');
    final store = PortablePreferencesStore(path);
    expect(await store.getAll(), {'flutter.keep': 'ok'});
  });
}
