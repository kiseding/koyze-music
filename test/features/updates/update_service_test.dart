import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/core/storage/storage_service.dart';
import 'package:koyze/features/updates/domain/apk_delta.dart';
import 'package:koyze/features/updates/domain/update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../tool/build_apk_delta.dart' as generator;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    StorageService.resetInstanceForTesting();
  });

  test('已忽略版本在 API 和限流跳转两条路径均不再请求订阅或变更日志', () async {
    final dio = Dio();
    var limited = false;
    final calls = <String>[];
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          calls.add(options.method);
          if (options.method == 'HEAD') {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 302,
                headers: Headers.fromMap({
                  'location': ['$projectUrl/releases/tag/v1.2.3'],
                }),
              ),
            );
          } else if (limited) {
            handler.reject(
              DioException(
                requestOptions: options,
                response: Response(requestOptions: options, statusCode: 429),
              ),
            );
          } else {
            handler.resolve(
              Response(requestOptions: options, data: {'tag_name': 'V1.2.3'}),
            );
          }
        },
      ),
    );
    final updater = UpdateService(dio: dio, currentVersion: '1.2.2');
    await updater.ignoreVersion(updater.parseRelease({'tag_name': 'v1.2.3'})!);
    expect(await updater.check(), isNull);
    expect(calls, ['GET']);
    limited = true;
    calls.clear();
    expect(await updater.check(), isNull);
    expect(calls, ['GET', 'HEAD']);
  });

  test('发布说明为空或只是占位文案时，只补读对应标签的变更日志', () async {
    for (final body in [null, '   ', '版本升级', 'Koyze v1.2.3']) {
      final dio = Dio();
      final calls = <Uri>[];
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            calls.add(options.uri);
            if (options.path.endsWith('/releases/latest')) {
              handler.resolve(
                Response(
                  requestOptions: options,
                  data: {'tag_name': 'v1.2.3', 'body': body},
                ),
              );
              return;
            }
            handler.resolve(
              Response<String>(
                requestOptions: options,
                data:
                    '''# 更新记录
## [1.2.30] - 未发布
- 不应显示
## [1.2.3] - 2026-12-16

### 播放与歌词
- 修复进度回跳

### 下载与同步
- 支持内嵌歌词

## [1.2.2]
- 旧版说明
'''
                        .replaceAll('\n', '\r\n'),
              ),
            );
          },
        ),
      );
      final update = await UpdateService(
        dio: dio,
        currentVersion: '1.2.2',
      ).check();
      expect(calls, hasLength(2));
      expect(
        calls.last.path,
        '/repos/kiseding/koyze-music/contents/CHANGELOG.md',
      );
      expect(calls.last.queryParameters['ref'], 'v1.2.3');
      expect(update?.notes, '### 播放与歌词\n- 修复进度回跳\n\n### 下载与同步\n- 支持内嵌歌词');
    }
  });

  test('补读更新说明失败时保留版本，启动检查不为同版本请求日志', () async {
    final dio = Dio();
    var fallbacks = 0;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.path.endsWith('/releases/latest')) {
            handler.resolve(
              Response(requestOptions: options, data: {'tag_name': 'v1.2.3'}),
            );
          } else {
            fallbacks++;
            handler.reject(DioException(requestOptions: options));
          }
        },
      ),
    );
    expect(
      await UpdateService(dio: dio, currentVersion: '1.2.3').check(),
      isNull,
    );
    expect(fallbacks, 0);
    final update = await UpdateService(
      dio: dio,
      currentVersion: '1.2.2',
    ).check();
    expect(fallbacks, 1);
    expect(update?.tag, 'v1.2.3');
    expect(update?.notes, isEmpty);
  });

  test('受限时手动检查同版本仍保留订阅中相邻标题和列表的分隔', () async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.uri.host == 'api.github.com') {
            handler.reject(
              DioException(
                requestOptions: options,
                response: Response(requestOptions: options, statusCode: 429),
              ),
            );
          } else if (options.method == 'HEAD') {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 302,
                headers: Headers.fromMap({
                  'location': ['$projectUrl/releases/tag/v1.2.3'],
                }),
              ),
            );
          } else {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                data:
                    '''
<feed><entry><link href="$projectUrl/releases/tag/v1.2.3"/>
<content type="html"><![CDATA[<h3>播放与歌词</h3><ul><li>逐字歌词</li><li>迷你播放器</li></ul>]]></content>
</entry></feed>''',
              ),
            );
          }
        },
      ),
    );
    final current = await UpdateService(
      dio: dio,
      currentVersion: '1.2.3',
    ).check(includeCurrent: true);
    expect(current?.isCurrent, isTrue);
    expect(current?.notes, '### 播放与歌词\n\n- 逐字歌词\n\n- 迷你播放器');
  });

  test('GitHub API 限流时按正式版跳转匹配订阅说明，跳过置顶预发布版', () async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.uri.host == 'api.github.com') {
            handler.reject(
              DioException(
                requestOptions: options,
                response: Response(requestOptions: options, statusCode: 403),
              ),
            );
          } else if (options.method == 'HEAD') {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 302,
                headers: Headers.fromMap({
                  'location': ['$projectUrl/releases/tag/v1.2.3'],
                }),
              ),
            );
          } else {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 200,
                data:
                    '''
<feed xmlns="http://www.w3.org/2005/Atom">
<entry><link href="$projectUrl/releases/tag/v2.0.0-beta"/><content>Test build</content></entry>
<entry><link href="$projectUrl/releases/tag/v1.2.3"/><content>&lt;p&gt;修复播放&lt;/p&gt;</content></entry>
</feed>''',
              ),
            );
          }
        },
      ),
    );
    final update = await UpdateService(
      dio: dio,
      currentVersion: '1.2.2',
    ).check();
    expect(update?.tag, 'v1.2.3');
    expect(update?.notes, '修复播放');
    expect(
      await UpdateService(dio: dio, currentVersion: '1.2.3').check(),
      isNull,
    );
  });

  test('差分损坏时自动下载完整包，并拒绝校验失败的完整包', () async {
    final dir = await Directory.systemTemp.createTemp('koyze-download');
    addTearDown(() => dir.delete(recursive: true));
    final base = await File('${dir.path}/old').writeAsBytes([1]);
    final data = List<int>.filled(50, 2);
    final dio = Dio();
    final calls = <String>[];
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          calls.add(options.path);
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: ResponseBody.fromBytes(
                options.path.endsWith('.kzd') ? [0, 1] : data,
                200,
              ),
            ),
          );
        },
      ),
    );
    final service = UpdateService(dio: dio, cacheDirectory: () async => dir);
    final update = AppUpdate(
      version: '1.1.0',
      tag: 'v1.1.0',
      notes: '',
      publishedAt: null,
      downloadUrl: '$projectUrl/target.apk',
      sizeBytes: data.length,
      digest: sha256.convert(data).toString(),
      delta: (url: '$projectUrl/bad.kzd', size: 2, basePath: base.path),
    );
    final result = File(await service.download(update));
    expect(result.readAsBytesSync(), data);
    expect(calls, [update.delta!.url, update.downloadUrl]);
    data[0] = 42;
    await expectLater(service.download(update), throwsStateError);
    expect(result.readAsBytesSync().first, 2);
    expect(File('${result.path}.part').existsSync(), isFalse);
  });

  test('差分包复用移动过的内容，合成结果逐字节一致，拒绝不匹配的旧包', () async {
    final dir = await Directory.systemTemp.createTemp('koyze-delta');
    addTearDown(() => dir.delete(recursive: true));
    final old = File('${dir.path}/old');
    final next = File('${dir.path}/next');
    final patch = File('${dir.path}/patch');
    final output = File('${dir.path}/output');
    final random = Random(17);
    final data = List.generate(300000, (_) => random.nextInt(256));
    await old.writeAsBytes(data);
    await next.writeAsBytes([1, 2, 3, ...data, 4, 5, 6]);
    await generator.main([old.path, next.path, patch.path]);
    expect(patch.lengthSync(), lessThan(next.lengthSync() ~/ 2));
    await applyApkDelta(old, patch, output, next.lengthSync());
    expect(output.readAsBytesSync(), next.readAsBytesSync());
    await old.writeAsBytes([0]);
    await expectLater(
      applyApkDelta(old, patch, output, next.lengthSync()),
      throwsFormatException,
    );
  });

  test('按架构和当前版本选择差分，其他平台只展示发布说明', () {
    final service = UpdateService(currentVersion: '1.0.0');
    Map<String, dynamic> asset(String name, int bytes) => {
      'name': name,
      'size': bytes,
      'digest': 'sha256:${'a' * 64}',
      'browser_download_url': '$projectUrl/releases/download/v1.1.0/$name',
    };
    final release = {
      'tag_name': 'v1.1.0',
      'body': '修复播放',
      'assets': [
        asset('Koyze-1.1.0-x86_64.apk', 100),
        asset('Koyze-1.1.0-arm64-v8a.apk', 120),
        asset('Koyze-1.1.0-arm64-v8a-from-1.0.0.kzd', 30),
        asset('Koyze-1.1.0-arm64-v8a-from-0.9.0.kzd', 20),
      ],
    };
    final update = service.parseRelease(
      release,
      abi: 'arm64-v8a',
      basePath: 'old',
    )!;
    expect(update.assetName, 'Koyze-1.1.0-arm64-v8a.apk');
    expect(update.delta?.size, 30);
    expect(update.notes, '修复播放');
    expect(service.parseRelease(release)!.hasAsset, isFalse);
    expect(
      service.parseRelease(release, abi: 'x86_64', basePath: 'old')!.delta,
      isNull,
    );
    expect(service.parseRelease({'tag_name': 'v1.0.0'}), isNull);
    expect(() => service.parseRelease({}), throwsFormatException);
  });

  group('版本号比较', () {
    test('主版本更新', () {
      expect(UpdateService.compareVersions('4.3.0', '4.2.0'), greaterThan(0));
    });

    test('段落数不同按 0 补齐', () {
      expect(UpdateService.compareVersions('4.2', '4.2.0'), 0);
      expect(UpdateService.compareVersions('4.2.1', '4.2'), greaterThan(0));
    });

    test('补丁号更新', () {
      expect(UpdateService.compareVersions('4.2.1', '4.2.0'), greaterThan(0));
      expect(UpdateService.compareVersions('4.1.9', '4.2.0'), lessThan(0));
    });
  });

  group('发行包地址校验', () {
    test('允许受信任的 GitHub HTTPS 地址', () {
      expect(
        UpdateService.isTrustedReleaseUrl(
          'https://github.com/kiseding/koyze-music/releases/download/v7.1.3/Koyze-7.1.3.apk',
        ),
        isTrue,
      );
      expect(
        UpdateService.isTrustedReleaseUrl(
          'https://objects.githubusercontent.com/github-production-release-asset/app.apk',
        ),
        isTrue,
      );
    });

    test('拒绝明文 HTTP、非白名单域名和带凭据的 URL', () {
      expect(
        UpdateService.isTrustedReleaseUrl(
          'http://github.com/kiseding/koyze-music/releases/download/v7.1.3/Koyze-7.1.3.apk',
        ),
        isFalse,
      );
      expect(
        UpdateService.isTrustedReleaseUrl('https://evil.com/app.apk'),
        isFalse,
      );
      expect(
        UpdateService.isTrustedReleaseUrl('https://u:p@github.com/app.apk'),
        isFalse,
      );
    });
  });
}
