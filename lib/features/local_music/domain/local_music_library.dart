import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/features/player/domain/music_item.dart';

import 'android_directory_access.dart';
import 'local_audio_content_index.dart';
import 'local_music_debug_log.dart';
import 'local_music_scanner.dart';
import 'local_scan_rules.dart';
import 'music_scrape_store.dart';
import 'security_scoped_directory.dart';

/// 持久化的本地音乐索引：目录 → 文件列表 → 元数据。
/// 与 PlaylistService 的 `local` 系统歌单解耦：这里保存扫描索引与
/// 刮削身份（songmid/hash），歌曲本体写入 `local` 歌单。
class LocalMusicLibrary {
  // Keep the public named argument `storage` stable for tests and callers.
  LocalMusicLibrary({
    required StorageService storage,
    LocalMusicScanner? scanner,
    MusicScrapeStore? scrapeStore,
    this._documentsDirectory = getApplicationDocumentsDirectory,
    // ignore: prefer_initializing_formals
  }) : _storage = storage,
       _scanner = scanner ?? LocalMusicScanner(),
       _scrapeStore = scrapeStore ?? MusicScrapeStore(storage: storage);

  static const _indexKey = 'local_music_index_v1';
  static const _dirsKey = 'local_music_dirs_v1';
  static const _downloadDirKey = 'local_music_download_dir_v1';
  static const _androidMediaStoreEnabledKey =
      'local_music_android_mediastore_enabled_v1';
  static const _scanRulesKey = 'local_scan_rules_v1';
  static const _importsDirKey = 'local_music_imports_dir_v1';

  /// 当前生效的扫描规则。
  LocalScanRules get scanRules => _scanRules;
  LocalScanRules _scanRules = const LocalScanRules();

  /// 更新扫描规则并落盘；下一次扫描生效。
  Future<void> setScanRules(LocalScanRules rules) async {
    _scanRules = rules;
    _scanner.rules = rules;
    await _storage.setJson(_scanRulesKey, rules.toJson());
  }

  final StorageService _storage;
  final LocalMusicScanner _scanner;
  final MusicScrapeStore _scrapeStore;
  final Future<Directory> Function() _documentsDirectory;

  /// 内嵌封面缓存目录（懒加载）。
  Future<Directory>? _artworkDir;

  String? _importsDirectoryPath;

  /// path → 已解析元数据（刮削前）。
  final Map<String, Map<String, dynamic>> _files = {};

  // 文件索引仍逐路径持久化。曲库、搜索、最近添加和刮削共用去重后的视图。
  final _duplicatePaths = <String>{};
  Future<void> _importQueue = Future.value();

  /// 已配置的扫描目录。
  List<String> _directories = [];

  /// 下载目录（自动纳入扫描，不可手动移除；null 表示未配置）。
  String? _downloadDirectory;

  bool _initialized = false;
  Future<void>? _initializing;

  List<String> get directories => List.unmodifiable(_directories);
  String? get downloadDirectory => _downloadDirectory;

  /// 「导入音频文件」的存放目录（App 沙盒内）；null 表示尚未导入。
  ///
  /// UI 用它把这一行从普通目录行里挑出来，显示成「导入的文件」而不是一串
  /// 沙盒绝对路径。
  String? get importedFilesDirectory => _importsDirectoryPath;
  bool get androidMediaStoreEnabled =>
      _storage.getBool(_androidMediaStoreEnabledKey) == true;
  bool get hasConfiguredSources =>
      _directories.isNotEmpty ||
      _downloadDirectory != null ||
      androidMediaStoreEnabled;
  int get fileCount => _files.length - _duplicatePaths.length;

  Iterable<MapEntry<String, Map<String, dynamic>>> get _visibleEntries =>
      _duplicatePaths.isEmpty
      ? _files.entries
      : _files.entries.where((entry) => !_duplicatePaths.contains(entry.key));

  Map<String, Map<String, dynamic>> get files => Map.unmodifiable(
    _duplicatePaths.isEmpty ? _files : Map.fromEntries(_visibleEntries),
  );

  Map<String, dynamic>? scrapedIdentity(String path) =>
      _scrapeStore.identityOf(path);

  /// 解析出的全部本地歌曲（含刮削身份）。
  List<MusicItem> get songs => [
    for (final entry in _visibleEntries) _toMusicItem(entry.value),
  ];

  /// 按「文件修改时间」倒序的歌曲列表，用于「最近添加」这类规则歌单。
  ///
  /// 不另存一份「入库时间」：修改时间就是用户往目录里丢文件的时间，
  /// 而多存一个字段意味着老索引全要迁移一次。
  List<MusicItem> get songsByRecentlyAdded {
    final entries = _visibleEntries.map((entry) => entry.value).toList()
      ..sort((a, b) {
        final left = a['modifiedAt']?.toString() ?? '';
        final right = b['modifiedAt']?.toString() ?? '';
        return right.compareTo(left);
      });
    return entries.map(_toMusicItem).toList();
  }

  /// 按 [MusicItem.id]（`local:<sha1(path)>`）查一首本地歌曲。
  ///
  /// 逐个建 [MusicItem] 再比 id 会把整库都构造一遍，这里直接比对路径摘要，
  /// 命中之前不构造对象。找不到返回 null。
  MusicItem? songById(String id) {
    const prefix = 'local:';
    if (!id.startsWith(prefix)) return null;
    final digest = id.substring(prefix.length);
    if (digest.isEmpty) return null;
    for (final entry in _files.values) {
      final path = entry['path']?.toString() ?? '';
      if (path.isEmpty) continue;
      if (sha1.convert(utf8.encode(path)).toString() == digest) {
        return _toMusicItem(entry);
      }
    }
    return null;
  }

  /// 写完文件 tag 之后，把索引里的 size / modifiedAt 对齐到新文件。
  ///
  /// 不同步的话，下次增量重扫会发现 size 变了，误判成「文件被外部改动」而丢掉
  /// 刮削身份（songmid / 歌词 / 封面）。SAF 这类拿不到 dart:io 路径的条目、
  /// 或文件已不存在的条目直接跳过。
  Future<void> noteFileRewritten(String path) async {
    final entry = _files[path];
    if (entry == null) return;
    final file = File(path);
    try {
      if (!await file.exists()) return;
      final stat = await file.stat();
      _files[path] = {
        ...entry,
        'size': stat.size,
        'modifiedAt': stat.modified.toIso8601String(),
      }..remove(LocalAudioContentIndex.digestKey);
      await _refreshDuplicates();
      await _persistIndex();
    } catch (error) {
      LocalMusicDebugLog.warning(
        'library.note_file_rewritten.failed',
        'path=${LocalMusicDebugLog.quote(path)} error=$error',
      );
    }
  }

