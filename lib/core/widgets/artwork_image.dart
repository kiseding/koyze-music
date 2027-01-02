import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/cupertino.dart';
import 'package:koyze/core/theme/app_colors.dart';

import '../music_source/platform/platform_artwork.dart';
import '../network/artwork_auth_registry.dart';
import '../network/artwork_load_gate.dart';
import '../network/outbound_url.dart';
import 'artwork_disk_cache.dart';
import 'route_entrance_gate.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
const String kArtworkUserAgent =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';

Map<String, String> artworkRequestHeaders(String url) {
  // NAS credentials are scoped to the registered origin. Platform-level API
  // cookies and other private headers are never copied onto an artwork URL.
  final registered = artworkAuthFor(url);
  if (registered != null) {
    return {
      ...registered,
      'User-Agent': registered['User-Agent'] ?? kArtworkUserAgent,
    };
  }
  final api = platformApiForArtworkUrl(url);
  if (api == null) return const {};
  return {
    'User-Agent': api.userAgent,
    if (api.referer.isNotEmpty) 'Referer': api.referer,
  };
}

bool artworkNeedsBrowserClient(String url) =>
    artworkRequestHeaders(url).isNotEmpty;

/// Alternate renditions for a URL on a configured artwork host.
List<String> artworkFallbackUrls(String url) {
  final rules = platformApiForArtworkUrl(url)?.artwork;
  if (rules == null) return const [];
  return artworkVariantUrls(url, rules)
      .where((variant) => variant != url)
      .toList(growable: false);
}

class ArtworkLimitException implements Exception {
  ArtworkLimitException(this.message);
  final String message;

  @override
  String toString() => 'ArtworkLimitException: $message';
}

/// Minimal HTTP client surface used by [ArtworkBytesLoader].
abstract interface class ArtworkHttpClient {
  Future<HttpClientRequest> getUrl(Uri url);
  void close({bool force = false});
  set userAgent(String? value);
}

typedef ArtworkClientFactory = ArtworkHttpClient Function();

/// 生产环境复用的连接池客户端：避免列表滚过几十张封面时每张都冷建 TCP+TLS 握手。
/// 仍保持单次请求句柄可独立中止，不会因为超时或取消把整条连接池关掉。
class _PooledIoArtworkHttpClient implements ArtworkHttpClient {
  static final HttpClient _shared = HttpClient()
    ..maxConnectionsPerHost = 6
    ..idleTimeout = const Duration(seconds: 15)
    ..connectionTimeout = const Duration(seconds: 8);

  String? _userAgent;
  HttpClientRequest? _activeRequest;

  @override
  set userAgent(String? value) {
    _userAgent = value;
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    final request = await _shared.getUrl(url);
    request
      ..followRedirects = false
      ..maxRedirects = 0;
    final ua = _userAgent;
    if (ua != null) {
      request.headers.set(HttpHeaders.userAgentHeader, ua);
    }
    _activeRequest = request;
    return request;
  }

  @override
  void close({bool force = false}) {
    if (force) {
      // 只中止尚未完成的当前请求，保留底层 Keep-Alive 连接池供后续封面复用。
      try {
        _activeRequest?.abort();
      } catch (_) {
        // 已关闭的请求无需再次中止。
      }
    }
    _activeRequest = null;
  }
}

/// Bounded download of artwork bytes with connection reuse in production and
/// forced client close for injected clients.
class ArtworkBytesLoader {
  ArtworkBytesLoader({
    ArtworkClientFactory? createClient,
    this.maximumBytes = 8 * 1024 * 1024,
    this.timeout = const Duration(seconds: 12),
  }) : createClient = createClient ?? _PooledIoArtworkHttpClient.new;

  final ArtworkClientFactory createClient;
  final int maximumBytes;
  final Duration timeout;

