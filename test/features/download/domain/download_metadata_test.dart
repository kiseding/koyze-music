import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/features/download/domain/download_metadata.dart';
import 'package:koyze/features/lyric/data/lyric_parser.dart';
import 'package:koyze/features/lyric/domain/local_lyric_file.dart';
import 'package:koyze/features/lyric/domain/lyric.dart';
import 'package:koyze/features/player/domain/music_item.dart';

void main() {
  late Directory root;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('koyze_tags_');
  });
  tearDown(() => root.delete(recursive: true));
  final song = MusicItem(
    id: 'id',
    name: '曲目',
    singer: '歌手',
    album: '专辑',
    source: 'test',
    meta: {
      'albumReleaseDate': '20240131',
      'composer': [
        {'name': '作曲者'},
      ],
      'genre': 'Pop',
      'trackNumber': '3/10',
      'discNumber': 2,
      'headers': {'key': 'private'},
      'url': 'https://example.com/private',
    },
  );
  final png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  );
  test('专辑内嵌字段补齐歌手、曲目总数和日期，歌曲自身的厂牌优先', () {
    final tags = downloadTagFields(
      song.copyWith(
        meta: {
          'company': '单曲厂牌',
          'album': {
            'artist': {'name': '专辑歌手'},
            'company': '专辑厂牌',
            'size': 12,
            'publishTime': '2023-06-18',
            'trackNumber': 7,
          },
        },
      ),
    );
    expect(tags, {
      'ALBUMARTIST': '专辑歌手',
      'LABEL': '单曲厂牌',
      'TRACKTOTAL': '12',
      'DATE': '2023-06-18',
    });
  });
  const text = '[00:01.000]<00:01.000,250>你<00:01.250,350>好';
  final writer = DownloadMetadataWriter(
    loadCover: (_) async => png,
    loadLyrics: (_) async => LyricParser.attachParallelText(
      LyricParser.parseLrc(text),
      translation: '[00:01.000]Hello',
    ),
  );
  // 150 ms、8 kHz 单声道静音 FLAC，含 DESCRIPTION=keep 和三个音频帧。
  final flac = base64Decode(
    'ZkxhQwAAACICQAJAAAALAAAMAfQA8AAABLBb4oACholpzUUSsOkaOJpShAAAQg0AAABMYXZmNTguMjQuMTAxAgAAABAAAABERVNDUklQVElPTj1rZWVwFQAAAGVuY29kZXI9TGF2ZjU4LjI0LjEwMf/4JAgAygAAAM52//gkCAHNAAAAog7/+GQIAi8EAAAAeac=',
  );
  final mp3 = File(
    'third_party/just_audio/example/audio/nature.mp3',
  ).readAsBytesSync().sublist(48);
  final wave = Uint8List.fromList([
    ...base64Decode(
      'UklGRiQAAABXQVZFZm10IBAAAAABAAEAQB8AAIA+AAACABAAZGF0YQAAAAA=',
    ),
    ...Uint8List(320),
  ]);
  ByteData.sublistView(wave)
    ..setUint32(4, wave.length - 8, Endian.little)
    ..setUint32(40, 320, Endian.little);
  for (final entry in {'.mp3': mp3, '.flac': flac, '.wav': wave}.entries) {
    test('${entry.key} 可读回中文、封面、逐字时间和译文，音频字节不变', () async {
      final file = await File(
        '${root.path}/song${entry.key}',
      ).writeAsBytes(entry.value);
      await writer.embed(
        file,
        entry.key,
        song,
        downloadTagFields(song),
        cancelToken: CancelToken(),
        maxBytes: 1000000,
      );
      final tag = readMetadata(file, getImage: true);
      expect(tag.title, '曲目');
      expect(tag.artist, '歌手');
      expect(tag.album, '专辑');
      expect(tag.year?.year, 2024);
      expect(tag.trackNumber, 3);
      expect(tag.pictures.single.bytes, png);
      final line = LyricParser.parseLrc(
        readEmbeddedLyric(file.path)!,
      ).lines.single;
      expect(line.translation, 'Hello');
      expect(line.words!.last.time.inMilliseconds, 1250);
      expect(line.words!.last.duration?.inMilliseconds, 350);
      final result = await file.readAsBytes();
      expect(latin1.decode(result), isNot(contains('private')));
      if (entry.key == '.flac') {
        expect(latin1.decode(result), contains('DESCRIPTION=keep'));
      }
      if (entry.key == '.wav') {
        expect(result.sublist(8, wave.length), wave.sublist(8));
      } else {
        final payload = entry.key == '.flac' ? flac.sublist(112) : mp3;
        expect(result.sublist(result.length - payload.length), payload);
      }
    });
  }
  test('M4A 前置 moov 写入 GIF 封面后可读回 PNG，音频位置不变', () async {
    // 100 ms、8 kHz 静音 AAC，faststart 将 moov 放在 mdat 之前。
    final audio = base64Decode(
      'AAAAGGZ0eXBNNEEgAAACAGlzb21pc28yAAAC+21vb3YAAABsbXZoZAAAAAAAAAAAAAAAAAAAA+gAAADkAAEAAAEAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAIAAAIldHJhawAAAFx0a2hkAAAAAwAAAAAAAAAAAAAAAQAAAAAAAADkAAAAAAAAAAAAAAABAQAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAJGVkdHMAAAAcZWxzdAAAAAAAAAABAAAAZAAABAAAAQAAAAABnW1kaWEAAAAgbWRoZAAAAAAAAAAAAAAAAAAAH0AAAAcgVcQAAAAAAC1oZGxyAAAAAAAAAABzb3VuAAAAAAAAAAAAAAAAU291bmRIYW5kbGVyAAAAAUhtaW5mAAAAEHNtaGQAAAAAAAAAAAAAACRkaW5mAAAAHGRyZWYAAAAAAAAAAQAAAAx1cmwgAAAAAQAAAQxzdGJsAAAAanN0c2QAAAAAAAAAAQAAAFptcDRhAAAAAAAAAAEAAAAAAAAAAAACABAAAAAAH0AAAAAAADZlc2RzAAAAAAOAgIAlAAEABICAgBdAFQAAAAAAu4AAAAXBBYCAgAUViFblAAaAgIABAgAAACBzdHRzAAAAAAAAAAIAAAABAAAEAAAAAAEAAAMgAAAAHHN0c2MAAAAAAAAAAQAAAAEAAAACAAAAAQAAABRzdHN6AAAAAAAAABUAAAACAAAAFHN0Y28AAAAAAAAAAQAAAyMAAAAac2dwZAEAAAByb2xsAAAAAgAAAAH//wAAABxzYmdwAAAAAHJvbGwAAAABAAAAAgAAAAEAAABidWR0YQAAAFptZXRhAAAAAAAAACFoZGxyAAAAAAAAAABtZGlyYXBwbAAAAAAAAAAAAAAAAC1pbHN0AAAAJal0b28AAAAdZGF0YQAAAAEAAAAATGF2ZjU4LjI0LjEwMQAAAAhmcmVlAAAAMm1kYXTeAgBMYXZjNTguNDIuMTAyAAIwQA7eAgBMYXZjNTguNDIuMTAyAAIwQA4=',
    );
    final file = await File('${root.path}/song.m4a').writeAsBytes(audio);
    final m4a = DownloadMetadataWriter(
      loadCover: (_) async =>
          base64Decode('R0lGODlhAQABAIAAAAAAAP///ywAAAAAAQABAAACAUwAOw=='),
      loadLyrics: writer.loadLyrics,
    );
    await m4a.embed(
      file,
      '.m4a',
      song,
      {...downloadTagFields(song), 'LABEL': '厂牌'},
      cancelToken: CancelToken(),
      maxBytes: 1000000,
    );
    final tag = readMetadata(file, getImage: true);
    expect(tag.title, '曲目');
    expect(tag.lyrics, contains('Hello'));
    expect(tag.pictures.single.bytes.take(8), png.take(8));
    final result = await file.readAsBytes();
    final offset = latin1.decode(audio).indexOf('mdat');
    expect(result.sublist(offset, audio.length), audio.sublist(offset));
  });
  test('ID3v2.3 的空描述和中文歌词分别使用 UTF-16 BOM，保留原版本', () async {
    final file = await File(
      '${root.path}/legacy.mp3',
    ).writeAsBytes([...'ID3'.codeUnits, 3, 0, 0, 0, 0, 0, 0, ...mp3]);
    await writer.embed(
      file,
      '.mp3',
      song,
      downloadTagFields(song),
      cancelToken: CancelToken(),
      maxBytes: 1000000,
    );
    final bytes = await file.readAsBytes();
    expect(bytes[3], 3);
    final uslt = latin1.decode(bytes).indexOf('USLT');
    expect(uslt, greaterThan(0));
    // 部分读取器会容忍描述没有 BOM，FFmpeg 则会跳过整帧。
    expect(bytes.sublist(uslt + 14, uslt + 20), [0xff, 0xfe, 0, 0, 0xff, 0xfe]);
    expect(readEmbeddedLyric(file.path), '$text\n[00:01.000]Hello');
    expect(bytes.sublist(bytes.length - mp3.length), mp3);
  });
  test('封面或歌词缺失不阻止基础写入，重写保留已有封面和歌词', () async {
    final file = await File('${root.path}/song.mp3').writeAsBytes(mp3);
    await writer.embed(
      file,
      '.mp3',
      song,
      {},
      cancelToken: CancelToken(),
      maxBytes: 1000000,
    );
    final unavailable = DownloadMetadataWriter(
      loadCover: (_) async => throw StateError('offline'),
      loadLyrics: (_) async => Lyrics.empty(),
    );
    await unavailable.embed(
      file,
      '.mp3',
      song.copyWith(name: '新歌'),
      {},
      cancelToken: CancelToken(),
      maxBytes: 1000000,
    );
    final result = readMetadata(file, getImage: true);
    expect(result.title, '新歌');
    expect(result.lyrics, contains('Hello'));
    expect(result.pictures.single.bytes, png);
  });
  test('取消、空间不足、格式不匹配都保留原件并清理临时文件', () async {
    final file = await File('${root.path}/song.part').writeAsBytes(mp3);
    final blocked = Completer<Lyrics>();
    final token = CancelToken();
    final pending = DownloadMetadataWriter(
      loadLyrics: (_) => blocked.future,
    ).embed(file, '.mp3', song, {}, cancelToken: token, maxBytes: 1000000);
    token.cancel();
    await pending.timeout(const Duration(seconds: 1));
    blocked.complete(Lyrics.empty());
    await writer.embed(
      file,
      '.mp3',
      song,
      {},
      cancelToken: CancelToken(),
      maxBytes: mp3.length,
    );
    await writer.embed(
      file,
      '.flac',
      song,
      {},
      cancelToken: CancelToken(),
      maxBytes: 1000000,
    );
    expect(await file.readAsBytes(), mp3);
    expect(await root.list().length, 1);
  });
}
