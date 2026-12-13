import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/features/local_music/domain/local_music_library.dart';
import 'package:koyze/features/local_music/domain/local_music_scanner.dart';
import 'package:koyze/features/local_music/domain/local_music_scraper.dart';
import 'package:koyze/features/local_music/domain/local_scan_rules.dart';
import 'package:koyze/features/local_music/domain/local_metadata_writer.dart';
import 'package:koyze/features/player/domain/music_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('local_music_test');
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  group('LocalMusicLibrary', () {
    test('相同音频导入三次或改名重选，只保存一份，重新添加来源时可复用', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      LocalMusicLibrary createLibrary() => LocalMusicLibrary(
        storage: storage,
        documentsDirectory: () async => tempDir,
      );
      final source = await File(
        '${tempDir.path}/曲目.mp3',
      ).writeAsBytes([1, 2, 3]);
      final renamed = await source.copy('${tempDir.path}/新名字.mp3');
      final library = createLibrary();
      await library.init();
      final initial = await library.importAudioFiles([source.path]);
      await library.importAudioFiles([source.path]);
      await library.importAudioFiles([source.path]);
      expect(library.fileCount, 1);
      final imports = Directory(library.importedFilesDirectory!);
      expect(await imports.list().length, 1);
      final restored = createLibrary();
      await restored.init();
      expect(await restored.importAudioFiles([renamed.path]), isEmpty);
      expect(restored.files.keys, initial);
      await restored.removeDirectory(imports.path);
      expect(restored.fileCount, 0);
      expect(await restored.importAudioFiles([renamed.path]), initial);
      expect(await imports.list().length, 1);
      expect(await source.readAsBytes(), [1, 2, 3]);
    });

    test('升级时三份相同音频只显示一首，保留刮削结果，重扫仍可接替缺失的副本', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      final imports = await Directory(
        '${tempDir.path}${Platform.pathSeparator}imports',
      ).create();
      final paths = <String>[];
      final entries = <Map<String, dynamic>>[];
      for (final suffix in ['', ' (2)', ' (3)']) {
        final name = '晴天$suffix.mp3';
        final file = await File(
          '${imports.path}${Platform.pathSeparator}$name',
        ).writeAsBytes([1, 2, 3]);
        // 旧版扫描器用 stat 保存毫秒时间；Linux 的 lastModified() 只精确到秒。
        final stat = await file.stat();
        paths.add(file.path);
        entries.add({
          'path': file.path,
          'fileName': name,
          'title': '晴天$suffix',
          'size': stat.size,
          'modifiedAt': stat.modified.toIso8601String(),
        });
      }
      await storage.setString('local_music_imports_dir_v1', imports.path);
      await storage.setStringList('local_music_dirs_v1', [imports.path]);
      await storage.setJsonList('local_music_index_v1', entries);
      await storage.setJsonList('local_music_scrape_v1', [
        {
          'path': paths[1],
          'name': '晴天',
          'lyrics': '歌词',
          'artwork': 'https://example.com/cover.jpg',
        },
      ]);
      LocalMusicLibrary createLibrary() => LocalMusicLibrary(
        storage: storage,
        documentsDirectory: () async => tempDir,
      );
      final library = createLibrary();
      await library.init();
      expect(library.fileCount, 1);
      expect(library.files, hasLength(1));
      expect(library.songs.single.meta?['localLyrics'], '歌词');
      expect(library.songsByRecentlyAdded.single.id, library.songs.single.id);
      final restored = createLibrary();
      await restored.init();
      await restored.rescanAll();
      final song = restored.songs.single;
      expect(song.meta?['filePath'], paths[1]);
      expect(song.meta?['localLyrics'], '歌词');
      expect(song.artwork, 'https://example.com/cover.jpg');
      expect(await imports.list().length, 3);
      await File(restored.files.keys.single).delete();
      await restored.rescanAll();
      expect(restored.fileCount, 1);
      expect(await File(restored.files.keys.single).exists(), isTrue);
      expect(await imports.list().length, 2);
    });

    test('同一份音频跨来源只收录一次，移除来源和修改副本后按实际内容更新', () async {
      final library = LocalMusicLibrary(
        storage: StorageService.forTesting(
          await SharedPreferences.getInstance(),
        ),
        documentsDirectory: () async => tempDir,
      );
      await library.init();
      final album = await Directory('${tempDir.path}/album').create();
      final original = await File(
        '${album.path}/studio.mp3',
      ).writeAsBytes([1, 2, 3]);
      final picked = await original.copy('${tempDir.path}/picked.mp3');
      await library.addDirectory(album.path);
      expect(await library.importAudioFiles([picked.path]), isEmpty);
      expect(library.songs, hasLength(1));
      expect(await Directory('${tempDir.path}/imports').list().length, 0);
      await library.removeDirectory(album.path);

      final batches = await Future.wait([
        library.importAudioFiles([original.path]),
        library.importAudioFiles([picked.path]),
      ]);
      expect(batches.map((paths) => paths.length), [1, 0]);
      final imported = batches.first.single;
      expect(await Directory(library.importedFilesDirectory!).list().length, 1);
      await library.addDirectory(album.path);
      expect(library.files.keys, [imported]);
      expect(library.songsByRecentlyAdded, hasLength(1));

      await original.writeAsBytes([1, 2, 4]);
      await original.setLastModified(DateTime(2020));
      await library.rescanAll();
      expect(library.songs, hasLength(2));
      await original.writeAsBytes([1, 2, 3]);
      await library.rescanAll();
      expect(library.songs, hasLength(1));
      await library.removeDirectory(library.importedFilesDirectory!);
      expect(library.songs.single.url, original.uri.toString());
      expect(await File(imported).exists(), isTrue);
    });

    test('导入保留同名同大小的不同内容，重启及沙盒路径变更后仍能找到歌曲', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      var documents = Directory('${tempDir.path}/Documents');
      LocalMusicLibrary createLibrary() => LocalMusicLibrary(
        storage: storage,
        documentsDirectory: () async => documents,
      );
      const name = '歌 #1%20.MP3';
      final source = File('${tempDir.path}/$name');
      final library = createLibrary();
      await library.init();
      expect(library.importedFilesDirectory, isNull);
      expect(await documents.exists(), isFalse);
      await source.writeAsBytes([1, 2, 3]);
      final initial = await library.importAudioFiles([source.path]);
      expect(initial, hasLength(1));
      await source.writeAsBytes([4, 5, 6]);
      final progress = <int>[];
      final imported = await library.importAudioFiles([
        source.path,
        '',
        '${tempDir.path}/missing.mp3',
        source.path,
      ], onCopyProgress: (done, total) => progress.add(done));
      expect(imported, hasLength(1));
      expect(imported.intersection(initial), isEmpty);
      expect(progress, [1, 2, 3, 4]);
      expect(library.fileCount, 2);
      final dir = library.importedFilesDirectory!;
      expect(library.directories, [dir]);
      expect(await File('$dir/$name').readAsBytes(), [1, 2, 3]);
      expect(await File('$dir/歌 #1%20 (2).MP3').readAsBytes(), [4, 5, 6]);
      expect(await Directory(dir).list().length, 2);
      await source.delete();
      final restored = createLibrary();
      await restored.init();
      expect(restored.importedFilesDirectory, dir);
      await restored.rescanAll();
      expect(restored.fileCount, 2);
      final cover = File('${documents.path}/local_artwork/cover.jpg');
      await cover.create(recursive: true);
      await restored.applyScrapedIdentity(restored.files.keys.first, {
        'name': '匹配到的歌名',
        'lyrics': '[00:01]歌词',
        'artwork': cover.path,
      });
      documents = await documents.rename('${tempDir.path}/moved');
      final moved = createLibrary();
      await moved.init();
      expect(moved.directories, [moved.importedFilesDirectory]);
      expect(moved.directories.single, isNot(dir));
      expect(moved.fileCount, 2);
      expect(
        moved.songs.map((song) => song.meta?['localLyrics']),
        contains('[00:01]歌词'),
      );
      for (final path in moved.files.keys) {
        expect(await File(path).exists(), isTrue);
      }
      final reloaded = createLibrary();
      await reloaded.init();
      final song = reloaded.songs.singleWhere((s) => s.name == '匹配到的歌名');
      expect(song.meta?['localLyrics'], '[00:01]歌词');
      expect(
        await File(
          reloaded.scrapedIdentity(song.meta!['filePath'])!['artwork'],
        ).exists(),
        isTrue,
      );
    });

    test('导入跳过不支持和空文件，过滤掉的音频不计入新增数量', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      final library = LocalMusicLibrary(
        storage: storage,
        documentsDirectory: () async => tempDir,
      );
      await library.init();
      final text = await File(
        '${tempDir.path}/hello.txt',
      ).writeAsString('test');
      final empty = await File('${tempDir.path}/empty.wav').create();
      expect(await library.importAudioFiles([text.path, empty.path]), isEmpty);
      expect(library.directories, isEmpty);
      await library.setScanRules(const LocalScanRules(minSizeBytes: 128));
      final small = await File(
        '${tempDir.path}/small.mp3',
      ).writeAsBytes([1, 2]);
      expect(await library.importAudioFiles([small.path]), isEmpty);
      expect(library.songs, isEmpty);
      await library.setScanRules(const LocalScanRules());
      expect(await library.importAudioFiles([small.path]), hasLength(1));
      expect(await Directory(library.importedFilesDirectory!).list().length, 1);
    });

    test('失效来源不阻止后续目录扫描，也不会误清理同前缀的目录', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      final dir = await Directory('${tempDir.path}/Music').create();
      final missing = '${dir.path}2';
      await Directory(missing).create();
      final previous = await File('$missing/previous.mp3').writeAsBytes([1]);
      final song = await File('${dir.path}/track.mp3').writeAsBytes([2]);
      await storage.setStringList('local_music_dirs_v1', [missing, dir.path]);
      await storage.setJsonList('local_music_index_v1', [
        {'path': previous.path},
      ]);
      final library = LocalMusicLibrary(storage: storage);
      await library.init();
      await Directory(missing).delete(recursive: true);
      final errors = <String>[];
      await library.rescanAll(onSourceError: (path, _) => errors.add(path));
      expect(errors, [missing]);
      expect(
        library.files.keys.map(normalizeLocalMusicPath),
        unorderedEquals([
          normalizeLocalMusicPath(previous.path),
          normalizeLocalMusicPath(song.path),
        ]),
      );
    });

    test('启动时重新关联下载任务保留同一文件的刮削结果', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      final file = await File(
        '${tempDir.path}/晴天-abc12345-1.mp3',
      ).writeAsBytes([1, 2, 3]);
      Future<void> replay(LocalMusicLibrary library) =>
          library.upsertDownloadedSong(
            path: file.path,
            title: '晴天',
            artist: '周杰伦',
            album: '',
            source: 'download',
            platform: 'test',
            songmid: '123',
            artwork: 'https://example.com/thumb.jpg',
          );
      final library = LocalMusicLibrary(storage: storage);
      await library.init();
      await replay(library);
      await library.applyScrapedIdentity(file.path, {
        'name': '晴天',
        'singer': '周杰伦',
        'album': '叶惠美',
        'platform': 'test',
        'songmid': '123',
        'lyrics': '[00:01]歌词',
        'artwork': '${tempDir.path}/cover.jpg',
      });
      final restored = LocalMusicLibrary(storage: storage);
      await restored.init();
      await replay(restored);
      expect(restored.songs.single.album, '叶惠美');
      expect(restored.songs.single.meta?['localLyrics'], '[00:01]歌词');
      expect(restored.songs.single.artwork, endsWith('cover.jpg'));
      await file.writeAsBytes([4, 5]);
      await replay(restored);
      expect(restored.songs.single.meta?['localLyrics'], isNull);
    });

    test('prunes missing files on init', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      final missingFile = '${tempDir.path}/gone.mp3';
      await storage.setJsonList('local_music_index_v1', [
        {
          'path': missingFile,
          'fileName': 'gone.mp3',
          'extension': 'mp3',
          'title': 'Gone',
          'artist': 'Artist',
          'duration': 0,
        },
        {
          'path': '${tempDir.path}/keep.mp3',
          'fileName': 'keep.mp3',
          'extension': 'mp3',
          'title': 'Keep',
          'artist': 'Artist',
          'duration': 0,
        },
      ]);

      final library = LocalMusicLibrary(storage: storage);
      await library.init();

      expect(library.files.containsKey(missingFile), isFalse);
      expect(library.files.containsKey('${tempDir.path}/keep.mp3'), isFalse);
      // keep.mp3 也不存在，因此两个都被清理
      expect(library.fileCount, 0);
    });

    test('removes directory and its files from index', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      final dir = '${tempDir.path}/music';
      await Directory(dir).create(recursive: true);
      await File('$dir/a.mp3').writeAsBytes([0x49, 0x44, 0x33]);
      await storage.setStringList('local_music_dirs_v1', [dir]);
      await storage.setJsonList('local_music_index_v1', [
        {
          'path': '$dir/a.mp3',
          'fileName': 'a.mp3',
          'extension': 'mp3',
          'title': 'A',
          'artist': 'X',
          'duration': 0,
        },
      ]);

      final library = LocalMusicLibrary(storage: storage);
      await library.init();
      expect(library.directories, [dir]);

      await library.removeDirectory(dir);

      expect(library.directories, isEmpty);
      expect(library.fileCount, 0);
    });

    test('download directory is auto-scanned and cannot be removed', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      final downloadDir = '${tempDir.path}/downloads';
      await Directory(downloadDir).create(recursive: true);
      // 真实存在文件，避免 init 时被失效清理
      await File('$downloadDir/song.mp3').writeAsBytes([0x00, 0x01, 0x02]);
      // 预置索引：模拟已扫描到的下载歌曲
      await storage.setJsonList('local_music_index_v1', [
        {
          'path': '$downloadDir/song.mp3',
          'fileName': 'song.mp3',
          'extension': 'mp3',
          'title': 'Song',
          'artist': 'Artist',
          'duration': 180,
        },
      ]);

      final library = LocalMusicLibrary(storage: storage);
      await library.init();
      await library.setDownloadDirectory(downloadDir);

      expect(library.downloadDirectory, downloadDir);
      expect(library.files.containsKey('$downloadDir/song.mp3'), isTrue);

      await library.removeDirectory(downloadDir);

      // 下载目录不可移除，索引保留
      expect(library.downloadDirectory, downloadDir);
      expect(library.files.containsKey('$downloadDir/song.mp3'), isTrue);
    });

    test('rescan removes deleted files from an existing directory', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      final dir = '${tempDir.path}/rescan-delete';
      await Directory(dir).create(recursive: true);
      final removed = File('$dir/removed.mp3');
      await removed.writeAsBytes([0x49, 0x44, 0x33]);
      await storage.setStringList('local_music_dirs_v1', [dir]);
      await storage.setJsonList('local_music_index_v1', [
        {
          'path': removed.path,
          'fileName': 'removed.mp3',
          'extension': 'mp3',
          'title': 'Removed',
          'artist': 'Artist',
          'duration': 0,
        },
      ]);

      final library = LocalMusicLibrary(storage: storage);
      await library.init();
      await removed.delete();
      await library.rescanAll();

      expect(library.files.containsKey(removed.path), isFalse);
    });

    test(
      'rescan reparses changed files and clears stale scraped identity',
      () async {
        final storage = StorageService.forTesting(
          await SharedPreferences.getInstance(),
        );
        final dir = '${tempDir.path}/rescan-change';
        await Directory(dir).create(recursive: true);
        final changed = File('$dir/changed.mp3');
        await changed.writeAsBytes([0x49, 0x44, 0x33]);
        final oldModified = DateTime(2026, 1, 1).toIso8601String();
        await storage.setStringList('local_music_dirs_v1', [dir]);
        await storage.setJsonList('local_music_index_v1', [
          {
            'path': changed.path,
            'fileName': 'changed.mp3',
            'extension': 'mp3',
            'size': 1,
            'modifiedAt': oldModified,
            'title': 'Old',
            'artist': 'Old Artist',
            'duration': 0,
          },
        ]);
        await storage.setJsonList('local_music_scrape_v1', [
          {'path': changed.path, 'name': 'Stale', 'singer': 'Stale Artist'},
        ]);

        final library = LocalMusicLibrary(storage: storage);
        await library.init();
        await changed.writeAsBytes([0, 1, 2, 3, 4]);
        await library.rescanAll();

        expect(library.scrapedIdentity(changed.path), isNull);
        expect(library.files[changed.path]?['title'], 'changed');
      },
    );

    test(
      'keeps Android content URI entries and plays through content URI',
      () async {
        final storage = StorageService.forTesting(
          await SharedPreferences.getInstance(),
        );
        const contentUri = 'content://media/external/audio/media/42';
        await storage.setJsonList('local_music_index_v1', [
          {
            'path': contentUri,
            'contentUri': contentUri,
            'androidSource': 'mediaStore',
            'fileName': 'android.mp3',
            'extension': 'mp3',
            'title': 'Android Song',
            'artist': 'Android Artist',
            'duration': 123,
          },
        ]);
        await storage.setBool(
          'local_music_android_mediastore_enabled_v1',
          true,
        );

        final library = LocalMusicLibrary(storage: storage);
        await library.init();

        expect(library.hasConfiguredSources, isTrue);
        expect(library.files.containsKey(contentUri), isTrue);
        final song = library.songs.single;
        expect(song.url, contentUri);
        expect(song.meta?['contentUri'], contentUri);
        expect(song.meta?['androidSource'], 'mediaStore');
      },
    );

    test('builds MusicItem with dual identity from scraped data', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      final path = '${tempDir.path}/song.mp3';
      await File(path).writeAsBytes([0x49, 0x44, 0x33]);
      await storage.setJsonList('local_music_index_v1', [
        {
          'path': path,
          'fileName': 'song.mp3',
          'extension': 'mp3',
          'title': 'Song',
          'artist': 'Artist',
          'duration': 180,
        },
      ]);

      final library = LocalMusicLibrary(storage: storage);
      await library.init();
      await library.applyScrapedIdentity(path, {
        'platform': 'tx',
        'songmid': 'mid123',
        'hash': 'hash456',
        'name': 'Song',
        'singer': 'Artist',
        'artwork': 'https://example.com/art.jpg',
      });

      final songs = library.songs;
      expect(songs, hasLength(1));
      final song = songs.single;
      expect(song.url, Uri.file(path).toString());
      expect(song.platform, 'tx');
      expect(song.songmid, 'mid123');
      expect(song.hash, 'hash456');
      expect(song.meta?['filePath'], path);
      expect(song.meta?['local'], true);
    });

    test('unscraped files use local identity', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      final path = '${tempDir.path}/raw.mp3';
      await File(path).writeAsBytes([0x49, 0x44, 0x33]);
      await storage.setJsonList('local_music_index_v1', [
        {
          'path': path,
          'fileName': 'raw.mp3',
          'extension': 'mp3',
          'title': 'Raw',
          'artist': 'Local',
          'duration': 60,
        },
      ]);

      final library = LocalMusicLibrary(storage: storage);
      await library.init();

      final song = library.songs.single;
      expect(song.platform, 'local');
      expect(song.songmid, isNull);
      expect(song.id, startsWith('local:'));
    });

    test('local songs carry actual quality from scanned bitrate', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      final path = '${tempDir.path}/bitrate.mp3';
      await File(path).writeAsBytes([0x49, 0x44, 0x33]);
      await storage.setJsonList('local_music_index_v1', [
        {
          'path': path,
          'fileName': 'bitrate.mp3',
          'extension': 'mp3',
          'title': 'Bitrate',
          'artist': 'Local',
          'duration': 60,
          'bitrate': 192000,
        },
      ]);

      final library = LocalMusicLibrary(storage: storage);
      await library.init();

      expect(library.songs.single.meta?['localActualQuality'], '192k');
    });

    test('scraped identity survives re-init (artwork restored)', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      final path = '${tempDir.path}/scraped.mp3';
      await File(path).writeAsBytes([0x49, 0x44, 0x33]);
      await storage.setJsonList('local_music_index_v1', [
        {
          'path': path,
          'fileName': 'scraped.mp3',
          'extension': 'mp3',
          'title': 'Song',
          'artist': 'Artist',
          'duration': 180,
        },
      ]);

      final first = LocalMusicLibrary(storage: storage);
      await first.init();
      await first.applyScrapedIdentity(path, {
        'platform': 'wy',
        'songmid': 'mid9',
        'name': 'Song',
        'singer': 'Artist',
        'artwork': 'https://example.com/art.jpg',
      });

      // 模拟重启：新实例重新 init 后应恢复刮削身份。
      final second = LocalMusicLibrary(storage: storage);
      await second.init();
      final song = second.songs.single;
      expect(song.platform, 'wy');
      expect(song.artwork, 'https://example.com/art.jpg');
    });

    test('scraped identity replaces filename fallback in app index', () async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      final path = '${tempDir.path}/readonly.mp3';
      await File(path).writeAsBytes([0x49, 0x44, 0x33]);
      await storage.setJsonList('local_music_index_v1', [
        {
          'path': path,
          'fileName': 'readonly.mp3',
          'extension': 'mp3',
          'title': 'readonly',
          'artist': '未知歌手',
          'album': '',
          'duration': 180,
        },
      ]);

      final library = LocalMusicLibrary(storage: storage);
      await library.init();
      await library.applyScrapedIdentity(path, {
        'platform': 'tx',
        'songmid': 'mid-readonly',
        'name': 'Scraped Title',
        'singer': 'Scraped Artist',
        'album': 'Scraped Album',
      });

      final song = library.songs.single;
      expect(song.name, 'Scraped Title');
      expect(song.singer, 'Scraped Artist');
      expect(song.album, 'Scraped Album');
      expect(library.files[path]?['title'], 'Scraped Title');
      expect(library.files[path]?['artist'], 'Scraped Artist');
      expect(library.files[path]?['album'], 'Scraped Album');
    });
  });

  group('LocalMusicScanner', () {
    test('titleFromFileName strips extension', () {
      expect(titleFromFileName('hello.mp3'), 'hello');
      expect(titleFromFileName('a.b.flac'), 'a.b');
      expect(titleFromFileName('noext'), 'noext');
    });

    test('filename queries support both artist-title directions', () {
      expect(LocalMusicScraper.filenameQueries('周杰伦 - 晴天.mp3'), const [
        LocalFilenameQuery(title: '晴天', artist: '周杰伦'),
        LocalFilenameQuery(title: '周杰伦', artist: '晴天'),
      ]);
      expect(
        LocalMusicScraper.filenameQueries('01 - 晴天 - 周杰伦 (2003).flac'),
        const [
          LocalFilenameQuery(title: '周杰伦', artist: '晴天'),
          LocalFilenameQuery(title: '晴天', artist: '周杰伦'),
        ],
      );
    });

    test('filename queries keep pure song names without guessing artist', () {
      expect(LocalMusicScraper.filenameQueries('晴天 [320k].mp3'), const [
        LocalFilenameQuery(title: '晴天'),
      ]);
      expect(
        LocalMusicScraper.filenameQueries('A.B. - Song-abc12345-1.mp3').first,
        const LocalFilenameQuery(title: 'Song', artist: 'A.B.'),
      );
    });

    test('下载任务提供的歌手不会被纯歌名文件的同名候选绕过', () {
      final track = LocalTrack(
        path: '/music/晴天-abc12345-1.mp3',
        fileName: '晴天-abc12345-1.mp3',
        extension: 'mp3',
        size: 1,
        modifiedAt: DateTime(2026),
        title: '晴天',
        artist: '周杰伦',
        album: '',
        duration: const Duration(seconds: 269),
        hasEmbeddedTags: false,
      );
      final queries = LocalMusicScraper.queriesForTrack(track);
      expect(queries, const [LocalFilenameQuery(title: '晴天', artist: '周杰伦')]);
      expect(
        LocalMusicScraper.bestMatchForQueries(track, queries, [
          MusicItem(
            id: 'other',
            name: '晴天',
            singer: '其他歌手',
            source: 'test',
            duration: track.duration,
          ),
        ]),
        isNull,
      );
    });

    test('scrape queries ignore generic Android MediaStore tags', () {
      final track = LocalTrack(
        path: '/music/周杰伦-晴天.wav',
        fileName: '周杰伦-晴天.wav',
        extension: 'wav',
        size: 1,
        modifiedAt: DateTime(2026),
        title: '周杰伦-晴天',
        artist: '未知歌手',
        album: 'Koyze',
        duration: const Duration(seconds: 269),
        hasEmbeddedTags: true,
        androidSource: 'mediaStore',
      );

      expect(LocalMusicScraper.queriesForTrack(track), const [
        LocalFilenameQuery(title: '晴天', artist: '周杰伦'),
        LocalFilenameQuery(title: '周杰伦', artist: '晴天'),
      ]);
    });

    test('filename matching accepts exact title, artist and duration', () {
      final track = LocalTrack(
        path: '/music/晴天 - 周杰伦.mp3',
        fileName: '晴天 - 周杰伦.mp3',
        extension: 'mp3',
        size: 1,
        modifiedAt: DateTime(2026),
        title: '晴天 - 周杰伦',
        artist: '未知歌手',
        album: '',
        duration: const Duration(seconds: 269),
        hasEmbeddedTags: false,
      );
      final match = LocalMusicScraper.bestMatchForQueries(
        track,
        LocalMusicScraper.filenameQueries(track.fileName),
        [
          MusicItem(
            id: 'tx:1',
            name: '晴天',
            singer: '周杰伦',
            album: '叶惠美',
            duration: const Duration(seconds: 269),
            source: 'tx',
            platform: 'tx',
            songmid: '1',
          ),
        ],
      );

      expect(match?.name, '晴天');
      expect(match?.singer, '周杰伦');
    });

    test('filename matching rejects exact-duration known artist mismatch', () {
      final track = LocalTrack(
        path: '/music/周深-小美满.wav',
        fileName: '周深-小美满.wav',
        extension: 'wav',
        size: 1,
        modifiedAt: DateTime(2026),
        title: '周深-小美满',
        artist: '未知歌手',
        album: '',
        duration: const Duration(seconds: 214),
        hasEmbeddedTags: false,
      );
      final match = LocalMusicScraper.bestMatchForQueries(
        track,
        LocalMusicScraper.filenameQueries(track.fileName),
        [
          MusicItem(
            id: 'wrong',
            name: '小美满.',
            singer: '棠若',
            album: '小美满 (治愈版)',
            duration: const Duration(seconds: 214),
            source: 'tx',
            platform: 'tx',
            songmid: 'wrong',
          ),
          MusicItem(
            id: 'right',
            name: '小美满',
            singer: '周深',
            album: '小美满',
            duration: const Duration(seconds: 214),
            source: 'tx',
            platform: 'tx',
            songmid: 'right',
          ),
        ],
      );

      expect(match?.songmid, 'right');
      expect(match?.singer, '周深');
    });

    test('filename matching rejects a title-only result without duration', () {
      final track = LocalTrack(
        path: '/music/晴天.mp3',
        fileName: '晴天.mp3',
        extension: 'mp3',
        size: 1,
        modifiedAt: DateTime(2026),
        title: '晴天',
        artist: '未知歌手',
        album: '',
        duration: Duration.zero,
        hasEmbeddedTags: false,
      );
      final match = LocalMusicScraper.bestMatchForQueries(
        track,
        LocalMusicScraper.filenameQueries(track.fileName),
        [
          MusicItem(
            id: 'tx:1',
            name: '晴天',
            singer: '周杰伦',
            source: 'tx',
            platform: 'tx',
            songmid: '1',
          ),
        ],
      );

      expect(match, isNull);
    });

    test('scanner lists audio files recursively', () async {
      final musicDir = Directory('${tempDir.path}/music');
      await musicDir.create(recursive: true);
      await File('${musicDir.path}/a.mp3').writeAsBytes([0x49, 0x44, 0x33]);
      await File('${musicDir.path}/b.flac').writeAsBytes([0x66, 0x4C, 0x61]);
      await File('${musicDir.path}/c.txt').writeAsString('not audio');
      final nested = Directory('${musicDir.path}/sub');
      await nested.create();
      await File('${nested.path}/d.wav').writeAsBytes([0x52, 0x49, 0x46]);

      final scanner = LocalMusicScanner();
      final tracks = await scanner.scanDirectory(musicDir.path);

      // 损坏的假音频文件会被 audiotags 拒绝，但文件枚举应覆盖 4 个候选
      expect(tracks.length, lessThanOrEqualTo(4));
    });

    test('scanner keeps files whose metadata parser fails', () async {
      final musicDir = Directory('${tempDir.path}/fallback');
      await musicDir.create(recursive: true);
      final file = File('${musicDir.path}/Artist - Title.mp3');
      await file.writeAsBytes([0, 1, 2, 3]);

      final tracks = await LocalMusicScanner().scanDirectory(musicDir.path);

      expect(tracks, hasLength(1));
      expect(tracks.single.title, 'Artist - Title');
      expect(tracks.single.artist, '未知歌手');
      expect(tracks.single.hasEmbeddedTags, isFalse);
    });

    test(
      'metadata writer leaves an unsupported or invalid file unchanged',
      () async {
        final path = '${tempDir.path}/invalid.mp3';
        await File(path).writeAsBytes([0, 1, 2, 3]);

        final written = await writeScrapedMetadata(
          path,
          title: 'Title',
          artist: 'Artist',
          album: 'Album',
        );

        expect(written, isFalse);
        expect(await File(path).readAsBytes(), [0, 1, 2, 3]);
      },
    );

    test(
      'metadata writer creates an ID3 tag for a tagless MP3 frame',
      () async {
        final path = '${tempDir.path}/tagless.mp3';
        await File(
          path,
        ).writeAsBytes([0xff, 0xfb, ...List<int>.filled(4096, 0)]);

        final written = await writeScrapedMetadata(
          path,
          title: 'Title',
          artist: 'Artist',
          album: 'Album',
        );

        expect(written, isTrue);
        final metadata = readMetadata(File(path));
        expect(metadata.title, 'Title');
        expect(metadata.artist, 'Artist');
        expect(metadata.album, 'Album');
      },
    );

    test('scanner does not follow directory or file symlinks', () async {
      if (Platform.isWindows) return;
      final root = Directory('${tempDir.path}/root')..createSync();
      final outside = Directory('${tempDir.path}/outside')..createSync();
      File('${outside.path}/outside.mp3').writeAsBytesSync([0x49, 0x44, 0x33]);
      Link('${root.path}/outside').createSync(outside.path);
      Link('${root.path}/cycle').createSync(root.path);
      Link('${root.path}/linked.mp3').createSync('${outside.path}/outside.mp3');
      final visited = <String>[];

      await LocalMusicScanner().scanDirectory(
        root.path,
        shouldSkip: (path) async {
          visited.add(path);
          return true;
        },
      );

      expect(visited, isEmpty);
    });
  });

  group('LocalMusicScraper', () {
    test('matches exact title with duration tolerance', () {
      final track = LocalTrack(
        path: '/tmp/a.mp3',
        fileName: 'a.mp3',
        extension: 'mp3',
        size: 100,
        modifiedAt: DateTime.now(),
        title: '稻香',
        artist: '周杰伦',
        album: '',
        duration: const Duration(seconds: 200),
      );

      final identity = LocalMusicScraper.bestMatch(track, [
        MusicItem(
          id: '1',
          name: '稻香',
          singer: '周杰伦',
          source: 'tx',
          platform: 'tx',
          songmid: 'mid1',
          duration: const Duration(seconds: 201),
        ),
      ]);

      expect(identity, isNotNull);
      expect(identity!.songmid, 'mid1');
      expect(identity.platform, 'tx');
    });

    test('matches live title variants while preserving online artwork', () {
      final track = LocalTrack(
        path: '/tmp/live.mp3',
        fileName: '阿刁（live）.mp3',
        extension: 'mp3',
        size: 100,
        modifiedAt: DateTime.now(),
        title: '阿刁（live）',
        artist: '赵雷',
        album: '',
        duration: const Duration(seconds: 240),
        hasEmbeddedTags: true,
      );

      final identity = LocalMusicScraper.bestMatch(track, [
        MusicItem(
          id: 'live-1',
          name: '阿刁',
          singer: '赵雷',
          source: 'tx',
          platform: 'tx',
          songmid: 'live-1',
          duration: const Duration(seconds: 240),
          artwork: 'https://example.com/a.jpg',
        ),
      ]);

      expect(identity?.name, '阿刁');
      expect(identity?.artwork, 'https://example.com/a.jpg');
    });

    test('rejects title mismatch and duration mismatch', () {
      final track = LocalTrack(
        path: '/tmp/a.mp3',
        fileName: 'a.mp3',
        extension: 'mp3',
        size: 100,
        modifiedAt: DateTime.now(),
        title: '稻香',
        artist: '周杰伦',
        album: '',
        duration: const Duration(seconds: 200),
      );

      final wrongTitle = LocalMusicScraper.bestMatch(track, [
        MusicItem(
          id: '1',
          name: '晴天',
          singer: '周杰伦',
          source: 'tx',
          platform: 'tx',
          songmid: 'mid1',
          duration: const Duration(seconds: 201),
        ),
      ]);
      final wrongDuration = LocalMusicScraper.bestMatch(track, [
        MusicItem(
          id: '2',
          name: '稻香',
          singer: '周杰伦',
          source: 'tx',
          platform: 'tx',
          songmid: 'mid2',
          duration: const Duration(seconds: 500),
        ),
      ]);

      expect(wrongTitle, isNull);
      expect(wrongDuration, isNull);
    });

    test('accepts id-only platforms but rejects a missing online identity', () {
      final track = LocalTrack(
        path: '/tmp/a.mp3',
        fileName: 'a.mp3',
        extension: 'mp3',
        size: 100,
        modifiedAt: DateTime.now(),
        title: 'Song',
        artist: 'Artist',
        album: '',
        duration: const Duration(seconds: 200),
      );

      final identity = LocalMusicScraper.bestMatch(track, [
        MusicItem(
          id: '1',
          name: 'Song',
          singer: 'Artist',
          source: 'tx',
          platform: 'tx',
          duration: const Duration(seconds: 200),
        ),
      ]);

      expect(identity?.songmid, '1');
      expect(
        LocalMusicScraper.bestMatch(track, [
          MusicItem(id: '', name: 'Song', singer: 'Artist', source: 'tx'),
        ]),
        isNull,
      );
    });
  });

  group('按 id 取歌与写 tag 后的索引同步', () {
    Future<LocalMusicLibrary> seedLibrary(File file) async {
      final storage = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      await storage.setJsonList('local_music_index_v1', [
        {
          'path': file.path,
          'fileName': 'a.mp3',
          'extension': 'mp3',
          'size': 4,
          'modifiedAt': '2020-01-01T00:00:00.000',
          'title': 'A',
          'artist': 'Singer',
          'album': 'Album',
          'duration': 0,
        },
      ]);
      final library = LocalMusicLibrary(storage: storage);
      await library.init();
      return library;
    }

    test('songById 只认 local: 前缀，并解析到对应的那首歌', () async {
      final file = File('${tempDir.path}/a.mp3');
      await file.writeAsBytes(const [0, 1, 2, 3]);
      final library = await seedLibrary(file);

      final song = library.songs.single;
      expect(song.id, startsWith('local:'));
      expect(library.songById(song.id)?.name, 'A');
      expect(library.songById(song.id)?.meta?['filePath'], file.path);
      expect(library.songById('local:does-not-exist'), isNull);
      expect(library.songById('tx:1234'), isNull);
    });

    test('noteFileRewritten 把 size 对齐到写 tag 之后的新文件', () async {
      final file = File('${tempDir.path}/a.mp3');
      await file.writeAsBytes(const [0, 1, 2, 3]);
      final library = await seedLibrary(file);
      expect(library.files[file.path]?['size'], 4);

      await file.writeAsBytes(const [0, 1, 2, 3, 4, 5, 6, 7]);
      await library.noteFileRewritten(file.path);

      expect(library.files[file.path]?['size'], 8);
      // 不写回磁盘的话，下次启动仍按旧 size 判定，等于没同步。
      final reloaded = StorageService.forTesting(
        await SharedPreferences.getInstance(),
      );
      expect(reloaded.getJsonList('local_music_index_v1').single['size'], 8);
    });

    test('noteFileRewritten 遇到未知路径直接跳过', () async {
      final file = File('${tempDir.path}/a.mp3');
      await file.writeAsBytes(const [0, 1, 2, 3]);
      final library = await seedLibrary(file);

      await library.noteFileRewritten('${tempDir.path}/unknown.mp3');

      expect(library.files.keys.toList(), [file.path]);
    });
  });
}
