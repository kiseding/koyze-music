import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../theme/app_colors.dart';
import '../theme/desktop_type.dart';
import 'koyze_glass_slider.dart';
import 'koyze_icon.dart';
import 'loading_widget.dart';
import 'root_shell_layout.dart';
import 'tv_focusable.dart';

/// 桌面端与 TV 端共享的子页面工作台骨架。
///
/// 统一所有二级子页的页头（可选返回按钮、标题、状态徽章、操作栏）、
/// 响应式边距、最大宽度约束与底部浮窗播控条留白，同时兼容可滚动页面与
/// 固定视口（如聊天、分栏主从、日志控制台）页面。
class DesktopSubpageScaffold extends StatelessWidget {
  const DesktopSubpageScaffold({
    super.key,
    required this.title,
    this.subtitle,
    this.badge,
    this.actions = const <Widget>[],
    this.showBack = true,
    this.onBack,
    this.maxWidth = 1240,
    this.topBanner,
    this.slivers,
    this.body,
    this.fixedBody,
    this.scrollController,
  }) : assert(
         slivers != null || body != null || fixedBody != null,
         'Provide one of slivers, body, or fixedBody.',
       );

  final String title;
  final String? subtitle;
  final Widget? badge;
  final List<Widget> actions;
  final bool showBack;
  final VoidCallback? onBack;
  final double maxWidth;
  final Widget? topBanner;
  final List<Widget>? slivers;
  final Widget? body;
  final Widget? fixedBody;
  final ScrollController? scrollController;

  static double horizontalPaddingFor(double width) =>
      width >= 1040 ? 32.0 : (width >= 680 ? 24.0 : 16.0);

  @override
  Widget build(BuildContext context) {
    final bottomInset = RootShellLayout.obscuredBottomOf(context);
    final canPop = showBack && (onBack != null || Navigator.of(context).canPop());

    return Container(
      color: AppColors.scaffold(context),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final hPad = horizontalPaddingFor(constraints.maxWidth);
          final header = Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(hPad, 16, hPad, 14),
                  child: DesktopSubpageHeader(
                    title: title,
                    subtitle: subtitle,
                    badge: badge,
                    actions: actions,
                    showBack: canPop,
                    onBack: onBack,
                  ),
                ),
              ),
            ),
          );

          if (fixedBody != null) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                if (topBanner != null)
                  Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxWidth),
                      child: SizedBox(
                        width: double.infinity,
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 12),
                          child: topBanner,
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxWidth),
                      child: SizedBox(
                        width: double.infinity,
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            hPad,
                            0,
                            hPad,
                            bottomInset + 16,
                          ),
                          child: fixedBody,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }

          return ScrollConfiguration(
            behavior: ScrollConfiguration.of(
              context,
            ).copyWith(scrollbars: false),
            child: CustomScrollView(
              controller: scrollController,
              slivers: [
                SliverToBoxAdapter(child: header),
                if (topBanner != null)
                  SliverToBoxAdapter(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: maxWidth),
                        child: SizedBox(
                          width: double.infinity,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 14),
                            child: topBanner,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (body != null)
                  SliverToBoxAdapter(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: maxWidth),
                        child: SizedBox(
                          width: double.infinity,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              hPad,
                              0,
                              hPad,
                              bottomInset + 28,
                            ),
                            child: body,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (slivers != null) ...[
                  ...slivers!,
                  SliverToBoxAdapter(child: SizedBox(height: bottomInset + 28)),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 桌面 / TV 子页面统一页头。
class DesktopSubpageHeader extends StatelessWidget {
  const DesktopSubpageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.badge,
    this.actions = const <Widget>[],
    this.showBack = true,
    this.onBack,
  });

  final String title;
  final String? subtitle;
  final Widget? badge;
  final List<Widget> actions;
  final bool showBack;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final tv = DesktopShellScope.isTvOf(context);
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 14,
        runSpacing: 10,
        children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showBack) ...[
              TvFocusable(
                semanticLabel: '返回',
                borderRadius: BorderRadius.circular(10),
                onTap: onBack ?? () => Navigator.of(context).maybePop(),
                builder: (context, focused, hovered) {
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    width: tv ? 38 : 32,
                    height: tv ? 38 : 32,
                    decoration: BoxDecoration(
                      color: (hovered || focused)
                          ? AppColors.fill(context)
                          : AppColors.card(context),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.hairline(context),
                        width: 0.6,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: KoyzeIcon(
                      CupertinoIcons.chevron_back,
                      size: tv ? 18 : 16,
                      color: AppColors.onScaffold(context),
                    ),
                  );
                },
              ),
              const SizedBox(width: 12),
            ],
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: DesktopType.pageTitle(
                            context,
                            TextStyle(
                              fontSize: tv ? 24 : 21,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.35,
                              color: AppColors.onScaffold(context),
                            ),
                          ),
                        ),
                      ),
                      if (badge != null) ...[
                        const SizedBox(width: 10),
                        badge!,
                      ],
                    ],
                  ),
                  if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: tv ? 13 : 12,
                        color: AppColors.mutedText(context),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (actions.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: actions,
          ),
      ],
      ),
    );
  }
}

