import 'dart:async';
import 'dart:math';

import 'package:flutter/cupertino.dart';
import '../motion/motion_tokens.dart';
import '../player_route_progress.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import 'artwork_image.dart';
import 'cupertino_kit.dart';
import 'root_shell_layout.dart';
import 'sheet_scroll_behavior.dart';
import 'tv_focusable.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';

/// 统一的底部弹窗：从底部进入 + 轻微淡入/上浮 + scrim 平滑出现。
/// 所有 showModalBottomSheet 调用点统一替换，保证 Modal Motion 一致。
///
/// 默认铺磨砂玻璃。调用方若自己包了 [GlassSurface]（或需要完全透明），
/// 传 [backgroundColor] = [const Color(0x00000000)] 并设 [frosted] = false。
///
/// 高度上限避开状态栏 / 灵动岛：顶边至少留出 [padding.top] + [_topGap]。
/// [separateGlassBackdrop] 将面板玻璃画在内容后面的独立层，供内容里的玻璃预览
/// 从父渲染通道采样，避免拿到面板局部纹理后与屏幕坐标错位。
Future<T?> showKoyzeSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  bool isScrollControlled = false,
  bool enableDrag = true,
  bool frosted = true,
  bool useRootNavigator = true,
  bool separateGlassBackdrop = false,
}) {
  final useGlass = frosted && backgroundColor != const Color(0x00000000);
  // 必须用调用方 context：sheet 内部会 removeTop，padding.top 会变成 0。
  final maxHeight = koyzeSheetMaxHeight(context);
  // 调用方没自己控制高度时，横屏仍会被 Material 限制在屏幕的 9/16，
  // 选项列表会直接底部溢出。这时改成内容多高就多高，放不下再滚动。
  final compactMenu = !isScrollControlled;
  final isDark = AppColors.isDark(context);
  final isDesktop = DesktopShellScope.isDesktopOf(context);
  final isTv = DesktopShellScope.isTvOf(context);
  // The desktop route applies its viewport margin outside these limits.
  final side = MediaQuery.sizeOf(context).width >= 700 ? 0.0 : _sideGap;
  final width = compactMenu ? (isTv ? 460.0 : 400.0) : (isTv ? 560.0 : 480.0);
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final localizations = CupertinoLocalizations.of(context);
  final reduce = (MediaQuery.maybeOf(context)?.disableAnimations ?? false);
  return navigator.push<T>(
    _KoyzeSheetRoute<T>(
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: navigator.context,
      ),
      barrierLabel: localizations.modalBarrierDismissLabel,
      modalBarrierColor: koyzeModalScrimColor(isDark: isDark),
      constraints: BoxConstraints(
        maxWidth: isDesktop ? width : 640,
        maxHeight: isDesktop ? (compactMenu ? 560 : 680) : maxHeight,
      ),
      centeredDesktop: isDesktop,
      transitionDuration: reduce
          ? Duration.zero
          : (isDesktop
                ? const Duration(milliseconds: 180)
                : MotionDuration.sheet),
      reverseTransitionDuration: reduce
          ? Duration.zero
          : (isDesktop
                ? const Duration(milliseconds: 140)
                : MotionDuration.sheetReverse),
      builder: (context) {
        final built = isDesktop ? Builder(builder: builder) : builder(context);
        final content = compactMenu ? _CompactSheet(child: built) : built;
        final themed = ScrollConfiguration(
          behavior: const SheetScrollBehavior(),
          child: content,
        );
        Widget panel = themed;
        if (useGlass) {
          final radius = BorderRadius.circular(
            isDesktop ? AppSpace.cardRadius : koyzeSheetRadius,
          );
          final foreground = ClipRRect(borderRadius: radius, child: themed);
          final surface = GlassSurface(
            style: AppGlassStyle.sheet,
            readingTint: isDesktop && !separateGlassBackdrop,
            borderRadius: radius,
            color: backgroundColor,
            emphasized: true,
            boxShadow: isDesktop
                ? AppGlass.desktopModalShadow
                : const <BoxShadow>[],
            child: separateGlassBackdrop ? const SizedBox.expand() : foreground,
          );
          panel = separateGlassBackdrop
              ? Stack(
                  children: [
                    Positioned.fill(child: surface),
                    foreground,
                  ],
                )
              : surface;
        }
        final wrapped = SizedBox(
          width: double.infinity,
          child: KoyzeDragToDismiss(
            enabled: !isDesktop && enableDrag,
            bottomGap: _bottomGap,
            child: panel,
          ),
        );
        if (!isDesktop) {
          return Padding(
            padding: EdgeInsets.fromLTRB(side, 0, side, _bottomGap),
            child: wrapped,
          );
        }
        return DesktopShellScope(
          isDesktopShell: true,
          isTv: isTv,
          child: wrapped,
        );
      },
    ),
  );
}

