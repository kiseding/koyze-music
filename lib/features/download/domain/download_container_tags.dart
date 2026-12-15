part of 'download_tag_writer.dart';

extension _ContainerTags on _Writer {
  // 把旧 moov 等长替换为 free，新 moov 放在末尾。媒体块绝对位置不变，
  // 因而不需要修改 stco/co64，未知 atom 和已有的非目标标签按原样保留。
  void mp4() {
    Uint8List? movie;
    var hasAudio = false;
    while (remaining > 0) {
      final header = read(8);
      final name = _ascii(header, 4, 4);
      if (input.positionSync() == 8) _require(name == 'ftyp');
      final size = _int(header, 0);
      _require(size >= 8 && size - 8 <= remaining && name != 'moof');
      if (name == 'moov') {
        _require(movie == null);
        movie = read(size - 8);
        if (remaining > 0) {
          write(_u32(size));
          write('free'.codeUnits);
          write(Uint8List(size - 8));
        }
      } else {
        if (name == 'mdat') hasAudio = true;
        write(header);
        copy(size - 8);
      }
    }
    _require(movie != null && hasAudio);
    Uint8List box(String type, Uint8List body) =>
        _join([_u32(8 + body.length), type.codeUnits, body]);
    Uint8List data(int kind, Uint8List value) =>
        box('data', _join([_u32(kind), _u32(0), value]));
    const keys = {
      'TITLE': '©nam',
      'ARTIST': '©ART',
      'ALBUM': '©alb',
      'ALBUMARTIST': 'aART',
      'GENRE': '©gen',
      'DATE': '©day',
      'COMPOSER': '©wrt',
      'LYRICS': '©lyr',
      'COPYRIGHT': 'cprt',
    };
    final values = <String, Uint8List>{
      for (final entry in keys.entries)
        if (fields[entry.key] case final value?)
          entry.value: data(1, utf8.encode(value)),
      if (mime == 'image/jpeg' || mime == 'image/png')
        'covr': data(mime == 'image/png' ? 14 : 13, cover!),
    };
    // iTunes 没有为这些字段分配四字符键，使用同一命名空间的自由标签。
    final custom = <String, Uint8List>{
      for (final key in ['LYRICIST', 'ARRANGER', 'LABEL', 'LANGUAGE', 'ISRC'])
        if (fields[key] case final value?)
          key: box(
            '----',
            _join([
              box('mean', _join([_u32(0), 'com.apple.iTunes'.codeUnits])),
              box('name', _join([_u32(0), key.codeUnits])),
              data(1, utf8.encode(value)),
            ]),
          ),
    };
    bool replacesCustom(Uint8List atom) {
      if (custom.isEmpty) return false;
      String? domain, key;
      var pos = 8;
      while (pos + 12 <= atom.length) {
        final length = _int(atom, pos);
        if (length < 12 || pos + length > atom.length) return false;
        final name = _ascii(atom, pos + 4, 4);
        if (name == 'mean') domain = _ascii(atom, pos + 12, length - 12);
        if (name == 'name') key = _ascii(atom, pos + 12, length - 12);
        pos += length;
      }
      return domain == 'com.apple.iTunes' &&
          custom.containsKey(key?.toUpperCase());
    }

    for (final pair in const {'TRACK': 'trkn', 'DISC': 'disk'}.entries) {
      final number = int.tryParse(fields['${pair.key}NUMBER'] ?? '');
      if (number == null) continue;
      final bytes = ByteData(pair.key == 'TRACK' ? 8 : 6)
        ..setUint16(2, number)
        ..setUint16(4, int.tryParse(fields['${pair.key}TOTAL'] ?? '') ?? 0);
      values[pair.value] = data(0, bytes.buffer.asUint8List());
    }
    final bpm = int.tryParse(fields['BPM'] ?? '');
    if (bpm != null) {
      values['tmpo'] = data(
        21,
        (ByteData(2)..setUint16(0, bpm)).buffer.asUint8List(),
      );
    }
    const path = ['udta', 'meta', 'ilst'];
    Uint8List merge(Uint8List bytes, int level) {
      final buffer = BytesBuilder(copy: false);
      var cursor = 0;
      if (level == 2) {
        buffer.add(_u32(0));
        if (bytes.isEmpty) {
          buffer.add(
            box(
              'hdlr',
              _join([Uint8List(8), 'mdirappl'.codeUnits, Uint8List(9)]),
            ),
          );
        } else {
          _require(_int(bytes, 0) == 0);
          cursor = 4;
        }
      }
      final child = level < path.length ? path[level] : null;
      var found = false;
      while (cursor < bytes.length) {
        final length = _int(bytes, cursor);
        final name = _ascii(bytes, cursor + 4, 4);
        _require(length >= 8 && cursor + length <= bytes.length);
        if (name == child) {
          _require(!found);
          found = true;
          buffer.add(
            box(
              name,
              merge(
                Uint8List.sublistView(bytes, cursor + 8, cursor + length),
                level + 1,
              ),
            ),
          );
        } else if (child != null || !values.containsKey(name)) {
          final original = Uint8List.sublistView(
            bytes,
            cursor,
            cursor + length,
          );
          if (child != null || name != '----' || !replacesCustom(original)) {
            buffer.add(original);
          }
        }
        cursor += length;
      }
      if (child == null) {
        for (final item in values.entries) {
          buffer.add(box(item.key, item.value));
        }
        for (final atom in custom.values) {
          buffer.add(atom);
        }
      } else if (!found) {
        buffer.add(box(child, merge(Uint8List(0), level + 1)));
      }
      return buffer.takeBytes();
    }

    write(box('moov', merge(movie!, 0)));
  }