  Future<void> init() {
    if (_initialized) return Future.value();
    return _initializing ??= _init().whenComplete(() => _initializing = null);
  }

  Future<void> _init() async {
    LocalMusicDebugLog.info('library.init.start', 'loading local music index');
    _directories = _storage.getStringList(_dirsKey);
    _downloadDirectory = _storage.getString(_downloadDirKey);
    final rawRules = _storage.getJson(_scanRulesKey);
    _scanRules = rawRules == null
        ? const LocalScanRules()
        : LocalScanRules.fromJson(rawRules);
    _scanner.rules = _scanRules;
    _loadIndex();
    _importsDirectoryPath = _storage.getString(_importsDirKey);
    await _scrapeStore.init();
    await _restoreImportsDirectory();
    await _deduplicateDirectories();
    LocalMusicDebugLog.info(
      'library.init.loaded',
      'directories=${_directories.length} downloadDir=${LocalMusicDebugLog.quote(_downloadDirectory)} mediaStore=$androidMediaStoreEnabled files=${_files.length} scraped=${_scrapeStore.length}',
    );
    await SecurityScopedDirectory.restore();
    await _pruneMissingFiles();
    if (await _refreshDuplicates()) await _persistIndex();
    _initialized = true;
    LocalMusicDebugLog.info(
      'library.init.finish',
      'files=${_files.length} scraped=${_scrapeStore.length}',
    );
  }

  /// 旧版可能把同一文件保存成多份。只折叠字节相同的条目，优先展示
  /// 已有歌词、封面和匹配信息的那份。分数相同时沿用原有入库顺序。
  Future<bool> _refreshDuplicates() async {
    _duplicatePaths.removeWhere((path) => !_files.containsKey(path));
    final changed = await LocalAudioContentIndex(_files).fillMissingDigests();
    final byDigest = <String, String>{};
    _duplicatePaths.clear();
    for (final entry in _files.entries) {
      final digest = entry.value[LocalAudioContentIndex.digestKey];
      if (digest is! String || digest.isEmpty) continue;
      final previous = byDigest[digest];
      if (previous == null) {
        byDigest[digest] = entry.key;
      } else if (_metadataScore(entry.key) > _metadataScore(previous)) {
        _duplicatePaths.add(previous);
        byDigest[digest] = entry.key;
      } else {
        _duplicatePaths.add(entry.key);
      }
    }
    return changed;
  }

  int _metadataScore(String path) {
    final identity = scrapedIdentity(path);
    final artwork = identity?['artwork'] ?? _files[path]?['artwork'];
    return (_nonEmptyString(identity?['lyrics']) == null ? 0 : 4) +
        (_nonEmptyString(artwork) == null ? 0 : 2) +
        (identity == null ? 0 : 1);
  }

  /// iOS 更新后沙盒根路径可能变化。清理失效文件前先迁移已导入的索引和刮削结果。
  Future<void> _restoreImportsDirectory() async {
    final old = _importsDirectoryPath;
    if (old == null || !_directories.contains(old)) return;
    final imports = await _importsDirectory();
    final current = imports.path;
    if (current == old || !await imports.exists()) return;
    _directories = [for (final dir in _directories) dir == old ? current : dir];
    // 音频在 Documents/imports，内嵌封面和刮削的封面也可能指向旧沙盒。
    final oldDocuments = Directory(old).parent;
    final roots = {
      normalizeLocalMusicPath(oldDocuments.path): imports.parent.path,
      if (Platform.isIOS)
        '${oldDocuments.parent.path}/Library':
            '${imports.parent.parent.path}/Library',
    };
    void relocateArtwork(Map<String, dynamic> entry) {
      final artwork = entry['artwork'];
      if (artwork is! String || artwork.isEmpty) return;
      final path = normalizeLocalMusicPath(artwork);
      for (final root in roots.entries) {
        if (path.startsWith('${root.key}/')) {
          entry['artwork'] = root.value + path.substring(root.key.length);
          break;
        }
      }
    }

    final moved = <String, Map<String, dynamic>>{};
    final prefix = '$old${Platform.pathSeparator}';
    for (final path
        in _files.keys.where((p) => p.startsWith(prefix)).toList()) {
      final newPath = current + path.substring(old.length);
      final entry = _files.remove(path)!..['path'] = newPath;
      relocateArtwork(entry);
      _files[newPath] = entry;
      final identity = _scrapeStore.identityOf(path);
      if (identity != null) {
        _scrapeStore.discard(path);
        final updated = Map<String, dynamic>.from(identity);
        relocateArtwork(updated);
        moved[newPath] = updated;
      }
    }
    await _scrapeStore.saveAll(moved);
    _importsDirectoryPath = current;
    await _persistIndex();
    await _persistDirectories();
    await _storage.setString(_importsDirKey, current);
  }

  /// 判断 [candidate] 是否是旧版覆盖安装残留的沙盒 downloads 目录。
  bool _isStaleDownloadDirectory(String candidate, String activeDownloadDir) {
    final normCandidate = _stripTrailingSlash(
      normalizeLocalMusicPath(candidate),
    );
    final normActive = _stripTrailingSlash(
      normalizeLocalMusicPath(activeDownloadDir),
    );
    if (normCandidate == normActive) return true;
    final lowerCandidate = normCandidate.toLowerCase();
    final lowerActive = normActive.toLowerCase();
    if (!lowerActive.endsWith('/downloads') ||
        !lowerCandidate.endsWith('/downloads')) {
      return false;
    }
    // iOS 覆盖安装后应用沙盒容器 UUID 变化：/Containers/Data/Application/<OLD>/.../downloads
    final isSandboxContainer =
        lowerCandidate.contains('/containers/data/application/') &&
        lowerActive.contains('/containers/data/application/');
    if (isSandboxContainer) return true;
    // 其他平台上同为 downloads 目录但旧路径已不存在时一并清理。
    return !Directory(candidate).existsSync();
  }

  String _stripTrailingSlash(String path) {
    var result = path;
    while (result.length > 1 && result.endsWith('/')) {
      result = result.substring(0, result.length - 1);
    }
    return result;
  }

  /// 清理重复目录条目及历史覆盖安装残留的旧 downloads 沙盒目录。
  Future<void> _deduplicateDirectories() async {
    final seen = <String>{};
    final cleaned = <String>[];
    final downloadDir = _downloadDirectory;
    for (final dir in _directories) {
      final norm = _stripTrailingSlash(normalizeLocalMusicPath(dir));
      if (norm.isEmpty || !seen.add(norm)) continue;
      if (downloadDir != null &&
          downloadDir.isNotEmpty &&
          norm != _stripTrailingSlash(normalizeLocalMusicPath(downloadDir)) &&
          _isStaleDownloadDirectory(dir, downloadDir)) {
        continue;
      }
      cleaned.add(dir);
    }
    if (cleaned.length != _directories.length) {
      _directories = cleaned;
      await _persistDirectories();
    }
  }

