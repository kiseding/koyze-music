import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/player/presentation/player_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import '../widgets/koyze_brand_icon.dart';
import '../widgets/koyze_icon.dart';
import '../widgets/koyze_modal.dart';
import 'windows_caption_bar.dart';

/// Windows 点击主窗口关闭按钮时的默认行为。
enum WindowsCloseBehavior {
  /// 每次关闭都弹出选择窗。
  ask,

  /// 直接隐藏主窗口到系统托盘，保持后台播放。
  tray,

  /// 直接完全退出应用。
  exit,
}

const String kWindowsCloseActionPrefKey = 'windows_close_action';

WindowsCloseBehavior parseWindowsCloseBehavior(String? raw) {
  return switch (raw) {
    'tray' => WindowsCloseBehavior.tray,
    'exit' => WindowsCloseBehavior.exit,
    _ => WindowsCloseBehavior.ask,
  };
}

class WindowsCloseBehaviorNotifier extends StateNotifier<WindowsCloseBehavior> {
  WindowsCloseBehaviorNotifier() : super(WindowsCloseBehavior.ask) {
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    state = parseWindowsCloseBehavior(prefs.getString(kWindowsCloseActionPrefKey));
  }

  Future<void> setBehavior(WindowsCloseBehavior behavior) async {
    state = behavior;
    final prefs = await SharedPreferences.getInstance();
    if (behavior == WindowsCloseBehavior.ask) {
      await prefs.remove(kWindowsCloseActionPrefKey);
    } else {
      await prefs.setString(kWindowsCloseActionPrefKey, behavior.name);
    }
  }
}

final windowsCloseBehaviorProvider =
    StateNotifierProvider<WindowsCloseBehaviorNotifier, WindowsCloseBehavior>(
      (ref) => WindowsCloseBehaviorNotifier(),
    );

enum _WindowsCloseAction { tray, exit }

class WindowsCloseHandler extends ConsumerStatefulWidget {
  const WindowsCloseHandler({
    super.key,
    required this.navigatorKey,
    required this.child,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  ConsumerState<WindowsCloseHandler> createState() =>
      _WindowsCloseHandlerState();
}

class _WindowsCloseHandlerState extends ConsumerState<WindowsCloseHandler> {
  static const _channel = MethodChannel('koyze/window');
  static const _preferenceKey = kWindowsCloseActionPrefKey;
  bool _handlingClose = false;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb && Platform.isWindows) {
      _channel.setMethodCallHandler(_handleNativeCall);
    }
  }

  @override
  void dispose() {
    if (!kIsWeb && Platform.isWindows) {
      _channel.setMethodCallHandler(null);
    }
    super.dispose();
  }

  Future<void> _handleNativeCall(MethodCall call) async {
    if (call.method == 'windowState') {
      applyWindowsWindowState(call.arguments);
      return;
    }
    if (call.method != 'closeRequested' || _handlingClose) return;
    _handlingClose = true;
    try {
      final preferences = await SharedPreferences.getInstance();
      final saved = preferences.getString(_preferenceKey);
      final savedAction = _WindowsCloseAction.values
          .where((action) => action.name == saved)
          .firstOrNull;
      if (savedAction != null) {
        await _performWithFallback(savedAction, preferences, remembered: true);
        return;
      }

      final dialogContext = widget.navigatorKey.currentContext;
      if (!mounted || dialogContext == null || !dialogContext.mounted) return;

      final isPlaying =
          ref.read(playbackStateProvider).valueOrNull?.playing ?? false;
      final currentSongName = ref.read(currentMusicProvider)?.name;

      final selection = await showKoyzeDialog<_CloseSelection>(
        context: dialogContext,
        barrierDismissible: true,
        builder: (context) => WindowsCloseDialog(
          isPlaying: isPlaying,
          currentSongName: currentSongName,
        ),
      );
      if (selection == null) return;
      if (selection.remember) {
        final behavior = selection.action == _WindowsCloseAction.tray
            ? WindowsCloseBehavior.tray
            : WindowsCloseBehavior.exit;
        await ref
            .read(windowsCloseBehaviorProvider.notifier)
            .setBehavior(behavior);
      }
      await _performWithFallback(
        selection.action,
        preferences,
        remembered: selection.remember,
      );
    } finally {
      _handlingClose = false;
    }
  }

