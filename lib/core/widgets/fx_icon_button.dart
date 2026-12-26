import 'package:flutter/cupertino.dart';

import '../motion/motion_tokens.dart';
import '../theme/app_colors.dart';
import 'koyze_icon.dart';

/// 带按压缩放的 Cupertino 图标按钮：按压时图标微缩 0.9 + 透明度降低，
/// 110ms easeOutCubic，与 Pressable 手感一致。
class FxIconButton extends StatefulWidget {
  const FxIconButton({
    super.key,
    required this.icon,
    this.onPressed,
    this.tooltip,
    this.padding,
    this.iconSize,
    this.constraints,
    this.color,
    this.disabledColor,
    this.focusNode,
    this.autofocus = false,
    this.isSelected,
    this.selectedIcon,
  });

  final Widget icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final EdgeInsetsGeometry? padding;
  final double? iconSize;
  final BoxConstraints? constraints;
  final Color? color;
  final Color? disabledColor;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool? isSelected;
  final Widget? selectedIcon;

  @override
  State<FxIconButton> createState() => _FxIconButtonState();
}

class _FxIconButtonState extends State<FxIconButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final barScope = KoyzeAppBarActionScope.maybeOf(context);
    final enabled = widget.onPressed != null;
    final resolvedColor = enabled
        ? (widget.color ?? AppColors.onScaffold(context))
        : (widget.disabledColor ??
              AppColors.mutedText(context).withValues(alpha: 0.5));
    final resolvedIcon = widget.isSelected == true && widget.selectedIcon != null
        ? widget.selectedIcon!
        : widget.icon;
    final resolvedIconSize = widget.iconSize ?? barScope?.iconSize ?? 22;
    final resolvedPadding =
        widget.padding ?? (barScope != null ? EdgeInsets.zero : const EdgeInsets.all(8));
    final resolvedConstraints =
        widget.constraints ??
        (barScope != null
            ? BoxConstraints.tightFor(
                width: barScope.buttonExtent,
                height: barScope.buttonExtent,
              )
            : null);

    Widget content = IconTheme.merge(
      data: IconThemeData(
        color: resolvedColor,
        size: resolvedIconSize,
      ),
      child: AnimatedScale(
        scale: _pressed ? 0.9 : 1,
        duration: motionDuration(context, const Duration(milliseconds: 110)),
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: _pressed ? 0.65 : 1,
          duration: motionDuration(context, const Duration(milliseconds: 110)),
          child: resolvedIcon,
        ),
      ),
    );

    Widget button = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
      onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
      onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
      child: CupertinoButton(
        padding: resolvedPadding,
        minimumSize: resolvedConstraints == null
            ? const Size.square(36)
            : Size(
                resolvedConstraints.minWidth,
                resolvedConstraints.minHeight,
              ),
        onPressed: widget.onPressed,
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        child: content,
      ),
    );

    if (resolvedConstraints != null) {
      button = ConstrainedBox(constraints: resolvedConstraints, child: button);
    }

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      button = Semantics(
        button: true,
        enabled: enabled,
        label: widget.tooltip,
        tooltip: widget.tooltip,
        child: button,
      );
    }

    return button;
  }
}
