import 'package:flutter/cupertino.dart';

import 'artwork_image.dart';

/// 平台图标：圆形网络图。
///
/// 图标地址来自导入配置的 `iconUrl`。网络图不可靠——地址可能失效、CDN
/// 可能拒绝请求——所以加载中和失败都占着同一个固定尺寸的槽位，旁边的
/// 文字不会跟着跳动；首帧到达前和失败时都由 [fallback] 接管。
///
/// 小图标按 3 倍尺寸解码缓存，高 DPI 屏不糊，内存也不浪费。
class PlatformIcon extends StatelessWidget {
  const PlatformIcon({
    super.key,
    required this.url,
    required this.size,
    this.fallback,
    this.borderRadius,
  });

  final String url;
  final double size;

  /// 地址为空、加载中或加载失败时占住槽位的组件。
  final Widget? fallback;

  /// 非空时从圆形改成圆角矩形（平台详情卡的头像）。默认仍为圆形，
  /// 搜索来源、榜单胶囊等旧调用不受影响。
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final placeholder = fallback ?? const SizedBox.shrink();
    // 复用封面的磁盘缓存、平台图片请求头和 Web 同源代理。
    final image = url.isEmpty
        ? placeholder
        : ArtworkImage(
            url,
            width: size,
            height: size,
            cacheWidth: (size * 3).round(),
            placeholder: placeholder,
            frameBuilder: (_, child, frame, _) =>
                frame == null ? placeholder : child,
            errorBuilder: (_, _, _) => placeholder,
          );
    return SizedBox.square(
      dimension: size,
      child: borderRadius == null
          ? ClipOval(child: image)
          : ClipRRect(borderRadius: borderRadius!, child: image),
    );
  }
}
