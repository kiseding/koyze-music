import 'package:flutter/cupertino.dart';

import '../theme/app_colors.dart';

/// 透明色常量（替代 Material 的 `Colors.transparent`）。
const Color kTransparent = Color(0x00000000);

/// 原生 iOS 风格 0.5pt 细分割线（替代 Material `Divider`）。
class CupertinoDivider extends StatelessWidget {
  const CupertinoDivider({
    super.key,
    this.height = 1,
    this.thickness = 0.5,
    this.indent = 0,
    this.endIndent = 0,
    this.color,
  });

  final double height;
  final double thickness;
  final double indent;
  final double endIndent;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Center(
        child: Container(
          height: thickness,
          margin: EdgeInsetsDirectional.only(start: indent, end: endIndent),
          color: color ?? AppColors.hairline(context),
        ),
      ),
    );
  }
}

/// 原生 iOS 风格 0.5pt 竖向分割线（替代 Material `VerticalDivider`）。
class CupertinoVerticalDivider extends StatelessWidget {
  const CupertinoVerticalDivider({
    super.key,
    this.width = 1,
    this.thickness = 0.5,
    this.indent = 0,
    this.endIndent = 0,
    this.color,
  });

  final double width;
  final double thickness;
  final double indent;
  final double endIndent;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Center(
        child: Container(
          width: thickness,
          margin: EdgeInsets.only(top: indent, bottom: endIndent),
          color: color ?? AppColors.hairline(context),
        ),
      ),
    );
  }
}

/// 原生 iOS 细条进度指示器（替代 Material `LinearProgressIndicator`）。
class CupertinoLinearProgress extends StatefulWidget {
  const CupertinoLinearProgress({
    super.key,
    this.value,
    this.minHeight = 3.0,
    this.backgroundColor,
    this.color,
    this.borderRadius,
  });

  final double? value;
  final double minHeight;
  final Color? backgroundColor;
  final Color? color;
  final BorderRadiusGeometry? borderRadius;

  @override
  State<CupertinoLinearProgress> createState() =>
      _CupertinoLinearProgressState();
}

class _CupertinoLinearProgressState extends State<CupertinoLinearProgress>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void initState() {
    super.initState();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(CupertinoLinearProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.value == null) != (widget.value == null)) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    if (widget.value == null) {
      _controller ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1200),
      )..repeat();
    } else {
      _controller?.dispose();
      _controller = null;
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final trackColor = widget.backgroundColor ?? AppColors.fill(context);
    final barColor = widget.color ?? AppColors.accentOf(context);
    final radius =
        widget.borderRadius ?? BorderRadius.circular(widget.minHeight / 2);

    if (widget.value != null) {
      final v = widget.value!.clamp(0.0, 1.0);
      return ClipRRect(
        borderRadius: radius,
        child: SizedBox(
          height: widget.minHeight,
          child: ColoredBox(
            color: trackColor,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: FractionallySizedBox(
                widthFactor: v,
                heightFactor: 1,
                child: ColoredBox(color: barColor),
              ),
            ),
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(
        height: widget.minHeight,
        child: ColoredBox(
          color: trackColor,
          child: AnimatedBuilder(
            animation: _controller!,
            builder: (context, _) {
              final t = _controller!.value;
              return LayoutBuilder(
                builder: (context, constraints) {
                  final w = constraints.maxWidth;
                  final segW = w * 0.35;
                  final left = (w + segW) * t - segW;
                  return Stack(
                    children: [
                      Positioned(
                        left: left,
                        top: 0,
                        bottom: 0,
                        width: segW,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: barColor,
                            borderRadius: radius,
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 原生 iOS 分组圆角卡片容器（替代 Material `Card`）。
class CupertinoCard extends StatelessWidget {
  const CupertinoCard({
    super.key,
    required this.child,
    this.color,
    this.margin,
    this.padding,
    this.borderRadius = 14.0,
    this.border,
  });

  final Widget child;
  final Color? color;
  final EdgeInsetsGeometry? margin;
  final EdgeInsetsGeometry? padding;
  final double borderRadius;
  final BoxBorder? border;

  @override
  Widget build(BuildContext context) {
    Widget body = DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? AppColors.card(context),
        borderRadius: BorderRadius.circular(borderRadius),
        border: border ??
            Border.all(color: AppColors.hairline(context), width: 0.5),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: padding == null ? child : Padding(padding: padding!, child: child),
      ),
    );
    if (margin != null) {
      body = Padding(padding: margin!, child: body);
    }
    return body;
  }
}

/// 原生 iOS 胶囊标签（替代 Material `Chip` / `ChoiceChip` / `FilterChip`）。
class CupertinoPillChip extends StatelessWidget {
  const CupertinoPillChip({
    super.key,
    required this.label,
    this.selected = false,
    this.onTap,
    this.leading,
    this.trailing,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
  });

  final Widget label;
  final bool selected;
  final VoidCallback? onTap;
  final Widget? leading;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final bg = selected
        ? accent.withValues(alpha: 0.16)
        : AppColors.fill(context);
    final fg = selected ? accent : AppColors.onScaffold(context);

    final content = DefaultTextStyle(
      style: TextStyle(
        fontSize: 13,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        color: fg,
      ),
      child: IconTheme(
        data: IconThemeData(size: 16, color: fg),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: selected
                ? Border.all(color: accent.withValues(alpha: 0.35), width: 0.8)
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 5)],
              label,
              if (trailing != null) ...[const SizedBox(width: 5), trailing!],
            ],
          ),
        ),
      ),
    );

    if (onTap == null) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: content,
    );
  }
}

/// 轻量无障碍语义包装（替代 Material `Tooltip`，不依赖 Material）。
class CupertinoTooltip extends StatelessWidget {
  const CupertinoTooltip({
    super.key,
    required this.message,
    required this.child,
  });

  final String message;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (message.isEmpty) return child;
    return Semantics(tooltip: message, child: child);
  }
}
