import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sficon/flutter_sficon.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../motion/motion_tokens.dart';
import '../theme/app_colors.dart';
import 'koyze_icon.dart';

/// 液态玻璃播放/暂停按钮（iOS 26 prominent 液态玻璃材质 + 播放状态脉冲动效）。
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
  final FocusNode _focusNode = FocusNode();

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
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final onAccent = AppColors.onAccentOf(context);
    final disabled = !widget.enabled || widget.onPressed == null;
    final fg = disabled ? AppColors.mutedText(context) : onAccent;

    final onActivate = disabled ? null : widget.onPressed;
    final label =
        widget.semanticLabel ??
        (widget.isPlaying ? S.of(context).pause : S.of(context).play);

    final interactiveChild = Transform.scale(
      scale: _scale,
      child: GlassButton.custom(
        width: widget.size,
        height: widget.size,
        shape: const LiquidOval(),
        alignment: Alignment.center,
        style: GlassButtonStyle.prominent,
        tintColor: disabled ? null : accent,
        useOwnLayer: true,
        enabled: !disabled,
        stretch: _reducedMotion ? 0.0 : (widget.mini ? 0.12 : 0.25),
        interactionScale: _reducedMotion ? 1.0 : (widget.mini ? 1.08 : 1.12),
        excludeFromSemantics: true,
        canRequestFocus: false,
        onTap: () {
          if (disabled) return;
          _focusNode.requestFocus();
          HapticFeedback.lightImpact();
          widget.onPressed?.call();
        },
        // 图标随按钮尺寸变化，避免系统字号把符号撑出圆形区域。
        child: MediaQuery.withNoTextScaling(
          child: AnimatedSwitcher(
            duration: motionDuration(context, MotionDuration.micro),
            switchInCurve: MotionCurve.easeOut,
            switchOutCurve: MotionCurve.easeIn,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: ScaleTransition(
                scale: animation.drive(Tween<double>(begin: 0.78, end: 1.0)),
                child: child,
              ),
            ),
            child: SFIcon(
              widget.isPlaying ? SFIcons.sf_pause_fill : SFIcons.sf_play_fill,
              key: ValueKey<bool>(widget.isPlaying),
              fontSize: widget.iconSize * 0.88,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ),
      ),
    );

    return Semantics(
      label: label,
      button: true,
      enabled: onActivate != null,
      toggled: widget.isPlaying,
      onTap: onActivate,
      child: FocusableActionDetector(
        focusNode: _focusNode,
        enabled: onActivate != null,
        mouseCursor: onActivate == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onActivate?.call();
              return null;
            },
          ),
        },
        child: ExcludeSemantics(child: interactiveChild),
      ),
    );
  }
}

/// 液态玻璃切歌按钮（上一首 / 下一首），与 [PlayPulseButton] 统一采用 iOS 26 圆形玻璃质感。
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
    final reduced = reduceMotion(context);
    final isEnabled = enabled && onPressed != null;
    final fg =
        color ??
        (isEnabled
            ? AppColors.onScaffold(context)
            : AppColors.secondaryText(context));
    return Semantics(
      label: semanticLabel,
      button: true,
      enabled: isEnabled,
      onTap: isEnabled ? onPressed : null,
      child: ExcludeSemantics(
        child: GlassButton.custom(
          width: size,
          height: size,
          shape: const LiquidOval(),
          alignment: Alignment.center,
          style: GlassButtonStyle.filled,
          useOwnLayer: true,
          enabled: isEnabled,
          stretch: reduced ? 0.0 : (mini ? 0.12 : 0.2),
          interactionScale: reduced ? 1.0 : (mini ? 1.08 : 1.12),
          excludeFromSemantics: true,
          onTap: () {
            if (!isEnabled) return;
            HapticFeedback.selectionClick();
            onPressed?.call();
          },
          child: MediaQuery.withNoTextScaling(
            child: KoyzeIcon(
              icon,
              size: iconSize,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}
