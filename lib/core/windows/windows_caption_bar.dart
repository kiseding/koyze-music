import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import '../player_route_progress.dart';
import '../theme/app_colors.dart';
import '../widgets/koyze_brand_icon.dart';

/// 最大化状态。原生 `WM_SIZE` 经 `koyze/window` 回写。
final ValueNotifier<bool> windowsCaptionMaximized = ValueNotifier<bool>(false);

void applyWindowsWindowState(Object? arguments) {
  windowsCaptionMaximized.value = arguments == true;
}

/// 把系统标题栏收进客户区：顶栏采用 Koyze 自绘桌面标题栏与悬浮胶囊控制簇。
class WindowsCaptionFrame extends StatelessWidget {
  const WindowsCaptionFrame({super.key, required this.child});

  final Widget child;

  static const double barHeight = 40;

  @override
  Widget build(BuildContext context) {
    if (kIsWeb || !Platform.isWindows) return child;
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding.copyWith(top: barHeight),
        viewPadding: media.viewPadding.copyWith(top: barHeight),
      ),
      child: Stack(
        children: [
          child,
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: barHeight,
            child: WindowsCaptionBar(),
          ),
        ],
      ),
    );
  }
}

/// Koyze 定制 Windows 标题栏：
/// - 常规页面：与桌面侧栏一致的极简底色 + 左侧品牌标 + 中间整条拖拽区 + 右侧胶囊控制簇
/// - 全屏播放器：底色、底边线与左侧品牌随展开进度平滑淡出，仅保留悬浮半透明控制胶囊与顶缘拖拽
/// - 窗口态（Windows 11 原生 DWM 抗锯齿圆角）与最大化态（直角）自动调整左右安全边距
class WindowsCaptionBar extends StatelessWidget {
  const WindowsCaptionBar({
    super.key,
    this.immersiveProgressOverride,
  });

  /// 供测试或预览显式指定播放器展开进度（0 = 常规页，1 = 全屏播放页）。
  final double? immersiveProgressOverride;

