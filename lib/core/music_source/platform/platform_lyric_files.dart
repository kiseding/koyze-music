import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../../../features/lyric/domain/lyric.dart';
import '../../network/source_pinned_transport.dart';
import '../../network/source_request_policy.dart';
import 'platform_api_config.dart';
import 'platform_api_json.dart';

/// 没有独立 lyric 接口时，按配置从单曲元数据读取 LRC 和翻译文件。
class PlatformLyricFiles {
  PlatformLyricFiles(this._api, this._dio, {this._sandbox});

  final PlatformApi _api;
  final Dio _dio;
  SourceRequestSandbox? _sandbox;
  static const _maxBytes = 512 * 1024;
  static final _timeTag = RegExp(
    r'^\s*\[\d{2}:\d{2}(?:\.\d{1,3})?\]',
    multiLine: true,
  );

  Uri? _link(Map? row, String key) {
    final path = _api.scriptFields[key];
    if (row == null || path == null) return null;
    final uri = Uri.tryParse(readPlatformApiStringAny(row, path));
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri;
  }

  Future<LyricPayload?> load(Map? meta, Future<Map?> Function() detail) async {
    if (!_api.scriptFields.containsKey('lrcUrl')) return null;
    final original = _link(meta, 'lrcUrl');
    if (original != null) {
      final result = await _readPair(original, _link(meta, 'trcUrl'));
      if (result != null) return result;
    }
    // 收藏里的链接也可能已经失效。详情仍给出同一链接时不重复下载。
    final row = await detail();
    final refreshed = _link(row, 'lrcUrl');
    if (refreshed == null || refreshed == original) return null;
    return _readPair(refreshed, _link(row, 'trcUrl'));
  }

  Future<LyricPayload?> _readPair(Uri main, Uri? translation) async {
    final translated = translation != null && translation != main
        ? _read(translation, const Duration(seconds: 3))
        : null;
    final text = await _read(main, const Duration(seconds: 6));
    if (text == null) return null;
    return LyricPayload(main: text, translation: await translated);
  }

  Future<String?> _read(Uri uri, Duration timeout) async {
    try {
      final text = await _download(uri, timeout).timeout(timeout);
      return text != null && _timeTag.hasMatch(text) ? text.trim() : null;
    } catch (_) {
      // 单个文件失效时仍可取详情、保留原文或由上层匹配其他来源。
      return null;
    }
  }

  Future<String?> _download(Uri uri, Duration timeout) async {
    // 文件可能位于独立的 CDN，不能转发平台的 Cookie 等自定义头。
    final headers = {
      'User-Agent': _api.userAgent,
      if (_api.referer.isNotEmpty) 'Referer': _api.referer,
    };
    if (kIsWeb) {
      // Web 端由 AppHttpClient 转到同源代理，目标地址由代理校验。
      if (uri.origin == Uri.base.origin) return null;
      final response = await _dio.getUri<List<int>>(
        uri,
        options: Options(
          headers: headers,
          responseType: ResponseType.bytes,
          followRedirects: false,
        ),
      );
      final bytes = response.data;
      return bytes == null || bytes.length > _maxBytes
          ? null
          : utf8.decode(bytes);
    }
    final sandbox = _sandbox ??= SourceRequestSandbox(
      policy: SourceRequestPolicy(maximumResponseBytes: _maxBytes),
      transport: SourcePinnedTransport().call,
      maximumRedirects: 2,
    );
    final response = await sandbox.request(uri, {
      'httpsOnly': true,
      'headers': headers,
      'timeout': timeout.inMilliseconds,
    });
    return withSourceResponseLease<String?>(response, (owned) {
      final status = owned.statusCode ?? 0;
      return status >= 200 && status < 300 ? utf8.decode(owned.bytes) : null;
    });
  }
}
