import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

part 'download_container_tags.dart';

const downloadTagFormats = {
  '.mp3',
  '.aac',
  '.wav',
  '.flac',
  '.ogg',
  '.m4a',
  '.ape',
};
const _maxTag = 24 * 1024 * 1024;
typedef DownloadTagJob = ({
  String source,
  String target,
  String extension,
  Map<String, String> fields,
  Uint8List? cover,
});

/// 在 worker 上只重建标签区。音频逐块复制，不解码、不转码，也不整首读入内存。
bool writeDownloadTags(DownloadTagJob job) {
  final input = File(job.source).openSync();
  try {
    final output = File(job.target).openSync(mode: FileMode.write);
    try {
      final writer = _Writer(input, output, job.fields, job.cover);
      switch (job.extension) {
        case '.mp3' || '.aac':
          writer.id3();
        case '.wav':
          writer.wave();
        case '.flac':
          writer.flac();
        case '.m4a':
          writer.mp4();
        case '.ape':
          writer.ape();
        case '.ogg':
          writer.ogg();
        default:
          return false;
      }
      return input.positionSync() == input.lengthSync() &&
          output.lengthSync() > 0;
    } finally {
      output.closeSync();
    }
  } finally {
    input.closeSync();
  }
}

void _require(bool condition) {
  if (!condition) throw const FormatException('Unsupported audio layout');
}

Uint8List _u32(int n, [Endian order = Endian.big]) =>
    (ByteData(4)..setUint32(0, n, order)).buffer.asUint8List();
Uint8List _le(int n) => _u32(n, Endian.little);
int _int(Uint8List bytes, int start, [Endian order = Endian.big]) =>
    ByteData.sublistView(bytes).getUint32(start, order);
int _little(Uint8List bytes, int start) => _int(bytes, start, Endian.little);
String _ascii(Uint8List bytes, int start, int count) =>
    String.fromCharCodes(bytes, start, start + count);
Uint8List _join(List<List<int>> parts) {
  final builder = BytesBuilder(copy: false);
  for (final part in parts) {
    builder.add(part);
  }
  return builder.takeBytes();
}

bool isMp4Cover(Uint8List bytes) => switch (_mime(bytes)) {
  'image/jpeg' || 'image/png' => true,
  _ => false,
};

String? _mime(Uint8List? bytes) {
  if (bytes == null || bytes.length < 12) return null;
  if (bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff) {
    return 'image/jpeg';
  }
  if (_ascii(bytes, 0, 8) == '\x89PNG\r\n\x1a\n') return 'image/png';
  if (_ascii(bytes, 0, 4) == 'RIFF' && _ascii(bytes, 8, 4) == 'WEBP') {
    return 'image/webp';
  }
  if (_ascii(bytes, 0, 4) == 'GIF8') return 'image/gif';
  return null;
}

class _Writer {
  _Writer(this.input, this.output, this.fields, this.cover);
  final RandomAccessFile input, output;
  final Map<String, String> fields;
  final Uint8List? cover;
  late final mime = _mime(cover);
  int get remaining => input.lengthSync() - input.positionSync();
  Uint8List read(int size) {
    _require(size >= 0 && size <= _maxTag && size <= remaining);
    final bytes = input.readSync(size);
    _require(bytes.length == size);
    return bytes;
  }

  void write(List<int> bytes) => output.writeFromSync(bytes);
  void copy(int length) {
    _require(length >= 0 && length <= remaining);
    while (length > 0) {
      final bytes = read(length.clamp(0, 256 * 1024));
      write(bytes);
      length -= bytes.length;
    }
  }

  // ID3v2.4 帧长度是 synchsafe，v2.3 则是普通大端整数。保留原版本和其他帧。
  int _syncSize(Uint8List data, int offset) {
    var value = 0;
    for (final b in data.getRange(offset, offset + 4)) {
      _require(b < 128);
      value = (value << 7) | b;
    }
    return value;
  }

  List<int> _sync(int value) => [
    for (final shift in [21, 14, 7, 0]) (value >> shift) & 127,
  ];

  void id3() {
    final header = read(10);
    Uint8List? old;
    if (_ascii(header, 0, 3) == 'ID3') {
      old = _join([header, read(_syncSize(header, 6))]);
    } else {
      input.setPositionSync(0);
    }
    final start = input.positionSync();
    final audio = read(2);
    _require(audio[0] == 0xff && audio[1] & 0xe0 == 0xe0);
    input.setPositionSync(start);
    write(_id3Tag(old));
    copy(remaining);
  }