  Future<Uint8List> load(
    Uri uri,
    Map<String, String> headers,
    void Function(int, int?) onProgress,
  ) async {
    final client = createClient();
    try {
      return await _loadWithClient(
        client,
        uri,
        headers,
        onProgress,
      ).timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  static const Set<String> _crossOriginSafeHeaders = {'user-agent', 'accept'};
  static const int _maxRedirects = 5;

  Future<Uint8List> _loadWithClient(
    ArtworkHttpClient client,
    Uri uri,
    Map<String, String> headers,
    void Function(int, int?) onProgress,
  ) async {
    var current = uri;
    var activeHeaders = Map<String, String>.from(headers);

    for (var hop = 0; ; hop++) {
      final userAgent = _headerValue(activeHeaders, 'user-agent');
      if (userAgent != null) {
        client.userAgent = userAgent;
      }

      final request = await client.getUrl(current);
      activeHeaders.forEach((name, value) {
        if (name.toLowerCase() == 'user-agent') return;
        request.headers.set(name, value);
      });

      final response = await request.close();
      final status = response.statusCode;
      final isRedirect =
          status == HttpStatus.movedPermanently ||
          status == HttpStatus.found ||
          status == HttpStatus.seeOther ||
          status == HttpStatus.temporaryRedirect ||
          status == HttpStatus.permanentRedirect;
      if (isRedirect) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.drain<void>();
        if (location == null || location.isEmpty || hop >= _maxRedirects) {
          throw NetworkImageLoadException(statusCode: status, uri: current);
        }
        final next = current.resolve(location);
        final nextScheme = next.scheme.toLowerCase();
        if ((nextScheme != 'http' && nextScheme != 'https') ||
            next.host.isEmpty ||
            next.userInfo.isNotEmpty) {
          throw NetworkImageLoadException(statusCode: status, uri: next);
        }
        if (current.scheme.toLowerCase() == 'https' && nextScheme != 'https') {
          throw NetworkImageLoadException(statusCode: status, uri: next);
        }
        final sameOrigin =
            nextScheme == current.scheme.toLowerCase() &&
            next.host.toLowerCase() == current.host.toLowerCase() &&
            next.port == current.port;
        if (!sameOrigin) {
          activeHeaders = {
            for (final entry in activeHeaders.entries)
              if (_crossOriginSafeHeaders.contains(entry.key.toLowerCase()))
                entry.key: entry.value,
          };
        }
        current = next;
        continue;
      }

      if (status != HttpStatus.ok) {
        await response.drain<void>();
        throw NetworkImageLoadException(
          statusCode: status,
          uri: current,
        );
      }

      final declared = response.contentLength;
      if (declared > maximumBytes) {
        await response.drain<void>();
        throw ArtworkLimitException(
          'Content-Length $declared exceeds maximumBytes $maximumBytes',
        );
      }

      final builder = BytesBuilder(copy: false);
      var cumulative = 0;
      final expected = declared >= 0 ? declared : null;

      await for (final chunk in response) {
        cumulative += chunk.length;
        if (cumulative > maximumBytes) {
          throw ArtworkLimitException(
            'Streamed body $cumulative exceeds maximumBytes $maximumBytes',
          );
        }
        builder.add(chunk);
        onProgress(cumulative, expected);
      }

      return builder.takeBytes();
    }
  }

  static String? _headerValue(Map<String, String> headers, String name) {
    final target = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == target) return entry.value;
    }
    return null;
  }
}

/// 全屏播放器（正文封面与飞行封面）共用的解码宽度。
///
/// 两处必须一致，否则交接时会换一张更糊或更锐的图；预热也必须用同一档位，
/// 否则预热的是另一个缓存条目，打开播放器时封面仍要重新解码，头几帧空白
/// 看起来就是"闪一下"。
const int kPlayerArtworkDecodeWidth = 1080;

/// Physical pixels to decode a cover at. Explicit [cacheWidth] wins.
/// Otherwise the layout width is scaled by the device pixel ratio and capped
/// so a 1000×1000 CDN image is not decoded at full size for a list tile.
int artworkCachePixels({
  required int? cacheWidth,
  required double? width,
  required double maxConstraintWidth,
  required double devicePixelRatio,
}) {
  if (cacheWidth != null && cacheWidth > 0) return cacheWidth;
  final logical = width != null && width.isFinite && width > 0
      ? width
      : (maxConstraintWidth.isFinite && maxConstraintWidth > 0
            ? maxConstraintWidth
            : 320.0);
  final ratio = devicePixelRatio.isFinite && devicePixelRatio > 0
      ? devicePixelRatio
      : 1.0;
  final pixels = (logical * ratio).round();
  if (pixels < 1) return 1;
  if (pixels > 1080) return 1080;
  return pixels;
}