  /// iOS 等沙盒路径变化时，把旧下载目录的索引与刮削缓存迁移到新路径，避免重复收录或丢失元数据。
  Future<void> _relocateDownloadEntries(
    String oldDir,
    String newDir,
  ) async {
    final normOld = _stripTrailingSlash(normalizeLocalMusicPath(oldDir));
    final normNew = _stripTrailingSlash(normalizeLocalMusicPath(newDir));
    if (normOld == normNew) return;
    if (Directory(oldDir).existsSync() || !Directory(newDir).existsSync()) {
      return;
    }
    final oldPrefix = '$normOld/';
    final moved = <String, Map<String, dynamic>>{};
    var changed = false;
    for (final key in _files.keys.toList()) {
      final normKey = normalizeLocalMusicPath(key);
      if (!normKey.startsWith(oldPrefix)) continue;
      final suffix = normKey.substring(normOld.length);
      final newPath = '$newDir$suffix';
      final entry = _files.remove(key)!..['path'] = newPath;
      _files[newPath] = entry;
      final identity = _scrapeStore.identityOf(key);
      if (identity != null) {
        _scrapeStore.discard(key);
        moved[newPath] = Map<String, dynamic>.from(identity);
      }
      changed = true;
    }
    if (changed) {
      if (moved.isNotEmpty) await _scrapeStore.saveAll(moved);
      await _persistIndex();
    }
  }

  /// 设置下载目录为自动扫描目录（覆盖旧值并触发一次重扫）。
  Future<int> setDownloadDirectory(String directoryPath) async {
    final previous = _downloadDirectory;
    if (previous != null && previous.isNotEmpty && previous != directoryPath) {
      await _relocateDownloadEntries(previous, directoryPath);
    }
    _downloadDirectory = directoryPath;
    await _storage.setString(_downloadDirKey, directoryPath);
    final normPrevious = previous == null || previous.isEmpty
        ? null
        : _stripTrailingSlash(normalizeLocalMusicPath(previous));
    _directories = _directories
        .where((dir) {
          final norm = _stripTrailingSlash(normalizeLocalMusicPath(dir));
          if (normPrevious != null && norm == normPrevious) return false;
          if (_isStaleDownloadDirectory(dir, directoryPath)) return false;
          return true;
        })
        .toList(growable: false);
    await _persistDirectories();
    return addDirectory(directoryPath);
  }

  /// 启用并扫描 Android MediaStore。默认 Android 本地音乐入口优先走这里。
  Future<int> enableAndroidMediaStore({
    void Function(int scanned, int total)? onProgress,
  }) async {
    await _storage.setBool(_androidMediaStoreEnabledKey, true);
    return rescanAndroidMediaStore(onProgress: onProgress);
  }

  Future<int> rescanAndroidMediaStore({
    void Function(int scanned, int total)? onProgress,
  }) async {
    LocalMusicDebugLog.info(
      'library.android_mediastore.start',
      'enabled=$androidMediaStoreEnabled',
    );
    final rawTracks = await AndroidDirectoryAccess.scanMediaStore();
    final tracks = rawTracks.map(_androidTrackFromMap).toList(growable: false);
    LocalMusicDebugLog.info(
      'library.android_mediastore.loaded',
      'tracks=${tracks.length}',
    );
    return _upsertPlatformTracks(
      source: 'mediaStore',
      tracks: tracks,
      onProgress: onProgress,
      staleFilter: (entry) => entry['androidSource'] == 'mediaStore',
    );
  }

  Future<int> addAndroidSafDirectory(
    String directoryPath, {
    void Function(int scanned, int total)? onProgress,
  }) async {
    LocalMusicDebugLog.info(
      'library.android_saf.start',
      'directory=${LocalMusicDebugLog.quote(directoryPath)}',
    );
    if (!_directories.contains(directoryPath)) {
      _directories = [..._directories, directoryPath];
      await _persistDirectories();
    }
    final rawTracks = await AndroidDirectoryAccess.scanSelectedDirectory();
    final tracks = rawTracks
        .map((entry) => _androidTrackFromMap(entry, safRoot: directoryPath))
        .toList(growable: false);
    LocalMusicDebugLog.info(
      'library.android_saf.loaded',
      'directory=${LocalMusicDebugLog.quote(directoryPath)} tracks=${tracks.length}',
    );
    return _upsertPlatformTracks(
      source: 'saf',
      tracks: tracks,
      onProgress: onProgress,
      staleFilter: (entry) =>
          entry['androidSource'] == 'saf' && entry['safRoot'] == directoryPath,
    );
  }

  LocalTrack _androidTrackFromMap(
    Map<String, dynamic> entry, {
    String? safRoot,
  }) {
    final fileName = entry['fileName']?.toString() ?? '';
    final path = entry['path']?.toString().trim() ?? '';
    final contentUri = entry['contentUri']?.toString();
    final modifiedMillis = _asInt(entry['modifiedAtMillis']);
    final durationMillis = _asInt(entry['durationMillis']);
    final bitrate = _asNullableInt(entry['bitrate']);
    final cleanTitle = _cleanAndroidText(entry['title']);
    final title = cleanTitle ?? titleFromFileName(fileName);
    final artist = _cleanAndroidArtist(entry['artist']);
    return LocalTrack(
      path: path.isNotEmpty ? path : contentUri ?? '',
      fileName: fileName.isNotEmpty ? fileName : titleFromFileName(path),
      extension: entry['extension']?.toString() ?? _extensionOf(fileName),
      size: _asInt(entry['size']),
      modifiedAt: modifiedMillis > 0
          ? DateTime.fromMillisecondsSinceEpoch(modifiedMillis)
          : DateTime.fromMillisecondsSinceEpoch(0),
      title: title,
      artist: artist ?? '未知歌手',
      album: _cleanAndroidText(entry['album']) ?? '',
      duration: Duration(milliseconds: durationMillis),
      bitrate: bitrate,
      hasEmbeddedTags: cleanTitle != null && artist != null,
      hasEmbeddedArtwork: false,
      contentUri: contentUri,
      androidSource: entry['androidSource']?.toString(),
      safRoot: safRoot ?? entry['safRoot']?.toString(),
      mimeType: entry['mimeType']?.toString(),
    );
  }

  Future<void> upsertAndroidImportedAudio(Map<String, dynamic> entry) async {
    final track = _androidTrackFromMap({
      ...entry,
      'androidSource': entry['androidSource']?.toString().isNotEmpty == true
          ? entry['androidSource']
          : 'externalIntent',
    });
    await _upsertPlatformTracks(
      source: 'externalIntent',
      tracks: [track],
      staleFilter: (value) => false,
    );
  }