  Uint8List _id3Tag(Uint8List? old) {
    final version = old?[3] ?? 4;
    _require(
      (version == 3 || version == 4) && (old == null || old[5] & ~0x40 == 0),
    );
    final frames = BytesBuilder(copy: false);
    final replaced = <String>{};
    void frame(String name, List<int> bytes) {
      replaced.add(name);
      frames
        ..add(name.codeUnits)
        ..add(version == 4 ? _sync(bytes.length) : _u32(bytes.length))
        ..add([0, 0])
        ..add(bytes);
    }

    final encoding = version == 4 ? 3 : 1;
    List<int> encode(String s) => version == 4
        ? utf8.encode(s)
        : [
            0xff,
            0xfe,
            for (final unit in s.codeUnits) ...[unit & 255, unit >> 8],
          ];
    final names = {
      'TITLE': 'TIT2',
      'ARTIST': 'TPE1',
      'ALBUM': 'TALB',
      'ALBUMARTIST': 'TPE2',
      'DATE': version == 4 ? 'TDRC' : 'TYER',
      'GENRE': 'TCON',
      'COMPOSER': 'TCOM',
      'LYRICIST': 'TEXT',
      'ARRANGER': 'TPE4',
      'LABEL': 'TPUB',
      'COPYRIGHT': 'TCOP',
      'ISRC': 'TSRC',
      'BPM': 'TBPM',
      'LANGUAGE': 'TLAN',
      'TRACKNUMBER': 'TRCK',
      'DISCNUMBER': 'TPOS',
    };
    for (final entry in names.entries) {
      var value = fields[entry.key];
      if (value == null) continue;
      if (entry.value == 'TYER') value = value.split('-').first;
      if (entry.key.endsWith('NUMBER')) {
        final total = fields[entry.key.replaceFirst('NUMBER', 'TOTAL')];
        if (total != null) value = '$value/$total';
      }
      frame(entry.value, [encoding, ...encode(value)]);
    }
    if (fields['LYRICS'] case final text?) {
      frame(
        'USLT',
        _join([
          [encoding],
          'und'.codeUnits,
          // v2.3 的描述和正文是两个独立的 UTF-16 字符串，空描述也需要 BOM。
          if (version == 3) [0xff, 0xfe, 0, 0] else [0],
          encode(text),
        ]),
      );
    }
    if (old != null) {
      _require(_syncSize(old, 6) + 10 == old.length);
      var i = 10;
      // 扩展头可包含旧帧的 CRC，改写后不再适用。v2.3 的大小不含长度字段。
      if (old[5] & 0x40 != 0) {
        final length = version == 4 ? _syncSize(old, i) : _int(old, i) + 4;
        _require(length >= 6 && i + length <= old.length);
        i += length;
      }
      while (i < old.length && old[i] != 0) {
        final name = _ascii(old, i, 4);
        final end =
            i + 10 + (version == 4 ? _syncSize(old, i + 4) : _int(old, i + 4));
        _require(end <= old.length && RegExp(r'^[A-Z0-9]{4}$').hasMatch(name));
        var keep = !replaced.contains(name);
        if (name == 'APIC' && mime != null) {
          final zero = i + 11 < end ? old.indexOf(0, i + 11) : -1;
          keep = zero < 0 || zero + 1 >= end || old[zero + 1] != 3;
        }
        if (keep) frames.add(Uint8List.sublistView(old, i, end));
        i = end;
      }
    }
    if (mime != null) {
      frame(
        'APIC',
        _join([
          [0],
          mime!.codeUnits,
          [0, 3, 0],
          cover!,
        ]),
      );
    }
    return _join([
      'ID3'.codeUnits,
      [version, 0, 0],
      _sync(frames.length),
      frames.takeBytes(),
    ]);
  }