class ArtworkImage extends StatelessWidget {
  final String url;
  final BoxFit fit;
  final AlignmentGeometry alignment;
  final double? width;
  final double? height;
  final int? cacheWidth;
  final Widget Function(BuildContext, Object, StackTrace?)? errorBuilder;
  final Widget Function(BuildContext, Widget, int?, bool)? frameBuilder;

  /// 入场动效期间先显示占位封面，动效播完再开始下载 / 解码。
  ///
  /// 打开一页歌单时首屏十几行会同时开图：十几条连接、十几次解码全压进
  /// 动效那几帧，动效就顿在开头。文字、行高亮照常立刻显示，只把封面押后，
  /// 代价是封面晚一拍出现。
  ///
  /// 播放器封面要关掉：它本身就是展开动效的主角，而且是预热过的，
  /// 押后只会让转场中间空一块。
  final bool deferDuringEntrance;

  /// 占位封面；不给就画一块中性底色 + 音符。
  final Widget? placeholder;

  const ArtworkImage(
    this.url, {
    super.key,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.width,
    this.height,
    this.cacheWidth,
    this.errorBuilder,
    this.frameBuilder,
    this.deferDuringEntrance = true,
    this.placeholder,
  });

  Widget _buildWithPixels(
    BuildContext context, {
    required int pixels,
    required double fallbackExtent,
  }) {
    final provider = ResizeImage.resizeIfNeeded(
      pixels,
      null,
      ArtworkNetworkImage(url),
    );
    final image = Image(
      image: provider,
      fit: fit,
      alignment: alignment,
      width: width,
      height: height,
      errorBuilder: errorBuilder,
      frameBuilder: frameBuilder,
    );
    if (!deferDuringEntrance) return image;
    return RouteEntranceGate(
      builder: (context, settled) {
        // 已经解过的（同一首重新打开、播放器预热过的大图）照常立刻画，
        // 只有真的要去下载的才押后。
        if (settled || artworkIsCached(provider)) return image;
        return SizedBox(
          width: width,
          height: height,
          child: placeholder ?? ArtworkPlaceholder(extent: fallbackExtent),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // 已知显式 cacheWidth 或显式宽高时直接跳过 LayoutBuilder，
    // 避免滚动列表中每一行在 layout 阶段都触发一次额外 Dart builder 回调。
    final explicitCache = cacheWidth;
    if (explicitCache != null && explicitCache > 0) {
      return _buildWithPixels(
        context,
        pixels: explicitCache,
        fallbackExtent: width ?? height ?? 48,
      );
    }
    final w = width;
    if (w != null && w.isFinite && w > 0) {
      final pixels = artworkCachePixels(
        cacheWidth: null,
        width: w,
        maxConstraintWidth: w,
        devicePixelRatio: MediaQuery.maybeDevicePixelRatioOf(context) ?? 1,
      );
      return _buildWithPixels(context, pixels: pixels, fallbackExtent: w);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final pixels = artworkCachePixels(
          cacheWidth: cacheWidth,
          width: width,
          maxConstraintWidth: constraints.maxWidth,
          devicePixelRatio: MediaQuery.maybeDevicePixelRatioOf(context) ?? 1,
        );
        return _buildWithPixels(
          context,
          pixels: pixels,
          fallbackExtent: constraints.maxWidth,
        );
      },
    );
  }
}

/// 这张封面是否已经在 [ImageCache] 里（含正在解码的上一帧）。
///
/// 只用来决定「入场期间要不要等一等」，判断不出来就按没缓存处理——
/// 多等一帧不会出错，少等会白跑一次下载。
bool artworkIsCached(ImageProvider provider) {
  Object? key;
  // 我们的 provider 和外面包的 ResizeImage 都用 SynchronousFuture，
  // 下面的 then 会同步回调；万一真返回了异步 Future，key 仍是 null，
  // 按未缓存处理。
  unawaited(
    provider.obtainKey(ImageConfiguration.empty).then((value) => key = value),
  );
  return key != null && PaintingBinding.instance.imageCache.containsKey(key!);
}

/// 没有封面时画的实体黑胶唱片占位图：
/// 哑光唱片封套底 + 深黑胶片 + 斜向高光与微纹路 + 主题色中心圆标与音符。
class ArtworkPlaceholder extends StatelessWidget {
  const ArtworkPlaceholder({super.key, required this.extent});

  final double extent;

  @override
  Widget build(BuildContext context) {
    final dark = AppColors.isDark(context);
    final accent = AppColors.accentOf(context);
    final resolvedExtent = extent.isFinite && extent > 0 ? extent : 48.0;
    final labelColor = dark
        ? Color.lerp(accent, const Color(0xFF16181C), 0.18)!
        : Color.lerp(accent, const Color(0xFFFFFFFF), 0.08)!;
    final iconSize = (resolvedExtent * 0.22).clamp(8.5, 28.0);

    return CustomPaint(
      painter: _VinylArtworkPlaceholderPainter(
        sleeveColor: dark ? const Color(0xFF23252B) : const Color(0xFFEDEDEA),
        borderColor: (dark ? CupertinoColors.white : CupertinoColors.black)
            .withValues(alpha: dark ? 0.08 : 0.06),
        discColor: dark ? const Color(0xFF111216) : const Color(0xFF1C1D22),
        grooveColor: CupertinoColors.white.withValues(alpha: dark ? 0.09 : 0.10),
        sheenColor: CupertinoColors.white.withValues(alpha: dark ? 0.13 : 0.16),
        labelColor: labelColor,
      ),
      child: Center(
        child: KoyzeIcon(
          CupertinoIcons.music_note,
          size: iconSize,
          color: CupertinoColors.white.withValues(alpha: 0.94),
        ),
      ),
    );
  }
}

class _VinylArtworkPlaceholderPainter extends CustomPainter {
  const _VinylArtworkPlaceholderPainter({
    required this.sleeveColor,
    required this.borderColor,
    required this.discColor,
    required this.grooveColor,
    required this.sheenColor,
    required this.labelColor,
  });

  final Color sleeveColor;
  final Color borderColor;
  final Color discColor;
  final Color grooveColor;
  final Color sheenColor;
  final Color labelColor;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shortest = size.shortestSide;
    if (shortest <= 0) return;

    // 哑光封套底色
    canvas.drawRect(rect, Paint()..color = sleeveColor);

    final center = rect.center;
    final discRadius = shortest * 0.405;

    // 胶片本体与极轻落影
    canvas.drawCircle(
      center.translate(0, shortest * 0.014),
      discRadius,
      Paint()..color = const Color(0x1E000000),
    );
    canvas.drawCircle(
      center,
      discRadius,
      Paint()
        ..isAntiAlias = true
        ..color = discColor,
    );

    // 真实黑胶的对角反光扇面（两个对称高光带）
    final sheenRect = Rect.fromCircle(center: center, radius: discRadius);
    final sheenPaint = Paint()
      ..isAntiAlias = true
      ..shader = SweepGradient(
        colors: [
          const Color(0x00FFFFFF),
          sheenColor,
          const Color(0x00FFFFFF),
          const Color(0x00FFFFFF),
          sheenColor.withValues(alpha: sheenColor.a * 0.72),
          const Color(0x00FFFFFF),
        ],
        stops: const [0.0, 0.12, 0.26, 0.50, 0.62, 0.76],
        transform: const GradientRotation(-0.65),
      ).createShader(sheenRect);
    canvas.drawCircle(center, discRadius, sheenPaint);

    // 黑胶音轨细纹
    final grooveStroke = (shortest * 0.014).clamp(0.55, 1.1);
    final groovePaint = Paint()
      ..isAntiAlias = true
      ..style = PaintingStyle.stroke
      ..strokeWidth = grooveStroke
      ..color = grooveColor;
    canvas.drawCircle(center, discRadius * 0.84, groovePaint);
    canvas.drawCircle(center, discRadius * 0.66, groovePaint);
    if (shortest >= 72) {
      canvas.drawCircle(center, discRadius * 0.75, groovePaint);
      canvas.drawCircle(center, discRadius * 0.56, groovePaint);
    }

    // 主题色中心圆标
    final labelRadius = discRadius * 0.44;
    canvas.drawCircle(
      center,
      labelRadius,
      Paint()
        ..isAntiAlias = true
        ..color = labelColor,
    );
    canvas.drawCircle(
      center,
      labelRadius,
      Paint()
        ..isAntiAlias = true
        ..style = PaintingStyle.stroke
        ..strokeWidth = (shortest * 0.012).clamp(0.5, 1.0)
        ..color = const Color(0x28000000),
    );

    // 封套细边线
    canvas.drawRect(
      rect.deflate(0.25),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5
        ..color = borderColor,
    );
  }

  @override
  bool shouldRepaint(covariant _VinylArtworkPlaceholderPainter old) =>
      old.sleeveColor != sleeveColor ||
      old.borderColor != borderColor ||
      old.discColor != discColor ||
      old.grooveColor != grooveColor ||
      old.sheenColor != sheenColor ||
      old.labelColor != labelColor;
}

@immutable
class ArtworkNetworkImage extends ImageProvider<ArtworkNetworkImage> {
  const ArtworkNetworkImage(this.url, {this.scale = 1.0, this.loader});

