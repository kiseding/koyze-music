import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../motion/motion_tokens.dart';
import '../theme/app_colors.dart';
import 'root_shell_layout.dart';

/// 遥控器确认键 / 键盘回车与空格触发激活的通用快捷键映射。
const Map<ShortcutActivator, Intent> kTvActivateShortcuts =
    <ShortcutActivator, Intent>{
      SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.numpadEnter): ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
    };

/// 是否应当在当前交互模式下绘制显式键盘/遥控器焦点外环。
///
/// - Android TV 模式下始终展示清晰的高可见度焦点外环；
/// - 桌面端仅在键盘导航态（[FocusHighlightMode.traditional]）下展示，
///   避免鼠标点选后在按钮上留下粘滞焦点框。
bool shouldShowFocusRing(BuildContext context, {bool showHighlight = false}) {
  return DesktopShellScope.isTvOf(context) ||
      showHighlight ||
      FocusManager.instance.highlightMode == FocusHighlightMode.traditional;
}

/// 遥控器菜单键触发上下文菜单的意图。
class TvContextMenuIntent extends Intent {
  const TvContextMenuIntent();
}

/// 面向 Android TV 遥控器（方向键 / 确认键 / 菜单键）与桌面端鼠标/键盘的统一可聚焦交互容器。
///
/// - 响应遥控器 `DPAD_CENTER` (`select`)、`Enter`、`Space`、`GameButtonA`；
/// - 响应遥控器菜单键 (`contextMenu` / `info`) 弹出歌曲或卡片上下文菜单；
/// - 焦点落入时自动绘制高可见度焦点外环，并在 TV 模式下自动平滑滚动到可视区。
class TvFocusable extends StatefulWidget {
  const TvFocusable({
    super.key,
    this.child,
    this.builder,
    this.onTap,
    this.onContextMenu,
    this.onFocusChange,
    this.focusNode,
    this.autofocus = false,
    this.canRequestFocus = true,
    this.borderRadius = const BorderRadius.all(Radius.circular(10)),
    this.isCircle = false,
    this.focusScale = 1.0,
    this.showFocusRing = true,
    this.ensureVisibleOnFocus = true,
    this.semanticLabel,
    this.selected,
    this.cursor,
  }) : assert(
         child != null || builder != null,
         'Either child or builder must be provided.',
       );

  final Widget? child;
  final Widget Function(BuildContext context, bool focused, bool hovered)?
  builder;
  final VoidCallback? onTap;
  final ValueChanged<Offset>? onContextMenu;
  final ValueChanged<bool>? onFocusChange;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool canRequestFocus;
  final BorderRadius borderRadius;
  final bool isCircle;
  final double focusScale;
  final bool showFocusRing;
  final bool ensureVisibleOnFocus;
  final String? semanticLabel;
  final bool? selected;
  final MouseCursor? cursor;

  @override
  State<TvFocusable> createState() => _TvFocusableState();
}

class _TvFocusableState extends State<TvFocusable> {
  bool _focused = false;
  bool _showFocusHighlight = false;
  bool _hovered = false;

  void _triggerContextMenu() {
    final callback = widget.onContextMenu;
    if (callback == null) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      callback(Offset.zero);
      return;
    }
    final center = box.localToGlobal(box.size.center(Offset.zero));
    callback(center);
  }

  void _handleFocusChange(bool hasFocus) {
    if (_focused == hasFocus) return;
    setState(() => _focused = hasFocus);
    widget.onFocusChange?.call(hasFocus);
    if (hasFocus &&
        widget.ensureVisibleOnFocus &&
        DesktopShellScope.isTvOf(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          Scrollable.ensureVisible(
            context,
            duration: motionDuration(
              context,
              const Duration(milliseconds: 160),
            ),
            curve: Curves.easeOutCubic,
            alignment: 0.42,
          ),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled =
        widget.canRequestFocus &&
        (widget.onTap != null || widget.onContextMenu != null);
    final isTv = DesktopShellScope.isTvOf(context);
    final accent = AppColors.accentOf(context);
    final resolvedCursor =
        widget.cursor ??
        (widget.onTap != null
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic);

    final showRing =
        widget.showFocusRing &&
        _focused &&
        (isTv || _showFocusHighlight);
    final visualFocused = isTv ? _focused : (_focused && _showFocusHighlight);

    Widget content = widget.builder != null
        ? widget.builder!(context, visualFocused, _hovered)
        : widget.child!;

    if (showRing) {
      final borderWidth = isTv ? 2.2 : 1.5;
      final ringColor = isTv ? accent : accent.withValues(alpha: 0.78);
      content = DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          shape: widget.isCircle ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: widget.isCircle ? null : widget.borderRadius,
          border: Border.all(color: ringColor, width: borderWidth),
          boxShadow: isTv
              ? [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.34),
                    blurRadius: 12,
                    spreadRadius: 0.5,
                  ),
                ]
              : null,
        ),
        child: content,
      );
    }

    if (isTv && widget.focusScale != 1.0) {
      content = AnimatedScale(
        scale: _focused ? widget.focusScale : 1.0,
        duration: motionDuration(context, const Duration(milliseconds: 130)),
        curve: Curves.easeOutCubic,
        child: content,
      );
    }

    final shortcuts = <ShortcutActivator, Intent>{
      ...kTvActivateShortcuts,
      if (widget.onContextMenu != null) ...const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.contextMenu): TvContextMenuIntent(),
        SingleActivator(LogicalKeyboardKey.info): TvContextMenuIntent(),
      },
    };

    final actions = <Type, Action<Intent>>{
      if (widget.onTap != null)
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
      if (widget.onContextMenu != null)
        TvContextMenuIntent: CallbackAction<TvContextMenuIntent>(
          onInvoke: (_) {
            _triggerContextMenu();
            return null;
          },
        ),
    };

    Widget interactive = FocusableActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      enabled: enabled,
      mouseCursor: resolvedCursor,
      onShowHoverHighlight: (hovered) {
        if (_hovered != hovered && mounted) {
          setState(() => _hovered = hovered);
        }
      },
      onShowFocusHighlight: (show) {
        if (_showFocusHighlight != show && mounted) {
          setState(() => _showFocusHighlight = show);
        }
      },
      onFocusChange: _handleFocusChange,
      shortcuts: shortcuts,
      actions: actions,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapUp: widget.onContextMenu == null
            ? null
            : (details) => widget.onContextMenu!(details.globalPosition),
        onLongPress: widget.onContextMenu == null ? null : _triggerContextMenu,
        child: content,
      ),
    );

    if (widget.semanticLabel != null || widget.selected != null) {
      interactive = Semantics(
        label: widget.semanticLabel,
        button: widget.onTap != null,
        selected: widget.selected,
        enabled: enabled,
        child: interactive,
      );
    }

    return interactive;
  }
}
