import 'dart:async';
import 'package:koyze/l10n/app_strings.dart';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/services.dart' show LogicalKeyboardKey, KeyDownEvent;

import '../platform/app_clipboard.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import '../motion/motion_tokens.dart';

enum AppNotificationType { info, success, warning, error }

class AppNotification {
  const AppNotification({
    required this.message,
    this.type = AppNotificationType.info,
  });

  final String message;
  final AppNotificationType type;
}

bool showAppNotification(
  String message, {
  AppNotificationType type = AppNotificationType.info,
}) {
  return AppNotificationHost.show(
    AppNotification(message: message, type: type),
  );
}

class AppNotificationHost extends StatefulWidget {
  const AppNotificationHost({super.key, required this.child});

  final Widget child;

  static _AppNotificationHostState? _state;

  static bool show(AppNotification notification) {
    return _state?.show(notification) ?? false;
  }

  @override
  State<AppNotificationHost> createState() => _AppNotificationHostState();
}

class _AppNotificationHostState extends State<AppNotificationHost>
    with SingleTickerProviderStateMixin {
  AppNotification? _current;
  late final AnimationController _controller;
  late final Animation<Offset> _slideAnimation;
  late final Animation<double> _fadeAnimation;
  Timer? _hideTimer;
  bool _dismissing = false;
  bool _hovered = false;
  bool _focused = false;
  bool _dragging = false;
  double _dragY = 0;
  int _generation = 0;

  Duration get _displayDuration => _current?.type == AppNotificationType.error
      ? const Duration(seconds: 8)
      : const Duration(seconds: 5);

  @override
  void initState() {
    super.initState();
    AppNotificationHost._state = this;
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
      reverseDuration: const Duration(milliseconds: 240),
    );
    final curve = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, -1.15),
      end: Offset.zero,
    ).animate(curve);
    _fadeAnimation = Tween<double>(begin: 0, end: 1).animate(curve);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller
      ..duration = motionDuration(context, const Duration(milliseconds: 420))
      ..reverseDuration = motionDuration(
        context,
        const Duration(milliseconds: 240),
      );
  }

  @override
  void dispose() {
    AppNotificationHost._state = null;
    _hideTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  bool show(AppNotification notification) {
    _hideTimer?.cancel();
    _generation++;
    _showNow(notification);
    return true;
  }

  void _showNow(AppNotification notification) {
    _dismissing = false;
    _hovered = _focused = _dragging = false;
    _dragY = 0;
    setState(() => _current = notification);
    if (!_controller.isCompleted) _controller.forward(from: 0);
    _scheduleDismiss();
  }

  void _scheduleDismiss() {
    _hideTimer?.cancel();
    if (_current != null &&
        !_dismissing &&
        !_hovered &&
        !_focused &&
        !_dragging) {
      _hideTimer = Timer(_displayDuration, _dismissCurrent);
    }
  }

  void _finishDrag([DragEndDetails? details]) {
    if (!_dragging || _dismissing) return;
    if (details != null &&
        (_dragY <= -26 || (details.primaryVelocity ?? 0) < -350)) {
      _dismissCurrent();
      return;
    }
    setState(() {
      _dragging = false;
      _dragY = 0;
    });
    _scheduleDismiss();
  }

  void _dismissCurrent() {
    if (_current == null || _dismissing) return;
    final generation = _generation;
    _dismissing = true;
    _hideTimer?.cancel();
    _controller.reverse().whenComplete(() {
      if (!mounted || generation != _generation) return;
      setState(() => _current = null);
      _dismissing = false;
    });
  }

  void _copyMessage() {
    final message = _current?.message;
    if (message != null) {
      unawaited(setClipboardText(message));
    }
  }

  @override
  Widget build(BuildContext context) {
    final generation = _generation;
    return Stack(
      textDirection: TextDirection.ltr,
      children: [
        widget.child,
        if (_current != null)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                  child: MouseRegion(
                    key: ValueKey(generation),
                    onEnter: (_) {
                      _hovered = true;
                      _scheduleDismiss();
                    },
                    onExit: (_) {
                      _hovered = false;
                      _scheduleDismiss();
                    },
                    child: Focus(
                      onFocusChange: (focused) {
                        if (!mounted || generation != _generation) return;
                        _focused = focused;
                        _scheduleDismiss();
                      },
                      onKeyEvent: (_, event) {
                        if (event is KeyDownEvent &&
                            (event.logicalKey == LogicalKeyboardKey.escape ||
                                event.logicalKey == LogicalKeyboardKey.enter)) {
                          _dismissCurrent();
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _copyMessage,
                        dragStartBehavior: DragStartBehavior.down,
                        onVerticalDragStart: (_) {
                          if (_dismissing) return;
                          _dragging = true;
                          _hideTimer?.cancel();
                        },
                        onVerticalDragUpdate: (details) {
                          if (!_dragging || _dismissing) return;
                          setState(
                            () => _dragY = (_dragY + details.delta.dy).clamp(
                              -150.0,
                              0.0,
                            ),
                          );
                        },
                        onVerticalDragEnd: _finishDrag,
                        onVerticalDragCancel: () => _finishDrag(),
                        child: AnimatedContainer(
                          duration: _dragging
                              ? Duration.zero
                              : motionDuration(
                                  context,
                                  const Duration(milliseconds: 160),
                                ),
                          curve: Curves.easeOutCubic,
                          transform: Matrix4.translationValues(0, _dragY, 0),
                          child: FadeTransition(
                            opacity: _fadeAnimation,
                            child: SlideTransition(
                              position: _slideAnimation,
                              child: _AppNotificationBanner(
                                notification: _current!,
                                onDismiss: _dismissCurrent,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _AppNotificationBanner extends StatelessWidget {
  const _AppNotificationBanner({
    required this.notification,
    required this.onDismiss,
  });

  final AppNotification notification;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final accent = switch (notification.type) {
      AppNotificationType.info => AppColors.info,
      AppNotificationType.success => AppColors.success,
      AppNotificationType.warning => AppColors.warning,
      AppNotificationType.error => AppColors.error,
    };
    final icon = switch (notification.type) {
      AppNotificationType.info => Icons.info_outline_rounded,
      AppNotificationType.success => Icons.check_circle_outline_rounded,
      AppNotificationType.warning => Icons.warning_amber_rounded,
      AppNotificationType.error => Icons.error_outline_rounded,
    };
    final dark = AppColors.isDark(context);
    final shadowColor = Colors.black.withValues(alpha: dark ? 0.42 : 0.16);

    final s = S.of(context);
    final shown = localizeUserMessage(notification.message, s);
    final status = switch (notification.type) {
      AppNotificationType.info => s.notice,
      AppNotificationType.success => s.success,
      AppNotificationType.warning => s.warning,
      AppNotificationType.error => s.error,
    };

    final borderRadius = BorderRadius.circular(18);

    return Semantics(
      container: true,
      explicitChildNodes: true,
      liveRegion: true,
      label: '$status: $shown',
      onDismiss: onDismiss,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        child: GlassSurface(
          style: AppGlassStyle.regular,
          borderRadius: borderRadius,
          emphasized: true,
          boxShadow: [
            BoxShadow(
              color: shadowColor,
              blurRadius: 28,
              offset: const Offset(0, 10),
            ),
          ],
          child: Material(
            color: Colors.transparent,
            // 类型色用一层薄染色铺在玻璃之上。把带色的 fill 直接当基底会被
            // GlassSurface 当成颜色提示（只偏移 5%），提示条就失去了语义色。
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: accent.withValues(alpha: dark ? 0.10 : 0.07),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ExcludeSemantics(
                      child: Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.18),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(icon, size: 15, color: accent),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: ExcludeSemantics(
                        child: Text(
                          shown,
                          maxLines: 4,
                          overflow: TextOverflow.fade,
                          style: TextStyle(
                            color: AppColors.onScaffold(context),
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            height: 1.25,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
