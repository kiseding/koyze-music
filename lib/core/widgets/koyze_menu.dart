import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../motion/motion_tokens.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import 'cupertino_kit.dart';
import 'fx_icon_button.dart';
import 'koyze_icon.dart';
import 'root_shell_layout.dart';
import 'tv_focusable.dart';

/// 纯 Cupertino 菜单项抽象基类。
abstract class PopupMenuEntry<T> {
  const PopupMenuEntry({this.key});
  final Key? key;
}

/// 纯 Cupertino 菜单项。
class PopupMenuItem<T> extends PopupMenuEntry<T> {
  const PopupMenuItem({
    super.key,
    this.value,
    this.onTap,
    this.enabled = true,
    this.height = 44,
    this.padding,
    required this.child,
  });

  final T? value;
  final VoidCallback? onTap;
  final bool enabled;
  final double height;
  final EdgeInsets? padding;
  final Widget? child;
}

/// 带勾选状态的纯 Cupertino 菜单项。
class CheckedPopupMenuItem<T> extends PopupMenuItem<T> {
  const CheckedPopupMenuItem({
    super.key,
    super.value,
    this.checked = false,
    super.enabled = true,
    super.padding,
    super.height = 44,
    super.onTap,
    required super.child,
  });

  final bool checked;
}

/// 纯 Cupertino 菜单分割线。
class PopupMenuDivider extends PopupMenuEntry<Never> {
  const PopupMenuDivider({super.key, this.height = 11});
  final double height;
}

typedef PopupMenuItemBuilder<T> =
    List<PopupMenuEntry<T>> Function(BuildContext context);
typedef PopupMenuItemSelected<T> = void Function(T value);

/// Koyze 的锚点菜单按钮。
///
/// 保留 Flutter 的 [PopupMenuItem] 作为数据适配层，业务侧不需要改动；
/// 菜单路由本身改成从触发按钮的矩形展开的玻璃浮层，和 Origo-x 的菜单
/// 层级、边距和动效保持一致。
class KoyzePopupMenuButton<T> extends StatefulWidget {
  const KoyzePopupMenuButton({
    super.key,
    required this.itemBuilder,
    this.onSelected,
    this.onCanceled,
    this.initialValue,
    this.tooltip,
    this.icon,
    this.child,
    this.enabled = true,
    this.constraints,
    this.buttonConstraints,
    this.color,
    this.iconSize,
    this.padding,
    this.anchorRadius,
  });

  final PopupMenuItemBuilder<T> itemBuilder;
  final PopupMenuItemSelected<T>? onSelected;
  final VoidCallback? onCanceled;
  final T? initialValue;
  final String? tooltip;
  final Widget? icon;
  final Widget? child;
  final bool enabled;
  final BoxConstraints? constraints;
  final BoxConstraints? buttonConstraints;
  final Color? color;
  final double? iconSize;
  final EdgeInsetsGeometry? padding;
  final double? anchorRadius;

  @override
  State<KoyzePopupMenuButton<T>> createState() =>
      _KoyzePopupMenuButtonState<T>();
}

class _KoyzePopupMenuButtonState<T> extends State<KoyzePopupMenuButton<T>> {
  bool _open = false;

  Future<void> _show() async {
    if (_open || !widget.enabled) return;
    final items = widget.itemBuilder(context);
    if (items.isEmpty) return;
    final renderBox = context.findRenderObject()! as RenderBox;
    final anchor = renderBox.localToGlobal(Offset.zero) & renderBox.size;
    setState(() => _open = true);
    try {
      final value = await showKoyzeMenu<T>(
        context: context,
        anchor: anchor,
        items: items,
        initialValue: widget.initialValue,
        constraints: widget.constraints,
        color: widget.color,
        anchorRadius: widget.anchorRadius,
      );
      if (!mounted) return;
      setState(() => _open = false);
      if (value != null) {
        widget.onSelected?.call(value);
      } else {
        widget.onCanceled?.call();
      }
    } finally {
      if (mounted && _open) setState(() => _open = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tooltip = widget.tooltip ?? 'More';
    final iconButton = FxIconButton(
      tooltip: tooltip,
      onPressed: widget.enabled ? _show : null,
      padding: widget.padding,
      constraints: widget.buttonConstraints,
      iconSize: widget.iconSize,
      icon: widget.icon ?? const KoyzeIcon(CupertinoIcons.ellipsis),
    );
    final trigger = widget.child == null
        ? iconButton
        : CupertinoTooltip(
            message: tooltip,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.enabled ? _show : null,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(widget.anchorRadius ?? 24),
                child: widget.child,
              ),
            ),
          );
    // The modal barrier owns dismissal while open; the original anchor stays
    // painted in place instead of being replaced by a fading icon in the menu.
    return IgnorePointer(ignoring: _open, child: trigger);
  }
}