/// 底部弹层专用 Cupertino PopupRoute：下滑手势把面板完整拖出屏幕后再 pop 时，把反向时长清零。
class _KoyzeSheetRoute<T> extends PopupRoute<T> {
  _KoyzeSheetRoute({
    required this.builder,
    required this.capturedThemes,
    required this.barrierLabel,
    required this.modalBarrierColor,
    required this.constraints,
    required this.transitionDuration,
    required this.reverseTransitionDuration,
    this.centeredDesktop = false,
  });

  final WidgetBuilder builder;
  final CapturedThemes capturedThemes;
  @override
  final String barrierLabel;
  final Color modalBarrierColor;
  final BoxConstraints constraints;
  @override
  final Duration transitionDuration;
  @override
  final Duration reverseTransitionDuration;
  final bool centeredDesktop;

  bool dismissLocked = false;
  CurvedAnimation? _curved;
  Animation<double>? _curvedParent;

  CurvedAnimation _curveFor(Animation<double> animation) {
    if (_curved != null && identical(_curvedParent, animation)) {
      return _curved!;
    }
    _curved?.dispose();
    _curvedParent = animation;
    return _curved = CurvedAnimation(
      parent: animation,
      curve: centeredDesktop ? Curves.easeOutCubic : MotionCurve.sheetIn,
      reverseCurve: centeredDesktop ? Curves.easeInCubic : MotionCurve.easeOut,
    );
  }

  @override
  bool get barrierDismissible => true;

  @override
  Color get barrierColor => modalBarrierColor;

  void _syncSideRailScrim() {
    RootModalScrimController.instance.update(this, animation?.value ?? 0.0);
  }

  @override
  void install() {
    super.install();
    animation?.addListener(_syncSideRailScrim);
    _syncSideRailScrim();
  }

  @override
  bool didPop(T? result) {
    if (dismissLocked) {
      controller?.reverseDuration = Duration.zero;
    }
    return super.didPop(result);
  }

  @override
  void dispose() {
    _curved?.dispose();
    _curved = null;
    _curvedParent = null;
    animation?.removeListener(_syncSideRailScrim);
    RootModalScrimController.instance.remove(this);
    super.dispose();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    Widget page = Align(
      alignment: centeredDesktop ? Alignment.center : Alignment.bottomCenter,
      child: ConstrainedBox(constraints: constraints, child: builder(context)),
    );
    if (centeredDesktop) {
      final media = MediaQuery.of(context);
      final visible = media.viewInsets.deflateSize(media.size);
      // Consume the keyboard inset once, above the centered panel. Form
      // builders that also handle a mobile keyboard now receive zero insets.
      page = Padding(
        padding: media.viewInsets.add(
          EdgeInsets.symmetric(
            horizontal: visible.width < 540 ? 12 : 24,
            vertical: visible.height < 480 ? 10 : 24,
          ),
        ),
        child: MediaQuery.removeViewInsets(
          context: context,
          removeBottom: true,
          removeTop: true,
          removeLeft: true,
          removeRight: true,
          child: SafeArea(child: page),
        ),
      );
    }
    return capturedThemes.wrap(
      centeredDesktop ? page : SafeArea(bottom: false, child: page),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = _curveFor(animation);
    if (centeredDesktop) {
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.95, end: 1.0).animate(curved),
          child: child,
        ),
      );
    }
    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0, 1),
        end: Offset.zero,
      ).animate(curved),
      child: child,
    );
  }
}

