import 'package:koyze/core/widgets/cupertino_kit.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:koyze/core/card_expand.dart';
import 'package:koyze/core/page_transition_style.dart';
import 'package:koyze/core/music_source/platform/music_platform.dart';
import 'package:koyze/core/music_source/platform/platform_manager.dart';
import 'package:koyze/core/network/music_source_service.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/core/theme/app_tokens.dart';
import 'package:koyze/core/theme/glass_config.dart';
import 'package:koyze/core/widgets/gradient_bar_backgrounds.dart';
import 'package:koyze/core/widgets/liquid_glass_filter.dart';
import 'package:koyze/features/custom_source/domain/custom_source_service.dart';
import 'package:koyze/features/download/domain/download_task.dart';
import 'package:koyze/features/download/presentation/download_provider.dart';
import 'package:koyze/features/local_music/domain/local_file_system.dart';
import 'package:koyze/features/local_music/domain/local_music_library.dart';
import 'package:koyze/features/local_music/domain/local_music_scanner.dart';
import 'package:koyze/features/local_music/presentation/local_file_manager_provider.dart';
import 'package:koyze/features/local_music/presentation/local_music_provider.dart';
import 'package:koyze/features/local_music/presentation/local_music_screen.dart';
import 'package:koyze/features/player/domain/music_item.dart';
import 'package:koyze/features/playlist/data/playlist_repository.dart';
import 'package:koyze/features/playlist/domain/playlist_service.dart';
import 'package:koyze/features/playlist/presentation/playlist_provider.dart';
import 'package:koyze/features/search/presentation/search_provider.dart';
import 'package:koyze/l10n/generated/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _BlockingScanner extends LocalMusicScanner {
  final Completer<void> scanStarted = Completer<void>();
  final Completer<void> finishScan = Completer<void>();

  @override
  Future<List<LocalTrack>> scanDirectory(
    String directoryPath, {
    Future<bool> Function(String path)? shouldSkip,
    void Function(String path)? onDiscoveredPath,
    void Function(int scanned, int total)? onProgress,
  }) async {
    if (!scanStarted.isCompleted) scanStarted.complete();
    await finishScan.future;
    return const [];
  }
}

class _TestPlatform extends MusicPlatform {
  @override
  String get id => 'test';
  @override
  String get name => 'Test';
  @override
  bool get supportsArtwork => true;

  final keywords = <String>[];
  MusicItem? artworkRequest;
  MusicItem? lyricRequest;
  Completer<void>? waitForSearch;
  bool shouldFail = false;
  bool noResults = false;
  bool idOnly = false;

  @override
  Future<List<MusicItem>> search(
    String keyword, {
    int page = 1,
    int limit = 20,
  }) async {
    keywords.add(keyword);
    await waitForSearch?.future;
    if (shouldFail) throw StateError('offline');
    if (noResults || keyword != '晴天') return [];
    return [
      MusicItem(
        id: 'other',
        songmid: 'other-mid',
        name: '晴天',
        singer: '其他歌手',
        source: id,
      ),
      MusicItem(
        id: '123',
        songmid: idOnly ? null : 'online-mid',
        name: '晴天',
        singer: '周杰伦',
        source: id,
        album: '叶惠美',
        duration: const Duration(seconds: 269),
      ),
    ];
  }

  @override
  Future<String?> getArtwork(MusicItem music) async {
    artworkRequest = music;
    return null;
  }

  @override
  Future<String?> getLyric(MusicItem music) async {
    lyricRequest = music;
    return '[00:01.00]测试歌词';
  }

  @override
  MusicItem parseItem(Map<String, dynamic> raw, String source) =>
      throw UnimplementedError();
}

class _TestScanner extends LocalMusicScanner {
  final scanned = <String>[];