/// 在 [anchor] 附近显示 Koyze 锚点菜单。
Future<T?> showKoyzeMenu<T>({
  required BuildContext context,
  required Rect anchor,
  required List<PopupMenuEntry<T>> items,
  T? initialValue,
  BoxConstraints? constraints,
  Color? color,
  double? anchorRadius,
}) async {
  if (items.isEmpty) return null;
  final navigator = Navigator.of(context);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final isDesktop = DesktopShellScope.isDesktopOf(context);
  final isTv = DesktopShellScope.isTvOf(context);
  final route = _KoyzeMenuRoute<T>(
    anchor: anchor.shift(-overlay.localToGlobal(Offset.zero)),
    items: items,
    initialValue: initialValue,
    constraints: constraints,
    color: color,
    anchorRadius: anchorRadius ?? anchor.shortestSide / 2,
    media: MediaQuery.of(context),
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    barrierLabel: CupertinoLocalizations.of(context).modalBarrierDismissLabel,
    isDesktop: isDesktop,
    isTv: isTv,
  );
  // 侧栏和队列位于页面 Navigator 外，弹出路由本身无法恢复它们的焦点。
  // 无论取消还是执行就地动作（下一首播放、收藏、下载）都先恢复来源焦点；
  // 若后续动作推入新弹窗/路由，新路由的 autofocus 会自然接管焦点。
  final origin = isTv ? FocusManager.instance.primaryFocus : null;
  final result = await navigator.push<T>(route);
  await route.completed;
  if (navigator.mounted &&
      origin != null &&
      origin.context?.mounted == true &&
      origin.canRequestFocus &&
      !origin.hasFocus &&
      (ModalRoute.isCurrentOf(origin.context!) ?? true)) {
    origin.requestFocus();
  }
  route.selectedCallback?.call();
  return result;
}

class _KoyzeMenuRoute<T> extends PopupRoute<T> {
  _KoyzeMenuRoute({
    required this.anchor,
    required this.items,
    required this.initialValue,
    required this.constraints,
    required this.color,
    required this.anchorRadius,
    required this.media,
    required this.themes,
    required this.barrierLabel,
    this.isDesktop = false,
    this.isTv = false,
  });

  final Rect anchor;
  final List<PopupMenuEntry<T>> items;
  final T? initialValue;
  final BoxConstraints? constraints;
  final Color? color;
  final double anchorRadius;
  final MediaQueryData media;
  final CapturedThemes themes;
  final bool isDesktop;
  final bool isTv;
  VoidCallback? selectedCallback;

  @override
  final String barrierLabel;

  @override
  bool get barrierDismissible => true;

  @override
  Color? get barrierColor => const Color(0x00000000);

  @override
  Duration get transitionDuration => media.disableAnimations
      ? Duration.zero
      : (isDesktop
            ? const Duration(milliseconds: 180)
            : const Duration(milliseconds: 360));