/// 桌面 / TV 状态胶囊。
class DesktopStatusPill extends StatelessWidget {
  const DesktopStatusPill({
    super.key,
    required this.label,
    this.color,
    this.showDot = false,
    this.icon,
  });

  final String label;
  final Color? color;
  final bool showDot;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final isDark = AppColors.isDark(context);
    final tone = color ?? AppColors.mutedText(context);
    final bg = color != null
        ? tone.withValues(alpha: isDark ? 0.18 : 0.12)
        : AppColors.fill(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ] else if (icon != null) ...[
            KoyzeIcon(icon!, size: 12, color: tone),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: tone,
            ),
          ),
        ],
      ),
    );
  }
}

/// 桌面 / TV 统一胶囊操作按钮（支持鼠标悬停、TV 焦点、主色/危险色/加载态）。
class DesktopActionButton extends StatelessWidget {
  const DesktopActionButton({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.primary = false,
    this.tone,
    this.loading = false,
    this.compact = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool primary;
  final Color? tone;
  final bool loading;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final tv = DesktopShellScope.isTvOf(context);
    final disabled = onTap == null;
    final fg = primary
        ? CupertinoColors.white
        : (tone ?? AppColors.onScaffold(context));

    return TvFocusable(
      semanticLabel: label,
      borderRadius: BorderRadius.circular(9),
      onTap: disabled ? null : onTap,
      builder: (context, focused, hovered) {
        final Color bg;
        if (primary) {
          bg = disabled
              ? accent.withValues(alpha: 0.45)
              : (hovered || focused ? accent.withValues(alpha: 0.88) : accent);
        } else if (tone != null) {
          bg = tone!.withValues(
            alpha: (hovered || focused)
                ? (isDark ? 0.24 : 0.16)
                : (isDark ? 0.15 : 0.10),
          );
        } else {
          bg = (hovered || focused)
              ? AppColors.fill(context)
              : AppColors.card(context);
        }

        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: tv ? (compact ? 34 : 38) : (compact ? 30 : 34),
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 13),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(9),
            border: primary
                ? null
                : Border.all(
                    color: tone != null
                        ? tone!.withValues(alpha: 0.28)
                        : AppColors.hairline(context),
                    width: 0.6,
                  ),
          ),
          child: Opacity(
            opacity: disabled && !primary ? 0.48 : 1.0,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (loading) ...[
                  SizedBox(
                    width: 13,
                    height: 13,
                    child: AppLoadingIndicator(
                      strokeWidth: 1.8,
                      color: primary ? CupertinoColors.white : fg,
                    ),
                  ),
                  const SizedBox(width: 6),
                ] else if (icon != null) ...[
                  KoyzeIcon(icon!, size: compact ? 13.5 : 14.5, color: fg),
                  const SizedBox(width: 6),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: tv ? 13 : (compact ? 12 : 12.5),
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 桌面 / TV 工作台圆角卡片容器。
class DesktopWorkbenchCard extends StatelessWidget {
  const DesktopWorkbenchCard({
    super.key,
    required this.child,
    this.title,
    this.subtitle,
    this.icon,
    this.iconTone,
    this.trailing,
    this.padding = const EdgeInsets.all(18),
    this.borderRadius = 14,
  });

  final Widget child;
  final String? title;
  final String? subtitle;
  final IconData? icon;
  final Color? iconTone;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final accent = iconTone ?? AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);

    return Container(
      decoration: BoxDecoration(
        color: AppColors.card(context),
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: AppColors.hairline(context), width: 0.6),
      ),
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (title != null) ...[
              Row(
                children: [
                  if (icon != null) ...[
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: isDark ? 0.18 : 0.11),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      alignment: Alignment.center,
                      child: KoyzeIcon(icon!, size: 15, color: accent),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title!,
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.onScaffold(context),
                          ),
                        ),
                        if (subtitle != null && subtitle!.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle!,
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.mutedText(context),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 10),
                    trailing!,
                  ],
                ],
              ),
              const SizedBox(height: 14),
            ],
            child,
          ],
        ),
      ),
    );
  }
}