  void ape() {
    _require(_ascii(read(4), 0, 4) == 'MAC ');
    final length = input.lengthSync();
    input.setPositionSync(length - 128);
    final trailer = read(128);
    final hasId3 = _ascii(trailer, 0, 3) == 'TAG';
    var end = hasId3 ? length - 128 : length;
    input.setPositionSync(end - 32);
    final footer = read(32);
    final items = <Uint8List>[];
    final tags = {...fields};
    for (final key in ['TRACK', 'DISC']) {
      final number = tags.remove('${key}NUMBER');
      if (number == null) continue;
      final total = tags.remove('${key}TOTAL');
      tags[key] = total == null ? number : '$number/$total';
    }
    final names = {
      ...fields.keys,
      ...tags.keys,
      if (mime != null) 'COVER ART (FRONT)',
    };
    if (_ascii(footer, 0, 8) == 'APETAGEX') {
      final size = _little(footer, 12);
      final count = _little(footer, 16);
      _require(size >= 32 && size <= _maxTag && count <= 65536 && size < end);
      end -= size;
      input.setPositionSync(end);
      final bytes = read(size - 32);
      var offset = 0;
      for (var i = 0; i < count; i++) {
        final n = _little(bytes, offset);
        final zero = bytes.indexOf(0, offset + 8);
        _require(zero > offset + 8);
        final key = _ascii(bytes, offset + 8, zero - offset - 8).toUpperCase();
        final next = zero + 1 + n;
        if (!names.contains(key)) {
          items.add(Uint8List.sublistView(bytes, offset, next));
        }
        offset = next;
      }
      _require(offset == bytes.length);
      if (end >= 32) {
        input.setPositionSync(end - 32);
        if (_ascii(read(8), 0, 8) == 'APETAGEX') end -= 32;
      }
    }
    input.setPositionSync(0);
    copy(end);
    void add(String key, Uint8List value, {bool binary = false}) {
      items.add(
        _join([
          _le(value.length),
          _le(binary ? 2 : 0),
          key.codeUnits,
          [0],
          value,
        ]),
      );
    }

    tags.forEach((key, value) => add(key, utf8.encode(value)));
    if (mime != null) {
      add(
        'Cover Art (Front)',
        _join([
          'front.${mime!.split('/').last}'.codeUnits,
          [0],
          cover!,
        ]),
        binary: true,
      );
    }
    final body = _join(items);
    write(body);
    write(
      _join([
        'APETAGEX'.codeUnits,
        _le(2000),
        _le(body.length + 32),
        _le(items.length),
        Uint8List(12),
      ]),
    );
    if (hasId3) write(trailer);
    input.setPositionSync(length);
  }