  void wave() {
    final header = read(12);
    _require(_ascii(header, 0, 4) == 'RIFF' && _ascii(header, 8, 4) == 'WAVE');
    write(header);
    var audio = false;
    // 仅支持 RIFF INFO 的播放器也能看到基础信息，原有注释和编码器信息保留。
    const names = {
      'TITLE': 'INAM',
      'ARTIST': 'IART',
      'ALBUM': 'IPRD',
      'DATE': 'ICRD',
      'TRACKNUMBER': 'ITRK',
      'GENRE': 'IGNR',
      'LABEL': 'IPUB',
      'COPYRIGHT': 'ICOP',
    };
    final info = {
      for (final entry in names.entries)
        if (fields[entry.key] case final text?)
          entry.value: utf8.encode('$text\x00'),
    };
    final other = BytesBuilder(copy: false);
    Uint8List? previous;
    while (remaining > 0) {
      final chunk = read(8);
      final name = _ascii(chunk, 0, 4);
      final length = _little(chunk, 4);
      if (name.toLowerCase() == 'id3 ') {
        previous = read(length);
        if (length.isOdd) read(1);
      } else if (name == 'LIST' && length >= 4) {
        final kind = read(4);
        if (_ascii(kind, 0, 4) != 'INFO') {
          write(chunk);
          write(kind);
          copy(length - 4 + length % 2);
          continue;
        }
        final bytes = read(length - 4);
        var pos = 0;
        while (pos < bytes.length) {
          final key = _ascii(bytes, pos, 4);
          final n = _little(bytes, pos + 4);
          final end = pos + 8 + n + n % 2;
          _require(end <= bytes.length);
          if (!info.containsKey(key)) {
            other.add(Uint8List.sublistView(bytes, pos, end));
          }
          pos = end;
        }
        if (length.isOdd) read(1);
      } else {
        if (name == 'data') audio = true;
        write(chunk);
        copy(length + length % 2);
      }
    }
    _require(audio);
    final list = _join([
      'INFO'.codeUnits,
      other.takeBytes(),
      for (final item in info.entries) ...[
        item.key.codeUnits,
        _le(item.value.length),
        item.value,
        if (item.value.length.isOdd) [0],
      ],
    ]);
    write('LIST'.codeUnits);
    write(_le(list.length));
    write(list);
    final tag = _id3Tag(previous);
    write('id3 '.codeUnits);
    write(_le(tag.length));
    write(tag);
    if (tag.length.isOdd) write([0]);
    final size = output.positionSync() - 8;
    output.setPositionSync(4);
    write(_le(size));
  }

  Uint8List get picture => _join([
    _u32(3),
    _u32(mime!.length),
    mime!.codeUnits,
    Uint8List(20),
    _u32(cover!.length),
    cover!,
  ]);

  Uint8List comments(Uint8List? old, {bool ogg = false}) {
    final tags = {
      ...fields,
      if (ogg && mime != null) 'METADATA_BLOCK_PICTURE': base64Encode(picture),
    };
    final values = [
      for (final tag in tags.entries) utf8.encode('${tag.key}=${tag.value}'),
    ];
    var vendor = utf8.encode('Koyze');
    if (old != null) {
      final length = _little(old, 0);
      vendor = Uint8List.sublistView(old, 4, 4 + length);
      final count = _little(old, 4 + length);
      _require(count <= 65536);
      var offset = 8 + length;
      for (var i = 0; i < count; i++) {
        final n = _little(old, offset);
        offset += 4;
        final item = Uint8List.sublistView(old, offset, offset + n);
        offset += n;
        final eq = item.indexOf(61);
        if (eq < 0 || !tags.containsKey(_ascii(item, 0, eq).toUpperCase())) {
          values.add(item);
        }
      }
    }
    return _join([
      _le(vendor.length),
      vendor,
      _le(values.length),
      for (final value in values) ...[_le(value.length), value],
    ]);
  }

  void flac() {
    final magic = read(4);
    _require(_ascii(magic, 0, 4) == 'fLaC');
    write(magic);
    void block(int type, Uint8List bytes) {
      _require(bytes.length <= 0xffffff);
      write(_u32((type << 24) | bytes.length));
      write(bytes);
    }

    Uint8List? old;
    var last = false;
    while (!last) {
      final header = _int(read(4), 0);
      last = header & 0x80000000 != 0;
      final type = (header >> 24) & 127;
      final body = read(header & 0xffffff);
      if (output.positionSync() == 4) _require(type == 0 && body.length == 34);
      if (type == 4) {
        old = body;
      } else if (type != 1 &&
          !(type == 6 && mime != null && _int(body, 0) == 3)) {
        block(type, body);
      }
    }
    _require(remaining > 0);
    block(mime == null ? 0x84 : 4, comments(old));
    if (mime != null) block(0x86, picture);
    copy(remaining);
  }
}
