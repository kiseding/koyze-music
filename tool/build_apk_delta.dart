import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'package:koyze/features/updates/domain/apk_delta.dart';

// 按内容分块，插入字节或 ZIP 条目位置变化后仍能匹配后面的未修改内容。
Iterable<Uint8List> _chunks(Uint8List bytes) sync* {
  var start = 0;
  var hash = 0;
  for (var i = 0; i < bytes.length; i++) {
    hash = ((hash << 1) + (bytes[i] * 0x9e3779b1)) & 0xffffffff;
    final length = i + 1 - start;
    if (length >= 32768 || (length >= 2048 && (hash & 8191) == 0)) {
      yield Uint8List.sublistView(bytes, start, i + 1);
      start = i + 1;
    }
  }
  if (start < bytes.length) yield Uint8List.sublistView(bytes, start);
}

Future<void> buildDelta(File base, File target, File patch) async {
  final old = base.readAsBytesSync();
  final next = target.readAsBytesSync();
  final offsets = {
    for (final chunk in _chunks(old))
      sha256.convert(chunk): chunk.offsetInBytes,
  };
  final output = patch.openWrite();
  output.add((ByteData(4)..setUint32(0, deltaMagic)).buffer.asUint8List());
  output.add(sha256.convert(old).bytes);
  for (final chunk in _chunks(next)) {
    final offset = offsets[sha256.convert(chunk)] ?? literalOffset;
    output.add(
      (ByteData(8)
            ..setUint32(0, offset)
            ..setUint32(4, chunk.length))
          .buffer
          .asUint8List(),
    );
    if (offset == literalOffset) output.add(chunk);
  }
  await output.close();
}

Future<void> main(List<String> args) async {
  final base = File(args[0]);
  final target = File(args[1]);
  final patch = File(args[2]);
  final check = File('${patch.path}.verify');
  try {
    await buildDelta(base, target, patch);
    final size = target.lengthSync();
    if (patch.lengthSync() >= size * 0.9) {
      patch.deleteSync();
      return;
    }
    await applyApkDelta(base, patch, check, size);
    if (await sha256.bind(check.openRead()).first !=
        await sha256.bind(target.openRead()).first) {
      throw StateError('APK delta verification failed');
    }
  } catch (_) {
    if (patch.existsSync()) patch.deleteSync();
    rethrow;
  } finally {
    if (check.existsSync()) check.deleteSync();
  }
}