  @override
  Future<List<LocalTrack>> scanDirectory(
    String directoryPath, {
    Future<bool> Function(String path)? shouldSkip,
    void Function(String path)? onDiscoveredPath,
    void Function(int scanned, int total)? onProgress,
  }) async {
    scanned.add(directoryPath);
    if (directoryPath == '/missing') throw StateError('missing source');
    if (directoryPath != '/music') {
      return super.scanDirectory(
        directoryPath,
        shouldSkip: shouldSkip,
        onDiscoveredPath: onDiscoveredPath,
        onProgress: onProgress,
      );
    }
    const path = '/music/song.mp3';
    onDiscoveredPath?.call(path);
    onProgress?.call(1, 1);
    return [
      LocalTrack(
        path: path,
        fileName: '周杰伦 - 晴天.mp3',
        extension: 'mp3',
        size: 100,
        modifiedAt: DateTime(2026),
        title: '周杰伦 - 晴天',
        artist: '未知歌手',
        album: '',
        hasEmbeddedTags: false,
        duration: const Duration(seconds: 269),
      ),
    ];
  }
}

class _EmptyPlaylistRepository implements PlaylistRepository {
  @override
  Future<PlaylistSnapshot> load() async =>
      PlaylistSnapshot(schemaVersion: 1, playlists: const []);

  @override
  Future<void> save(PlaylistSnapshot snapshot) async {}
}

/// 让歌单同步卡住，用来验证目录行不会因为等落库而留在界面上。
class _BlockingPlaylistService extends PlaylistService {
  _BlockingPlaylistService() : super(repository: _EmptyPlaylistRepository());

  final Completer<void> release = Completer<void>();

  @override
  Future<bool> replaceLocalSongs(List<MusicItem> songs) async {
    await release.future;
    return true;
  }
}

class _RouteRecorder extends NavigatorObserver {
  final List<Route<dynamic>> pushed = <Route<dynamic>>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route);
    super.didPush(route, previousRoute);
  }
}