/// 弹层圆角。与对话框（26）保持一致，切换弹窗类型时圆角不跳。
/// 调用方自己画面板（`frosted: false` + 自绘 [GlassSurface]）时也要用这个
/// 值，否则弹层家族里会混出两套圆角。
const double koyzeSheetRadius = 26;

/// 弹层里的动作行（播放 / 加入歌单 / 收藏 / 下载…）。
///
/// 不再直接用 ListTile：它的 56dp 行高和裸图标在玻璃面板上显得很"系统"。
/// 这里统一成 36dp 的圆角色块图标 + 15 号标签，行高收到 48，整组行读起来
/// 和设置里的选项面板是同一套语言。
class KoyzeSheetAction extends StatelessWidget {
  const KoyzeSheetAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.subtitle,
    this.tone,
    this.danger = false,
    this.selected = false,
    this.trailing,
  });

  final IconData icon;
  final String label;

  /// 只有尾部按钮可操作的展示行传 null，避免整行误触。
  final VoidCallback? onTap;
  final String? subtitle;

  /// 图标色块的主色，默认取强调色。
  final Color? tone;
  final bool danger;

  /// 当前生效的选项：标签转强调色，字重加一档。
  final bool selected;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final isDesktop = DesktopShellScope.isDesktopOf(context);
    final dense = isDesktop && !DesktopShellScope.isTvOf(context);
    final accent = danger
        ? AppColors.error
        : (tone ?? AppColors.accentOf(context));
    final primary = AppColors.onScaffold(context);
    final muted = isDesktop
        ? AppColors.secondaryText(context)
        : AppColors.mutedText(context);
    final radius = BorderRadius.circular(dense ? 10 : 14);
    final iconBoxSize = dense ? 30.0 : 36.0;
    final iconSize = dense ? 16.0 : 18.0;

    final row = Padding(
      padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
      child: Row(
        children: [
          Container(
            width: iconBoxSize,
            height: iconBoxSize,
            decoration: BoxDecoration(
              color: accent.withValues(
                alpha: AppColors.isDark(context) ? 0.18 : 0.12,
              ),
              borderRadius: BorderRadius.circular(dense ? 9 : 11),
            ),
            child: KoyzeIcon(icon, size: iconSize, color: accent),
          ),
          SizedBox(width: dense ? 10 : 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected && isDesktop && !danger && tone == null
                        ? AppColors.accentTextOf(context)
                        : danger || selected
                        ? accent
                        : primary,
                    fontSize: dense ? 14 : 15,
                    height: 1.25,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    letterSpacing: -0.1,
                  ),
                ),
                if (subtitle != null) ...[
                  SizedBox(height: dense ? 3 : 2),
                  Text(
                    subtitle!,
                    maxLines: isDesktop ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: muted,
                      fontSize: isDesktop && !dense ? 13 : 12,
                      height: 1.25,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            if (isDesktop) const SizedBox(width: 10),
            trailing!,
          ] else if (isDesktop && selected)
            KoyzeIcon(CupertinoIcons.checkmark, size: 17, color: accent),
        ],
      ),
    );

    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 10 : 8,
        vertical: isDesktop ? 2 : 1,
      ),
      child: isDesktop
          ? _DesktopSheetActionHover(
              radius: radius,
              onTap: onTap,
              selected: selected,
              accent: accent,
              child: row,
            )
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: ClipRRect(borderRadius: radius, child: row),
            ),
    );
  }
}

class _DesktopSheetActionHover extends StatelessWidget {
  const _DesktopSheetActionHover({
    required this.radius,
    required this.selected,
    required this.accent,
    required this.onTap,
    required this.child,
  });

