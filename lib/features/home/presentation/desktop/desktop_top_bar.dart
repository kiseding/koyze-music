import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/koyze_icon.dart';
import '../../../../router/app_router.dart';
import '../../../../router/app_routes.dart';
import '../../../search/presentation/search_provider.dart';
import 'desktop_shell_state.dart';

/// 桌面端顶部标题与全局搜索栏（高度 48dp）。
///
/// 左侧提供前进/后退历史按钮与常驻搜索框（⌘K / Ctrl+K 直达），
/// 右侧提供云同步与设置快捷入口。
class DesktopTopBar extends ConsumerStatefulWidget {
  const DesktopTopBar({
    super.key,
    required this.history,
    required this.onNavigateToLocation,
    required this.currentPath,
    required this.selectedBranch,
  });

  static const double barHeight = 48;

  final DesktopNavHistory history;
  final ValueChanged<String> onNavigateToLocation;
  final String currentPath;
  final int selectedBranch;

  @override
  ConsumerState<DesktopTopBar> createState() => _DesktopTopBarState();
}

class _DesktopTopBarState extends ConsumerState<DesktopTopBar> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _submitSearch(String raw) {
    final query = raw.trim();
    if (query.isEmpty) {
      if (!routerMatchIs(AppRoutes.search)) {
        unawaited(appRouter.push(AppRoutes.searchUri(fromHome: true)));
      }
      return;
    }
    unawaited(ref.read(searchStateProvider.notifier).search(query));
    if (!routerMatchIs(AppRoutes.search)) {
      unawaited(appRouter.push(AppRoutes.searchUri(fromHome: true)));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(desktopSearchFocusRequestProvider, (_, _) {
      if (!mounted) return;
      _focusNode.requestFocus();
      _controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _controller.text.length,
      );
    });

    final isDark = AppColors.isDark(context);
    final isMac = defaultTargetPlatform == TargetPlatform.macOS;
    final shortcutLabel = isMac ? '⌘K' : 'Ctrl+K';
    final bgColor = isDark
        ? const Color(0xFF141416)
        : const Color(0xFFF7F7FA);
    final borderColor = AppColors.hairline(context);
    final settingsActive =
        widget.selectedBranch == 3 &&
        (widget.currentPath == AppRoutes.settings ||
            widget.currentPath == AppRoutes.home && widget.selectedBranch == 3);

    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 560;
        final searchHorizontalReserve = narrow ? 88.0 : 120.0;
        return Container(
          height: DesktopTopBar.barHeight,
          decoration: BoxDecoration(
            color: bgColor,
            border: Border(bottom: BorderSide(color: borderColor, width: 0.7)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Row(
                children: [
                  // 左侧：前进/后退历史导航（Koyze 品牌与折叠开关归属直通顶部的左侧栏）
                  ListenableBuilder(
                    listenable: widget.history,
                    builder: (context, _) {
                      return Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _TopIconButton(
                            icon: CupertinoIcons.chevron_back,
                            tooltip: '后退',
                            enabled: widget.history.canGoBack,
                            onTap: () {
                              final target = widget.history.stepBack();
                              if (target != null) {
                                widget.onNavigateToLocation(target);
                              }
                            },
                          ),
                          const SizedBox(width: 4),
                          _TopIconButton(
                            icon: CupertinoIcons.chevron_forward,
                            tooltip: '前进',
                            enabled: widget.history.canGoForward,
                            onTap: () {
                              final target = widget.history.stepForward();
                              if (target != null) {
                                widget.onNavigateToLocation(target);
                              }
                            },
                          ),
                        ],
                      );
                    },
                  ),
                  const Spacer(),
                  _TopTextIconButton(
                    icon: CupertinoIcons.gear,
                    label: '设置',
                    active: settingsActive,
                    onTap: () => selectRootBranch(3),
                  ),
                ],
              ),
              // 顶部正中：桌面常驻全局搜索框
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: searchHorizontalReserve,
                ),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: SizedBox(
                    height: 30,
                    child: CupertinoTextField(
                      controller: _controller,
                      focusNode: _focusNode,
                      placeholder: '搜索歌曲、歌手、专辑… ($shortcutLabel)',
                      placeholderStyle: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.mutedText(context),
                      ),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.onScaffold(context),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      prefix: Padding(
                        padding: const EdgeInsets.only(left: 10),
                        child: KoyzeIcon(
                          CupertinoIcons.search,
                          size: 14.5,
                          color: AppColors.mutedText(context),
                        ),
                      ),
                      suffix: ValueListenableBuilder<TextEditingValue>(
                        valueListenable: _controller,
                        builder: (context, value, _) {
                          if (value.text.isEmpty) {
                            return const SizedBox.shrink();
                          }
                          return GestureDetector(
                            onTap: () => _controller.clear(),
                            child: Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: KoyzeIcon(
                                CupertinoIcons.clear_circled_solid,
                                size: 14.5,
                                color: AppColors.mutedText(context),
                              ),
                            ),
                          );
                        },
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.scaffold(context),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppColors.hairline(context),
                          width: 0.8,
                        ),
                      ),
                      textInputAction: TextInputAction.search,
                      onSubmitted: _submitSearch,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TopIconButton extends StatefulWidget {
  const _TopIconButton({
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;

  @override
  State<_TopIconButton> createState() => _TopIconButtonState();
}

class _TopIconButtonState extends State<_TopIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final color = widget.enabled
        ? AppColors.onScaffold(context)
        : AppColors.mutedText(context).withValues(alpha: 0.4);
    return MouseRegion(
      cursor: widget.enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: _hover && widget.enabled
                ? AppColors.fill(context)
                : const Color(0x00000000),
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: KoyzeIcon(widget.icon, size: 15, color: color),
        ),
      ),
    );
  }
}

class _TopTextIconButton extends StatefulWidget {
  const _TopTextIconButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_TopTextIconButton> createState() => _TopTextIconButtonState();
}

class _TopTextIconButtonState extends State<_TopTextIconButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final fg = widget.active
        ? accent
        : AppColors.secondaryText(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: widget.active
                ? accent.withValues(alpha: 0.14)
                : (_hover ? AppColors.fill(context) : const Color(0x00000000)),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              KoyzeIcon(widget.icon, size: 14, color: fg),
              const SizedBox(width: 5),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: widget.active ? FontWeight.w600 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