  Future<int> _upsertPlatformTracks({
    required String source,
    required List<LocalTrack> tracks,
    required bool Function(Map<String, dynamic> entry) staleFilter,
    void Function(int scanned, int total)? onProgress,
  }) async {
    final discoveredPaths = <String>{};
    var invalidatedChanged = 0;
    for (var index = 0; index < tracks.length; index++) {
      final track = tracks[index];
      if (track.path.isEmpty) continue;
      discoveredPaths.add(track.path);
      final previous = _files[track.path];
      final previousModified = DateTime.tryParse(
        previous?['modifiedAt']?.toString() ?? '',
      );
      if (previous != null &&
          (previous['size'] != track.size ||
              previousModified != track.modifiedAt)) {
        _scrapeStore.discard(track.path);
        invalidatedChanged++;
        LocalMusicDebugLog.warning(
          'library.platform_file_changed',
          'source=$source path=${LocalMusicDebugLog.quote(track.path)} oldSize=${previous['size']} newSize=${track.size}',
        );
      }
      _files[track.path] = {
        'path': track.path,
        if (previous?['size'] == track.size &&
            previousModified == track.modifiedAt)
          LocalAudioContentIndex.digestKey:
              ?previous?[LocalAudioContentIndex.digestKey],
        'fileName': track.fileName,
        'extension': track.extension,
        'size': track.size,
        'modifiedAt': track.modifiedAt.toIso8601String(),
        'title': track.title,
        'artist': track.artist,
        'album': track.album,
        'hasEmbeddedTags': track.hasEmbeddedTags,
        'hasEmbeddedArtwork': track.hasEmbeddedArtwork,
        'duration': track.duration.inSeconds,
        if (track.bitrate != null) 'bitrate': track.bitrate,
        if (track.contentUri != null && track.contentUri!.isNotEmpty)
          'contentUri': track.contentUri,
        if (track.androidSource != null && track.androidSource!.isNotEmpty)
          'androidSource': track.androidSource,
        if (track.safRoot != null && track.safRoot!.isNotEmpty)
          'safRoot': track.safRoot,
        if (track.mimeType != null && track.mimeType!.isNotEmpty)
          'mimeType': track.mimeType,
      };
      LocalMusicDebugLog.info(
        'library.platform_index.upsert',
        'source=$source ${LocalMusicDebugLog.indexedFile(_files[track.path]!)}',
      );
      onProgress?.call(index + 1, tracks.length);
    }
    final stalePaths = _files.entries
        .where(
          (entry) =>
              staleFilter(entry.value) && !discoveredPaths.contains(entry.key),
        )
        .map((entry) => entry.key)
        .toList(growable: false);
    if (stalePaths.isNotEmpty) {
      LocalMusicDebugLog.warning(
        'library.platform_stale_removed',
        "source=$source count=${stalePaths.length} sample=${stalePaths.take(5).map(LocalMusicDebugLog.quote).join(' | ')}",
      );
    }
    for (final path in stalePaths) {
      _files.remove(path);
      _scrapeStore.discard(normalizeLocalMusicPath(path));
    }
    await _refreshDuplicates();
    await Future.wait([_persistIndex(), _scrapeStore.flush()]);
    LocalMusicDebugLog.info(
      'library.platform_scan.finish',
      'source=$source tracks=${tracks.length} invalidated=$invalidatedChanged stale=${stalePaths.length} files=${_files.length}',
    );
    return tracks.length;
  }

  String? _cleanAndroidText(Object? value) {
    final text = value?.toString().trim() ?? '';
    if (text.isEmpty || text == '<unknown>') return null;
    return text;
  }

  String? _cleanAndroidArtist(Object? value) {
    final text = _cleanAndroidText(value);
    if (text == null) return null;
    final normalized = text.toLowerCase();
    if (normalized == 'unknown' ||
        normalized == 'unknown artist' ||
        text == '未知歌手' ||
        text == '未知艺术家') {
      return null;
    }
    return text;
  }

  int _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  int? _asNullableInt(Object? value) {
    if (value == null) return null;
    final parsed = _asInt(value);
    return parsed <= 0 ? null : parsed;
  }

