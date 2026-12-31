import 'dart:math' as math;

import 'package:flutter/cupertino.dart';

import '../motion/motion_tokens.dart';
import '../performance/low_memory.dart';
import '../player_route_progress.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import 'koyze_sheet.dart' show KoyzeSheetClose;
import 'root_shell_layout.dart';
import 'tv_focusable.dart';

/// Koyze 的模态语言：一层压暗 + 一块浮在上面的玻璃面板。
///
/// Material 默认对话框只有一个淡入的不透明纸片，放在这套玻璃界面里会像
/// 贴上去的贴纸。这里改成 Origo-x 的做法：
/// - 遮罩单纯压暗（不再糊背景：全 App 只有播放器保留模糊）；
/// - 面板从 92% 弹到 100%，用带轻微过冲的曲线，收起时直接走 easeIn；
/// - 面板用与 Dock / 弹窗同一套 [GlassSurface]，圆角、边线、投影全部走 token。
Future<T?> showKoyzeDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  String? barrierLabel,
}) {
  final isDark = AppColors.isDark(context);
  final isDesktop = DesktopShellScope.isDesktopOf(context);
  final isTv = DesktopShellScope.isTvOf(context);
  final reduce =
      (MediaQuery.maybeOf(context)?.disableAnimations ?? false) ||
      LowMemory.active;
  final scrim = koyzeModalScrimColor(isDark: isDark);
  final navigator = Navigator.of(context, rootNavigator: true);
  final capturedThemes = InheritedTheme.capture(
    from: context,
    to: navigator.context,
  );
  return navigator.push<T>(
    _KoyzeDialogRoute<T>(
      barrierDismissible: barrierDismissible,
      barrierLabel:
          barrierLabel ??
          CupertinoLocalizations.of(context).modalBarrierDismissLabel,
      scrim: scrim,
      reduce: reduce,
      isDesktop: isDesktop,
      pageBuilder: (dialogContext, _, _) {
        // The route lives above the shell. Build nested pickers inside the
        // captured scope so they see the same theme and input mode.
        if (!isDesktop) return capturedThemes.wrap(builder(dialogContext));
        return capturedThemes.wrap(
          DesktopShellScope(
            isDesktopShell: true,
            isTv: isTv,
            child: Builder(builder: builder),
          ),
        );
      },
    ),
  );
}

/// 居中对话框专用路由：支持独立 280ms 轻弹入场与 180ms 干脆收起，
/// 并复用缓存曲线避免逐帧重建泄漏 `CurvedAnimation`。
class _KoyzeDialogRoute<T> extends RawDialogRoute<T> {
  _KoyzeDialogRoute({
    required super.pageBuilder,
    required super.barrierDismissible,
    required super.barrierLabel,
    required this.scrim,
    required this.reduce,
    this.isDesktop = false,
  }) : super(
         barrierColor: const Color(0x00000000),
         transitionDuration: reduce
             ? Duration.zero
             : (isDesktop
                   ? const Duration(milliseconds: 170)
                   : MotionDuration.dialog),
       );

  final Color scrim;
  final bool reduce;
  final bool isDesktop;

  Animation<double>? _cachedParent;
  CurvedAnimation? _pop;
  CurvedAnimation? _veil;

  @override
  Duration get reverseTransitionDuration => reduce
      ? Duration.zero
      : (isDesktop
            ? const Duration(milliseconds: 130)
            : MotionDuration.dialogReverse);

  void _ensureCurves(Animation<double> parent) {
    if (identical(_cachedParent, parent) && _pop != null && _veil != null) {
      return;
    }
    _pop?.dispose();
    _veil?.dispose();
    _cachedParent = parent;
    _pop = CurvedAnimation(
      parent: parent,
      curve: MotionCurve.dialogIn,
      reverseCurve: MotionCurve.easeOut,
    );
    _veil = CurvedAnimation(
      parent: parent,
      curve: const Interval(0, 0.55, curve: Curves.easeOut),
      reverseCurve: MotionCurve.easeOut,
    );
  }

  void _syncSideRailScrim() {
    final value = reduce
        ? ((animation?.value ?? 0.0) > 0 ? 1.0 : 0.0)
        : (_veil?.value ?? animation?.value ?? 0.0);
    RootModalScrimController.instance.update(this, value);
  }