  final BorderRadius radius;
  final bool selected;
  final Color accent;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return TvFocusable(
      canRequestFocus: enabled,
      selected: selected,
      onTap: onTap,
      borderRadius: radius,
      builder: (context, focused, hovered) {
        return DecoratedBox(
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: focused || hovered ? .18 : .10)
                : (focused || hovered) && enabled
                ? AppColors.fill(context)
                : const Color(0x00000000),
            borderRadius: radius,
          ),
          child: child,
        );
      },
    );
  }
}

/// 弹层大标题行：一级标题 + 可选副标题 + 圆形关闭键。
///
/// 带封面的歌曲菜单用 [KoyzeSheetHeader]；选项面板（音质、搜索源、语言、
/// 睡眠定时）用这一套：标题走 headline 尺寸，副标题补一句当前状态，
/// 关掉面板的按钮是 36 的圆钮而不是一颗裸叉。
class KoyzeSheetTitle extends StatelessWidget {
  const KoyzeSheetTitle({
    super.key,
    required this.title,
    this.subtitle,
    this.subtitleWidget,
    this.titleAction,
    this.action,
    this.onClose,
    this.closeTooltip,
  });

  final String title;
  final String? subtitle;

  /// 需要自己刷新的副标题（例如倒计时），优先于 [subtitle]。
  final Widget? subtitleWidget;

  /// 紧贴标题右侧的小控件。
  ///
  /// 和 [action] 的区别是位置：这一颗跟标题走，标题短的时候也不会被推到
  /// 面板最右边；[action] 永远贴右，和关闭键排在一起。
  final Widget? titleAction;

  /// 标题右侧、关闭键左侧的附加动作（例如"新建歌单"）。
  final Widget? action;
  final VoidCallback? onClose;

  /// 关闭键的提示文案（无障碍朗读用）。
  final String? closeTooltip;

  @override
  Widget build(BuildContext context) {
    final isDesktop = DesktopShellScope.isDesktopOf(context);
    final muted = isDesktop
        ? AppColors.secondaryText(context)
        : AppColors.mutedText(context);
    return Padding(
      padding: isDesktop
          ? const EdgeInsets.fromLTRB(20, 16, 14, 12)
          : const EdgeInsets.fromLTRB(22, 12, 12, 8),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.onScaffold(context),
                          fontSize: isDesktop
                              ? (DesktopShellScope.isTvOf(context) ? 20 : 18)
                              : 21,
                          height: 1.15,
                          fontWeight: FontWeight.w700,
                          letterSpacing: isDesktop ? -0.25 : -0.5,
                        ),
                      ),
                    ),
                    if (titleAction != null) ...[
                      const SizedBox(width: 10),
                      titleAction!,
                    ],
                  ],
                ),
                if (subtitleWidget != null) ...[
                  const SizedBox(height: 2),
                  subtitleWidget!,
                ] else if (subtitle != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: isDesktop ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: muted,
                      fontSize: isDesktop && DesktopShellScope.isTvOf(context)
                          ? 14
                          : 12.5,
                      height: 1.25,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (action != null) ...[const SizedBox(width: 8), action!],
          if (onClose != null) ...[
            const SizedBox(width: 10),
            KoyzeSheetClose(onTap: onClose!, tooltip: closeTooltip),
          ],
        ],
      ),
    );
  }
}

/// 弹层右上角的圆形关闭键，与标题行、选项面板共用。
///
/// 桌面端只在悬停或聚焦时使用红色，避免与删除等危险操作抢色。
class KoyzeSheetClose extends StatelessWidget {
  const KoyzeSheetClose({super.key, required this.onTap, this.tooltip});

  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final isDesktop = DesktopShellScope.isDesktopOf(context);
    final error = AppColors.error;
    final extent = !isDesktop || DesktopShellScope.isTvOf(context)
        ? 36.0
        : 30.0;
    final button = TvFocusable(
      onTap: onTap,
      isCircle: true,
      semanticLabel: tooltip ?? '关闭',
      builder: (context, focused, hovered) {
        final highlight = !isDesktop || focused || hovered;
        return Container(
          width: extent,
          height: extent,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: highlight
                ? error.withValues(alpha: 0.12)
                : AppColors.fill(context),
            shape: BoxShape.circle,
            border: highlight
                ? Border.all(color: error.withValues(alpha: 0.24), width: 0.8)
                : null,
          ),
          child: KoyzeIcon(
            CupertinoIcons.xmark,
            size: isDesktop ? 14 : 19,
            color: highlight ? error : AppColors.secondaryText(context),
          ),
        );
      },
    );
    if (tooltip == null) return button;
    return CupertinoTooltip(message: tooltip!, child: button);
  }
}

