import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../motion/motion_tokens.dart';
import '../theme/app_colors.dart';
import 'root_shell_layout.dart';

/// 遥控器确认键 / 键盘回车与空格触发激活的通用快捷键映射。
const Map<ShortcutActivator, Intent> kTvActivateShortcuts =
    <ShortcutActivator, Intent>{
      SingleActivator(LogicalKeyboardKey.select, includeRepeats: false):
          ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.enter, includeRepeats: false):
          ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.numpadEnter, includeRepeats: false):
          ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.gameButtonA, includeRepeats: false):
          ActivateIntent(),
      SingleActivator(LogicalKeyboardKey.space, includeRepeats: false):
          ActivateIntent(),
    };

/// Leave fully visible rows still. Centering every focused chip also scrolls
/// its vertical parent, making horizontal navigation move the whole page.
void revealTvFocus(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return;
  for (final axis in Axis.values) {
    final scroll = Scrollable.maybeOf(context, axis: axis);
    if (scroll == null || !scroll.position.hasContentDimensions) continue;
    final viewport = scroll.context.findRenderObject();
    if (viewport is! RenderBox || !viewport.hasSize) continue;
    final rect = MatrixUtils.transformRect(
      box.getTransformTo(viewport),
      Offset.zero & box.size,
    );
    final horizontal = axis == Axis.horizontal;
    final start = horizontal ? rect.left : rect.top;
    final end = horizontal ? rect.right : rect.bottom;
    final extent = horizontal ? viewport.size.width : viewport.size.height;
    if (start >= 0 && end <= extent) continue;
    unawaited(
      scroll.position.ensureVisible(
        box,
        duration: motionDuration(context, const Duration(milliseconds: 120)),
        curve: Curves.easeOutCubic,
        alignment: .45,
      ),
    );
  }
}