/// 响应式双栏工作台：宽屏左右并排，窄屏平滑折叠为上下排布。
class DesktopSplitWorkbench extends StatelessWidget {
  const DesktopSplitWorkbench({
    super.key,
    required this.left,
    required this.right,
    this.breakpoint = 780,
    this.gap = 16,
    this.leftFlex = 5,
    this.rightFlex = 7,
    this.leftWidth,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  final Widget left;
  final Widget right;
  final double breakpoint;
  final double gap;
  final int leftFlex;
  final int rightFlex;
  final double? leftWidth;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= breakpoint) {
          return Row(
            crossAxisAlignment: crossAxisAlignment,
            children: [
              if (leftWidth != null)
                SizedBox(width: leftWidth, child: left)
              else
                Expanded(flex: leftFlex, child: left),
              SizedBox(width: gap),
              Expanded(flex: rightFlex, child: right),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [left, SizedBox(height: gap), right],
        );
      },
    );
  }
}

/// 桌面 / TV 胶囊分段筛选条。
class DesktopFilterPillBar<T> extends StatelessWidget {
  const DesktopFilterPillBar({
    super.key,
    required this.items,
    required this.selected,
    required this.onSelected,
  });

  final List<({T value, String label, int? count, IconData? icon})> items;
  final T selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);
    final tv = DesktopShellScope.isTvOf(context);

    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final item in items)
          TvFocusable(
            semanticLabel: item.label,
            selected: item.value == selected,
            borderRadius: BorderRadius.circular(9),
            onTap: () => onSelected(item.value),
            builder: (context, focused, hovered) {
              final active = item.value == selected;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                height: tv ? 34 : 30,
                padding: const EdgeInsets.symmetric(horizontal: 11),
                decoration: BoxDecoration(
                  color: active
                      ? accent.withValues(alpha: isDark ? 0.22 : 0.13)
                      : (hovered || focused
                            ? AppColors.fill(context)
                            : AppColors.card(context)),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: active
                        ? accent.withValues(alpha: 0.45)
                        : AppColors.hairline(context),
                    width: active ? 0.9 : 0.6,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (item.icon != null) ...[
                      KoyzeIcon(
                        item.icon!,
                        size: 13.5,
                        color: active ? accent : AppColors.secondaryText(context),
                      ),
                      const SizedBox(width: 5),
                    ],
                    Text(
                      item.label,
                      style: TextStyle(
                        fontSize: tv ? 13 : 12.5,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color: active ? accent : AppColors.onScaffold(context),
                      ),
                    ),
                    if (item.count != null) ...[
                      const SizedBox(width: 5),
                      Text(
                        '${item.count}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: active ? accent : AppColors.mutedText(context),
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
      ],
    );
  }
}

/// 桌面 / TV 紧凑搜索框。
class DesktopSearchField extends StatelessWidget {
  const DesktopSearchField({
    super.key,
    required this.controller,
    required this.placeholder,
    required this.onChanged,
    this.width = 240,
  });

  final TextEditingController controller;
  final String placeholder;
  final ValueChanged<String> onChanged;
  final double width;

  @override
  Widget build(BuildContext context) {
    final tv = DesktopShellScope.isTvOf(context);
    return SizedBox(
      width: width,
      height: tv ? 38 : 32,
      child: TvTextEntry(
        builder: (field) => CupertinoTextField(
          focusNode: field,
          controller: controller,
          placeholder: placeholder,
          placeholderStyle: TextStyle(
            fontSize: 12.5,
            color: AppColors.mutedText(context),
          ),
          style: TextStyle(
            fontSize: 12.5,
            color: AppColors.onScaffold(context),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          prefix: Padding(
            padding: const EdgeInsets.only(left: 9),
            child: KoyzeIcon(
              CupertinoIcons.search,
              size: 13.5,
              color: AppColors.mutedText(context),
            ),
          ),
          suffix: controller.text.isEmpty
              ? null
              : TvFocusable(
                  semanticLabel: '清空',
                  onTap: () {
                    controller.clear();
                    onChanged('');
                  },
                  child: Padding(
                    padding: const EdgeInsets.only(right: 7),
                    child: KoyzeIcon(
                      CupertinoIcons.clear_circled_solid,
                      size: 14,
                      color: AppColors.mutedText(context),
                    ),
                  ),
                ),
          decoration: BoxDecoration(
            color: AppColors.card(context),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: AppColors.hairline(context),
              width: 0.6,
            ),
          ),
          onChanged: onChanged,
        ),
      ),
    );
  }
}

/// 桌面 / TV 列表项（带悬停态与遥控器焦点框）。
class DesktopInteractiveRow extends StatelessWidget {
  const DesktopInteractiveRow({
    super.key,
    required this.child,
    this.onTap,
    this.onContextMenu,
    this.selected = false,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    this.borderRadius = 10,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final ValueChanged<Offset>? onContextMenu;
  final bool selected;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final isDark = AppColors.isDark(context);

    return TvFocusable(
      semanticLabel: semanticLabel,
      selected: selected,
      borderRadius: BorderRadius.circular(borderRadius),
      onTap: onTap,
      onContextMenu: onContextMenu,
      builder: (context, focused, hovered) {
        final bg = selected
            ? accent.withValues(alpha: isDark ? 0.18 : 0.10)
            : (hovered || focused
                  ? AppColors.fill(context)
                  : const Color(0x00000000));
        return AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          padding: padding,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(borderRadius),
            border: selected
                ? Border.all(color: accent.withValues(alpha: 0.35), width: 0.7)
                : null,
          ),
          child: child,
        );
      },
    );
  }
}