/// Sheet 顶部的透明拖拽命中区。
///
/// 保留这个组件名是为了让已有弹层的触摸区域和布局不跳变，但不再绘制
/// 粗横线：面板的层级由透明玻璃和细边缘表达，符合 iOS 的轻量材质。
class KoyzeSheetGrabber extends StatelessWidget {
  const KoyzeSheetGrabber({super.key, this.margin});

  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final isDesktop = DesktopShellScope.isDesktopOf(context);
    return SizedBox(
      height: isDesktop ? 4 : 12,
      child: Padding(
        padding: margin ?? EdgeInsets.zero,
        child: const SizedBox.expand(),
      ),
    );
  }
}

/// 弹层标题行：封面（或图标）+ 主副标题 + 关闭键。
class KoyzeSheetHeader extends StatelessWidget {
  const KoyzeSheetHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.artwork,
    this.icon,
    this.onClose,
  });

  final String title;
  final String? subtitle;
  final String? artwork;
  final IconData? icon;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final isDesktop = DesktopShellScope.isDesktopOf(context);
    final primary = AppColors.onScaffold(context);
    final muted = isDesktop
        ? AppColors.secondaryText(context)
        : AppColors.mutedText(context);
    final hasCover = artwork != null && artwork!.isNotEmpty;
    final coverSize = isDesktop ? 44.0 : 40.0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: isDesktop
              ? const EdgeInsets.fromLTRB(20, 16, 14, 12)
              : const EdgeInsets.fromLTRB(18, 14, 10, 8),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(isDesktop ? 8 : 10),
                child: SizedBox.square(
                  dimension: coverSize,
                  child: hasCover
                      ? ArtworkImage(
                          artwork!,
                          width: coverSize,
                          height: coverSize,
                          cacheWidth: 120,
                          fit: BoxFit.cover,
                          deferDuringEntrance: false,
                          errorBuilder: (_, _, _) => icon == null
                              ? ArtworkPlaceholder(extent: coverSize)
                              : ColoredBox(
                                  color: AppColors.accentOf(
                                    context,
                                  ).withValues(alpha: 0.16),
                                  child: Center(
                                    child: KoyzeIcon(
                                      icon!,
                                      size: isDesktop ? 16 : 19,
                                      color: primary,
                                    ),
                                  ),
                                ),
                        )
                      : icon == null
                      ? ArtworkPlaceholder(extent: coverSize)
                      : ColoredBox(
                          color: AppColors.accentOf(
                            context,
                          ).withValues(alpha: 0.16),
                          child: Center(
                            child: KoyzeIcon(
                              icon!,
                              size: isDesktop ? 16 : 19,
                              color: primary,
                            ),
                          ),
                        ),
                ),
              ),
              SizedBox(width: isDesktop ? 10 : 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: primary,
                        fontSize: isDesktop ? 16 : 15,
                        height: 1.25,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: muted,
                          fontSize: isDesktop ? 12.5 : 12,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (onClose != null) ...[
                if (isDesktop) const SizedBox(width: 12),
                KoyzeSheetClose(onTap: onClose!),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 弹层里分组之间的细分隔。
const SizedBox koyzeSheetActionGap = SizedBox(height: 6);

/// 左右留白：手机上面板不贴边，宽屏由 640 的宽度上限居中留出。
const double _sideGap = 12;

/// 底部留白：让四角都能看见圆角，而不是被屏幕下沿切平。
const double _bottomGap = 10;

/// 弹窗可用高度：屏幕高度减去状态栏（含灵动岛）再留一点空隙。
/// [context] 必须是弹窗弹出之前的页面；sheet 内部 padding.top 会被清掉。
double koyzeSheetMaxHeight(BuildContext context) {
  final media = MediaQuery.of(context);
  final topInset = max(media.padding.top, media.viewPadding.top);
  return max(media.size.height - topInset - _topGap, 200);
}

const double _topGap = 16;

/// 短菜单按内容收缩；超过可用高度时在弹窗内部滚动，而不是底部溢出。
class _CompactSheet extends StatelessWidget {
  const _CompactSheet({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(child: child);
  }
}

/// 让弹层「按住任意位置下滑关闭」。
///
/// 系统弹层自带的拖拽只在没被滚动组件盖住的地方生效：面板里放了列表、
/// 或者 [_CompactSheet] 那层 SingleChildScrollView 之后，手指落在内容上
/// 只会滚动内容，面板纹丝不动，看起来就是「只有顶部把手能拖」。
///
/// 这里接管两种来源，合起来就是任意位置：
///   - 手指落在非滚动区域：GestureDetector 直接跟手；
///   - 手指落在滚动区域：滚到顶部后继续下拉（overscroll）才带着面板一起
///     走，和 iOS 的弹层手感一致，正常列表滚动不受影响。
///
/// 松手时超过面板高度三成、或带着明显速度，就继续滑出并关闭；否则回弹。
class KoyzeDragToDismiss extends StatefulWidget {
  const KoyzeDragToDismiss({
    super.key,
    required this.child,
    this.enabled = true,
    this.bottomGap = 0,
  });

  final Widget child;
  final bool enabled;

  /// 面板与屏幕下沿之间的缝隙，滑出时要多走这一段才算真的离开屏幕。
  final double bottomGap;

  @override
  State<KoyzeDragToDismiss> createState() => _KoyzeDragToDismissState();
}

class _KoyzeDragToDismissState extends State<KoyzeDragToDismiss>
    with SingleTickerProviderStateMixin {
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );

  /// 手指松开后的位移；[_settle] 在跑时以插值结果为准。
  double _dy = 0;
  double _from = 0;
  double _to = 0;
  double _panelHeight = 0;
  bool _fromScroll = false;
  bool _dismissing = false;

  double get _display {
    if (!_settle.isAnimating) return _dy;
    // 和搜索面板同一套收尾：不带弹性的缓出，起步就带着手指的速度。
    // 之前的 [MotionCurve.iosSpring] 起点速度为 0，松手后要先顿一下才动。
    final t = MotionCurve.easeOutQuart.transform(_settle.value.clamp(0.0, 1.0));
    return _from + (_to - _from) * t;
  }

  /// 面板完全滑出屏幕所需的位移。高度没量到时按整屏算，宁可多滑一点，
  /// 也不要只挪一小段就交给路由，那样看起来像回到原位又突然消失。
  double get _travel =>
      (_panelHeight > 0 ? _panelHeight : MediaQuery.sizeOf(context).height) +
      widget.bottomGap;

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  void _beginDrag() {
    if (!widget.enabled || _dismissing) return;
    if (_settle.isAnimating) {
      _dy = _display;
      _settle.stop();
    }
    _measurePanel();
  }

  /// 量面板高度，用于换算「拖了百分之多少」和滑出屏幕所需的位移。
  ///
  /// 不能只在手势起点量：手指落在列表上时竖滑会被内部 Scrollable 抢走，
  /// `onVerticalDragStart` 根本不会触发，[_panelHeight] 会一直是 0。
  /// 那样 [_travel] 只剩底缝那 10pt，松手时面板先往上挪一小段、再被路由
  /// 抽走，看着就是「回弹一下才离开」。所以每次用到之前都补量一次。
  void _measurePanel() {
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize && box.size.height > 0) {
      _panelHeight = box.size.height;
    }
  }

  void _dragBy(double delta) {
    if (!widget.enabled || _dismissing || delta == 0) return;
    if (_settle.isAnimating) {
      _dy = _display;
      _settle.stop();
    }
    if (_panelHeight <= 0) _measurePanel();
    final next = (_dy + delta).clamp(0.0, double.infinity);
    if (next == _dy) return;
    setState(() => _dy = next);
  }

  void _endDrag(double velocity) {
    if (!widget.enabled || _dismissing) return;
    _fromScroll = false;
    _measurePanel();
    final display = _display;
    // 量不到高度时按整屏算阈值，避免 0 让「拖一点就关」。
    final base = _panelHeight > 0
        ? _panelHeight
        : MediaQuery.sizeOf(context).height;
    // 只有向下拖才会产生位移，所以速度取绝对值就够判断「甩」。
    final flick = velocity.abs() > 700;
    if (display > 0 && (flick || display > base * 0.32)) {
      _dismissing = true;
      unawaited(_animateTo(_travel, velocity: velocity.abs()));
      return;
    }
    if (display > 0) {
      unawaited(_animateTo(0, pop: false, velocity: velocity.abs()));
    }
  }

  Future<void> _animateTo(
    double target, {
    bool pop = true,
    double velocity = 0,
  }) async {
    _from = _display;
    _to = target;
    // 收尾时长跟着拖拽幅度与甩动速度走：快甩时顺势迅速离开，轻拖回弹也更干脆。
    final span = (_to - _from).abs();
    final ratio = _travel <= 0 ? 1.0 : (span / _travel).clamp(0.0, 1.0);
    final speedFactor = velocity > 700 ? (700 / velocity).clamp(0.5, 1.0) : 1.0;
    _settle.duration = motionDuration(
      context,
      Duration(milliseconds: ((110 + ratio * 130) * speedFactor).round()),
    );
    await _settle.forward(from: 0);
    if (!mounted) return;
    setState(() {
      _dy = target;
      _settle.reset();
    });
    if (pop) {
      final route = ModalRoute.of(context);
      if (route is _KoyzeSheetRoute) {
        route.dismissLocked = true;
      }
      Navigator.of(context).pop();
    }
  }

  bool _onScroll(ScrollNotification notification) {
    if (!widget.enabled || _dismissing) return false;
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is OverscrollNotification) {
      final dy = notification.dragDetails?.delta.dy;
      if (dy != null && dy > 0) {
        _fromScroll = true;
        _dragBy(dy);
        return true;
      }
    } else if (notification is ScrollUpdateNotification) {
      // iOS 的 Bouncing 物理不发 Overscroll，到顶后继续下拉走 ScrollUpdate。
      final dy = notification.dragDetails?.delta.dy;
      if (dy == null) return false;
      final metrics = notification.metrics;
      final atTop = metrics.pixels <= metrics.minScrollExtent + 0.5;
      if (atTop && (dy > 0 || _dy > 0)) {
        _fromScroll = true;
        _dragBy(dy);
        return true;
      }
    } else if (notification is ScrollEndNotification && _fromScroll) {
      // 滚动触发的拖拽从 ScrollEndNotification 里拿速度，方向和手指相反，
      // 所以 [_endDrag] 里只看绝对值。
      _fromScroll = false;
      _endDrag(notification.dragDetails?.primaryVelocity ?? 0);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final child = !widget.enabled
        ? widget.child
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (_) => _beginDrag(),
            onVerticalDragUpdate: (details) => _dragBy(details.delta.dy),
            onVerticalDragEnd: (details) =>
                _endDrag(details.primaryVelocity ?? 0),
            onVerticalDragCancel: () => _endDrag(0),
            child: widget.child,
          );
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      // 必须由 [_settle] 驱动重建：位置是在 build 里读的，没有 listener 的话
      // 收尾动画整段都不会画出来，面板会原地停满时长再一帧跳到终点。
      child: AnimatedBuilder(
        animation: _settle,
        builder: (context, child) =>
            Transform.translate(offset: Offset(0, _display), child: child),
        child: child,
      ),
    );
  }
}