bool isTvConfirm(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.select ||
    key == LogicalKeyboardKey.enter ||
    key == LogicalKeyboardKey.numpadEnter ||
    key == LogicalKeyboardKey.gameButtonA ||
    key == LogicalKeyboardKey.space;

/// 是否应当在当前交互模式下绘制显式遥控器焦点外环。
///
/// 仅在 Android TV 遥控器模式下展示焦点外环，避免桌面端鼠标/触控点击串入
/// TV 焦点框或触发不必要的视觉跳动。
bool shouldShowFocusRing(BuildContext context, {bool showHighlight = false}) {
  return DesktopShellScope.isTvOf(context);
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
    this.readOnly = false,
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

  /// Allow the remote to scroll through non-interactive statistics.
  final bool readOnly;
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
  bool _hovered = false;

  Timer? _hold;

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  // Many remotes have no menu key. Defer a single press until release so a
  // long press never starts playback before showing the song menu.
  KeyEventResult _onConfirm(FocusNode node, KeyEvent event) {
    if (!isTvConfirm(event.logicalKey)) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      _hold?.cancel();
      _hold = Timer(const Duration(milliseconds: 500), () {
        if (mounted && _focused) _triggerContextMenu();
      });
    } else if (event is KeyUpEvent && (_hold?.isActive ?? false)) {
      _hold?.cancel();
      (widget.onTap ?? _triggerContextMenu)();
    }
    return KeyEventResult.handled;
  }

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
    if (!hasFocus) _hold?.cancel();
    setState(() => _focused = hasFocus);
    widget.onFocusChange?.call(hasFocus);
    if (hasFocus &&
        widget.ensureVisibleOnFocus &&
        DesktopShellScope.isTvOf(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _focused) revealTvFocus(context);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isTv = DesktopShellScope.isTvOf(context);
    final enabled =
        widget.canRequestFocus &&
        (widget.onTap != null ||
            widget.onContextMenu != null ||
            (isTv && widget.readOnly));
    final accent = AppColors.accentOf(context);
    final resolvedCursor =
        widget.cursor ??
        (widget.onTap != null
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic);

    final showRing = widget.showFocusRing && isTv && _focused;
    final visualFocused = isTv && _focused;

    Widget content = widget.builder != null
        ? widget.builder!(context, visualFocused, _hovered)
        : widget.child!;

    // 始终保持 DecoratedBox 层级稳定，避免聚焦态变化时重挂子树。
    content = DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: showRing
          ? BoxDecoration(
              shape: widget.isCircle ? BoxShape.circle : BoxShape.rectangle,
              borderRadius: widget.isCircle ? null : widget.borderRadius,
              border: Border.all(
                color: AppColors.onScaffold(context),
                width: 2.6,
              ),
              boxShadow: [
                BoxShadow(
                  color: accent.withValues(alpha: 0.18),
                  blurRadius: 12,
                  spreadRadius: 0.5,
                ),
              ],
            )
          : const BoxDecoration(),
      child: content,
    );

    if (isTv && widget.focusScale != 1.0) {
      content = AnimatedScale(
        scale: _focused ? widget.focusScale : 1.0,
        duration: motionDuration(context, const Duration(milliseconds: 130)),
        curve: Curves.easeOutCubic,
        child: content,
      );
    }

    final holdForMenu = isTv && enabled && widget.onContextMenu != null;
    final shortcuts = <ShortcutActivator, Intent>{
      if (!holdForMenu) ...kTvActivateShortcuts,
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
      // TV rows expose their secondary actions in the long-press menu.
      // Skip nested hover-only controls such as an invisible favorite button.
      descendantsAreTraversable: !holdForMenu,
      mouseCursor: resolvedCursor,
      onShowHoverHighlight: (hovered) {
        if (_hovered != hovered && mounted) {
          setState(() => _hovered = hovered);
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

    // 多选会临时禁用长按菜单。保持子树层级稳定，避免移除当前歌曲的焦点节点。
    if (isTv) {
      interactive = Focus(
        canRequestFocus: false,
        onKeyEvent: holdForMenu ? _onConfirm : null,
        child: interactive,
      );
    }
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

/// A dedicated slider row. Left/right adjust it, up/down leave the row.
class TvAdjustableTrack extends StatefulWidget {
  const TvAdjustableTrack({
    super.key,
    required this.onStep,
    required this.child,
  });
  final ValueChanged<int> onStep;
  final Widget child;

  @override
  State<TvAdjustableTrack> createState() => _TvAdjustableTrackState();
}

class _TvAdjustableTrackState extends State<TvAdjustableTrack> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) => Focus(
    descendantsAreTraversable: false,
    onFocusChange: (focused) => setState(() => _focused = focused),
    onKeyEvent: (_, event) {
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }
      final key = event.logicalKey;
      if (key != LogicalKeyboardKey.arrowLeft &&
          key != LogicalKeyboardKey.arrowRight) {
        return KeyEventResult.ignored;
      }
      widget.onStep(key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
      return KeyEventResult.handled;
    },
    child: DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(9),
        border: _focused
            ? Border.all(color: AppColors.onScaffold(context), width: 2)
            : null,
      ),
      child: widget.child,
    ),
  );
}

/// Moving past a search/filter field must not bring up the TV keyboard.
/// OK starts editing. Back returns focus to the same field.
class TvTextEntry extends StatefulWidget {
  const TvTextEntry({super.key, required this.builder, this.focusNode});
  final Widget Function(FocusNode node) builder;
  final FocusNode? focusNode;

  static bool finishEditing() {
    final entry = FocusManager.instance.primaryFocus?.context
        ?.findAncestorStateOfType<_TvTextEntryState>();
    if (entry == null) return false;
    entry._frame.requestFocus();
    return true;
  }

  @override
  State<TvTextEntry> createState() => _TvTextEntryState();
}

class _TvTextEntryState extends State<TvTextEntry> {
  final _frame = FocusNode(debugLabel: 'tv-field');
  final _editor = FocusNode();
  bool _focused = false;

  @override
  void dispose() {
    _frame.dispose();
    _editor.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final field = widget.focusNode ?? _editor;
    final child = widget.builder(field);
    if (!DesktopShellScope.isTvOf(context)) return child;
    return Focus(
      focusNode: _frame,
      onFocusChange: (value) => setState(() => _focused = value),
      onKeyEvent: (node, event) {
        if (!node.hasPrimaryFocus || !isTvConfirm(event.logicalKey)) {
          return KeyEventResult.ignored;
        }
        if (event is KeyDownEvent) field.requestFocus();
        return KeyEventResult.handled;
      },
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: _focused
              ? Border.all(color: AppColors.onScaffold(context), width: 2.5)
              : null,
        ),
        child: child,
      ),
    );
  }
}