  Future<void> _perform(_WindowsCloseAction action) {
    return _channel.invokeMethod<void>(
      action == _WindowsCloseAction.tray ? 'hideToTray' : 'exitApplication',
    );
  }

  Future<void> _performWithFallback(
    _WindowsCloseAction action,
    SharedPreferences preferences, {
    required bool remembered,
  }) async {
    try {
      await _perform(action);
    } on PlatformException {
      if (remembered) {
        await preferences.remove(_preferenceKey);
        if (mounted) {
          await ref
              .read(windowsCloseBehaviorProvider.notifier)
              .setBehavior(WindowsCloseBehavior.ask);
        }
      }
      final dialogContext = widget.navigatorKey.currentContext;
      if (!mounted || dialogContext == null || !dialogContext.mounted) return;
      final shouldExit = await showKoyzeDialog<bool>(
        context: dialogContext,
        barrierDismissible: true,
        builder: (context) => KoyzeDialog(
          icon: const KoyzeIcon(
            CupertinoIcons.exclamationmark_triangle_fill,
            color: AppColors.warning,
            size: 26,
          ),
          title: const Text('无法最小化到系统托盘'),
          content: const Text(
            '系统托盘当前不可用，已重置默认关闭选项。你可以保持 Koyze 打开，或直接退出应用。',
          ),
          actions: [
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              onPressed: () => Navigator.pop(context, false),
              child: const Text('保持打开'),
            ),
            CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('直接退出'),
            ),
          ],
        ),
      );
      if (shouldExit == true) {
        await _perform(_WindowsCloseAction.exit);
      }
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _CloseSelection {
  const _CloseSelection(this.action, this.remember);

  final _WindowsCloseAction action;
  final bool remember;
}

/// Windows 关闭主窗口时的确认弹窗：
/// - 卡片式单选（最小化到系统托盘 / 完全退出），支持悬停、键盘 ↑↓ 切换、双击或回车确认、Esc/遮罩取消
/// - 根据播放状态展示上下文提示
/// - 记住选择与设置页「关闭主窗口时」实时同步，避免选完无法反悔
class WindowsCloseDialog extends StatefulWidget {
  const WindowsCloseDialog({
    super.key,
    this.isPlaying = false,
    this.currentSongName,
  });

  final bool isPlaying;
  final String? currentSongName;

  @override
  State<WindowsCloseDialog> createState() => _WindowsCloseDialogState();
}

class _WindowsCloseDialogState extends State<WindowsCloseDialog> {
  _WindowsCloseAction _selected = _WindowsCloseAction.tray;
  bool _remember = false;

  void _confirm() {
    Navigator.of(context).pop(_CloseSelection(_selected, _remember));
  }