void main() {
  const downloads = '/data/downloads';
  const musicDir = '/storage/Music';

  const frameKey = ValueKey('local-music-frame');

  Future<
    ({
      LocalMusicLibrary library,
      PlaylistService playlists,
      _TestScanner scanner,
    })
  >
  pumpMatcher(
    WidgetTester tester, {
    _TestPlatform? platform,
    bool ios = false,
    bool missing = false,
    bool preloaded = false,
    bool failPlatformInit = false,
    Size screenSize = const Size(360, 844),
    TextScaler textScaler = TextScaler.noScaling,
    Locale locale = const Locale('zh'),
    List<String> extraDirectories = const [],
    Directory? documents,
    Future<LocalMusicLibrary> Function()? loadLibrary,
  }) async {
    tester.view.physicalSize = screenSize;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'local_music_dirs_v1': <String>[
        if (missing) '/missing',
        '/music',
        ...extraDirectories,
      ],
    });
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final scanner = _TestScanner();
    final library = LocalMusicLibrary(
      storage: storage,
      scanner: scanner,
      documentsDirectory: () async => documents!,
    );
    await library.init();
    if (preloaded) {
      await library.addDirectory('/music');
      scanner.scanned.clear();
    }
    final playlists = PlaylistService(repository: _EmptyPlaylistRepository());
    await playlists.init();
    final service = MusicSourceService(
      CustomSourceService(),
      platformManager: PlatformManager(platforms: [?platform]),
    );
    addTearDown(service.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localMusicLibraryProvider.overrideWith(
            (ref) async => loadLibrary == null ? library : await loadLibrary(),
          ),
          playlistServiceProvider.overrideWith((ref) {
            ref.onDispose(() => unawaited(playlists.dispose()));
            return playlists;
          }),
          musicSourceServiceProvider.overrideWithValue(service),
          if (failPlatformInit)
            localMusicScraperProvider.overrideWith(
              (ref) => throw StateError('platform init failed'),
            ),
          if (ios) ...[
            localFileSystemProvider.overrideWithValue(
              const AppleFileSystem(channel: MethodChannel('test')),
            ),
            downloadTasksProvider.overrideWithValue(const []),
          ],
        ],
        child: CupertinoApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: textScaler),
            child: child!,
          ),
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const LocalMusicScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return (library: library, playlists: playlists, scanner: scanner);
  }

  testWidgets('刷新并刮削跳过失效来源，按歌名回退搜索，回填正确候选和歌词到本地歌单', (tester) async {
    final platform = _TestPlatform()..waitForSearch = Completer<void>();
    final fixture = await pumpMatcher(
      tester,
      platform: platform,
      missing: true,
    );
    await tester.tap(find.text('刷新并刮削'));
    await tester.pump();
    expect(fixture.scanner.scanned, ['/missing', '/music']);
    expect(platform.keywords.first, '周杰伦 晴天');
    expect(find.text('正在刮削 0 / 1'), findsOneWidget);
    expect(find.byType(CupertinoLinearProgress), findsOneWidget);
    platform.waitForSearch!.complete();
    await tester.pumpAndSettle();
    expect(platform.keywords, contains('晴天'));
    expect(platform.artworkRequest?.id, '123');
    expect(platform.lyricRequest?.id, '123');
    expect(platform.lyricRequest?.duration.inSeconds, 269);
    expect(
      fixture.library.scrapedIdentity('/music/song.mp3')?['songmid'],
      'online-mid',
    );
    final song = fixture.playlists.local!.songs.single;
    expect(song.name, '晴天');
    expect(song.album, '叶惠美');
    expect(song.source, 'local');
    expect(song.meta?['filePath'], '/music/song.mp3');
    expect(song.meta?['localLyrics'], contains('测试歌词'));
    expect(find.textContaining('有 1 个来源扫描失败'), findsOneWidget);
    expect(
      find.textContaining('已匹配 1 / 1 首 · 封面 0 首 · 歌词 1 首'),
      findsOneWidget,
    );
    expect(find.byType(CupertinoLinearProgress), findsNothing);
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已匹配 1 / 1 首'), findsNothing);
    expect(find.text('已收录 1 首 · 已配置 2 个目录'), findsOneWidget);
  });

  testWidgets('直接刮削不重扫，搜索失败和零匹配有独立反馈，重试支持仅 id 平台', (tester) async {
    final platform = _TestPlatform()..shouldFail = true;
    final fixture = await pumpMatcher(
      tester,
      platform: platform,
      preloaded: true,
    );
    final button = find.text('刮削封面和歌词');
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.textContaining('有 1 首刮削失败'), findsOneWidget);
    expect(fixture.playlists.local!.songs, hasLength(1));
    platform
      ..shouldFail = false
      ..noResults = true;
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('没有匹配到在线封面或歌词'), findsOneWidget);
    platform
      ..noResults = false
      ..idOnly = true;
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(fixture.scanner.scanned, isEmpty);
    expect(fixture.playlists.local!.songs.single.songmid, '123');
    expect(find.textContaining('已匹配 1 / 1 首'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有平台时提示且照常同步本地歌单', (tester) async {
    final fixture = await pumpMatcher(tester);
    await tester.tap(find.text('刷新并刮削'));
    await tester.pumpAndSettle();
    expect(find.textContaining('还没有可用的音乐平台'), findsOneWidget);
    expect(fixture.playlists.local!.songs.single.name, '周杰伦 - 晴天');
    expect(find.byType(CupertinoLinearProgress), findsNothing);
  });

  testWidgets('平台初始化报错也能同步扫描到的本地歌曲并恢复按钮', (tester) async {
    final fixture = await pumpMatcher(tester, failPlatformInit: true);
    await tester.tap(find.text('刷新并刮削'));
    await tester.pumpAndSettle();
    expect(find.textContaining('刮削失败'), findsOneWidget);
    expect(fixture.playlists.local!.songs.single.name, '周杰伦 - 晴天');
    expect(find.byType(CupertinoLinearProgress), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('曲库尚未加载时立刻显示重扫进度，加载异常恢复按钮', (tester) async {
    final load = Completer<LocalMusicLibrary>();
    await pumpMatcher(tester, loadLibrary: () => load.future);
    await tester.tap(find.text('刷新并刮削'));
    await tester.pump();
    expect(find.text('正在重新扫描本地音乐来源…'), findsOneWidget);
    load.completeError(StateError('failed to load'));
    await tester.pumpAndSettle();
    expect(find.textContaining('重新扫描失败'), findsOneWidget);
    expect(find.byType(CupertinoLinearProgress), findsNothing);
    final entry = find.ancestor(
      of: find.text('刷新并刮削'),
      matching: find.byType(GestureDetector),
    );
    expect(tester.widget<GestureDetector>(entry).onTap, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('iOS 导入入口使用扫描器支持的格式，取消选择后可继续操作', (tester) async {
    const channel = MethodChannel('koyze/security_scoped_directory');
    final messenger = tester.binding.defaultBinaryMessenger;
    MethodCall? request;
    messenger.setMockMethodCallHandler(channel, (call) async {
      request = call;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final fixture = await pumpMatcher(tester, ios: true);
    final label = find.text('导入音频文件');
    await tester.tap(label);
    await tester.pumpAndSettle();
    expect(request?.method, 'selectAudioFiles');
    expect(request?.arguments, unorderedEquals(kLocalAudioExtensions));
    expect(find.byType(CupertinoLinearProgress), findsNothing);
    expect(fixture.scanner.scanned, isEmpty);
    expect(fixture.playlists.local!.songs, isEmpty);
    expect(label, findsOneWidget);
  });

  testWidgets('iOS 多选先同步副本，只刮削本次新增歌曲，显示跳过数', (tester) async {
    final dir = Directory.systemTemp.createTempSync('koyze-import-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final source = File('${dir.path}/周杰伦 - 晴天.mp3')
      ..writeAsBytesSync([1, 2, 3]);
    const channel = MethodChannel('koyze/security_scoped_directory');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => [source.path, source.path, '${dir.path}/missing.wav'],
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final platform = _TestPlatform()..waitForSearch = Completer<void>();
    final fixture = await pumpMatcher(
      tester,
      ios: true,
      platform: platform,
      documents: dir,
      preloaded: true,
    );
    await tester.tap(find.text('导入音频文件'));
    // 复制和元数据 isolate 需要真实 I/O，网络请求则由测试主动放行。
    final clock = Stopwatch()..start();
    while (platform.keywords.isEmpty &&
        clock.elapsed < const Duration(seconds: 8)) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    await tester.pump();
    expect(platform.keywords, ['周杰伦 晴天']);
    expect(find.text('正在刮削 0 / 1'), findsOneWidget);
    expect(fixture.playlists.local!.songs, hasLength(2));
    final copied = fixture.playlists.local!.songs.last;
    expect(copied.url, File('${dir.path}/imports/周杰伦 - 晴天.mp3').uri.toString());
    source.deleteSync();
    expect(File.fromUri(Uri.parse(copied.url!)).readAsBytesSync(), [1, 2, 3]);
    platform.waitForSearch!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('导入 1 首，跳过 2 首'), findsOneWidget);
    expect(find.textContaining('已跳过 1 首重复音频'), findsOneWidget);
    expect(find.textContaining('已匹配 1 / 1 首'), findsOneWidget);
    expect(find.text('导入的文件'), findsOneWidget);
    expect(fixture.playlists.local!.songs.first.meta?['localLyrics'], isNull);
    expect(
      fixture.playlists.local!.songs.last.meta?['localLyrics'],
      contains('测试歌词'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('重选已入库的文件时更新旧歌单的三条记录，提示重复并跳过刮削', (tester) async {
    final dir = Directory.systemTemp.createTempSync('koyze-repeat-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final source = File('${dir.path}/晴天.mp3')..writeAsBytesSync([1, 2, 3]);
    const channel = MethodChannel('koyze/security_scoped_directory');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => [source.path]);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final platform = _TestPlatform();
    final fixture = await pumpMatcher(
      tester,
      ios: true,
      platform: platform,
      documents: dir,
    );
    await tester.runAsync(
      () => fixture.library.importAudioFiles([source.path]),
    );
    final song = fixture.library.songs.single;
    await fixture.playlists.replaceLocalSongs([
      song,
      song.copyWith(id: 'local:2'),
      song.copyWith(id: 'local:3'),
    ]);
    expect(fixture.playlists.local?.songCount, 3);
    fixture.scanner.scanned.clear();
    await tester.tap(find.text('导入音频文件'));
    final clock = Stopwatch()..start();
    final result = find.text('已跳过 1 首重复音频');
    while (result.evaluate().isEmpty &&
        clock.elapsed < const Duration(seconds: 8)) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    await tester.pumpAndSettle();
    expect(result, findsOneWidget);
    expect(fixture.playlists.local?.songs.single.id, song.id);
    expect(fixture.scanner.scanned, isEmpty);
    expect(platform.keywords, isEmpty);
    expect(find.byType(CupertinoLinearProgress), findsNothing);
  });

  testWidgets('多来源时首屏可导入和刮削，展开后能单独移除同名目录再收起', (tester) async {
    const saf =
        'content://com.android.externalstorage.documents/tree/primary%3AMusic%2FLive';
    const live = r'D:\Albums\Live';
    final fixture = await pumpMatcher(
      tester,
      ios: true,
      preloaded: true,
      screenSize: const Size(360, 568),
      extraDirectories: const ['/albums', saf, live],
    );
    for (final label in ['本地音乐库', '导入音频文件', '添加文件夹', '刷新并刮削', '刮削封面和歌词']) {
      expect(find.text(label).hitTestable(), findsOneWidget, reason: label);
    }
    expect(find.text('Live'), findsNothing);
    Future<void> tapRow(Finder target) async {
      await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    await tapRow(find.text('查看全部 4 个来源'));
    expect(find.text('Live'), findsNWidgets(2));
    expect(find.byTooltip(saf), findsOneWidget);
    final remove = find.descendant(
      of: find.byKey(const ValueKey(live)),
      matching: find.byIcon(CupertinoIcons.xmark),
    );
    await tapRow(remove);
    expect(fixture.library.directories, contains(saf));
    expect(fixture.library.directories, isNot(contains(live)));
    await tapRow(find.text('收起来源'));
    expect(find.text('Live'), findsNothing);
    expect(find.text('查看全部 3 个来源'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏两倍字号下英文导入和文件操作可读、可滚动到达', (tester) async {
    await pumpMatcher(
      tester,
      ios: true,
      preloaded: true,
      screenSize: const Size(320, 568),
      textScaler: const TextScaler.linear(2),
      locale: const Locale('en'),
    );
    final importFiles = find.text('Import audio files');
    final folder = find.text('Add folder');
    expect(
      tester.getBottomLeft(importFiles).dy,
      lessThan(tester.getTopLeft(folder).dy),
    );
    for (final label in ['Match artwork and lyrics', 'Export', 'Write']) {
      final target = find.text(label);
      await tester.scrollUntilVisible(target, 130);
      await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
      await tester.pumpAndSettle();
      expect(target.hitTestable(), findsOneWidget, reason: label);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('宽屏并排展示来源和文件操作，点击歌数打开本地歌单', (tester) async {
    tester.view.physicalSize = const Size(1180, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final library = LocalMusicLibrary(
      storage: StorageService.forTesting(await SharedPreferences.getInstance()),
      scanner: _TestScanner(),
    );
    await library.init();
    await library.addDirectory('/music');
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const LocalMusicScreen()),
        GoRoute(
          path: '/playlist/detail/:playlistId',
          builder: (_, state) => CupertinoPageScaffold(child: Text('playlist-${state.pathParameters['playlistId']}'),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localMusicLibraryProvider.overrideWith((ref) async => library),
        ],
        child: CupertinoApp.router(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final sources = tester.getRect(find.text('Music sources'));
    final files = tester.getRect(find.text('File actions'));
    expect(files.top, sources.top);
    expect(files.left, greaterThan(sources.right));
    expect(find.text('Import audio files'), findsNothing);
    await tester.tap(find.text('1 song · 1 folder'));
    await tester.pumpAndSettle();
    expect(find.text('playlist-local'), findsOneWidget);
  });

  Future<void> pumpScreen(
    WidgetTester tester, {
    double height = 844,
    double topInset = 0,
    List<String> extraDirectories = const [],
  }) async {
    tester.view.physicalSize = Size(390, height);
    tester.view.padding = FakeViewPadding(top: topInset);
    tester.view.viewPadding = FakeViewPadding(top: topInset);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({
      'local_music_download_dir_v1': downloads,
      'local_music_dirs_v1': <String>[downloads, musicDir, ...extraDirectories],
    });
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final library = LocalMusicLibrary(storage: storage);
    await library.init();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localMusicLibraryProvider.overrideWith((ref) async => library),
        ],
        child: CupertinoApp(
          builder: (_, child) => RepaintBoundary(key: frameKey, child: child),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const LocalMusicScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('重扫入口位于独立卡片行而非 AppBar，并保留忙碌禁用状态', (tester) async {
    tester.view.physicalSize = const Size(320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({
      'local_music_download_dir_v1': downloads,
      'local_music_dirs_v1': <String>[downloads, musicDir],
    });
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final scanner = _BlockingScanner();
    final library = LocalMusicLibrary(storage: storage, scanner: scanner);
    await library.init();
    final container = ProviderContainer(
      overrides: [
        localMusicLibraryProvider.overrideWith((ref) async => library),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const CupertinoApp(
          locale: Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: LocalMusicScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final rescanLabel = find.text('刷新并刮削');
    expect(rescanLabel, findsOneWidget);
    expect(
      find.ancestor(of: rescanLabel, matching: find.byType(CupertinoNavigationBar)),
      findsNothing,
    );
    expect(find.byIcon(CupertinoIcons.refresh), findsOneWidget);
    expect(find.text('已收录 0 首 · 已配置 2 个目录'), findsOneWidget);
    expect(find.text('重新扫描音乐来源，再匹配封面和歌词'), findsOneWidget);
    expect(find.text('刮削封面和歌词'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.tap(rescanLabel);
    await tester.pump();
    expect(scanner.scanStarted.isCompleted, isTrue);
    await tester.pump();

    final rescanCard = find.ancestor(
      of: rescanLabel,
      matching: find.byType(GlassSurface),
    );
    final inkWell = find.ancestor(
      of: rescanLabel,
      matching: find.byType(GestureDetector),
    );
    expect(tester.widget<GestureDetector>(inkWell).onTap, isNull);
    expect(
      find.descendant(of: rescanCard, matching: find.text('正在重新扫描本地音乐来源…')),
      findsOneWidget,
    );
    expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);

    scanner.finishScan.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('列表滚过标题栏状态区与工具栏，材质与 Tab 栏一致', (tester) async {
    const statusInset = 59.0;
    GlassEffectConfig.setSurfaceOpacity(0);
    GlassEffectConfig.setSurfaceBlur(0);
    GlassEffectConfig.setLiquidGlass(false);
    addTearDown(() {
      GlassEffectConfig.setSurfaceOpacity(
        GlassEffectConfig.defaultSurfaceOpacity,
      );
      GlassEffectConfig.setSurfaceBlur(GlassEffectConfig.defaultSurfaceBlur);
      GlassEffectConfig.setLiquidGlass(GlassEffectConfig.defaultLiquidGlass);
    });
    await pumpScreen(
      tester,
      height: 500,
      topInset: statusInset,
      extraDirectories: List.generate(12, (i) => '/music/folder-$i'),
    );

    final list = find.byType(ListView);
    final barBottom = tester.getBottomLeft(find.byType(CupertinoNavigationBar)).dy;
    final firstCard = find.byType(GlassSurface).first;
    expect(barBottom, statusInset + koyzeToolbarHeight);
    expect(tester.getTopLeft(list).dy, 0);
    expect(tester.getTopLeft(firstCard).dy, barBottom + 8);

    final frame = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(frameKey),
    );
    Future<List<int>> pixels(ui.Rect rect) async {
      return (await tester.runAsync(() async {
        final image = await frame.toImage();
        try {
          final data = (await image.toByteData())!;
          return [
            for (var y = rect.top.toInt(); y < rect.bottom; y++)
              for (var x = rect.left.toInt(); x < rect.right; x++)
                data.getUint32((y * image.width + x) * 4),
          ];
        } finally {
          image.dispose();
        }
      }))!;
    }

    // The first card icon crosses this part of the status bar and toolbar.
    // Both regions sample the same moving content through one full-height glass.
    const status = ui.Rect.fromLTWH(33, 12, 46, 43);
    const toolbar = ui.Rect.fromLTWH(33, 80, 46, 36);
    final statusBefore = await pixels(status);
    final toolbarBefore = await pixels(toolbar);
    final scrollable = find.descendant(
      of: list,
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(scrollable).position;
    position.jumpTo(75);
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(firstCard).dy, lessThan(statusInset));
    final statusAfter = await pixels(status);
    final toolbarAfter = await pixels(toolbar);
    int changed = 0;
    for (var i = 0; i < toolbarAfter.length; i++) {
      if (toolbarAfter[i] != toolbarBefore[i]) changed++;
    }
    expect(changed, greaterThan(100));
    int statusChanged = 0;
    for (var i = 0; i < statusAfter.length; i++) {
      if (statusAfter[i] != statusBefore[i]) statusChanged++;
    }
    expect(statusChanged, greaterThan(20), reason: '状态栏必须与 Tab 栏一样采样滚过的内容');

    GlassEffectConfig.setSurfaceBlur(0.5);
    await tester.pumpAndSettle();
    expect(await pixels(toolbar), isNot(toolbarAfter));
    expect(await pixels(status), isNot(statusAfter));

    final mediumBlurStatus = await pixels(status);
    GlassEffectConfig.setSurfaceBlur(0);
    GlassEffectConfig.setSurfaceOpacity(1);
    await tester.pumpAndSettle();
    expect(await pixels(toolbar), isNot(toolbarAfter));
    expect(await pixels(status), isNot(mediumBlurStatus));

    if (ui.ImageFilter.isShaderFilterSupported) {
      await tester.runAsync(LiquidGlassShader.init);
      GlassEffectConfig.setSurfaceOpacity(0);
      GlassEffectConfig.setLiquidGlass(true);
      await tester.pumpAndSettle();
      final liquidBar = find.descendant(
        of: find.byType(CupertinoNavigationBar),
        matching: find.byType(LiquidGlassBackdrop),
      );
      expect(liquidBar, findsOneWidget);
      final liquid = tester.widget<LiquidGlassBackdrop>(liquidBar);
      expect(liquid.frost, 0);
      expect(liquid.bottomEdgeOnly, isTrue);
      expect(await pixels(toolbar), isNot(toolbarAfter));
      expect(await pixels(status), isNot(mediumBlurStatus));
    }
  });

  testWidgets('音乐来源列出文件夹名和路径，下载目录不重复且不可移除', (tester) async {
    await pumpScreen(tester);

    // 下载目录已经在 _directories 里，来源行不能再渲染一遍。
    expect(find.text(downloads), findsOneWidget);
    expect(find.text(musicDir), findsOneWidget);

    final sourcesCard = find
        .ancestor(of: find.text(downloads), matching: find.byType(GlassSurface))
        .first;

    expect(find.text('0 songs · 2 folders'), findsOneWidget);
    expect(
      find.descendant(of: sourcesCard, matching: find.text('Music')),
      findsOneWidget,
    );
    expect(find.byTooltip(musicDir), findsOneWidget);
    expect(find.byTooltip('Remove · Music'), findsOneWidget);

    // 手动添加的目录可以移除；下载目录由下载功能托管，不给移除按钮。
    expect(
      find.descendant(of: sourcesCard, matching: find.byIcon(CupertinoIcons.xmark)),
      findsOneWidget,
    );
  });

  testWidgets('下载目录那一行可点，直接进下载目录页面', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    // 转场原点也是全局记录，测试之间必须清掉。
    debugResetCardExpandOrigins();
    addTearDown(debugResetCardExpandOrigins);

    SharedPreferences.setMockInitialValues({
      'local_music_download_dir_v1': downloads,
      'local_music_dirs_v1': <String>[downloads, musicDir],
    });
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final library = LocalMusicLibrary(storage: storage);
    await library.init();

    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const LocalMusicScreen(),
        ),
        GoRoute(
          path: '/download-folder',
          pageBuilder: (context, state) => expandablePage(
            state.pageKey,
            const CupertinoPageScaffold(child: Text('download-folder')),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localMusicLibraryProvider.overrideWith((ref) async => library),
        ],
        child: CupertinoApp.router(
          // 下载目录这一行的标题带着「· 自动收录」，按英文断言更明确。
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Downloads · added automatically'));
    await tester.pumpAndSettle();

    expect(find.text('download-folder'), findsOneWidget);
  });

  testWidgets('文件管理入口沿用设置页的卡片展开转场', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    activePageTransitionStyle = PageTransitionStyle.anchorShrink;
    addTearDown(() => activePageTransitionStyle = PageTransitionStyle.defaultStyle);
    // 这个页面自己的展开原点也是全局记录，测试之间必须清掉。
    debugResetCardExpandOrigins();
    addTearDown(debugResetCardExpandOrigins);

    SharedPreferences.setMockInitialValues({
      'local_music_download_dir_v1': downloads,
      'local_music_dirs_v1': <String>[downloads, musicDir],
    });
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final library = LocalMusicLibrary(storage: storage);
    await library.init();

    final recorder = _RouteRecorder();
    final router = GoRouter(
      observers: [recorder],
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const LocalMusicScreen(),
        ),
        GoRoute(
          path: '/local-file-manager',
          pageBuilder: (context, state) => expandablePage(
            state.pageKey,
            const CupertinoPageScaffold(child: Text('file-manager')),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localMusicLibraryProvider.overrideWith((ref) async => library),
        ],
        child: CupertinoApp.router(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('File manager').last);
    await tester.pumpAndSettle();

    expect(find.text('file-manager'), findsOneWidget);
    // expandablePage 只有拿到源矩形才把路由设成透明（卡片矩形 morph）；
    // 拿不到就退化成不透明页 + 上滑淡入，也就是"和设置页手感不一样"。
    expect(
      (recorder.pushed.last as ModalRoute<dynamic>).opaque,
      isFalse,
      reason: '入口必须先 captureCardExpandOrigin，否则转场退回上滑淡入',
    );
  });

  testWidgets('「导出已下载的歌」在本地音乐设置页，数量只算下完的', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({
      'local_music_download_dir_v1': downloads,
      'local_music_dirs_v1': <String>[downloads, musicDir],
    });
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final library = LocalMusicLibrary(storage: storage);
    await library.init();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localMusicLibraryProvider.overrideWith((ref) async => library),
          // 桌面端没有「导出」这一步（下载直接落公共目录）。要验证这张卡，
          // 得先站到一个本来会显示它的平台上。
          localFileSystemProvider.overrideWithValue(
            AndroidFileSystem(channel: const MethodChannel('test')),
          ),
          // 真身要构造 DownloadService（连 Connectivity 插件），测试里直接
          // 给一份固定任务列表。
          downloadTasksProvider.overrideWithValue([
            DownloadTask(
              id: 'done',
              musicId: 'm1',
              name: 'Downloaded',
              singer: 'Someone',
              savePath: '/x/downloaded.flac',
              status: DownloadStatus.completed,
              createdAt: DateTime(2026, 11, 18),
            ),
            // 没下完的不算：它还没有文件可导。
            DownloadTask(
              id: 'pending',
              musicId: 'm2',
              name: 'Still going',
              singer: 'Someone',
              status: DownloadStatus.downloading,
              createdAt: DateTime(2026, 11, 18),
            ),
          ]),
        ],
        child: const CupertinoApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: LocalMusicScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Export downloaded songs'), findsOneWidget);
    expect(find.text('1 ready to export'), findsOneWidget);
  });

  testWidgets('移除目录时该行立刻消失，不等歌单同步完成', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({
      'local_music_download_dir_v1': downloads,
      'local_music_dirs_v1': <String>[downloads, musicDir],
    });
    final storage = StorageService.forTesting(
      await SharedPreferences.getInstance(),
    );
    final library = LocalMusicLibrary(storage: storage);
    await library.init();
    final playlistService = _BlockingPlaylistService();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localMusicLibraryProvider.overrideWith((ref) async => library),
          playlistServiceProvider.overrideWithValue(playlistService),
        ],
        child: const CupertinoApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: LocalMusicScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(musicDir), findsOneWidget);
    final libraryCard = find
        .ancestor(of: find.text(musicDir), matching: find.byType(GlassSurface))
        .first;
    await tester.tap(
      find.descendant(of: libraryCard, matching: find.byIcon(CupertinoIcons.xmark)),
    );
    // 歌单同步还卡在 Completer 上，这里只推进一帧。
    await tester.pump();

    expect(
      find.text(musicDir),
      findsNothing,
      reason: '点了移除就该立刻从列表撤下，不能等整条落库链路跑完',
    );
    expect(find.text(downloads), findsOneWidget);
    expect(library.directories, isNot(contains(musicDir)));

    playlistService.release.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