  @override
  void install() {
    super.install();
    if (!reduce && animation != null) {
      _ensureCurves(animation!);
    }
    animation?.addListener(_syncSideRailScrim);
    _syncSideRailScrim();
  }

  @override
  void dispose() {
    animation?.removeListener(_syncSideRailScrim);
    RootModalScrimController.instance.remove(this);
    _pop?.dispose();
    _veil?.dispose();
    _pop = null;
    _veil = null;
    _cachedParent = null;
    super.dispose();
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reduce) {
      return Stack(fit: StackFit.expand, children: [scrimLayer(scrim), child]);
    }
    _ensureCurves(animation);
    final pop = _pop!;
    final veil = _veil!;
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) {
        final t = pop.value;
        final f = veil.value.clamp(0.0, 1.0);
        final reversing = animation.status == AnimationStatus.reverse;
        final scale = isDesktop
            ? .97 + .03 * t
            : reversing
            ? 0.94 + 0.06 * t
            : 0.92 + 0.08 * t;
        final dy =
            (isDesktop
                ? 5.0
                : reversing
                ? 10.0
                : 16.0) *
            (1 - t);
        return Stack(
          fit: StackFit.expand,
          children: [
            // 只用透明度：遮罩已经负责压暗背景，再去糊一层只是每帧多一次
            // 全屏离屏采样。全 App 只有播放器保留背景模糊。
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(color: scrim.withValues(alpha: scrim.a * f)),
              ),
            ),
            Opacity(
              opacity: f,
              child: Transform.translate(
                offset: Offset(0, dy),
                child: Transform.scale(
                  scale: scale,
                  alignment: Alignment.center,
                  child: child,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

Widget scrimLayer(Color scrim) => Positioned.fill(
  child: IgnorePointer(child: ColoredBox(color: scrim)),
);

/// 玻璃对话框面板。
///
/// 参数刻意与 `AlertDialog` 保持同名，调用点从系统弹窗迁过来不需要重排
/// 布局；[backgroundColor] 只用来微调玻璃基底，不再提供实色底，
/// [shape] 仅在需要非默认圆角时生效。
class KoyzeDialog extends StatelessWidget {
  const KoyzeDialog({
    super.key,
    this.icon,
    this.title,
    this.content,
    this.actions,
    this.insetPadding = const EdgeInsets.symmetric(
      horizontal: 28,
      vertical: 36,
    ),
    this.contentPadding,
    this.actionsPadding,
    this.actionsAlignment = MainAxisAlignment.end,
    this.scrollable = false,
    this.constrainContent = false,
    this.maxWidth = 400,
    this.backgroundColor,
    this.shape,
    this.clipBehavior,
  });

  final Widget? icon;
  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;
  final EdgeInsetsGeometry insetPadding;
  final EdgeInsetsGeometry? contentPadding;
  final EdgeInsetsGeometry? actionsPadding;
  final MainAxisAlignment actionsAlignment;
  final bool scrollable;

  /// Give self-scrolling forms and fitted previews the remaining height
  /// inside a desktop dialog instead of nesting them in another scroll view.
  final bool constrainContent;

  final double maxWidth;

  /// Tint hint for the glass base. A solid fill would hide the blurred page
  /// behind the panel, which is the whole point of the material.
  final Color? backgroundColor;

  /// Optional corner override; defaults to the 26pt modal radius.
  final ShapeBorder? shape;
  final Clip? clipBehavior;

  @override
  Widget build(BuildContext context) {
    final isDesktop = DesktopShellScope.isDesktopOf(context);
    final tv = DesktopShellScope.isTvOf(context);
    final radius = shape != null
        ? _radius(shape)
        : (isDesktop ? AppSpace.cardRadius : 26.0);
    final media = MediaQuery.of(context);
    final insets = insetPadding.resolve(Directionality.of(context));
    final available = media.viewInsets.deflateSize(media.size);
    final outer = isDesktop
        ? EdgeInsets.fromLTRB(
            math.min(insets.left, available.width < 520 ? 12 : 24),
            math.min(insets.top, available.height < 480 ? 10 : 24),
            math.min(insets.right, available.width < 520 ? 12 : 24),
            math.min(insets.bottom, available.height < 480 ? 10 : 24),
          ).add(media.padding).add(media.viewInsets)
        : insets.add(
            EdgeInsets.only(
              left: media.padding.left,
              right: media.padding.right,
              bottom: media.viewInsets.bottom,
            ),
          );
    final maxHeight = isDesktop
        ? (tv ? 720.0 : 660.0)
        : math.max(112.0, media.size.height - outer.vertical - 48);
    final hasActions = actions?.isNotEmpty ?? false;
    final header = title == null
        ? null
        : DefaultTextStyle.merge(
            style: TextStyle(
              color: AppColors.onScaffold(context),
              fontSize: tv
                  ? 20
                  : isDesktop
                  ? 18
                  : 17,
              height: 1.25,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
            ),
            child: title!,
          );
    final description = content == null
        ? null
        : DefaultTextStyle.merge(
            style: TextStyle(
              color: isDesktop
                  ? AppColors.secondaryText(context)
                  : AppColors.mutedText(context),
              fontSize: tv
                  ? 16
                  : isDesktop
                  ? 14
                  : 13.5,
              height: isDesktop ? 1.45 : 1.4,
              fontWeight: FontWeight.w400,
            ),
            child: content!,
          );
    final buttons = hasActions
        ? KoyzeDialogActions(
            alignment: _wrapAlignment(actionsAlignment),
            padding: actionsPadding,
            children: actions!,
          )
        : null;

    Widget scroll(Widget child) => SingleChildScrollView(
      physics: scrollable ? null : const ClampingScrollPhysics(),
      child: child,
    );

    Widget mobileBody() => scroll(
      Padding(
        padding: contentPadding ?? const EdgeInsets.fromLTRB(22, 22, 22, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (icon != null) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: _IconBadge(icon: icon!),
              ),
              const SizedBox(height: 14),
            ],
            if (header != null) header,
            if (header != null && description != null)
              const SizedBox(height: 8),
            if (description != null) description,
            if (buttons != null) ...[const SizedBox(height: 20), buttons],
          ],
        ),
      ),
    );

    Widget desktopBody(BuildContext context, BoxConstraints box) {
      final gap = box.maxWidth < 360
          ? 16.0
          : tv
          ? 24.0
          : 20.0;
      final hasHeader = header != null || icon != null;
      final showClose =
          header != null && ModalRoute.of(context)?.barrierDismissible == true;
      final bodyEmpty = description == null && buttons == null;
      final top = hasHeader
          ? Padding(
              padding: EdgeInsets.fromLTRB(
                gap,
                showClose ? 14 : gap,
                showClose ? 14 : gap,
                bodyEmpty ? gap : 0,
              ),
              child: Row(
                children: [
                  if (icon != null) ...[
                    _IconBadge(icon: icon!, compact: true),
                    const SizedBox(width: 12),
                  ],
                  if (header != null) Expanded(child: header),
                  if (showClose) ...[
                    const SizedBox(width: 12),
                    KoyzeSheetClose(
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                  ],
                ],
              ),
            )
          : null;
      final body = description == null
          ? null
          : Padding(
              padding:
                  contentPadding ??
                  EdgeInsets.fromLTRB(gap, hasHeader ? 12 : gap, gap, gap),
              child: description,
            );
      final footer = buttons == null
          ? null
          : Container(
              margin: EdgeInsets.only(top: body == null && hasHeader ? 16 : 0),
              padding: EdgeInsets.symmetric(
                horizontal: gap,
                vertical: tv ? 14 : 12,
              ),
              decoration: BoxDecoration(
                color: AppColors.onScaffold(
                  context,
                ).withValues(alpha: AppColors.isDark(context) ? .035 : .022),
                border: Border(
                  top: BorderSide(
                    color: AppColors.hairline(context),
                    width: .6,
                  ),
                ),
              ),
              child: buttons,
            );
      // On a very short window or with large accessibility text, let the
      // entire dialog scroll so wrapped actions never crowd out the form.
      final pin =
          (constrainContent &&
              !hasHeader &&
              !hasActions &&
              box.maxHeight >= 210) ||
          (box.maxHeight >= media.textScaler.scale(280) &&
              (box.maxWidth >= 340 ||
                  box.maxHeight >= media.textScaler.scale(390)));
      final column = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (top != null) top,
          if (body != null)
            if (pin)
              Flexible(child: constrainContent ? body : scroll(body))
            else
              body,
          if (footer != null) footer,
        ],
      );
      return pin ? column : scroll(column);
    }

    return Padding(
      padding: outer,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: tv ? maxWidth * 1.16 : maxWidth,
            maxHeight: maxHeight,
          ),
          child: SizedBox(
            width: double.infinity,
            child: Semantics(
              scopesRoute: true,
              explicitChildNodes: true,
              namesRoute: title != null,
              // 对话框不在页面里，没有 Material 祖先时 Text 会退回
              // DefaultTextStyle.fallback（丢掉主题字体，中文直接变方块）。
              child: GlassSurface(
                // iOS modal material: the page remains visible through the
                // blur; the edge, not a heavy drop shadow, defines the panel.
                style: AppGlassStyle.sheet,
                readingTint: isDesktop,
                borderRadius: BorderRadius.circular(radius),
                emphasized: true,
                color: backgroundColor,
                border: Border.all(
                  color: AppGlass.hairline(context, emphasized: true).color,
                  width: 0.7,
                ),
                boxShadow: isDesktop
                    ? AppGlass.desktopModalShadow
                    : const <BoxShadow>[],
                child: isDesktop
                    ? LayoutBuilder(builder: desktopBody)
                    : mobileBody(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static double _radius(ShapeBorder? shape) {
    if (shape is RoundedRectangleBorder) {
      final borderRadius = shape.borderRadius;
      if (borderRadius is BorderRadius) return borderRadius.topLeft.x;
    }
    return 26;
  }
}

/// 弹窗统一动作区：主题化按钮 + 自动换行布局。
///
/// [KoyzeDialog] 的 [KoyzeDialog.actions] 内部就是它；自定义弹层主体若需要
/// 自己的动作行（歌词卡片、听歌报告海报等），也用它保证字号、圆角、间距与
/// KoyzeDialog 的动作区完全一致，而不是各自手搓一行按钮。
class KoyzeDialogActions extends StatelessWidget {
  const KoyzeDialogActions({
    super.key,
    required this.children,
    this.alignment = WrapAlignment.end,
    this.padding,
  });

  final List<Widget> children;
  final WrapAlignment alignment;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final desktop = DesktopShellScope.isDesktopOf(context);
    final tv = DesktopShellScope.isTvOf(context);
    final firstEnabled = children
        .whereType<CupertinoButton>()
        .where((b) => b.onPressed != null)
        .firstOrNull;
    final buttons = Padding(
      padding: padding ?? EdgeInsets.zero,
      child: Wrap(
        alignment: alignment,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: desktop ? 10 : 8,
        runSpacing: 8,
        children: [
          for (final action in children)
            if (tv && action is CupertinoButton)
              TvFocusable(
                autofocus: action == firstEnabled,
                onTap: action.onPressed,
                child: ExcludeFocus(child: action),
              )
            else
              action,
        ],
      ),
    );
    if (!desktop) return buttons;
    final theme = CupertinoTheme.of(context);
    return CupertinoTheme(
      data: theme.copyWith(
        textTheme: theme.textTheme.copyWith(
          actionTextStyle: theme.textTheme.actionTextStyle.copyWith(
            fontSize: tv ? 16 : 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      child: buttons,
    );
  }
}

/// 把 [KoyzeDialog.actionsAlignment]（MainAxisAlignment 语义）映射到 Wrap
/// 对齐——此前该字段声明了却没接线，动作区永远硬编码靠右。
WrapAlignment _wrapAlignment(MainAxisAlignment alignment) {
  return switch (alignment) {
    MainAxisAlignment.start => WrapAlignment.start,
    MainAxisAlignment.center => WrapAlignment.center,
    MainAxisAlignment.end => WrapAlignment.end,
    MainAxisAlignment.spaceBetween => WrapAlignment.spaceBetween,
    MainAxisAlignment.spaceEvenly => WrapAlignment.spaceEvenly,
    MainAxisAlignment.spaceAround => WrapAlignment.spaceAround,
  };
}

class _IconBadge extends StatelessWidget {
  const _IconBadge({required this.icon, this.compact = false});

  final Widget icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final extent = compact ? 32.0 : 42.0;
    return Container(
      width: extent,
      height: extent,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: accent.withValues(
          alpha: AppColors.isDark(context) ? 0.16 : 0.11,
        ),
        borderRadius: BorderRadius.circular(compact ? 10 : 14),
        border: Border.all(color: accent.withValues(alpha: 0.22)),
      ),
      child: IconTheme.merge(
        data: IconThemeData(color: accent, size: compact ? 17 : 22),
        child: icon,
      ),
    );
  }
}
