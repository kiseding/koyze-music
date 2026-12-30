import 'package:flutter/cupertino.dart';
import '../theme/app_colors.dart';
import 'root_shell_layout.dart';
import 'tv_focusable.dart';
import '../card_expand.dart';
import '../motion/motion_tokens.dart';

/// 按下缩放动效包装器，用于主要可点击控件。
class Pressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double scale;
  final Duration duration;
  final BorderRadius? borderRadius;
  final String? semanticLabel;
  final bool? selected;
  final String? tooltip;
  final bool captureExpandRect;

  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.scale = MotionScale.press,
    this.duration = MotionDuration.micro,
    this.borderRadius,
    this.semanticLabel,
    this.selected,
    this.tooltip,
    this.captureExpandRect = false,
  });

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  final ValueNotifier<(bool pressed, bool releasing)> _pressState =
      ValueNotifier<(bool, bool)>((false, false));
  final FocusNode _focusNode = FocusNode();
  bool _focused = false;
  bool _showFocusHighlight = false;
  GlobalKey? _expandAnchorKey;

  GlobalKey _ensureExpandAnchorKey() => _expandAnchorKey ??= GlobalKey();

  void _setPressed(bool value) {
    final (pressed, releasing) = _pressState.value;
    if (pressed == value && (!value || !releasing)) return;
    _pressState.value = (value, (value || releasing) ? false : releasing);
  }

  @override
  void dispose() {
    _pressState.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final onActivate = widget.onTap;
    final expandAnchorKey =
        widget.captureExpandRect ? _ensureExpandAnchorKey() : null;
    final clippedChild = widget.borderRadius == null
        ? widget.child
        : ClipRRect(borderRadius: widget.borderRadius!, child: widget.child);
    final staticChild = expandAnchorKey != null
        ? RepaintBoundary(key: expandAnchorKey, child: clippedChild)
        : clippedChild;

    final interactiveChild = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: onActivate == null
          ? null
          : (_) {
              _focusNode.requestFocus();
              _setPressed(true);
            },
      onTapUp: onActivate == null
          ? null
          : (_) {
              _pressState.value = (false, true);
              if (expandAnchorKey == null) {
                onActivate.call();
                return;
              }
              final anchor = expandAnchorKey.currentContext;
              final pending = anchor == null
                  ? Future<void>.value()
                  : captureCardExpandOrigin(anchor);
              onActivate.call();
              // 需要挂一个兜底，否则 GPU 回读失败时未处理的异步异常
              // 会冒到 zone 外。它必须在 call 之后——放在前面就是死等。
              pending.catchError((Object _) {});
            },
      onTapCancel: onActivate == null ? null : () => _setPressed(false),
      child: ValueListenableBuilder<(bool, bool)>(
        valueListenable: _pressState,
        child: staticChild,
        builder: (context, state, child) {
          final (pressed, releasing) = state;
          return AnimatedScale(
            scale: pressed ? widget.scale : 1,
            duration: motionDuration(
              context,
              releasing ? const Duration(milliseconds: 220) : widget.duration,
            ),
            curve: releasing ? MotionCurve.emphasize : MotionCurve.easeOutQuart,
            onEnd: () {
              if (_pressState.value.$2 && mounted) {
                _pressState.value = (_pressState.value.$1, false);
              }
            },
            child: AnimatedOpacity(
              opacity: pressed ? 0.92 : 1,
              duration: motionDuration(context, widget.duration),
              child: child,
            ),
          );
        },
      ),
    );

    final baseVisibleChild = expandAnchorKey != null
        ? CardExpandSourceVisibility(
            sourceKey: expandAnchorKey,
            borderRadius: widget.borderRadius ?? BorderRadius.zero,
            child: interactiveChild,
          )
        : interactiveChild;
    final isTv = DesktopShellScope.isTvOf(context);
    final accent = AppColors.accentOf(context);
    final showRing = _focused && (isTv || _showFocusHighlight);
    final visibleChild = showRing
        ? DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: widget.borderRadius ?? BorderRadius.circular(10),
              border: Border.all(
                color: isTv ? accent : accent.withValues(alpha: 0.75),
                width: isTv ? 2.2 : 1.5,
              ),
              boxShadow: isTv
                  ? [
                      BoxShadow(
                        color: accent.withValues(alpha: 0.34),
                        blurRadius: 12,
                      ),
                    ]
                  : null,
            ),
            child: baseVisibleChild,
          )
        : baseVisibleChild;

    return Semantics(
      label: widget.semanticLabel,
      button: true,
      enabled: onActivate != null,
      selected: widget.selected,
      tooltip: widget.tooltip,
      onTap: onActivate,
      child: FocusableActionDetector(
        focusNode: _focusNode,
        enabled: onActivate != null,
        mouseCursor: onActivate == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        onShowFocusHighlight: (show) {
          if (_showFocusHighlight != show && mounted) {
            setState(() => _showFocusHighlight = show);
          }
        },
        onFocusChange: (focused) {
          if (_focused != focused && mounted) {
            setState(() => _focused = focused);
          }
        },
        shortcuts: kTvActivateShortcuts,
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onActivate?.call();
              return null;
            },
          ),
        },
        child: ExcludeSemantics(child: visibleChild),
      ),
    );
  }
}