  static const _channel = MethodChannel('koyze/window');

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        windowsCaptionMaximized,
        playerRouteProgress,
      ]),
      builder: (context, _) {
        final maximized = windowsCaptionMaximized.value;
        final playerP = (immersiveProgressOverride ?? playerRouteProgress.value)
            .clamp(0.0, 1.0);
        // 全屏播放器展开超过 ~60% 时完全隐去常规顶栏底色与左侧品牌，
        // 仅留悬浮控制胶囊，避免挡住流光封面背景。
        final chromeOpacity = (1.0 - playerP * 1.65).clamp(0.0, 1.0);
        final isDark = AppColors.isDark(context);
        final onScaffold = AppColors.onScaffold(context);
        final chromeSurface = isDark
            ? const Color(0xFF141416)
            : const Color(0xFFF7F7FA);
        // 窗口圆角为 24px：非最大化时左右收进 16px，最大化铺满工作区时贴近边角 10px。
        final leftInset = maximized ? 14.0 : 18.0;
        final rightInset = maximized ? 10.0 : 16.0;

        return DecoratedBox(
          decoration: BoxDecoration(
            color: chromeSurface.withValues(alpha: chromeOpacity),
            border: chromeOpacity > 0.01
                ? Border(
                    bottom: BorderSide(
                      color: AppColors.hairline(
                        context,
                      ).withValues(alpha: 0.72 * chromeOpacity),
                      width: 0.65,
                    ),
                  )
                : null,
          ),
          child: Row(
            children: [
              // 左侧品牌 + 中间完整拖拽区（支持拖动窗口与双击最大化/还原）
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onPanStart: (_) =>
                      _channel.invokeMethod<void>('startDragging'),
                  onDoubleTap: () =>
                      _channel.invokeMethod<void>('toggleMaximize'),
                  child: SizedBox.expand(
                    child: Padding(
                      padding: EdgeInsets.only(left: leftInset),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Opacity(
                          opacity: chromeOpacity,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const KoyzeBrandIcon(size: 18),
                              const SizedBox(width: 7),
                              Text(
                                'Koyze',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
                                  color: onScaffold.withValues(alpha: 0.9),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // 右侧 Koyze 悬浮胶囊控制簇
              Padding(
                padding: EdgeInsets.only(right: rightInset),
                child: _WindowControlsCapsule(
                  maximized: maximized,
                  immersive: playerP > 0.35,
                  onMinimize: () => _channel.invokeMethod<void>('minimize'),
                  onToggleMaximize: () =>
                      _channel.invokeMethod<void>('toggleMaximize'),
                  onClose: () => _channel.invokeMethod<void>('closeWindow'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _WindowControlsCapsule extends StatelessWidget {
  const _WindowControlsCapsule({
    required this.maximized,
    required this.immersive,
    required this.onMinimize,
    required this.onToggleMaximize,
    required this.onClose,
  });

  final bool maximized;
  final bool immersive;
  final VoidCallback onMinimize;
  final VoidCallback onToggleMaximize;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final on = AppColors.onScaffold(context);
    final capsuleBg = immersive
        ? on.withValues(alpha: isDark ? 0.11 : 0.08)
        : on.withValues(alpha: isDark ? 0.055 : 0.042);
    final capsuleBorder = on.withValues(
      alpha: immersive ? (isDark ? 0.16 : 0.12) : (isDark ? 0.09 : 0.075),
    );
    final iconColor = on.withValues(alpha: isDark ? 0.86 : 0.82);

    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 3),
      decoration: BoxDecoration(
        color: capsuleBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: capsuleBorder, width: 0.65),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _CaptionButton(
            glyph: _CaptionGlyph.minimize,
            color: iconColor,
            label: '最小化',
            onPressed: onMinimize,
          ),
          const SizedBox(width: 2),
          _CaptionButton(
            glyph: maximized ? _CaptionGlyph.restore : _CaptionGlyph.maximize,
            color: iconColor,
            label: maximized ? '还原' : '最大化',
            onPressed: onToggleMaximize,
          ),
          const SizedBox(width: 2),
          _CaptionButton(
            glyph: _CaptionGlyph.close,
            color: iconColor,
            label: '关闭',
            close: true,
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

enum _CaptionGlyph { minimize, maximize, restore, close }

class _CaptionButton extends StatefulWidget {
  const _CaptionButton({
    required this.glyph,
    required this.color,
    required this.label,
    required this.onPressed,
    this.close = false,
  });

  final _CaptionGlyph glyph;
  final Color color;
  final String label;
  final VoidCallback onPressed;
  final bool close;

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final on = AppColors.onScaffold(context);
    final hovered = _hover || _pressed;

    final Color background;
    final Color iconColor;
    if (widget.close && hovered) {
      background = AppColors.error.withValues(alpha: _pressed ? 0.85 : 1.0);
      iconColor = CupertinoColors.white;
    } else if (hovered) {
      background = on.withValues(
        alpha: _pressed
            ? (isDark ? 0.20 : 0.14)
            : (isDark ? 0.13 : 0.085),
      );
      iconColor = on;
    } else {
      background = const Color(0x00000000);
      iconColor = widget.color;
    }

    return Semantics(
      button: true,
      label: widget.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() {
          _hover = false;
          _pressed = false;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onPressed,
          child: AnimatedScale(
            scale: _pressed ? 0.90 : 1.0,
            duration: const Duration(milliseconds: 100),
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 130),
              curve: Curves.easeOutCubic,
              width: 32,
              height: 22,
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(11),
              ),
              child: CustomPaint(
                painter: _CaptionGlyphPainter(
                  glyph: widget.glyph,
                  color: iconColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CaptionGlyphPainter extends CustomPainter {
  const _CaptionGlyphPainter({required this.glyph, required this.color});

  final _CaptionGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.45
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final center = Offset(size.width / 2, size.height / 2);
    switch (glyph) {
      case _CaptionGlyph.minimize:
        canvas.drawLine(
          center + const Offset(-4.8, 0),
          center + const Offset(4.8, 0),
          paint,
        );
      case _CaptionGlyph.maximize:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: center, width: 9.2, height: 9.2),
            const Radius.circular(2.4),
          ),
          paint,
        );
      case _CaptionGlyph.restore:
        // 前窗完整圆角方框 + 后窗仅绘制右上外露折角，避免两条线交叉发糊。
        final frontRect = Rect.fromCenter(
          center: center + const Offset(-1.2, 1.2),
          width: 7.4,
          height: 7.4,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(frontRect, const Radius.circular(2.0)),
          paint,
        );
        final backPath = Path()
          ..moveTo(frontRect.left + 2.2, frontRect.top - 2.3)
          ..lineTo(frontRect.right + 0.5, frontRect.top - 2.3)
          ..quadraticBezierTo(
            frontRect.right + 2.3,
            frontRect.top - 2.3,
            frontRect.right + 2.3,
            frontRect.top - 0.5,
          )
          ..lineTo(frontRect.right + 2.3, frontRect.bottom - 2.2);
        canvas.drawPath(backPath, paint);
      case _CaptionGlyph.close:
        canvas.drawLine(
          center + const Offset(-4.0, -4.0),
          center + const Offset(4.0, 4.0),
          paint,
        );
        canvas.drawLine(
          center + const Offset(4.0, -4.0),
          center + const Offset(-4.0, 4.0),
          paint,
        );
    }
  }

  @override
  bool shouldRepaint(covariant _CaptionGlyphPainter oldDelegate) {
    return oldDelegate.glyph != glyph || oldDelegate.color != color;
  }
}