/// 兼顾桌面鼠标拖动与 TV 遥控器左右方向键调节的滑块包装器。
class DesktopTvSlider extends StatefulWidget {
  const DesktopTvSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.divisions,
    this.step,
    this.thumbRadius = 10,
    this.activeColor,
    this.semanticLabel,
  });

  final double value;
  final double min;
  final double max;
  final int? divisions;
  final double? step;
  final double thumbRadius;
  final Color? activeColor;
  final String? semanticLabel;
  final ValueChanged<double>? onChanged;

  @override
  State<DesktopTvSlider> createState() => _DesktopTvSliderState();
}

class _DesktopTvSliderState extends State<DesktopTvSlider> {
  bool _focused = false;

  double get _step {
    if (widget.step != null && widget.step! > 0) return widget.step!;
    final span = widget.max - widget.min;
    if (widget.divisions != null && widget.divisions! > 0 && span > 0) {
      return span / widget.divisions!;
    }
    return span > 0 ? span / 20.0 : 1.0;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    final onChanged = widget.onChanged;
    if (onChanged == null) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      final next = (widget.value - _step).clamp(widget.min, widget.max);
      onChanged(next);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      final next = (widget.value + _step).clamp(widget.min, widget.max);
      onChanged(next);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final isTv = DesktopShellScope.isTvOf(context);
    final accent = widget.activeColor ?? AppColors.accentOf(context);
    final slider = KoyzeGlassSlider(
      value: widget.value.clamp(widget.min, widget.max),
      min: widget.min,
      max: widget.max,
      divisions: widget.divisions,
      thumbRadius: widget.thumbRadius,
      activeColor: accent,
      onChanged: widget.onChanged,
    );

    if (!isTv) return slider;

    return Focus(
      canRequestFocus: widget.onChanged != null,
      onFocusChange: (hasFocus) {
        if (_focused != hasFocus) setState(() => _focused = hasFocus);
        if (hasFocus) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _focused) revealTvFocus(context);
          });
        }
      },
      onKeyEvent: _onKey,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: _focused
              ? Border.all(color: accent, width: 2.0)
              : Border.all(color: const Color(0x00000000), width: 2.0),
        ),
        child: slider,
      ),
    );
  }
}

