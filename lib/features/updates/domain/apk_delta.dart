import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// KZD1 + 旧 APK 的 SHA-256，随后为大端 (offset, length) 记录。
/// offset 为 0xffffffff 时紧跟 length 字节新数据，否则从原 APK 复制。
const deltaMagic = 0x4b5a4431;
const literalOffset = 0xffffffff;

/// 在后台 isolate 执行。限制输出长度，逐块合成，调用方再校验完整 APK 摘要。
Future<void> applyApkDelta(File base, File patch, File output, int size) async {
  const invalid = FormatException('Invalid APK delta');
  final digest = await sha256.bind(base.openRead()).first;
  final files = <RandomAccessFile>[];
  try {
    final input = patch.openSync();
    files.add(input);
    final header = input.readSync(36);
    if (header.length != 36 ||
        ByteData.sublistView(header).getUint32(0) != deltaMagic ||
        Digest(header.sublist(4)) != digest) {
      throw invalid;
    }
    final old = base.openSync();
    files.add(old);
    final target = output.openSync(mode: FileMode.write);
    files.add(target);
    final buffer = Uint8List(128 * 1024);
    var written = 0;
    var records = 0;
    while (written < size) {
      final record = ByteData.sublistView(input.readSync(8));
      if (record.lengthInBytes != 8 || ++records > 1000000) throw invalid;
      final offset = record.getUint32(0);
      var count = record.getUint32(4);
      if (count == 0 || written + count > size) throw invalid;
      final source = offset == literalOffset ? input : old;
      if (source == old) old.setPositionSync(offset);
      while (count > 0) {
        final n = source.readIntoSync(buffer, 0, min(buffer.length, count));
        if (n == 0) throw invalid;
        target.writeFromSync(buffer, 0, n);
        written += n;
        count -= n;
      }
    }
    if (input.positionSync() != input.lengthSync()) throw invalid;
  } finally {
    for (final file in files.reversed) {
      file.closeSync();
    }
  }
}