  @override
  Duration get reverseTransitionDuration => media.disableAnimations
      ? Duration.zero
      : (isDesktop
            ? const Duration(milliseconds: 140)
            : const Duration(milliseconds: 280));

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final page = themes.wrap(
      MediaQuery(
        data: media,
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(context).pop(),
            const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                FocusScope.of(context).nextFocus(),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                FocusScope.of(context).previousFocus(),
          },
          child: LayoutBuilder(
            builder: (context, viewport) {
              final safe = Rect.fromLTRB(
                media.padding.left + 12,
                media.padding.top + 12,
                viewport.maxWidth - media.padding.right - 12,
                viewport.maxHeight -
                    math.max(media.padding.bottom, media.viewInsets.bottom) -
                    12,
              );
              // 宽度跟着最长的菜单项走。触发按钮一般只有 44dp，按它定宽
              // 会让「重命名 / 删除」这类短标签右边空出一大片。
              final maxWidth = math.min(
                safe.width,
                isDesktop && !isTv ? 304.0 : 336.0,
              );
              final minWidth = math.min(
                isTv
                    ? 208.0
                    : isDesktop
                    ? 156.0
                    : 168.0,
                maxWidth,
              );
              final measured = _measureContentWidth(context);
              final desired =
                  measured ??
                  math.min(
                    math.max(
                      anchor.width,
                      isTv
                          ? 244.0
                          : isDesktop
                          ? 206.0
                          : 200.0,
                    ),
                    maxWidth,
                  );
              var width = desired.clamp(minWidth, maxWidth).toDouble();
              if (constraints != null) {
                final upper = math.min(constraints!.maxWidth, maxWidth);
                width = width
                    .clamp(math.min(constraints!.minWidth, upper), upper)
                    .toDouble();
              }
              final geometry = _KoyzeMenuGeometry(
                anchor,
                safe,
                anchorRadius,
                isDesktop ? 15 : 22,
              );
              return CustomSingleChildLayout(
                delegate: _KoyzeMenuLayout(geometry, width),
                child: AnimatedBuilder(
                  animation: animation,
                  builder: (context, child) {
                    final progress = Curves.easeInOutCubicEmphasized.transform(
                      animation.value,
                    );
                    final clipper = _KoyzeMenuClipper(geometry, progress);
                    final shadowColor = CupertinoColors.black;
                    final reveal = const Interval(
                      0.18,
                      0.78,
                      curve: Curves.easeOut,
                    ).transform(animation.value);
                    return CustomPaint(
                      key: const ValueKey('koyze-menu-morph-surface'),
                      painter: _KoyzeMenuShadow(clipper, shadowColor, progress),
                      foregroundPainter: _KoyzeMenuBorder(
                        clipper,
                        AppGlass.hairline(context, emphasized: true).color,
                      ),
                      child: ClipPath(
                        clipper: clipper,
                        // 真采样背后的内容做模糊，而不是只盖一层半透明底色。
                        //
                        // 以前的实现「只用透明度」，理由是省一次离屏模糊；
                        // 代价是菜单在彩色封面或图片上展开时，底下的内容
                        // 一条条透出来，和 App 里其它玻璃面（顶栏、弹窗、
                        // 底栏）完全不是一个材质——用户一眼就能看出这个
                        // 菜单「没虚化」。
                        //
                        // `blurBehind: true` 是刻意打开的：菜单浮在播放器
                        // 封面、歌单列表之上，背后必然有内容经过，属于
                        // [GlassSurface.blurBehind] 的适用场景。
                        child: GlassSurface(
                          style: AppGlassStyle.sheet,
                          readingTint: isDesktop,
                          blurBehind: true,
                          blur: AppGlass.blurSheet,
                          color: color,
                          borderRadius: BorderRadius.circular(
                            geometry.panelRadius,
                          ),
                          // 边线与投影由外层 CustomPaint 统一按形变路径
                          // 绘制，这里不再叠一份，否则动画过程中会出现
                          // 两条错位的轮廓线。
                          border: const Border.fromBorderSide(BorderSide.none),
                          boxShadow: const <BoxShadow>[],
                          clipContent: false,
                          child: IgnorePointer(
                            ignoring:
                                animation.status != AnimationStatus.completed,
                            child: Opacity(opacity: reveal, child: child),
                          ),
                        ),
                      ),
                    );
                  },
                  child: FocusTraversalGroup(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.all(isDesktop && !isTv ? 6 : 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: _tiles(context),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
    return isDesktop
        ? DesktopShellScope(isDesktopShell: true, isTv: isTv, child: page)
        : page;
  }

  /// 估算菜单需要多宽：取最长一行文字的实际排版宽度，加上行内边距、
  /// 浮层内边距和选中勾。
  ///
  /// 内容不是纯 [Text]（例如自定义 Row、ListTile）时返回 null，由调用处
  /// 退回按锚点宽度估算，避免把复杂布局挤成一条。
  double? _measureContentWidth(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.maybeOf(context) ?? TextDirection.ltr;
    var widest = 0.0;
    var hasSelection = false;
    for (final item in items) {
      if (item is PopupMenuDivider) continue;
      if (item is! PopupMenuItem<T>) return null;
      final child = item.child;
      if (child is! Text) return null;
      final text = child.data ?? child.textSpan?.toPlainText();
      if (text == null || text.isEmpty) return null;
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: _menuLabelStyle(
            isDesktop,
            isTv,
            selected: true,
          ).merge(child.style),
        ),
        textDirection: child.textDirection ?? direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      widest = math.max(widest, painter.width);
      painter.dispose();
      final selected = item is CheckedPopupMenuItem<T>
          ? item.checked
          : initialValue != null && item.value == initialValue;
      hasSelection = hasSelection || selected;
    }
    if (widest <= 0) return null;
    // 12+12 行内边距、8+8 浮层内边距、8+19 选中勾。
    return widest.ceilToDouble() + 40 + (hasSelection ? 27 : 0);
  }

  List<Widget> _tiles(BuildContext context) {
    var focusAssigned = false;
    return [
      for (final item in items)
        if (item is PopupMenuDivider)
          const CupertinoDivider(height: 11, indent: 12, endIndent: 12)
        else if (item is PopupMenuItem<T>)
          _KoyzeMenuTile<T>(
            key: item.key,
            item: item,
            selected: item is CheckedPopupMenuItem<T>
                ? item.checked
                : initialValue != null && item.value == initialValue,
            autofocus: item.enabled && !focusAssigned && (focusAssigned = true),
            onTap: item.enabled
                ? () {
                    selectedCallback = item.onTap;
                    Navigator.of(context).pop(item.value);
                  }
                : null,
          ),
    ];
  }
}

/// 菜单项文字的基准样式：渲染和测宽共用同一份，避免两边算出来不一样宽。
TextStyle _menuLabelStyle(bool desktop, bool tv, {required bool selected}) =>
    TextStyle(
      fontSize: tv
          ? 16
          : desktop
          ? 13.5
          : 14,
      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
    );

class _KoyzeMenuTile<T> extends StatelessWidget {
  const _KoyzeMenuTile({
    super.key,
    required this.item,
    required this.selected,
    required this.autofocus,
    required this.onTap,
  });

  final PopupMenuItem<T> item;
  final bool selected;
  final bool autofocus;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isDesktop = DesktopShellScope.isDesktopOf(context);
    final accent = AppColors.accentOf(context);
    final primaryText = AppColors.onScaffold(context);
    final mutedText = AppColors.secondaryText(context);
    final content = item.child;
    final tv = DesktopShellScope.isTvOf(context);
    final radius = BorderRadius.circular(isDesktop ? 9 : 14);
    return TvFocusable(
      autofocus: autofocus,
      canRequestFocus: item.enabled && onTap != null,
      onTap: item.enabled ? onTap : null,
      borderRadius: radius,
      selected: selected,
      builder: (context, focused, hovered) {
        final active = (focused || hovered) && item.enabled;
        return AnimatedContainer(
          duration: motionDuration(context, MotionDuration.micro),
          curve: MotionCurve.easeOut,
          constraints: BoxConstraints(
            minHeight: tv
                ? 48
                : isDesktop
                ? 36
                : math.max(44, item.height),
          ),
          padding: isDesktop && !tv
              ? const EdgeInsets.symmetric(horizontal: 11, vertical: 7)
              : const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: active ? 0.18 : 0.10)
                : (active ? AppColors.fill(context) : null),
            borderRadius: radius,
          ),
          child: Opacity(
            opacity: item.enabled ? 1 : 0.42,
            child: IconTheme.merge(
              data: IconThemeData(
                color: mutedText,
                size: isDesktop && !tv ? 16 : 21,
              ),
              child: DefaultTextStyle.merge(
                style: _menuLabelStyle(isDesktop, tv, selected: selected)
                    .copyWith(
                      color: isDesktop && selected
                          ? AppColors.accentTextOf(context)
                          : primaryText,
                    ),
                child: Row(
                  children: [
                    Expanded(
                      child: DefaultTextStyle.merge(
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        child: content ?? const SizedBox.shrink(),
                      ),
                    ),
                    if (selected) ...[
                      const SizedBox(width: 8),
                      KoyzeIcon(
                        CupertinoIcons.checkmark,
                        color: accent,
                        size: isDesktop && !tv ? 15 : 19,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _KoyzeMenuGeometry {
  const _KoyzeMenuGeometry(
    this.anchor,
    this.safe,
    this.radius,
    this.panelRadius,
  );

  final Rect anchor;
  final Rect safe;
  final double radius;
  final double panelRadius;

  Offset position(Size size) {
    final x = (anchor.right - size.width).clamp(
      safe.left,
      math.max(safe.left, safe.right - size.width),
    );
    // 优先在触发按钮**下方**展开，这是用户对「三点菜单」的默认预期：菜单
    // 从按钮下面掉出来，按钮本身仍然完整可见。
    //
    // 原来的实现两个分支都是「与按钮重叠」——`anchor.top`（盖住按钮）或
    // `anchor.bottom - size.height`（从按钮底部往上，同样盖住）。观感上
    // 菜单像是从按钮身上长出来的，而不是挂在按钮下面。
    //
    // 下方放不下时才翻到上方，并且同样留出 [gap] 的缝隙，避免菜单边框
    // 与按钮的点击热区糊在一起。
    final below = anchor.bottom + gap;
    final above = anchor.top - gap - size.height;
    final y =
        (below + size.height <= safe.bottom
                ? below
                : (above >= safe.top ? above : below))
            .clamp(safe.top, math.max(safe.top, safe.bottom - size.height));
    return Offset(x.toDouble(), y.toDouble());
  }

  /// 菜单与触发按钮之间的留白。
  static const double gap = 6;

  RRect shape(Size size, double progress) {
    // Start the morph in the gap-facing edge of the panel, not over the icon.
    final offset = position(size);
    final fromBelow = offset.dy >= anchor.bottom;
    final origin = Rect.fromLTWH(
      (anchor.left - offset.dx).clamp(
        0.0,
        math.max(0.0, size.width - anchor.width),
      ),
      fromBelow ? 0 : math.max(0.0, size.height - 6),
      math.min(anchor.width, size.width),
      math.min(6.0, size.height),
    );
    final rect = Rect.lerp(origin, Offset.zero & size, progress)!;
    return RRect.fromRectAndRadius(
      rect,
      Radius.circular(ui.lerpDouble(radius, panelRadius, progress)!),
    );
  }
}

class _KoyzeMenuLayout extends SingleChildLayoutDelegate {
  _KoyzeMenuLayout(this.geometry, this.width);

  final _KoyzeMenuGeometry geometry;
  final double width;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        minWidth: width,
        maxWidth: width,
        // Scroll tall menus instead of letting the viewport clamp them back
        // over the trigger when neither side can fit every item.
        maxHeight: math.max(
          1,
          math.max(
            geometry.safe.bottom -
                geometry.anchor.bottom -
                _KoyzeMenuGeometry.gap,
            geometry.anchor.top - geometry.safe.top - _KoyzeMenuGeometry.gap,
          ),
        ),
      );

  @override
  Offset getPositionForChild(Size size, Size childSize) =>
      geometry.position(childSize);

  @override
  bool shouldRelayout(covariant _KoyzeMenuLayout oldDelegate) => true;
}

class _KoyzeMenuClipper extends CustomClipper<Path> {
  _KoyzeMenuClipper(this.geometry, this.progress);

  final _KoyzeMenuGeometry geometry;
  final double progress;

  @override
  Path getClip(Size size) => Path()..addRRect(geometry.shape(size, progress));

  @override
  bool shouldReclip(covariant _KoyzeMenuClipper oldClipper) => true;
}

class _KoyzeMenuShadow extends CustomPainter {
  _KoyzeMenuShadow(this.clipper, this.color, this.progress);

  final _KoyzeMenuClipper clipper;
  final Color color;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawShadow(
    clipper.getClip(size),
    color.withValues(alpha: 0.22 * progress),
    14 * progress,
    true,
  );

  @override
  bool shouldRepaint(covariant _KoyzeMenuShadow oldDelegate) => true;
}

class _KoyzeMenuBorder extends CustomPainter {
  _KoyzeMenuBorder(this.clipper, this.color);

  final _KoyzeMenuClipper clipper;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    clipper.getClip(size),
    Paint()
      ..color = color.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8,
  );

  @override
  bool shouldRepaint(covariant _KoyzeMenuBorder oldDelegate) => true;
}
