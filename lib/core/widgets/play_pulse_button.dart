import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:koyze/l10n/app_strings.dart';

import '../motion/motion_tokens.dart';
import '../theme/app_colors.dart';
import 'liquid_glass_icon.dart';

/// 液态玻璃播放/暂停按钮。
///
/// 液态玻璃直接做在播放/暂停**图标本身**上（三角与双竖条是玻璃体），
/// 不再套一层圆形玻璃背景底托。保留播放状态脉冲缩放、按压回弹、震动与键盘操作。
class PlayPulseButton extends StatefulWidget {
  final bool isPlaying;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;
  final bool enabled;
  final bool mini;
  final String? semanticLabel;

  const PlayPulseButton({
    super.key,
    required this.isPlaying,
    required this.onPressed,
    this.size = 64,
    this.iconSize = 34,
    this.enabled = true,
    this.mini = false,
    this.semanticLabel,
  });

  @override
  State<PlayPulseButton> createState() => _PlayPulseButtonState();
}

class _PlayPulseButtonState extends State<PlayPulseButton>
    with TickerProviderStateMixin {
  late final AnimationController _scaleCtrl;
  Animation<double>? _scaleAnim;
  double _scale = 1.0;
  bool _reducedMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = reduceMotion(context);
  }

  @override
  void initState() {
    super.initState();
    _scaleCtrl = AnimationController(vsync: this);
    _scaleCtrl.addListener(_onScaleTick);
  }

  void _onScaleTick() {
    final a = _scaleAnim;
    if (a != null) _scale = a.value;
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant PlayPulseButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isPlaying == widget.isPlaying) return;
    if (widget.isPlaying) {
      _runPlayOn();
    } else {
      _runPlayOff();
    }
  }

  Future<void> _runPlayOn() async {
    if (_reducedMotion) {
      _scale = 1;
      if (mounted) setState(() {});
      return;
    }
    _scaleCtrl.stop();
    _scaleCtrl.duration = const Duration(milliseconds: 350);
    _scaleAnim = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.78, end: 1.10), weight: 60),
      TweenSequenceItem(tween: Tween(begin: 1.10, end: 1.00), weight: 40),
    ]).animate(CurvedAnimation(parent: _scaleCtrl, curve: Curves.easeOutCubic));
    try {
      await _scaleCtrl.forward(from: 0);
    } on TickerCanceled {
      return; // 快速连按/销毁时动画被取消，静默退出。
    }
    _scale = 1.0;
    if (mounted) setState(() {});
  }

  Future<void> _runPlayOff() async {
    if (_reducedMotion) {
      _scale = 1;
      if (mounted) setState(() {});
      return;
    }
    _scaleCtrl.stop();
    _scaleCtrl.duration = const Duration(milliseconds: 250);
    _scaleAnim = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.00, end: 1.06), weight: 30),
      TweenSequenceItem(tween: Tween(begin: 1.06, end: 0.94), weight: 70),
    ]).animate(CurvedAnimation(parent: _scaleCtrl, curve: Curves.easeOut));
    try {
      await _scaleCtrl.forward(from: 0);
      _scaleCtrl.duration = const Duration(milliseconds: 120);
      _scaleAnim = Tween<double>(
        begin: 0.94,
        end: 1.0,
      ).animate(CurvedAnimation(parent: _scaleCtrl, curve: Curves.easeOut));
      await _scaleCtrl.forward(from: 0);
    } on TickerCanceled {
      return;
    }
    _scale = 1.0;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _scaleCtrl.removeListener(_onScaleTick);
    _scaleCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final disabled = !widget.enabled || widget.onPressed == null;
    final onActivate = disabled ? null : widget.onPressed;
    final label =
        widget.semanticLabel ??
        (widget.isPlaying ? S.of(context).pause : S.of(context).play);

    return _GlassIconPressable(
      label: label,
      enabled: onActivate != null,
      toggled: widget.isPlaying,
      onPressed: onActivate,
      size: widget.size,
      reducedMotion: _reducedMotion,
      haptic: HapticFeedback.lightImpact,
      child: Transform.scale(
        scale: _scale,
        child: LiquidGlassIconGlyph(
          kind: widget.isPlaying
              ? LiquidGlassIconKind.pause
              : LiquidGlassIconKind.play,
          boxSize: widget.size,
          iconSize: widget.iconSize * (widget.mini ? 1.12 : 1.10),
          tintColor: disabled ? null : accent,
          enabled: !disabled,
        ),
      ),
    );
  }
}