  String _extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    return dot >= 0 && dot < fileName.length - 1
        ? fileName.substring(dot + 1).toLowerCase()
        : '';
  }

  void _loadIndex() {
    _files.clear();
    for (final entry in _storage.getJsonList(_indexKey)) {
      final path = entry['path']?.toString();
      if (path != null && path.isNotEmpty) {
        _files[path] = Map<String, dynamic>.from(entry);
      }
    }
  }

  Future<void> _persistIndex() async {
    await _storage.setJsonList(
      _indexKey,
      _files.values.map((entry) => Map<String, dynamic>.from(entry)).toList(),
    );
  }

  Future<void> _persistDirectories() async {
    await _storage.setStringList(_dirsKey, _directories);
  }

  /// 启动时校验文件是否存在，移除失效条目。
  Future<void> _pruneMissingFiles() async {
    final missing = <String>[];
    for (final entry in _files.entries) {
      final path = entry.key;
      final value = entry.value;
      final contentUri = value['contentUri']?.toString();
      final androidSource = value['androidSource']?.toString();
      // MediaStore/SAF entries may be content backed and are validated by their
      // own rescans. Do not delete them just because dart:io cannot stat them.
      if ((androidSource == 'mediaStore' || androidSource == 'saf') &&
          contentUri != null &&
          contentUri.isNotEmpty) {
        continue;
      }
      if (Uri.tryParse(path)?.scheme == 'content') continue;
      final stat = await File(path).stat();
      if (stat.type != FileSystemEntityType.file) {
        missing.add(path);
        continue;
      }
      value['size'] ??= stat.size;
      value['modifiedAt'] ??= stat.modified.toIso8601String();
      if (value['size'] != stat.size ||
          value['modifiedAt'] != stat.modified.toIso8601String()) {
        value.remove(LocalAudioContentIndex.digestKey);
      }
    }
    if (missing.isEmpty) return;
    LocalMusicDebugLog.warning(
      'library.prune_missing',
      "count=${missing.length} sample=${missing.take(5).map(LocalMusicDebugLog.quote).join(' | ')}",
    );
    for (final path in missing) {
      _files.remove(path);
      _scrapeStore.discard(normalizeLocalMusicPath(path));
    }
    await Future.wait([_persistIndex(), _scrapeStore.flush()]);
  }

  /// 添加扫描目录并增量扫描。
  Future<int> addDirectory(
    String directoryPath, {
    void Function(int scanned, int total)? onProgress,
  }) async {
    LocalMusicDebugLog.info(
      'library.add_directory.start',
      'directory=${LocalMusicDebugLog.quote(directoryPath)} knownDirs=${_directories.length}',
    );
    final normTarget = _stripTrailingSlash(
      normalizeLocalMusicPath(directoryPath),
    );
    if (!_directories.any(
      (dir) => _stripTrailingSlash(normalizeLocalMusicPath(dir)) == normTarget,
    )) {
      _directories = [..._directories, directoryPath];
      await _persistDirectories();
      LocalMusicDebugLog.info(
        'library.directory.persisted',
        'directory=${LocalMusicDebugLog.quote(directoryPath)} dirs=${_directories.length}',
      );
    }
    final discoveredPaths = <String>{};
    var skippedUnchanged = 0;
    var invalidatedChanged = 0;
    final indexedPaths = {
      for (final path in _files.keys) normalizeLocalMusicPath(path): path,
    };
    final tracks = await _scanner.scanDirectory(
      directoryPath,
      onDiscoveredPath: discoveredPaths.add,
      shouldSkip: (path) async {
        final normalizedPath = normalizeLocalMusicPath(path);
        final indexedPath = indexedPaths[normalizedPath];
        final entry = indexedPath == null ? null : _files[indexedPath];
        if (entry == null) return false;
        // Scrape identities may be keyed with either separator; normalize so a
        // stale identity is actually discarded on the host that stored it.
        final scrapeKey = normalizedPath;
        try {
          // Async stat: statSync ran once per file on the UI isolate and froze
          // the app while a large library was being re-scanned.
          final stat = await File(path).stat();
          final indexedModified = DateTime.tryParse(
            entry['modifiedAt']?.toString() ?? '',
          );
          if (entry['size'] != stat.size || indexedModified != stat.modified) {
            _scrapeStore.discard(scrapeKey);
            invalidatedChanged++;
            LocalMusicDebugLog.warning(
              'library.file_changed',
              'path=${LocalMusicDebugLog.quote(path)} oldSize=${entry['size']} newSize=${stat.size} oldModified=${LocalMusicDebugLog.quote(indexedModified)} newModified=${stat.modified.toIso8601String()}',
            );
            return false;
          }
        } catch (error) {
          LocalMusicDebugLog.warning(
            'library.file_stat_error',
            'path=${LocalMusicDebugLog.quote(path)} error=$error',
          );
          return false;
        }
        final identity = _scrapeStore.identityOf(scrapeKey);
        final hasLyrics = identity?['lyrics']?.toString().isNotEmpty == true;
        final hasArtwork = identity?['artwork']?.toString().isNotEmpty == true;
        // 歌词和封面分别刮削；不能因为已有歌词就跳过缺封面的文件。
        final shouldSkip = hasLyrics && hasArtwork;
        if (shouldSkip) {
          skippedUnchanged++;
        } else {
          LocalMusicDebugLog.info(
            'library.rescrape_needed',
            'path=${LocalMusicDebugLog.quote(path)} hasLyrics=$hasLyrics hasArtwork=$hasArtwork',
          );
        }
        return shouldSkip;
      },
      onProgress: onProgress,
    );
    for (final track in tracks) {
      final indexedPath = indexedPaths[normalizeLocalMusicPath(track.path)];
      // Keep the persisted key when the scanner only changes path separators.
      // Otherwise the old entry remains addressable and the rescan creates a
      // second logical entry for the same file.
      final storagePath = indexedPath ?? track.path;
      final currentEntry = indexedPath == null ? null : _files[indexedPath];
      String? artworkPath = currentEntry?['artwork']?.toString();
      final embedded = track.embeddedArtwork;
      if (embedded != null && embedded.isNotEmpty) {
        artworkPath = await _persistEmbeddedArtwork(storagePath, embedded);
        LocalMusicDebugLog.info(
          'library.embedded_artwork.persisted',
          'bytes=${embedded.length} path=${LocalMusicDebugLog.quote(artworkPath)} track=${LocalMusicDebugLog.quote(storagePath)}',
        );
      } else {
        // 内嵌图为空时退回同目录的专辑封面。直接存文件路径：`_toMusicItem`
        // 会把非 URL 的值当成本地文件转成 file:// URI。
        final folderArtwork = track.folderArtworkPath;
        if (folderArtwork != null && folderArtwork.isNotEmpty) {
          artworkPath = folderArtwork;
        }
      }
      _files[storagePath] = {
        'path': storagePath,
        if (currentEntry?['size'] == track.size &&
            currentEntry?['modifiedAt'] == track.modifiedAt.toIso8601String())
          LocalAudioContentIndex.digestKey:
              ?currentEntry?[LocalAudioContentIndex.digestKey],
        'fileName': track.fileName,
        'extension': track.extension,
        'size': track.size,
        'modifiedAt': track.modifiedAt.toIso8601String(),
        'title': track.title,
        'artist': track.artist,
        'album': track.album,
        'hasEmbeddedTags': track.hasEmbeddedTags,
        'hasEmbeddedArtwork': track.hasEmbeddedArtwork,
        'duration': track.duration.inSeconds,
        if (track.bitrate != null) 'bitrate': track.bitrate,
        if (artworkPath != null) 'artwork': artworkPath,
      };
      LocalMusicDebugLog.info(
        'library.index.upsert',
        LocalMusicDebugLog.indexedFile(_files[storagePath]!),
      );
    }
    // Stale detection must not depend on path separators: index keys can be
    // stored with '/' (e.g. from `Directory.systemTemp.createTemp` or a
    // content URI) while this prefix used `Platform.pathSeparator`. On Windows
    // that mismatch made `startsWith` false for every entry, so deleted files
    // were never pruned from the library index. Normalize both sides.
    final directory = normalizeLocalMusicPath(directoryPath);
    final prefix = directory.endsWith('/') ? directory : '$directory/';
    final normalizedDiscovered = discoveredPaths
        .map(normalizeLocalMusicPath)
        .toSet();
    final stalePaths = _files.keys
        .where(
          (path) =>
              normalizeLocalMusicPath(path).startsWith(prefix) &&
              !normalizedDiscovered.contains(normalizeLocalMusicPath(path)),
        )
        .toList(growable: false);
    if (stalePaths.isNotEmpty) {
      LocalMusicDebugLog.warning(
        'library.stale_removed',
        "count=${stalePaths.length} sample=${stalePaths.take(5).map(LocalMusicDebugLog.quote).join(' | ')}",
      );
    }
    for (final path in stalePaths) {
      _files.remove(path);
      _scrapeStore.discard(normalizeLocalMusicPath(path));
    }
    await _refreshDuplicates();
    await Future.wait([_persistIndex(), _scrapeStore.flush()]);
    LocalMusicDebugLog.info(
      'library.add_directory.finish',
      'directory=${LocalMusicDebugLog.quote(directoryPath)} parsed=${tracks.length} discovered=${discoveredPaths.length} skipped=$skippedUnchanged invalidated=$invalidatedChanged stale=${stalePaths.length} files=${_files.length}',
    );
    return tracks.length;
  }

  /// 把用户挑中的音频文件复制进沙盒的 `imports/`，再按普通目录入库。
  ///
  /// 返回通过扫描规则的新文件路径，便于导入后只刮削这一批。单个文件失败时继续导入。
  Future<Set<String>> importAudioFiles(
    List<String> sourcePaths, {
    void Function(int copied, int total)? onCopyProgress,
    void Function(int scanned, int total)? onProgress,
    void Function()? onDuplicate,
  }) {
    // 页面退出后仍有可能在复制。下次导入要等本批完成查重、复制和入库。
    final batch = _importQueue.then(
      (_) => _importAudioBatch(
        sourcePaths,
        onCopyProgress: onCopyProgress,
        onProgress: onProgress,
        onDuplicate: onDuplicate,
      ),
    );
    _importQueue = batch.then<void>((_) {}, onError: (Object _) {});
    return batch;
  }

  Future<Set<String>> _importAudioBatch(
    List<String> sourcePaths, {
    void Function(int copied, int total)? onCopyProgress,
    void Function(int scanned, int total)? onProgress,
    void Function()? onDuplicate,
  }) async {
    if (sourcePaths.isEmpty) return const {};
    await init();
    final directory = await _importsDirectory();
    await directory.create(recursive: true);
    final content = LocalAudioContentIndex(_files);
    // 移除来源、扫描规则过滤或上次复制中断都可能留下未被索引的文件。
    await for (final file in directory.list(followLinks: false)) {
      if (file is File &&
          !_files.containsKey(file.path) &&
          kLocalAudioExtensions.contains(
            _extensionOf(file.uri.pathSegments.last),
          )) {
        content.add(file.path, (await file.stat()).size);
      }
    }
    final selected = <String>{};
    for (var i = 0; i < sourcePaths.length; i++) {
      final source = sourcePaths[i];
      try {
        if (source.isEmpty) continue;
        final file = File(source);
        final name = file.uri.pathSegments.last;
        if (!kLocalAudioExtensions.contains(_extensionOf(name))) continue;
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file || stat.size <= 0) continue;
        final existing = await content.findCopy(file, stat.size);
        if (existing != null) {
          if (_files.containsKey(existing) ||
              !selected.add(normalizeLocalMusicPath(existing))) {
            onDuplicate?.call();
          }
          continue;
        }
        final destination = await _reserveFile(directory, name);
        try {
          await file.copy(destination.path);
          content.add(destination.path, stat.size);
          selected.add(normalizeLocalMusicPath(destination.path));
        } catch (_) {
          if (await destination.exists()) await destination.delete();
          rethrow;
        }
      } catch (error, stackTrace) {
        LocalMusicDebugLog.warning(
          'library.import_audio.copy_failed',
          'source=${LocalMusicDebugLog.quote(source)} error=$error',
          stackTrace: stackTrace,
        );
      } finally {
        onCopyProgress?.call(i + 1, sourcePaths.length);
      }
    }
    LocalMusicDebugLog.info(
      'library.import_audio.copy',
      'requested=${sourcePaths.length} selected=${selected.length} dir=${LocalMusicDebugLog.quote(directory.path)}',
    );
    if (selected.isEmpty) return const {};
    _importsDirectoryPath = directory.path;
    await _storage.setString(_importsDirKey, directory.path);
    await addDirectory(directory.path, onProgress: onProgress);
    // 目录扫描还会解析旧文件，只把本批新增或重新启用的歌曲交给刮削。
    final imported = {
      for (final entry in _visibleEntries)
        if (selected.contains(normalizeLocalMusicPath(entry.key))) entry.key,
    };
    LocalMusicDebugLog.info(
      'library.import_audio.finish',
      'selected=${selected.length} indexed=${imported.length} files=${_files.length}',
    );
    return imported;
  }

  Future<Directory> _importsDirectory() async {
    final documents = await _documentsDirectory();
    return Directory('${documents.path}${Platform.pathSeparator}imports');
  }

  /// 目标位置已有同名文件时追加 ` (2)`、` (3)`……不覆盖用户已经导入的那份。
  Future<File> _reserveFile(Directory directory, String name) async {
    final dot = name.lastIndexOf('.');
    final stem = name.substring(0, dot);
    final extension = name.substring(dot);
    for (var i = 1; ; i++) {
      final suffix = i == 1 ? '' : ' ($i)';
      final candidate = File(
        '${directory.path}${Platform.pathSeparator}$stem$suffix$extension',
      );
      try {
        return await candidate.create(exclusive: true);
      } on PathExistsException {
        continue;
      }
    }
  }

  Future<String> _persistEmbeddedArtwork(
    String trackPath,
    Uint8List bytes,
  ) async {
    final dir = await (_artworkDir ??= _createArtworkDir());
    final hash = sha1.convert(utf8.encode(trackPath)).toString();
    final file = File('${dir.path}/$hash.jpg');
    if (await file.exists()) {
      LocalMusicDebugLog.info(
        'library.embedded_artwork.cache_hit',
        'track=${LocalMusicDebugLog.quote(trackPath)} path=${LocalMusicDebugLog.quote(file.path)}',
      );
      return file.path;
    }
    await file.writeAsBytes(bytes, flush: true);
    LocalMusicDebugLog.info(
      'library.embedded_artwork.cache_write',
      'track=${LocalMusicDebugLog.quote(trackPath)} path=${LocalMusicDebugLog.quote(file.path)} bytes=${bytes.length}',
    );
    return file.path;
  }

  Future<Directory> _createArtworkDir() async {
    final documents = await _documentsDirectory();
    final dir = Directory('${documents.path}/local_artwork');
    await dir.create(recursive: true);
    return dir;
  }

  bool _isAndroidSafDirectory(String directoryPath) {
    if (directoryPath.startsWith('content://')) return true;
    return _files.values.any(
      (entry) =>
          entry['androidSource'] == 'saf' &&
          entry['safRoot']?.toString() == directoryPath,
    );
  }

  /// 重新扫描全部目录，含下载目录。提供 [onSourceError] 时逐个报告失效来源，
  /// 继续处理其他来源，且保留失效来源的已有索引。
  Future<int> rescanAll({
    void Function(int scanned, int total)? onProgress,
    void Function(String source, Object error)? onSourceError,
  }) async {
    LocalMusicDebugLog.info(
      'library.rescan_all.start',
      'directories=${_directories.length} downloadDir=${LocalMusicDebugLog.quote(_downloadDirectory)} mediaStore=$androidMediaStoreEnabled',
    );
    var added = 0;
    Future<void> scan(String source, Future<int> Function() run) async {
      try {
        added += await run();
      } catch (error, stackTrace) {
        if (onSourceError == null) rethrow;
        LocalMusicDebugLog.warning(
          'library.rescan_source.failed',
          'source=${LocalMusicDebugLog.quote(source)} error=$error',
          stackTrace: stackTrace,
        );
        onSourceError(source, error);
      }
    }

    if (androidMediaStoreEnabled) {
      await scan(
        'MediaStore',
        () => rescanAndroidMediaStore(onProgress: onProgress),
      );
    }
    for (final path in {..._directories, ?_downloadDirectory}) {
      await scan(
        path,
        () => _isAndroidSafDirectory(path)
            ? addAndroidSafDirectory(path, onProgress: onProgress)
            : addDirectory(path, onProgress: onProgress),
      );
    }
    LocalMusicDebugLog.info(
      'library.rescan_all.finish',
      'added=$added files=${_files.length} scraped=${_scrapeStore.length}',
    );
    return added;
  }

  /// 仅重新扫描下载目录（下载完成后调用，增量更新）。
  Future<int> rescanDownloadDirectory() async {
    final downloadDir = _downloadDirectory;
    if (downloadDir == null) {
      LocalMusicDebugLog.info(
        'library.rescan_download.skip',
        'downloadDir=null',
      );
      return 0;
    }
    LocalMusicDebugLog.info(
      'library.rescan_download.start',
      'directory=${LocalMusicDebugLog.quote(downloadDir)}',
    );
    final added = await addDirectory(downloadDir);
    LocalMusicDebugLog.info(
      'library.rescan_download.finish',
      'added=$added files=${_files.length}',
    );
    return added;
  }

  /// 将已完成下载任务的元数据写入本地索引。
  /// 部分平台下载文件没有内嵌 tag，扫描器无法从文件本身建立条目，
  /// 这时使用下载任务保存的在线元数据作为可靠回退。
  Future<void> upsertDownloadedSong({
    required String path,
    required String title,
    required String artist,
    required String album,
    required String source,
    required String platform,
    String? songmid,
    String? hash,
    String? artwork,
    int? duration,
  }) async {
    final file = File(path);
    if (!await file.exists()) {
      LocalMusicDebugLog.warning(
        'library.download_upsert.missing_file',
        'path=${LocalMusicDebugLog.quote(path)}',
      );
      return;
    }
    final stat = await file.stat();
    final fileName = file.uri.pathSegments.last;
    // 启动、下载队列变更都会重放已完成的任务。下载元数据只是回退，
    // 同一文件已有刮削结果时保留它，避免把已缓存的封面和歌词覆盖掉。
    final current = _files[path];
    final previous = _scrapeStore.identityOf(path);
    final unchanged =
        current != null &&
        current['size'] == stat.size &&
        DateTime.tryParse(current['modifiedAt']?.toString() ?? '') ==
            stat.modified;
    if (unchanged && previous != null && !previous.containsKey('source')) {
      return;
    }
    final dot = fileName.lastIndexOf('.');
    final extension = dot > 0 ? fileName.substring(dot + 1).toLowerCase() : '';
    _files[path] = {
      'path': path,
      if (unchanged)
        LocalAudioContentIndex.digestKey:
            ?current[LocalAudioContentIndex.digestKey],
      'fileName': fileName,
      'extension': extension,
      'size': stat.size,
      'modifiedAt': stat.modified.toIso8601String(),
      'title': title,
      'artist': artist,
      'album': album,
      'duration': duration ?? 0,
      'hasEmbeddedTags': false,
      if (artwork != null && artwork.isNotEmpty) 'artwork': artwork,
    };
    await _scrapeStore.save(path, {
      'platform': platform,
      'source': source,
      if (songmid != null && songmid.isNotEmpty) 'songmid': songmid,
      if (hash != null && hash.isNotEmpty) 'hash': hash,
      'name': title,
      'singer': artist,
      'album': album,
      if (artwork != null && artwork.isNotEmpty) 'artwork': artwork,
    });
    LocalMusicDebugLog.info(
      'library.download_upsert.persist',
      'path=${LocalMusicDebugLog.quote(path)} file=${LocalMusicDebugLog.quote(fileName)} title=${LocalMusicDebugLog.quote(title)} artist=${LocalMusicDebugLog.quote(artist)} platform=$platform songmid=${LocalMusicDebugLog.quote(songmid)} hash=${LocalMusicDebugLog.quote(hash)} artwork=${LocalMusicDebugLog.present(artwork)}',
    );
    if (!unchanged) await _refreshDuplicates();
    await Future.wait([_persistIndex(), _scrapeStore.flush()]);
  }

  /// 移除目录及其索引（下载目录不可移除）。
  Future<void> removeDirectory(String directoryPath) async {
    if (directoryPath == _downloadDirectory) return;
    _directories = _directories
        .where((dir) => dir != directoryPath)
        .toList(growable: false);
    final directory = normalizeLocalMusicPath(directoryPath);
    final prefix = directory.endsWith('/') ? directory : '$directory/';
    _files.removeWhere(
      (path, _) => normalizeLocalMusicPath(path).startsWith(prefix),
    );
    _scrapeStore.discardWhere((path) => path.startsWith(prefix));
    await _refreshDuplicates();
    await Future.wait([
      _persistDirectories(),
      _persistIndex(),
      _scrapeStore.flush(),
    ]);
  }

  /// 记录刮削到的在线身份（songmid/hash/artwork/lyricsUrl 等）。
  ///
  /// The side-table identity is enough for [songs], but Android 16 can keep the
  /// raw file index at filename/未知歌手 when platform metadata reads are stale or
  /// file tag writes are deferred. Mirror verified scrape labels into the index
  /// as well so every local list has the same visible metadata immediately.
  Future<void> applyScrapedIdentity(
    String path,
    Map<String, dynamic> identity,
  ) async {
    LocalMusicDebugLog.info(
      'library.scrape_identity.apply.start',
      'path=${LocalMusicDebugLog.quote(path)} ${LocalMusicDebugLog.identity(identity)}',
    );
    await _scrapeStore.save(path, identity);
    final current = _files[path];
    if (current != null) {
      final title = _nonEmptyString(identity['name']);
      final artist = _nonEmptyString(identity['singer']);
      final album = _nonEmptyString(identity['album']);
      final artwork = _nonEmptyString(identity['artwork']);
      _files[path] = {
        ...current,
        if (title != null) 'title': title,
        if (artist != null) 'artist': artist,
        if (album != null) 'album': album,
        if (artwork != null) 'artwork': artwork,
      };
      LocalMusicDebugLog.info(
        'library.scrape_identity.mirror_index',
        'path=${LocalMusicDebugLog.quote(path)} title=${LocalMusicDebugLog.quote(title)} artist=${LocalMusicDebugLog.quote(artist)} album=${LocalMusicDebugLog.quote(album)} artwork=${LocalMusicDebugLog.present(artwork)}',
      );
      await Future.wait([_persistIndex(), _scrapeStore.flush()]);
      LocalMusicDebugLog.info(
        'library.scrape_identity.apply.finish',
        'path=${LocalMusicDebugLog.quote(path)} mirrored=true scraped=${_scrapeStore.length}',
      );
      return;
    }
    LocalMusicDebugLog.warning(
      'library.scrape_identity.no_index_entry',
      'path=${LocalMusicDebugLog.quote(path)}',
    );
    LocalMusicDebugLog.info(
      'library.scrape_identity.apply.finish',
      'path=${LocalMusicDebugLog.quote(path)} mirrored=false scraped=${_scrapeStore.length}',
    );
  }

  String? _nonEmptyString(Object? value) {
    final text = value?.toString().trim();
    return text == null || text.isEmpty ? null : text;
  }

  /// 下载完成后补充在线封面：为没有内嵌封面/刮削封面的条目写入在线 artwork，
  /// 使下载歌曲立即可见封面（不必等刮削）。
  Future<void> applyDownloadArtwork(Map<String, String> pathToArtwork) async {
    var changed = false;
    var applied = 0;
    var skippedExisting = 0;
    var missingIndex = 0;
    for (final entry in pathToArtwork.entries) {
      final current = _files[entry.key];
      if (current == null) {
        missingIndex++;
        continue;
      }
      if (current['artwork']?.toString().isNotEmpty == true) {
        skippedExisting++;
        continue;
      }
      final identity = _scrapeStore.identityOf(entry.key);
      if (identity?['artwork']?.toString().isNotEmpty == true) {
        skippedExisting++;
        continue;
      }
      _files[entry.key] = {...current, 'artwork': entry.value};
      LocalMusicDebugLog.info(
        'library.download_artwork.apply',
        'path=${LocalMusicDebugLog.quote(entry.key)} artwork=${LocalMusicDebugLog.quote(entry.value)}',
      );
      applied++;
      changed = true;
    }
    if (changed) await _persistIndex();
    LocalMusicDebugLog.info(
      'library.download_artwork.finish',
      'input=${pathToArtwork.length} applied=$applied skippedExisting=$skippedExisting missingIndex=$missingIndex changed=$changed',
    );
  }

  /// 将索引中的本地文件转为 MusicItem（双身份：本地 filePath + 在线 songmid/hash）。
  MusicItem _toMusicItem(Map<String, dynamic> entry) {
    final path = entry['path']!.toString();
    final contentUri = entry['contentUri']?.toString();
    final fileName = entry['fileName']?.toString() ?? '';
    final identity = _scrapeStore.identityOf(path);
    final songmid =
        identity?['songmid']?.toString() ?? entry['songmid']?.toString();
    final hash = identity?['hash']?.toString() ?? entry['hash']?.toString();
    final rawArtwork =
        identity?['artwork']?.toString() ?? entry['artwork']?.toString();
    final artwork = rawArtwork == null || rawArtwork.isEmpty
        ? null
        : (Uri.tryParse(rawArtwork)?.scheme.isNotEmpty == true
              ? rawArtwork
              : File(rawArtwork).uri.toString());
    final lyricsUrl =
        identity?['lyricsUrl']?.toString() ?? entry['lyricsUrl']?.toString();
    final localLyrics = identity?['lyrics']?.toString();

    return MusicItem(
      id: 'local:${sha1.convert(utf8.encode(path)).toString()}',
      name:
          identity?['name']?.toString() ??
          entry['title']?.toString() ??
          titleFromFileName(fileName),
      singer:
          identity?['singer']?.toString() ??
          entry['artist']?.toString() ??
          '未知歌手',
      album: identity?['album']?.toString() ?? entry['album']?.toString() ?? '',
      duration: Duration(seconds: entry['duration'] ?? 0),
      source: 'local',
      platform: identity?['platform']?.toString() ?? 'local',
      artwork: artwork,
      // MediaStore/SAF entries prefer their content URI for Android scoped
      // storage; plain file-backed tracks keep file:// URLs.
      url: contentUri != null && contentUri.isNotEmpty
          ? contentUri
          : Uri.file(path).toString(),
      lyricsUrl: lyricsUrl,
      isPlayable: true,
      songmid: songmid,
      hash: hash,
      meta: {
        'filePath': path,
        if (contentUri != null && contentUri.isNotEmpty)
          'contentUri': contentUri,
        if (entry['androidSource']?.toString().isNotEmpty == true)
          'androidSource': entry['androidSource']?.toString(),
        'ext': entry['extension']?.toString() ?? '',
        'fileName': fileName,
        'local': true,
        if (entry['bitrate'] is num && (entry['bitrate'] as num) > 0)
          'bitrate': (entry['bitrate'] as num).toInt(),
        if (entry['hasEmbeddedTags'] is bool)
          'hasEmbeddedTags': entry['hasEmbeddedTags'],
        if (entry['modifiedAt']?.toString().isNotEmpty == true)
          'modifiedAt': entry['modifiedAt']?.toString(),
        if (_localActualQuality(entry) != null)
          'localActualQuality': _localActualQuality(entry),
        if (localLyrics != null && localLyrics.isNotEmpty)
          'localLyrics': localLyrics,
      },
    );
  }

  String? _localActualQuality(Map<String, dynamic> entry) {
    final extension = entry['extension']?.toString().toLowerCase() ?? '';
    if (const {'flac', 'alac', 'ape', 'wav', 'aiff'}.contains(extension)) {
      return 'flac';
    }
    final bitrate = entry['bitrate'];
    if (bitrate is! int || bitrate <= 0) return null;
    if (bitrate >= 280000) return '320k';
    if (bitrate >= 176000) return '192k';
    return '128k';
  }
}

/// Canonical form of a local-music path for comparison purposes.
///
/// Backslashes are folded to '/' so that a path stored with either separator
/// compares equal to a scan-discovered path. Index keys have historically been
/// written both ways (a picked directory keeps whatever the platform returned,
/// while `Directory.systemTemp.createTemp` yields '/'), and comparing raw
/// strings silently disabled stale-entry pruning on Windows.
String normalizeLocalMusicPath(String path) => path.replaceAll(r'\', '/');