  // Vorbis/Opus 的第二个包为注释。只重分页头部，保留音频页的粒度位置和包边界。
  void ogg() {
    final crcTable = List.generate(256, (i) {
      var n = i << 24;
      for (var j = 0; j < 8; j++) {
        n = ((n << 1) ^ (n & 0x80000000 != 0 ? 0x04c11db7 : 0)) & 0xffffffff;
      }
      return n;
    });
    var sequence = 0;
    int? serial;
    void page(
      Uint8List header,
      List<int> sizes,
      Uint8List body,
      int flags, {
      bool zeroGranule = false,
    }) {
      final bytes = _join([header, sizes, body]);
      bytes[5] = flags;
      if (zeroGranule) bytes.fillRange(6, 14, 0);
      bytes.setRange(18, 22, _le(sequence++));
      bytes.fillRange(22, 26, 0);
      bytes[26] = sizes.length;
      var crc = 0;
      for (final b in bytes) {
        crc = ((crc << 8) & 0xffffffff) ^ crcTable[(crc >> 24) ^ b];
      }
      bytes.setRange(22, 26, _le(crc));
      write(bytes);
    }

    final packet = BytesBuilder(copy: false);
    var opus = false;
    var done = false;
    while (remaining > 0) {
      final h = read(27);
      serial ??= _little(h, 14);
      _require(
        _ascii(h, 0, 4) == 'OggS' && h[4] == 0 && _little(h, 14) == serial,
      );
      final sizes = read(h[26]);
      final body = read(sizes.fold<int>(0, (a, b) => a + b));
      if (sequence == 0) {
        opus = _ascii(body, 0, 8) == 'OpusHead';
        _require(
          (opus || _ascii(body, 0, 7) == '\x01vorbis') &&
              sizes.last < 255 &&
              sizes.where((n) => n < 255).length == 1,
        );
        page(h, sizes, body, h[5]);
      } else if (done) {
        page(h, sizes, body, h[5]);
      } else {
        final last = sizes.indexWhere((n) => n < 255);
        final n = last < 0 ? body.length : last * 255 + sizes[last];
        packet.add(Uint8List.sublistView(body, 0, n));
        _require(packet.length <= _maxTag);
        if (last < 0) continue;
        final old = packet.takeBytes();
        final signature = opus ? 'OpusTags' : '\x03vorbis';
        _require(_ascii(old, 0, signature.length) == signature);
        final updated = _join([
          signature.codeUnits,
          comments(Uint8List.sublistView(old, signature.length), ogg: true),
          if (!opus) [1],
        ]);
        var cursor = 0;
        while (updated.length - cursor >= 65025) {
          final partial = Uint8List.fromList(h)..fillRange(6, 14, 255);
          page(
            partial,
            List.filled(255, 255),
            Uint8List.sublistView(updated, cursor, cursor + 65025),
            cursor == 0 ? 0 : 1,
          );
          cursor += 65025;
        }
        final tail = Uint8List.sublistView(updated, cursor);
        page(
          h,
          [...List.filled(tail.length ~/ 255, 255), tail.length % 255],
          tail,
          cursor == 0 ? 0 : 1,
          zeroGranule: true,
        );
        if (last + 1 < sizes.length) {
          page(
            h,
            sizes.sublist(last + 1),
            Uint8List.sublistView(body, n),
            h[5] & ~1,
          );
        }
        done = true;
      }
    }
    _require(done);
  }
}