/// 液态玻璃切歌按钮（上一首 / 下一首）。
///
/// 与 [PlayPulseButton] 一致：玻璃材质在切歌符号本身，无圆形玻璃底。
class GlassSkipButton extends StatelessWidget {
  const GlassSkipButton({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onPressed,
    this.size = 50,
    this.iconSize = 22,
    this.color,
    this.enabled = true,
    this.mini = false,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback? onPressed;
  final double size;
  final double iconSize;
  final Color? color;
  final bool enabled;
  final bool mini;

  @override
  Widget build(BuildContext context) {
    final isEnabled = enabled && onPressed != null;
    return _GlassIconPressable(
      label: semanticLabel,
      enabled: isEnabled,
      onPressed: isEnabled ? onPressed : null,
      size: size,
      reducedMotion: reduceMotion(context),
      haptic: HapticFeedback.selectionClick,
      child: LiquidGlassIconGlyph(
        kind: liquidGlassIconKindFor(icon),
        boxSize: size,
        iconSize: iconSize * (mini ? 1.14 : 1.12),
        tintColor: color,
        enabled: isEnabled,
      ),
    );
  }
}

/// 透明背景玻璃图标的统一交互壳：热区 = [size]，无背景填充/圆形玻璃面。
class _GlassIconPressable extends StatefulWidget {
  const _GlassIconPressable({
    required this.label,
    required this.enabled,
    required this.onPressed,
    required this.size,
    required this.reducedMotion,
    required this.haptic,
    required this.child,
    this.toggled,
  });

  final String label;
  final bool enabled;
  final VoidCallback? onPressed;
  final double size;
  final bool reducedMotion;
  final VoidCallback? haptic;
  final Widget child;
  final bool? toggled;

  @override
  State<_GlassIconPressable> createState() => _GlassIconPressableState();
}

class _GlassIconPressableState extends State<_GlassIconPressable> {
  bool _pressed = false;
  final FocusNode _focusNode = FocusNode();

  void _setPressed(bool value) {
    if (_pressed == value || !widget.enabled) return;
    setState(() => _pressed = value);
  }

  void _activate() {
    if (!widget.enabled) return;
    widget.haptic?.call();
    widget.onPressed?.call();
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final onActivate = widget.enabled ? _activate : null;
    final scale = _pressed && widget.enabled ? 0.88 : 1.0;

    return Semantics(
      label: widget.label,
      button: true,
      enabled: widget.enabled,
      toggled: widget.toggled,
      onTap: onActivate,
      child: FocusableActionDetector(
        focusNode: _focusNode,
        enabled: widget.enabled,
        mouseCursor: widget.enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              _activate();
              return null;
            },
          ),
        },
        child: ExcludeSemantics(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: widget.enabled ? (_) => _setPressed(true) : null,
            onTapUp: widget.enabled ? (_) => _setPressed(false) : null,
            onTapCancel: widget.enabled ? () => _setPressed(false) : null,
            onTap: onActivate == null
                ? null
                : () {
                    _focusNode.requestFocus();
                    onActivate();
                  },
            child: AnimatedScale(
              scale: scale,
              duration: motionDuration(
                context,
                widget.reducedMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 110),
              ),
              curve: Curves.easeOutCubic,
              child: SizedBox.square(
                dimension: widget.size,
                child: widget.child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