  final String url;
  final double scale;
  final ArtworkBytesLoader? loader;

  String get resolvedUrl => normalizeOutboundUrl(url);

  ArtworkBytesLoader get _loader => loader ?? ArtworkBytesLoader();

  @override
  Future<ArtworkNetworkImage> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<ArtworkNetworkImage>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    ArtworkNetworkImage key,
    ImageDecoderCallback decode,
  ) {
    final chunkEvents = StreamController<ImageChunkEvent>();
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, chunkEvents, decode),
      chunkEvents: chunkEvents.stream,
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<ImageProvider>('Image provider', this),
        DiagnosticsProperty<ArtworkNetworkImage>('Image key', key),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    ArtworkNetworkImage key,
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
  ) async {
    try {
      assert(key == this);
      final uri = Uri.parse(key.resolvedUrl);
      // 本地文件封面（本地音乐内嵌封面缓存）：直接读文件，不走网络/磁盘缓存。
      if (uri.scheme == 'file') {
        final file = File(uri.toFilePath());
        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) {
          throw Exception('ArtworkNetworkImage empty local file: $uri');
        }
        final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        return await decode(buffer);
      }
      // Prefer 12h disk cache (shared with lock-screen art download).
      Uint8List? bytes = await ArtworkDiskCache.instance.bytesForUrl(
        key.resolvedUrl,
      );
      Object? lastError;
      if (bytes == null) {
        final candidates = <String>{
          key.resolvedUrl,
          ...artworkFallbackUrls(key.resolvedUrl),
        };
        for (final candidate in candidates) {
          try {
            final candidateUri = Uri.parse(candidate);
            // 首屏十几行同时开图时排个队，别让十几条连接一起压在同一帧上。
            // 显式给类型参数：否则 T 会从 `bytes`（可空）反推成可空，
            // 下面的空判断之后就拿不回非空了。
            bytes = await artworkLoadGate.run<Uint8List>(
              () => key._loader.load(
                candidateUri,
                artworkRequestHeaders(candidate),
                (cumulative, total) {
                  chunkEvents.add(
                    ImageChunkEvent(
                      cumulativeBytesLoaded: cumulative,
                      expectedTotalBytes: total,
                    ),
                  );
                },
              ),
            );
            if (_isUsableArtwork(bytes)) {
              unawaited(ArtworkDiskCache.instance.put(key.resolvedUrl, bytes));
              lastError = null;
              break;
            }
            lastError = Exception(
              'ArtworkNetworkImage got HTML instead of image: $candidateUri',
            );
            bytes = null;
          } catch (error) {
            lastError = error;
            bytes = null;
          }
        }
      }
      if (bytes == null || bytes.lengthInBytes == 0) {
        throw lastError ??
            Exception('ArtworkNetworkImage is an empty file: $uri');
      }

      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      return await decode(buffer);
    } catch (e) {
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(key);
      });
      rethrow;
    } finally {
      await chunkEvents.close();
    }
  }

  static bool _isUsableArtwork(Uint8List bytes) {
    if (bytes.isEmpty) return false;
    // NetEase sometimes returns tiny HTML error pages with 200; reject them.
    if (bytes.lengthInBytes < 200 && bytes[0] == 0x3C /* < */ ) return false;
    return true;
  }

  @override
  bool operator ==(Object other) {
    if (other.runtimeType != runtimeType) return false;
    return other is ArtworkNetworkImage &&
        other.url == url &&
        other.scale == scale;
  }

  @override
  int get hashCode => Object.hash(url, scale);

  @override
  String toString() =>
      '${objectRuntimeType(this, 'ArtworkNetworkImage')}("$url", scale: ${scale.toStringAsFixed(1)})';
}
