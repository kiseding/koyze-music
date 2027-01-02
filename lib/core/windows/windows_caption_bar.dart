import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

import '../player_route_progress.dart';
import '../theme/app_colors.dart';
import '../widgets/root_shell_layout.dart';

/// 最大化状态。Windows 和 Linux 原生窗口 经 `koyze/window` 回写。
final ValueNotifier<bool> windowsCaptionMaximized = ValueNotifier<bool>(false);

void applyWindowsWindowState(Object? arguments) {
  windowsCaptionMaximized.value = arguments == true;
}

const _channel = MethodChannel('koyze/window');

void _invokeWindowMethod(String method) {
  unawaited(_channel.invokeMethod<void>(method).catchError((Object _) {}));
}

/// 控制键固定在侧栏左上角。只覆盖按钮本身，不改变页面安全区。
class WindowsCaptionFrame extends StatelessWidget {
  const WindowsCaptionFrame({super.key, required this.child});

  final Widget child;
  static const double controlsWidth = 100;
  static const double controlsHeight = 52;

  static bool get enabled =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux);

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    final frame = Stack(
      fit: StackFit.expand,
      children: [
        child,
        const Positioned(
          top: 0,
          left: 0,
          width: controlsWidth,
          height: controlsHeight,
          child: Center(child: WindowsCaptionBar()),
        ),
      ],
    );
    if (defaultTargetPlatform != TargetPlatform.linux) return frame;
    return ValueListenableBuilder<bool>(
      valueListenable: windowsCaptionMaximized,
      child: frame,
      builder: (_, maximized, content) => ClipRRect(
        borderRadius: maximized
            ? BorderRadius.zero
            : const BorderRadius.all(kDesktopPanelCorner),
        child: content,
      ),
    );
  }
}

/// 拖拽层在交互组件后面，搜索框、侧栏开关和窗口按钮优先接收点击。
class WindowsCaptionDragArea extends StatelessWidget {
  const WindowsCaptionDragArea({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!WindowsCaptionFrame.enabled) return child;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: GestureDetector(
            excludeFromSemantics: true,
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => _invokeWindowMethod('startDragging'),
            onDoubleTap: () => _invokeWindowMethod('toggleMaximize'),
          ),
        ),
        child,
      ],
    );
  }
}

class WindowsCaptionBar extends StatelessWidget {
  const WindowsCaptionBar({super.key, this.immersiveProgressOverride});

  /// 用于在预览中固定播放器展开进度。
  final double? immersiveProgressOverride;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        windowsCaptionMaximized,
        playerRouteProgress,
      ]),
      builder: (context, _) => _WindowControlsCapsule(
        maximized: windowsCaptionMaximized.value,
        immersive:
            (immersiveProgressOverride ?? playerRouteProgress.value) > 0.35,
        onMinimize: () => _invokeWindowMethod('minimize'),
        onToggleMaximize: () => _invokeWindowMethod('toggleMaximize'),
        onClose: () => _invokeWindowMethod('closeWindow'),
      ),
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
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        color: capsuleBg,
        borderRadius: BorderRadius.circular(15),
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
          const SizedBox(width: 1),
          _CaptionButton(
            glyph: maximized ? _CaptionGlyph.restore : _CaptionGlyph.maximize,
            color: iconColor,
            label: maximized ? '还原' : '最大化',
            onPressed: onToggleMaximize,
          ),
          const SizedBox(width: 1),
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
        alpha: _pressed ? (isDark ? 0.20 : 0.14) : (isDark ? 0.13 : 0.085),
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
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(13),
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