  void _cancel() {
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final accent = AppColors.accentOf(context);
    final on = AppColors.onScaffold(context);
    final muted = AppColors.mutedText(context);
    final songName = widget.currentSongName?.trim() ?? '';
    final subtitle = widget.isPlaying && songName.isNotEmpty
        ? '正在播放「$songName」，最小化到托盘可继续收听'
        : (widget.isPlaying
              ? '音乐正在播放，最小化到托盘可保持后台不中断'
              : '选择点击关闭按钮时的执行方式');

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _cancel,
        const SingleActivator(LogicalKeyboardKey.enter): _confirm,
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            setState(() => _selected = _WindowsCloseAction.tray),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            setState(() => _selected = _WindowsCloseAction.exit),
      },
      child: Focus(
        autofocus: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 404),
              child: SizedBox(
                width: double.infinity,
                child: Semantics(
                  scopesRoute: true,
                  explicitChildNodes: true,
                  namesRoute: true,
                  child: GlassSurface(
                    style: AppGlassStyle.sheet,
                    borderRadius: BorderRadius.circular(18),
                    emphasized: true,
                    border: Border.all(
                      color: AppGlass.hairline(context, emphasized: true).color,
                      width: 0.75,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x42000000),
                        blurRadius: 30,
                        offset: Offset(0, 14),
                      ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 顶部：品牌图标 + 标题与状态副标题 + 右上角关闭键
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: accent.withValues(
                                    alpha: isDark ? 0.16 : 0.11,
                                  ),
                                  borderRadius: BorderRadius.circular(11),
                                  border: Border.all(
                                    color: accent.withValues(
                                      alpha: isDark ? 0.28 : 0.20,
                                    ),
                                    width: 0.7,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: const KoyzeBrandIcon(size: 24),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '关闭 Koyze',
                                      style: TextStyle(
                                        fontSize: 16.5,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.2,
                                        height: 1.22,
                                        color: on,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      subtitle,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        height: 1.38,
                                        color: muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              _DialogCloseButton(onTap: _cancel),
                            ],
                          ),
                          const SizedBox(height: 16),

                          // 两个大选项卡片
                          _CloseOptionCard(
                            icon: CupertinoIcons.tray_full_fill,
                            title: '最小化到系统托盘',
                            subtitle: '隐藏主窗口并在后台继续播放，双击托盘图标恢复',
                            badge: '推荐',
                            selected: _selected == _WindowsCloseAction.tray,
                            destructive: false,
                            onTap: () => setState(
                              () => _selected = _WindowsCloseAction.tray,
                            ),
                            onDoubleTap: () {
                              setState(
                                () => _selected = _WindowsCloseAction.tray,
                              );
                              _confirm();
                            },
                          ),
                          const SizedBox(height: 8),
                          _CloseOptionCard(
                            icon: CupertinoIcons.power,
                            title: '完全退出 Koyze',
                            subtitle: '停止播放并关闭所有窗口与后台服务',
                            selected: _selected == _WindowsCloseAction.exit,
                            destructive: true,
                            onTap: () => setState(
                              () => _selected = _WindowsCloseAction.exit,
                            ),
                            onDoubleTap: () {
                              setState(
                                () => _selected = _WindowsCloseAction.exit,
                              );
                              _confirm();
                            },
                          ),

                          const SizedBox(height: 14),

                          // 记住选择行
                          MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () =>
                                  setState(() => _remember = !_remember),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                  horizontal: 2,
                                ),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CupertinoCheckbox(
                                        value: _remember,
                                        activeColor: accent,
                                        onChanged: (value) => setState(
                                          () => _remember = value ?? false,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text.rich(
                                        TextSpan(
                                          text: '下次不再询问',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w500,
                                            color: on.withValues(alpha: 0.9),
                                          ),
                                          children: [
                                            TextSpan(
                                              text: '（可随时在设置中更改）',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w400,
                                                color: muted,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          const SizedBox(height: 16),

                          // 底部双主次操作栏
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              _DialogActionButton(
                                label: '取消',
                                primary: false,
                                destructive: false,
                                onTap: _cancel,
                              ),
                              const SizedBox(width: 10),
                              _DialogActionButton(
                                label: _selected == _WindowsCloseAction.tray
                                    ? '最小化到托盘'
                                    : '退出应用',
                                primary: true,
                                destructive:
                                    _selected == _WindowsCloseAction.exit,
                                onTap: _confirm,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CloseOptionCard extends StatefulWidget {
  const _CloseOptionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.destructive,
    required this.onTap,
    required this.onDoubleTap,
    this.badge,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? badge;
  final bool selected;
  final bool destructive;
  final VoidCallback onTap;
  final VoidCallback onDoubleTap;

  @override
  State<_CloseOptionCard> createState() => _CloseOptionCardState();
}

class _CloseOptionCardState extends State<_CloseOptionCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final accent = AppColors.accentOf(context);
    final tone = widget.destructive ? AppColors.error : accent;
    final on = AppColors.onScaffold(context);
    final muted = AppColors.mutedText(context);

    final bg = widget.selected
        ? tone.withValues(alpha: isDark ? 0.14 : 0.09)
        : (_hover
              ? on.withValues(alpha: isDark ? 0.065 : 0.045)
              : on.withValues(alpha: isDark ? 0.032 : 0.024));
    final borderColor = widget.selected
        ? tone.withValues(alpha: isDark ? 0.62 : 0.52)
        : AppColors.hairline(context).withValues(alpha: _hover ? 0.9 : 0.6);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: borderColor,
              width: widget.selected ? 1.15 : 0.75,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: widget.selected
                      ? tone.withValues(alpha: isDark ? 0.22 : 0.14)
                      : on.withValues(alpha: isDark ? 0.07 : 0.055),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: KoyzeIcon(
                  widget.icon,
                  size: 17.5,
                  color: widget.selected
                      ? tone
                      : on.withValues(alpha: 0.78),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: on,
                            ),
                          ),
                        ),
                        if (widget.badge != null) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: accent.withValues(
                                alpha: isDark ? 0.22 : 0.13,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              widget.badge!,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: AppColors.accentTextOf(context),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2.5),
                    Text(
                      widget.subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.32,
                        color: muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              // 单选圆点指示器
              AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: widget.selected
                        ? tone
                        : muted.withValues(alpha: 0.45),
                    width: widget.selected ? 5.5 : 1.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DialogCloseButton extends StatefulWidget {
  const _DialogCloseButton({required this.onTap});

  final VoidCallback onTap;

  @override
  State<_DialogCloseButton> createState() => _DialogCloseButtonState();
}

class _DialogCloseButtonState extends State<_DialogCloseButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final on = AppColors.onScaffold(context);
    final isDark = AppColors.isDark(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: _hover
                ? on.withValues(alpha: isDark ? 0.12 : 0.08)
                : const Color(0x00000000),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: KoyzeIcon(
            CupertinoIcons.xmark,
            size: 13.5,
            color: AppColors.mutedText(context),
          ),
        ),
      ),
    );
  }
}

class _DialogActionButton extends StatefulWidget {
  const _DialogActionButton({
    required this.label,
    required this.primary,
    required this.destructive,
    required this.onTap,
  });

  final String label;
  final bool primary;
  final bool destructive;
  final VoidCallback onTap;

  @override
  State<_DialogActionButton> createState() => _DialogActionButtonState();
}

class _DialogActionButtonState extends State<_DialogActionButton> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final on = AppColors.onScaffold(context);
    final accent = AppColors.accentOf(context);

    final Color bg;
    final Color fg;
    final Border? border;
    if (widget.primary) {
      final base = widget.destructive ? AppColors.error : accent;
      bg = base.withValues(
        alpha: _pressed ? 0.82 : (_hover ? 0.92 : 1.0),
      );
      fg = CupertinoColors.white;
      border = null;
    } else {
      bg = on.withValues(
        alpha: _pressed
            ? (isDark ? 0.14 : 0.10)
            : (_hover
                  ? (isDark ? 0.10 : 0.07)
                  : (isDark ? 0.065 : 0.045)),
      );
      fg = on.withValues(alpha: 0.9);
      border = Border.all(
        color: AppColors.hairline(context).withValues(alpha: 0.7),
        width: 0.7,
      );
    }

    return MouseRegion(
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
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? 0.96 : 1.0,
          duration: const Duration(milliseconds: 100),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 130),
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(10),
              border: border,
            ),
            alignment: Alignment.center,
            child: Text(
              widget.label,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: widget.primary ? FontWeight.w600 : FontWeight.w500,
                color: fg,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
