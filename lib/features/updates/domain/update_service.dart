import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:xml/xml.dart';

import '../../../core/app_version.dart';
import '../../../core/network/app_http_client.dart';
import 'apk_delta.dart';

const projectUrl = 'https://github.com/kiseding/koyze-music';
typedef ApkDelta = ({String url, int size, String basePath});

/// 一个可用的更新。
class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.tag,
    required this.notes,
    required this.downloadUrl,
    required this.sizeBytes,
    required this.publishedAt,
    this.assetName,
    this.checksumsUrl,
    this.digest,
    this.delta,
  });

  final String version;
  final String tag;
  final String notes;
  final String? downloadUrl;
  final int sizeBytes;
  final DateTime? publishedAt;
  final String? assetName;
  final String? checksumsUrl;
  final String? digest;
  final ApkDelta? delta;

  bool get hasAsset => downloadUrl != null && downloadUrl!.isNotEmpty;
}

/// 应用内更新。
///
/// 版本源是 GitHub Releases：CI 已经在推 tag 的时候校验 tag 与 pubspec 版本
/// 一致（`build-android.yml`），所以 `releases/latest` 的 tag 就是一份可信的
/// 版本号，不需要额外维护一个更新清单。
///
/// 只做「检查 + 下载 + 交给系统安装器」三件事：签名校验交给 Android 自己
/// （同签名的包才能覆盖安装），这里不重复实现一遍。
class UpdateService {
  UpdateService({
    Dio? dio,
    this.cacheDirectory = getTemporaryDirectory,
    this.owner = 'kiseding',
    this.repo = 'koyze-music',
    this.currentVersion = kAppVersion,
  }) : _dio =
           dio ??
           AppHttpClient.create(
             options: BaseOptions(
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 20),
               headers: {
                 'Accept': 'application/vnd.github+json',
                 'User-Agent': 'Koyze-Updater',
               },
             ),
           );

  final Dio _dio;
  final Future<Directory> Function() cacheDirectory;
  final String owner;
  final String repo;
  final String currentVersion;

  static const MethodChannel _channel = MethodChannel(
    'koyze/android_file_access',
  );

  /// 只有成功检查且没有新版本时返回 null。
  Future<AppUpdate?> check() async {
    Map<String, dynamic>? device;
    if (Platform.isAndroid) {
      device = await _channel.invokeMapMethod<String, dynamic>('updateDevice');
    }
    final abi = device?['abi'] as String?;
    final map = await _latestRelease(abi);
    return parseRelease(
      map,
      abi: abi,
      basePath: device?['basePath'] as String?,
    );
  }

  Future<Map> _latestRelease(String? abi) async {
    try {
      final response = await _dio.get<dynamic>(
        'https://api.github.com/repos/$owner/$repo/releases/latest',
      );
      final body = response.data;
      final release = body is String ? jsonDecode(body) : body;
      if (release is! Map) throw const FormatException('Invalid release');
      return release;
    } on DioException catch (error) {
      if (error.response?.statusCode != 403 &&
          error.response?.statusCode != 429) {
        rethrow;
      }
      return _publicRelease(abi);
    }
  }

  // 共享网络可能耗尽 GitHub API 的匿名额度。以 latest 的跳转为准，
  // 不能直接用订阅里的第一条，它也可能是预发布版。
  Future<Map<String, dynamic>> _publicRelease(String? abi) async {
    final root = 'https://github.com/$owner/$repo/releases';
    final response = await _dio.head<void>(
      '$root/latest',
      options: Options(
        followRedirects: false,
        validateStatus: (status) => status == 302 || status == 301,
        headers: {'Accept': 'text/html'},
      ),
    );
    final location = response.headers.value('location') ?? '';
    final tag = location.split('/').last;
    if (location != '$root/tag/$tag' ||
        !RegExp(r'^v\d+\.\d+\.\d+$').hasMatch(tag)) {
      throw const FormatException('Invalid release redirect');
    }
    final version = tag.substring(1);
    final release = <String, dynamic>{'tag_name': tag};
    if (compareVersions(version, currentVersion) <= 0) return release;
    final feed = await _dio.get<String>(
      '$root.atom',
      options: Options(
        responseType: ResponseType.plain,
        headers: {'Accept': 'application/atom+xml'},
      ),
    );
    final entry = XmlDocument.parse(feed.data!)
        .findAllElements('entry')
        .where(
          (element) =>
              element.getElement('link')?.getAttribute('href') == location,
        )
        .firstOrNull;
    final html = entry?.getElement('content')?.innerText ?? '';
    release['body'] = html
        .replaceAll(RegExp(r'<table\b.*?</table>', dotAll: true), '')
        .replaceAll(RegExp(r'<li\b[^>]*>'), '• ')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    if (abi == null) return release;
    final prefix = 'Koyze-$version-$abi';
    final download = '$root/download/$tag';
    final assets = <Map<String, dynamic>>[];
    final checksum = await _fetchExpectedSha256(
      '$download/SHA256SUMS.txt',
      '$prefix.apk',
    );
    if (checksum == null) return release;
    for (final name in ['$prefix.apk', '$prefix-from-$currentVersion.kzd']) {
      try {
        final url = '$download/$name';
        final head = await _dio.head<void>(
          url,
          options: Options(headers: {'Accept': 'application/octet-stream'}),
        );
        final size = int.tryParse(head.headers.value('content-length') ?? '');
        if (size == null || size <= 0) continue;
        assets.add({
          'name': name,
          'size': size,
          'browser_download_url': url,
          if (name.endsWith('.apk')) 'digest': 'sha256:$checksum',
        });
      } on DioException {
        // 缺少差分包时仍可用完整包，缺少完整包时仍能打开发布页。
      }
    }
    return release..['assets'] = assets;
  }

  AppUpdate? parseRelease(Map map, {String? abi, String? basePath}) {
    if (map['draft'] == true || map['prerelease'] == true) return null;
    final tag = map['tag_name']?.toString() ?? '';
    final version = _normalize(tag);
    if (version.isEmpty || !RegExp(r'^[vV]?\d+\.\d+\.\d+$').hasMatch(tag)) {
      throw const FormatException('Invalid release tag');
    }
    if (compareVersions(version, currentVersion) <= 0) return null;

    String? apkUrl;
    String? assetName;
    String? checksumsUrl;
    String? digest;
    ApkDelta? delta;
    final prefix = 'Koyze-$version-$abi';
    var size = 0;
    final assets = map['assets'];
    if (assets is List) {
      for (final asset in assets.whereType<Map>()) {
        final rawName = asset['name']?.toString() ?? '';
        final name = rawName.toLowerCase();
        final assetUrl = asset['browser_download_url']?.toString();
        if (assetUrl !=
            'https://github.com/$owner/$repo/releases/download/$tag/$rawName') {
          continue;
        }
        if (name == 'sha256sums.txt' &&
            assetUrl != null &&
            isTrustedReleaseUrl(assetUrl)) {
          checksumsUrl = assetUrl;
          continue;
        }
        if (abi == null || assetUrl == null) continue;
        final bytes = (asset['size'] as num?)?.toInt() ?? 0;
        if (bytes <= 0) continue;
        if (rawName == '$prefix-from-$currentVersion.kzd' && basePath != null) {
          delta = (url: assetUrl, size: bytes, basePath: basePath);
        }
        if (rawName == '$prefix.apk') {
          apkUrl = assetUrl;
          assetName = rawName;
          size = bytes;
          digest = RegExp(
            r'^sha256:([a-fA-F0-9]{64})$',
          ).firstMatch('${asset['digest']}')?.group(1);
        }
      }
    }

    return AppUpdate(
      version: version,
      tag: tag,
      notes: map['body']?.toString() ?? '',
      downloadUrl: digest != null || checksumsUrl != null ? apkUrl : null,
      sizeBytes: size,
      publishedAt: DateTime.tryParse(map['published_at']?.toString() ?? ''),
      assetName: assetName,
      checksumsUrl: checksumsUrl,
      digest: digest,
      delta: delta != null && delta.size < size ? delta : null,
    );
  }

  static const Set<String> _trustedReleaseHosts = {
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
  };

  @visibleForTesting
  static bool isTrustedReleaseUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return false;
    }
    final host = uri.host.toLowerCase();
    return _trustedReleaseHosts.contains(host);
  }

  /// 下载到 cache/update 下并返回本地路径。
  ///
  /// 目录必须与 `res/xml/updater_paths.xml` 里声明的 `cache-path` 一致，
  /// 否则 FileProvider 会拒绝把文件暴露给安装器。
  Future<String> download(
    AppUpdate update, {
    void Function(int received, int total)? onProgress,
    CancelToken? cancelToken,
  }) async {
    final url = update.downloadUrl;
    if (url == null || url.isEmpty || !isTrustedReleaseUrl(url)) {
      throw StateError('更新安装包地址不受信任或不可用');
    }
    final cache = await cacheDirectory();
    final dir = Directory('${cache.path}${Platform.pathSeparator}update');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final safeVersion = update.version.replaceAll(
      RegExp(r'[^0-9A-Za-z._-]'),
      '_',
    );
    final file = '${dir.path}${Platform.pathSeparator}koyze-$safeVersion.apk';
    final partPath = '$file.part';
    final partFile = File(partPath);
    if (await partFile.exists()) await partFile.delete();

    final expected =
        update.digest ??
        (update.checksumsUrl != null &&
                update.assetName != null &&
                isTrustedReleaseUrl(update.checksumsUrl!)
            ? await _fetchExpectedSha256(
                update.checksumsUrl!,
                update.assetName!,
                cancelToken: cancelToken,
              )
            : null);
    if (expected == null) throw StateError('Missing APK checksum');
    Future<bool> verified() async =>
        await partFile.length() == update.sizeBytes &&
        (await sha256.bind(partFile.openRead()).first).toString() ==
            expected.toLowerCase();
    Future<void> fetch(String source, String path) async {
      await _dio.download(
        source,
        path,
        cancelToken: cancelToken,
        onReceiveProgress: onProgress,
        options: Options(
          headers: {'Accept': 'application/octet-stream'},
          receiveTimeout: const Duration(minutes: 5),
        ),
      );
    }

    try {
      var ready = false;
      final delta = update.delta;
      if (delta != null && isTrustedReleaseUrl(delta.url)) {
        final patch = File('$file.kzd');
        try {
          await fetch(delta.url, patch.path);
          if (await patch.length() == delta.size) {
            await _rebuild(
              delta.basePath,
              patch.path,
              partPath,
              update.sizeBytes,
            );
            ready = await verified();
          }
        } catch (_) {
          if (cancelToken?.isCancelled == true) rethrow;
        } finally {
          if (await patch.exists()) await patch.delete();
        }
      }
      if (!ready) {
        await fetch(url, partPath);
        if (!await verified()) throw StateError('APK checksum mismatch');
      }
      final targetFile = File(file);
      if (await targetFile.exists()) await targetFile.delete();
      await partFile.rename(file);
      return file;
    } catch (_) {
      if (await partFile.exists()) await partFile.delete();
      rethrow;
    }
  }

  static Future<void> _rebuild(
    String base,
    String patch,
    String output,
    int size,
  ) => Isolate.run(
    () => applyApkDelta(File(base), File(patch), File(output), size),
  );

  Future<String?> _fetchExpectedSha256(
    String checksumUrl,
    String assetName, {
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _dio.get<String>(
        checksumUrl,
        cancelToken: cancelToken,
        options: Options(
          responseType: ResponseType.plain,
          headers: {'Accept': 'application/octet-stream'},
        ),
      );
      final body = response.data;
      if (body == null || body.isEmpty) return null;
      for (final line in const LineSplitter().convert(body)) {
        final match = RegExp(
          r'^\s*([0-9a-fA-F]{64})\s+\*?(.+?)\s*$',
        ).firstMatch(line);
        if (match == null) continue;
        final fileName = match.group(2)!.split('/').last;
        if (fileName == assetName) return match.group(1);
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  /// 交给系统安装器。返回 false 表示没装起来（常见原因：未授予安装权限，
  /// 此时系统已经跳到授权页）。
  Future<bool> install(String path) async {
    if (!Platform.isAndroid) return false;
    try {
      final result = await _channel.invokeMethod<bool>('installApk', {
        'path': path,
      });
      return result ?? false;
    } on PlatformException {
      return false;
    }
  }

  static String _normalize(String tag) {
    var value = tag.trim();
    if (value.startsWith('v') || value.startsWith('V')) {
      value = value.substring(1);
    }
    // 只保留数字与点：tag 里可能带 -beta、+build 之类的后缀。
    final match = RegExp(r'^\d+(\.\d+)*').firstMatch(value);
    return match?.group(0) ?? '';
  }

  /// 逐段比较版本号，缺失的段按 0 处理。
  static int compareVersions(String a, String b) {
    final left = a.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    final right = b.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    final length = left.length > right.length ? left.length : right.length;
    for (var i = 0; i < length; i++) {
      final l = i < left.length ? left[i] : 0;
      final r = i < right.length ? right[i] : 0;
      if (l != r) return l.compareTo(r);
    }
    return 0;
  }
}
