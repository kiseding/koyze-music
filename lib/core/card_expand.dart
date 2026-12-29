import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:koyze/core/theme/app_colors.dart';
import 'package:koyze/core/widgets/root_shell_layout.dart';
import 'package:transition_lab/transition_lab.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'motion/motion_tokens.dart';
import 'motion/transition_snapshot.dart';
import 'page_transition_style.dart';
import '../core/logging/app_log.dart';

/// 经典平推与卡片展开共用路由，仅锚点模式消费入口几何和快照。
typedef _ExpandOrigin = ({Rect rect, bool fromPopup, BorderRadius? radius});

_ExpandOrigin? _pendingOrigin;
ui.Image? _cardExpandSnapshot;
int _cardExpandCaptureGeneration = 0;

/// go_router 改栈时会重建整栈的 Page。每个 key 只在第一次出现时
/// 读取导航偏好和待消费的入口，避免祖先页面抢走子页面的来源。
final Map<LocalKey, PageTransitionStyle> _styleByPage = {};
final Map<LocalKey, _ExpandOrigin> _originByPage = {};
final Map<LocalKey, ui.Image> _expandSnapshotByPage = <LocalKey, ui.Image>{};
final Map<LocalKey, int> _expandGenerationByPage = <LocalKey, int>{};
final Map<LocalKey, GlobalKey> _expandSourceByPage = {};
GlobalKey? _pendingSourceKey;
int? _pendingCaptureGeneration;
LocalKey? _claimedCapturePage;

void _adoptExpandOrigin(ValueKey<String> pageKey, Rect? explicit) {
  final origin = explicit == null
      ? _pendingOrigin
      : (rect: explicit, fromPopup: false, radius: null);
  if (origin == null) return;
  _pendingOrigin = null;
  _claimedCapturePage = pageKey;
  final generation = _pendingCaptureGeneration;
  if (generation != null) {
    _expandGenerationByPage[pageKey] = generation;
    final sourceKey = _pendingSourceKey;
    if (sourceKey != null && !origin.fromPopup) {
      _expandSourceByPage[pageKey] = sourceKey;
    }
    _pendingSourceKey = null;
    _pendingCaptureGeneration = null;
  }
  _originByPage[pageKey] = origin;
}

void _adoptExpandSnapshot(ValueKey<String> pageKey, ui.Image? explicit) {
  final snapshot = explicit ?? _cardExpandSnapshot;
  _cardExpandSnapshot = null;
  if (snapshot == null) return;
  final previous = _expandSnapshotByPage[pageKey];
  if (previous != null && !identical(previous, snapshot)) {
    previous.dispose();
  }
  _expandSnapshotByPage[pageKey] = snapshot;
}

void _forgetExpandOrigin(LocalKey pageKey) {
  _styleByPage.remove(pageKey);
  _originByPage.remove(pageKey);
  _expandSourceByPage.remove(pageKey);
  _expandSnapshotByPage.remove(pageKey)?.dispose();
  _expandGenerationByPage.remove(pageKey);
  if (_claimedCapturePage == pageKey) _claimedCapturePage = null;
}

/// 丢弃一次待消费的展开原点。
///
/// 点击卡片时 [captureCardExpandOrigin] 会先写全局矩形/快照，等目标页的
/// pageBuilder 消费。若这一页选择不做卡片 morph，必须在这里清掉，
/// 否则这份几何会跟到下一张真正要展开的页面上，从错误的位置长出来。
void _dropPendingExpandOrigin(LocalKey pageKey) {
  _cardExpandCaptureGeneration++;
  _pendingCaptureGeneration = null;
  _pendingSourceKey = null;
  _claimedCapturePage = null;
  _pendingOrigin = null;
  _cardExpandSnapshot?.dispose();
  _cardExpandSnapshot = null;
  _originByPage.remove(pageKey);
  _expandSourceByPage.remove(pageKey);
  _expandSnapshotByPage.remove(pageKey)?.dispose();
}

/// 测试之间清掉按路由记住的展开原点，避免 key 撞车串数据。
@visibleForTesting
void debugResetCardExpandOrigins() {
  _cardExpandCaptureGeneration++;
  _cardExpandSnapshot?.dispose();
  _cardExpandSnapshot = null;
  _styleByPage.clear();
  _expandGenerationByPage.clear();
  _claimedCapturePage = null;
  _pendingCaptureGeneration = null;
  _pendingSourceKey = null;
  _expandSourceByPage.clear();
  _pendingOrigin = null;
  _originByPage.clear();
  for (final image in _expandSnapshotByPage.values) {
    image.dispose();
  }
  _expandSnapshotByPage.clear();
}

/// 当前返回转场的真实落点，从收拢开始隐藏，到转场结束恢复。
final ValueNotifier<bool> cardExpandSourceHidden = ValueNotifier<bool>(false);
GlobalKey? cardExpandHiddenKey;

/// 按源卡片 [GlobalKey] 隔离的显隐通知器，避免一次路由返回触发四页全部卡片重建。
final Expando<ValueNotifier<bool>> _sourceHiddenByKey =
    Expando<ValueNotifier<bool>>('cardExpandSourceHiddenByKey');
final Expando<ValueNotifier<double>> _sourceOpacityByKey =
    Expando<ValueNotifier<double>>('cardExpandSourceOpacityByKey');

ValueNotifier<double> _sourceOpacityNotifierFor(GlobalKey key) {
  return _sourceOpacityByKey[key] ??= ValueNotifier<double>(
    cardExpandSourceHidden.value && identical(cardExpandHiddenKey, key) ? 0 : 1,
  );
}

void _setSourceKeyHidden(GlobalKey key, bool hidden) {
  if (hidden) {
    cardExpandHiddenKey = key;
    cardExpandSourceHidden.value = true;
    _sourceHiddenByKey[key]?.value = true;
    _sourceOpacityNotifierFor(key).value = 0;
    return;
  }
  _sourceHiddenByKey[key]?.value = false;
  _sourceOpacityNotifierFor(key).value = 1;
  if (identical(cardExpandHiddenKey, key)) {
    cardExpandHiddenKey = null;
    cardExpandSourceHidden.value = false;
  }
}

/// Hides the exact captured source row during the closing morph.
///
/// The opacity lives outside the repaint boundary so a late visibility update
/// cannot invalidate the pixels that were captured for the morph.
class CardExpandSourceVisibility extends StatelessWidget {
  const CardExpandSourceVisibility({
    super.key,
    required this.sourceKey,
    this.borderRadius = BorderRadius.zero,
    required this.child,
  });

  final GlobalKey sourceKey;
  final BorderRadius borderRadius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: _sourceOpacityNotifierFor(sourceKey),
      builder: (context, opacity, child) {
        return Opacity(opacity: opacity, child: child);
      },
      child: child,
    );
  }
}

// 按压只改变绘制比例。入场和返回都使用中心点与未缩放的布局尺寸。
Rect? _anchorRect(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) {
    return null;
  }
  final localCenter = box.size.center(Offset.zero);
  final depth = context.findAncestorStateOfType<_PageDepthState>();
  final center =
      depth?.centerOf(box, localCenter) ?? box.localToGlobal(localCenter);
  if (!center.isFinite) return null;
  return Rect.fromCenter(
    center: center,
    width: box.size.width,
    height: box.size.height,
  );
}

/// 记录几何时就绑定来源，截图失败或只记录矩形也能找到返回目标。
void captureCardExpandRect(BuildContext context) {
  _pendingCaptureGeneration = ++_cardExpandCaptureGeneration;
  _claimedCapturePage = null;
  _cardExpandSnapshot?.dispose();
  _cardExpandSnapshot = null;
  _pendingSourceKey = null;
  _pendingOrigin = null;
  final rect = _anchorRect(context);
  if (rect == null) return;
  final key = context.widget.key;
  final source = context
      .findAncestorWidgetOfExactType<CardExpandSourceVisibility>();
  if (key is GlobalKey && source?.sourceKey == key) _pendingSourceKey = key;
  _pendingOrigin = (
    rect: rect,
    fromPopup: ModalRoute.of(context) is PopupRoute,
    radius: _pendingSourceKey == null ? null : source?.borderRadius,
  );
}

/// 几何同步捕获；过期 GPU 回读不能覆盖下一次点击的源卡片。
Future<void> captureCardExpandOrigin(BuildContext context) async {
  captureCardExpandRect(context);
  final captureGeneration = _cardExpandCaptureGeneration;
  final boundary = context.findRenderObject();
  if (activePageTransitionStyle == PageTransitionStyle.slidePush ||
      _pendingOrigin == null ||
      boundary is! RenderRepaintBoundary) {
    return;
  }
  try {
    // 按设备像素密度截图（封顶 2x），否则收拢成卡片后快照被插值放大、
    // 文字发虚。优先同步 GPU 纹理快照，避免异步回读与目标页首帧构建抢占 GPU。
    final dpr = (MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0).clamp(
      1.0,
      2.0,
    );
    ui.Image snapshot;
    if (boundary.runtimeType == RenderRepaintBoundary) {
      try {
        snapshot = boundary.toImageSync(pixelRatio: dpr);
      } catch (_) {
        snapshot = await boundary.toImage(pixelRatio: dpr);
      }
    } else {
      snapshot = await boundary.toImage(pixelRatio: dpr);
    }
    if (captureGeneration != _cardExpandCaptureGeneration) {
      snapshot.dispose();
      return;
    }
    final owner = _claimedCapturePage;
    if (owner != null && _expandGenerationByPage[owner] == captureGeneration) {
      _expandSnapshotByPage[owner]?.dispose();
      _expandSnapshotByPage[owner] = snapshot;
    } else if (_pendingCaptureGeneration == captureGeneration) {
      _cardExpandSnapshot?.dispose();
      _cardExpandSnapshot = snapshot;
    } else {
      snapshot.dispose();
    }
  } catch (error) {
    AppLog.instance.record(
      'card_expand',
      'GPU snapshot failed: $error',
      level: AppLogLevel.warning,
    );
    // GPU 快照偶发失败时仍使用几何转场，不能阻断导航。
  }
}

/// 消费并清空展开矩形；pageBuilder 中调用一次。
Rect? consumeCardExpandRect() {
  final rect = _pendingOrigin?.rect;
  _pendingOrigin = null;
  return rect;
}

ui.Image? consumeCardExpandSnapshot() {
  final snapshot = _cardExpandSnapshot;
  _cardExpandSnapshot = null;
  return snapshot;
}

/// 卡片拖拽关闭进度（0..1，1 = 完全收起成卡片）。
/// 仅作为 [EdgeSwipeDismiss] 未绑定会话时的回退（播放器、单测）。
/// 卡片展开页 / 整页右滑页必须用每条路由自己的 [_CardDismissSession]，
/// 否则下层透明页会跟着上层的关闭进度一起收拢，看起来像卡死。
final ValueNotifier<double> cardDismissProgress = ValueNotifier<double>(0);

/// 卡片拖动手势的水平位移（0..屏宽）。拖动中卡片左缘跟随该值，
/// 完全跟手；松手后由 _EdgeSwipeDismissState 的 settle 动画驱动归位。
final ValueNotifier<double> cardDismissOffset = ValueNotifier<double>(0);

/// 边缘拖动手势是否激活（拖动中或归位动画中）。
/// 全屏播放器等透明路由据此采用"卡片式"跟手 rect（随手指位移+收缩）。
bool edgeDragActive = false;

/// 拖拽/回弹动画接管期间，禁止路由动画继续参与过渡计算，
/// 否则 Navigator 反向动画会把已收拢的卡片先弹回全屏再关闭。
bool cardDismissLocked = false;

/// 单条可展开路由的关闭会话。叠在透明卡片页上的设置页必须各用各的，
/// 不能写进上面的全局 notifier。
class _CardDismissSession {
  final ValueNotifier<double> progress = ValueNotifier<double>(0);
  bool settlingOut = false;
  bool locked = false;
}

class _CardDismissScope extends InheritedWidget {
  const _CardDismissScope({required this.session, required super.child});

  final _CardDismissSession session;

  static _CardDismissSession? maybeOf(BuildContext context) {
    // 手势回调 / AnimatedBuilder 都可能读会话，不能用 dependOnInheritedWidget。
    return context.getInheritedWidgetOfExactType<_CardDismissScope>()?.session;
  }

  @override
  bool updateShouldNotify(_CardDismissScope oldWidget) =>
      oldWidget.session != session;
}

/// 普通子页与卡片共用入口。没有可用来源时仍按所选预设转场。
ExpandablePage expandablePage(
  ValueKey<String> pageKey,
  Widget child, {
  Rect? expandRect,
  ui.Image? expandSnapshot,
  bool fullWidthSwipe = false,
  bool expandFromCard = true,
  bool applyDesktopDensity = true,
}) {
  final style = _styleByPage.putIfAbsent(pageKey, () {
    final style = activePageTransitionStyle;
    if (style == PageTransitionStyle.anchorShrink && expandFromCard) {
      _adoptExpandOrigin(pageKey, expandRect);
      _adoptExpandSnapshot(pageKey, expandSnapshot);
    } else {
      _dropPendingExpandOrigin(pageKey);
    }
    return style;
  });
  return ExpandablePage._(
    key: pageKey,
    child: applyDesktopDensity
        ? DesktopSubpageDensityFrame(child: child)
        : child,
    fullWidthSwipe: fullWidthSwipe,
    style: style,
    origin: _originByPage[pageKey],
    returnSourceKey: _expandSourceByPage[pageKey],
  );
}

class ExpandablePage extends Page<Object?> {
  const ExpandablePage._({
    required super.key,
    required this.child,
    required this.fullWidthSwipe,
    required this.style,
    required this._origin,
    required this.returnSourceKey,
  });

  final Widget child;
  final bool fullWidthSwipe;
  final PageTransitionStyle style;
  final _ExpandOrigin? _origin;
  final GlobalKey? returnSourceKey;
  Rect? get sourceRect => _origin?.rect;
  bool get _anchor => style == PageTransitionStyle.anchorShrink;
  bool get _cardStack => style == PageTransitionStyle.cardStack;
  bool get _island => style == PageTransitionStyle.island;
  bool get opaque => !_anchor && !_cardStack && !_island && !fullWidthSwipe;
  bool get barrierDismissible => _anchor && sourceRect != null;
  Color get barrierColor => const Color(0x00000000);
  Duration get transitionDuration => effectsDuration(switch (style) {
    PageTransitionStyle.anchorShrink => ContainerTransformRoute.defaultDuration,
    PageTransitionStyle.cardStack => CardStackRoute.defaultDuration,
    PageTransitionStyle.island => IslandPageRoute.defaultDuration,
    PageTransitionStyle.slidePush => const Duration(milliseconds: 300),
  });
  Duration get reverseTransitionDuration => effectsDuration(switch (style) {
    PageTransitionStyle.anchorShrink =>
      ContainerTransformRoute.defaultReverseDuration,
    PageTransitionStyle.cardStack => CardStackRoute.defaultReverseDuration,
    PageTransitionStyle.island => IslandPageRoute.defaultReverseDuration,
    PageTransitionStyle.slidePush => const Duration(milliseconds: 260),
  });

  @override
  PageRoute<Object?> createRoute(BuildContext context) {
    // 桌面端不需要移动端页面转场动画：直切响应更干脆（全屏播放器走独立路由不受影响）。
    if (DesktopShellScope.isDesktopOf(context)) {
      return _DesktopInstantRoute(this);
    }
    return switch (style) {
      PageTransitionStyle.anchorShrink => _AnchorRoute(this),
      PageTransitionStyle.cardStack => _CardStackAppRoute(this),
      PageTransitionStyle.island => _IslandAppRoute(this),
      PageTransitionStyle.slidePush => _SlideRoute(this),
    };
  }
}

class _DesktopInstantRoute extends PageRoute<Object?> {
  _DesktopInstantRoute(ExpandablePage page) : super(settings: page);

  ExpandablePage get _page => settings as ExpandablePage;

  @override
  bool get opaque => true;

  @override
  bool get barrierDismissible => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => _page.child;

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}

const double kClosingCornerRadius = kTransitionClosingRadius;
const double _kSideRailUnderlayCornerRadius = 24.0;

bool _hasSideRailPane(BuildContext context) {
  final scope = SideRailTransitionScope.chromeOf(context);
  return scope != null && scope.fullRailWidth > 0;
}

/// 位移以左边缘为准，保证手指移动距离和页面位移相同。
Widget _slideSurface(BuildContext context, double t, Widget child) {
  final scale = 1 - 0.045 * t;
  final splitPane = _hasSideRailPane(context);
  // 竖屏下维持 45px 物理屏幕圆角；横屏分栏紧挨侧栏无物理黑框，圆角随位移
  // 从 24px 连续收敛到 0px，避免收尾瞬间由大圆角突变为直角。
  final double rawRadius = t <= 0
      ? 0.0
      : (splitPane
            ? (_kSideRailUnderlayCornerRadius * t.clamp(0.0, 1.0)) / scale
            : kClosingCornerRadius / scale);
  final radius = rawRadius <= 0
      ? BorderRadius.zero
      : BorderRadius.circular(rawRadius);
  final shadow = (t * 8).clamp(0.0, 1.0) * (1 - t);
  return FractionalTranslation(
    translation: Offset(t, 0),
    child: Transform.scale(
      alignment: Alignment.centerLeft,
      scale: scale,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            if (shadow > 0)
              BoxShadow(
                color: CupertinoColors.black.withValues(
                  alpha: (AppColors.isDark(context) ? 0.28 : 0.12) * shadow,
                ),
                blurRadius: 18,
                offset: const Offset(-4, 0),
              ),
          ],
        ),
        child: ClipRRect(
          key: const ValueKey('slide-page-window'),
          borderRadius: radius,
          clipBehavior: rawRadius <= 0 ? Clip.none : Clip.antiAliasWithSaveLayer,
          child: child,
        ),
      ),
    ),
  );
}

/// 被覆盖的路由只做景深缩放。测量返回落点时跳过这层临时变换。
class _PageDepth extends StatefulWidget {
  const _PageDepth({required this.progress, required this.child});
  final double progress;
  final Widget child;

  @override
  State<_PageDepth> createState() => _PageDepthState();
}

class _PageDepthState extends State<_PageDepth> {
  final _surface = GlobalKey();

  Offset centerOf(RenderBox box, Offset center) {
    final inner = _surface.currentContext?.findRenderObject();
    final outer = context.findRenderObject();
    if (inner is! RenderBox || outer is! RenderBox || !outer.hasSize) {
      return box.localToGlobal(center);
    }
    return outer.localToGlobal(box.localToGlobal(center, ancestor: inner));
  }

  @override
  Widget build(BuildContext context) {
    final depth = widget.progress.clamp(0.0, 1.0);
    final scale = 1 - 0.06 * depth;
    final splitPane = _hasSideRailPane(context);
    final targetRadius = splitPane
        ? _kSideRailUnderlayCornerRadius
        : kClosingCornerRadius;
    // 背景层圆角与景深缩放严格同步插值（0 ↔ targetRadius），
    // 回正到全屏最后一帧时平滑归零，消除大圆角突跳成直角的割裂感。
    final screenRadius = depth <= 0 ? 0.0 : targetRadius * depth;
    return Transform.scale(
      scale: scale,
      child: ClipRRect(
        key: const ValueKey('card-depth-window'),
        // 使用 saveLayer 隔离底页：顶栏 BackdropFilter / 液态玻璃才会被
        // 统一裁进圆角蒙版，不会在顶部两角漏出模糊灰色直角；静止态不裁剪。
        clipBehavior: screenRadius > 0 ? Clip.antiAliasWithSaveLayer : Clip.none,
        borderRadius: BorderRadius.circular(
          screenRadius > 0 ? screenRadius / scale : 0,
        ),
        child: ColoredBox(
          color: AppColors.scaffold(context),
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              color:
                  (AppColors.isDark(context)
                          ? CupertinoColors.black
                          : const Color(0xFF11131A))
                      .withValues(
                        alpha: (AppColors.isDark(context) ? 0.34 : 0.10) * depth,
                      ),
            ),
            child: RepaintBoundary(key: _surface, child: widget.child),
          ),
        ),
      ),
    );
  }
}

/// 侧滑始终包住整个转场。前景与底页共用展开进度，互不借用播放器的全局状态。
mixin _PageMotion on PageRoute<Object?> {
  ExpandablePage get _page => settings as ExpandablePage;
  final session = _CardDismissSession();
  double get openFraction;

  @override
  bool get allowSnapshotting => false;
  @override
  bool get opaque => _page.opaque;
  @override
  bool get barrierDismissible => _page.barrierDismissible;
  @override
  Color get barrierColor => _page.barrierColor;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;
  @override
  Duration get transitionDuration => _page.transitionDuration;
  @override
  Duration get reverseTransitionDuration => _page.reverseTransitionDuration;

  @override
  DelegatedTransitionBuilder get delegatedTransition => _background;

  Widget? _background(
    BuildContext context,
    Animation<double> primary,
    Animation<double> secondary,
    bool allowSnapshotting,
    Widget? child,
  ) {
    if (child == null) return null;
    // 底页含毛玻璃顶栏/底栏与迷你播放器，打开阶段位图化可避免每帧在
    // Clip.antiAliasWithSaveLayer 下重复采样模糊；锚点模式关闭时保持实时
    // 绘制，以便 CardExpandSourceVisibility 准确隐藏源行。
    final frozenChild = TransitionSnapshot(
      animations: [animation!],
      gestureProgress: session.progress,
      forwardOnly: this is _AnchorRoute,
      child: child,
    );
    return AnimatedBuilder(
      animation: Listenable.merge([animation!, session.progress]),
      child: frozenChild,
      builder: (context, child) => _PageDepth(
        // Hero 预布局临时将上层动画设为 1，底页须保持原尺寸。
        progress: offstage ? 0 : openFraction,
        child: child!,
      ),
    );
  }

  @override
  Simulation? createSimulation({required bool forward}) {
    if (!forward || transitionDuration <= Duration.zero) return null;
    return TransitionStart.deferredSimulation(transitionDuration);
  }

  @override
  TickerFuture didPush() {
    TransitionStart.hold();
    return super.didPush();
  }

  Widget withGesture(Widget transition) => _CardDismissScope(
    session: session,
    child: EdgeSwipeDismiss(
      fullWidthSwipe: _page.fullWidthSwipe,
      onDismissCommit: () => session.locked = true,
      child: transition,
    ),
  );

  Widget snapshot(Widget child) => TransitionSnapshot(
    animations: [animation!],
    gestureProgress: session.progress,
    child: child,
  );

  @override
  bool didPop(Object? result) {
    // 手势已收至终点时立即卸载，禁止 Navigator 再播一遍返回动画。
    if (session.locked) controller?.reverseDuration = Duration.zero;
    if (this is ContainerTransformRoute) {
      (this as ContainerTransformRoute<Object?>).markClosing();
    }
    if (this is IslandPageRoute) {
      (this as IslandPageRoute<Object?>).markClosing();
    }
    return super.didPop(result);
  }

  @override
  void dispose() {
    final key = _page.key;
    super.dispose();
    session.progress.dispose();
    if (key != null) _forgetExpandOrigin(key);
  }
}

/// 推送子页的右侧安全区包装：外层 `IndependentSideRail` 让 `Navigator` 铺满到屏幕右缘
/// 以消除模态遮罩和转场底幕的右缘白带，这里为推送子页本身消化右侧灵动岛安全区，
/// 使卡片和悬浮标题栏不被灵动岛裁切，而背景色无缝延展到屏边。
Widget _wrapSideRailTrailingSafeArea(BuildContext context, Widget child) {
  final trailing = SideRailTransitionScope.chromeOf(context)?.trailingSafeInset ?? 0;
  if (trailing <= 0) return child;
  final media = MediaQuery.of(context);
  final safeRight = media.padding.right > media.viewPadding.right
      ? media.padding.right
      : media.viewPadding.right;
  if (safeRight <= 0) return child;
  final inset = trailing < safeRight ? trailing : safeRight;
  return ColoredBox(
    color: AppColors.scaffold(context),
    child: Padding(
      padding: EdgeInsets.only(right: inset),
      child: MediaQuery(
        data: media.copyWith(
          size: Size(
            (media.size.width - inset).clamp(0.0, media.size.width),
            media.size.height,
          ),
          padding: media.padding.copyWith(right: 0),
          viewPadding: media.viewPadding.copyWith(right: 0),
        ),
        child: child,
      ),
    ),
  );
}

class _SlideRoute extends PageRoute<Object?> with _PageMotion {
  _SlideRoute(ExpandablePage page) : super(settings: page);
  late final CurvedAnimation _slide;

  @override
  void install() {
    super.install();
    _slide = CurvedAnimation(
      parent: TransitionStart.of(animation!),
      curve: MotionCurve.iosSpring,
      reverseCurve: MotionCurve.easeOut,
    );
  }

  @override
  double get openFraction => session.progress.value > 0
      ? 1 - session.progress.value
      : _slide.value.clamp(0.0, 1.0);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: _wrapSideRailTrailingSafeArea(context, _page.child),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => withGesture(
    AnimatedBuilder(
      animation: Listenable.merge([_slide, session.progress]),
      child: snapshot(child),
      builder: (context, child) =>
          _slideSurface(context, 1 - openFraction, child!),
    ),
  );

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }
}

class _AnchorRoute extends ContainerTransformRoute<Object?> with _PageMotion {
  _AnchorRoute(ExpandablePage page)
    : super(
        settings: page,
        builder: (context) => _wrapSideRailTrailingSafeArea(
          context,
          (ModalRoute.settingsOf(context)! as ExpandablePage).child,
        ),
        closingRadius: kClosingCornerRadius,
        windowKey: const ValueKey('card-reveal-window'),
        contentKey: const ValueKey('card-reveal-page'),
      );

  GlobalKey? _hiddenSource;
  ui.Image? _returnSnapshot;
  bool _visibilityUpdateQueued = false;

  @override
  ValueListenable<double> get dismissProgress => session.progress;

  @override
  Animation<double> get transitionAnimation => TransitionStart.of(animation!);

  @override
  Color backdropColor(BuildContext context) => AppColors.isDark(context)
      ? const Color(0x33000000)
      : const Color(0x1411131A);

  @override
  Color surfaceColor(BuildContext context) => AppColors.scaffold(context);

  @override
  BorderRadius frameCornerRadius(
    BuildContext context,
    double progress,
    bool closing,
  ) {
    if (_hasSideRailPane(context)) return BorderRadius.zero;
    return super.frameCornerRadius(context, progress, closing);
  }

  @override
  BorderRadius windowCornerRadius(
    BuildContext context,
    BorderRadius sourceRadius,
    double progress,
    bool closing,
  ) {
    if (!_hasSideRailPane(context)) {
      return super.windowCornerRadius(context, sourceRadius, progress, closing);
    }
    if (!closing) {
      return BorderRadius.lerp(sourceRadius, BorderRadius.zero, progress)!;
    }
    // 横屏分栏收拢：起手由 0px 平滑过渡到源卡片圆角，避免大圆角与直角间跳变。
    final cornerT = ((progress - 0.70) / 0.30).clamp(0.0, 1.0);
    return BorderRadius.lerp(sourceRadius, BorderRadius.zero, cornerT)!;
  }

  @override
  double sourceChildOpacity(double progress, bool closing) {
    return 1.0;
  }

  @override
  ContainerSource? sourceFor(BuildContext context, Size size, bool closing) {
    final origin = _page._origin;
    // 弹窗退出后原行已不存在，和无来源子页一样使用居中回退窗口。
    if (origin == null || (closing && origin.fromPopup)) return null;
    final key = _page.returnSourceKey;
    final live = closing && key != null ? _liveAnchor(key) : null;
    if (closing && key != null && live == null) return null;
    final global = live?.rect ?? origin.rect;
    // 原点使用全局坐标，横屏分栏内的 Navigator 可能有偏移。
    final surface = navigator?.overlay?.context.findRenderObject();
    final rect = surface is RenderBox && surface.hasSize
        ? Rect.fromPoints(
            surface.globalToLocal(global.topLeft),
            surface.globalToLocal(global.bottomRight),
          )
        : global;
    if (!rect.isFinite || rect.isEmpty || !rect.overlaps(Offset.zero & size)) {
      return null;
    }
    final radius = live?.radius ?? origin.radius ?? BorderRadius.circular(16);
    final ownsSource = closing && key != null && _hiddenSource == key;
    final image = ownsSource
        ? _returnSnapshot
        : _expandSnapshotByPage[_page.key];
    final matches =
        live == null ||
        (live.rect.size == origin.rect.size && live.radius == origin.radius);
    return (
      rect: rect,
      radius: radius,
      keepVisible: ownsSource,
      child: image == null || !matches
          ? null
          : RawImage(
              image: image,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.high,
            ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => withGesture(
    super.buildTransitions(
      context,
      animation,
      secondaryAnimation,
      snapshot(ColoredBox(color: surfaceColor(context), child: child)),
    ),
  );

  @override
  void install() {
    super.install();
    animation!.addStatusListener(_handleAnimationStatus);
    animation!.addListener(_syncSourceVisibility);
    session.progress.addListener(_syncSourceVisibility);
  }

  void _handleAnimationStatus(AnimationStatus _) => _syncSourceVisibility();

  void _syncSourceVisibility() {
    // Route events and gesture ticks normally run before build. Declarative
    // stack changes can also arrive during build; defer that notification.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_visibilityUpdateQueued) return;
      _visibilityUpdateQueued = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _visibilityUpdateQueued = false;
        if (navigator != null) _syncSourceVisibility();
      });
      return;
    }
    final status = animation?.status;
    final returning =
        status == AnimationStatus.reverse ||
        (status == AnimationStatus.completed && session.progress.value > 0);
    // 先确定由哪一层绘制，再同步切换源行；无快照时由详情窗口画到最后。
    final source = returning ? _page.returnSourceKey : null;
    if (source == null) {
      _restoreSource();
      return;
    }
    if (source != _hiddenSource) {
      _restoreSource();
      final anchor = _liveAnchor(source);
      if (anchor == null) return;
      // 横竖屏切换或列表重新排版后，旧快照已无法贴合新尺寸和圆角。
      final original = _originByPage[_page.key];
      if (original?.rect.size == anchor.rect.size &&
          original?.radius == anchor.radius) {
        _returnSnapshot = _expandSnapshotByPage[_page.key];
      }
      _hiddenSource = source;
      _setSourceKeyHidden(source, true);
    }
    // 退场全程保持来源行隐藏，由同一张快照完成视觉交接；路由销毁后
    // 再恢复实时来源，避免两份颜色和圆角在最后几帧叠加。
    _setSourceKeyHidden(source, true);
  }

  void _restoreSource() {
    _returnSnapshot = null;
    final source = _hiddenSource;
    _hiddenSource = null;
    if (source == null) return;
    void restore() {
      _setSourceKeyHidden(source, false);
    }

    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => restore());
    } else {
      restore();
    }
  }

  @override
  void dispose() {
    animation?.removeStatusListener(_handleAnimationStatus);
    animation?.removeListener(_syncSourceVisibility);
    session.progress.removeListener(_syncSourceVisibility);
    _restoreSource();
    super.dispose();
  }
}

class _CardStackAppRoute extends CardStackRoute<Object?> with _PageMotion {
  _CardStackAppRoute(ExpandablePage page)
    : super(
        settings: page,
        builder: (context) => _wrapSideRailTrailingSafeArea(
          context,
          (ModalRoute.settingsOf(context)! as ExpandablePage).child,
        ),
        radius: kClosingCornerRadius,
        coveredScale: 0.94,
        coveredOverlayColor: const Color(0x66000000),
      );

  @override
  Color underlayBackdropColor(BuildContext context) =>
      AppColors.scaffold(context);

  @override
  Color resolvedCoveredOverlayColor(BuildContext context) =>
      AppColors.isDark(context)
      ? const Color(0x66000000)
      : const Color(0x1A11131A);

  @override
  double underlayCornerRadius(BuildContext context, double depth) {
    if (depth <= 0) return 0.0;
    final target = _hasSideRailPane(context)
        ? _kSideRailUnderlayCornerRadius
        : kClosingCornerRadius;
    return target * depth.clamp(0.0, 1.0);
  }

  @override
  double cardCornerRadius(BuildContext context, double away) {
    if (away <= 0) return 0.0;
    if (_hasSideRailPane(context)) {
      return _kSideRailUnderlayCornerRadius * away.clamp(0.0, 1.0);
    }
    return super.cardCornerRadius(context, away);
  }

  @override
  ValueListenable<double> get dismissProgress => session.progress;

  @override
  Animation<double> get transitionAnimation => TransitionStart.of(animation!);

  @override
  DelegatedTransitionBuilder get delegatedTransition =>
      (context, primary, secondary, allowSnapshotting, child) =>
          super.buildUnderlayTransition(
            context,
            primary,
            TransitionStart.of(secondary),
            allowSnapshotting,
            child == null
                ? null
                : TransitionSnapshot(
                    animations: [secondary],
                    gestureProgress: session.progress,
                    child: child,
                  ),
          );

  @override
  double get openFraction => session.progress.value > 0
      ? 1 - session.progress.value
      : transitionAnimation.value.clamp(0.0, 1.0);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => withGesture(
    super.buildTransitions(
      context,
      animation,
      secondaryAnimation,
      snapshot(ColoredBox(color: AppColors.scaffold(context), child: child)),
    ),
  );
}

class _IslandAppRoute extends IslandPageRoute<Object?> with _PageMotion {
  _IslandAppRoute(ExpandablePage page)
    : super(
        settings: page,
        builder: (context) => _wrapSideRailTrailingSafeArea(
          context,
          (ModalRoute.settingsOf(context)! as ExpandablePage).child,
        ),
        cornerRadius: kClosingCornerRadius,
        coveredScale: 0.94,
        coveredOverlayColor: const Color(0x66000000),
      );

  @override
  Color underlayBackdropColor(BuildContext context) =>
      AppColors.scaffold(context);

  @override
  Color resolvedCoveredOverlayColor(BuildContext context) =>
      AppColors.isDark(context)
      ? const Color(0x66000000)
      : const Color(0x1A11131A);

  @override
  Color islandBackdropColor(BuildContext context) => AppColors.isDark(context)
      ? const Color(0x47000000)
      : const Color(0x1411131A);

  @override
  double underlayCornerRadius(BuildContext context, double depth) {
    if (depth <= 0) return 0.0;
    final target = _hasSideRailPane(context)
        ? _kSideRailUnderlayCornerRadius
        : kClosingCornerRadius;
    return target * depth.clamp(0.0, 1.0);
  }

  @override
  double islandWindowCornerRadius(
    BuildContext context,
    double progress,
    bool closing,
  ) {
    if (!_hasSideRailPane(context)) {
      return super.islandWindowCornerRadius(context, progress, closing);
    }
    final remaining = (1.0 - progress).clamp(0.0, 1.0);
    return _kSideRailUnderlayCornerRadius * remaining;
  }

  @override
  ValueListenable<double> get dismissProgress => session.progress;

  @override
  Animation<double> get transitionAnimation => TransitionStart.of(animation!);

  @override
  DelegatedTransitionBuilder get delegatedTransition =>
      (context, primary, secondary, allowSnapshotting, child) =>
          super.buildUnderlayTransition(
            context,
            primary,
            TransitionStart.of(secondary),
            allowSnapshotting,
            child == null
                ? null
                : TransitionSnapshot(
                    animations: [secondary],
                    gestureProgress: session.progress,
                    child: child,
                  ),
          );

  @override
  double get openFraction => session.progress.value > 0
      ? 1 - session.progress.value
      : transitionAnimation.value.clamp(0.0, 1.0);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => withGesture(
    super.buildTransitions(
      context,
      animation,
      secondaryAnimation,
      snapshot(ColoredBox(color: AppColors.scaffold(context), child: child)),
    ),
  );
}

/// 从屏幕左缘右滑关闭当前页面。只在边缘窄条接管手势，避免影响页面
/// 内的横向列表、播放器 PageView 和主 Tab 滑动。
///
/// 所有平台都走这一套自绘手势，不再区分“iOS 交给系统”。
///
/// 这里曾经按“不透明路由 = iOS 系统手势可用”跳过自绘手势，前提不成立：
/// 系统左缘返回是由 `CupertinoPageTransitionsBuilder`（`CupertinoPageRoute`
/// 在 iOS 上默认用它）注入的 `_CupertinoBackGestureDetector`，而本文件的
/// `_PageMotion` 是自定义 `PageRoute` 并且重写了 `buildTransitions`，
/// 根本没有任何组件给它装系统手势。于是“不透明 + iOS”的页面两头落空：
/// 系统手势不存在，自绘手势又被自己关掉——表现为设置里点进去的均衡器、
/// 同步、统计等页面完全没法右滑返回。
/// - 透明路由（卡片展开页/播放器）：只发布 [progress]（跟手驱动
///   内层 morph），不叠加外层 transform——否则内容缩放与外层矩形
///   裁剪两条曲线打架，出现"与卡片同缩程度不一致的浮动层"。
class EdgeSwipeDismiss extends StatefulWidget {
  const EdgeSwipeDismiss({
    super.key,
    required this.child,
    this.progress,
    this.onDismissCommit,
    this.invertProgress = false,
    this.fullWidthSwipe = false,
    this.bypassOnLandscape = false,
    this.landscapeLayout = false,
  });

  final Widget child;

  /// 拖动进度发布目标（1 = 完全收拢）。卡片页默认全局卡片进度，
  /// 播放器传入全屏播放器路由进度。
  final ValueNotifier<double>? progress;

  /// 收拢完成后、关闭路由前的回调（宿主在此锁定反向动画接管）。
  final VoidCallback? onDismissCommit;

  /// 目标进度语义是否反转：播放器路由进度是"1=全屏、0=收拢"，
  /// 与拖动进度（0=起点、1=拖满）相反，必须取反才能让封面
  /// 从全屏随手指逐渐变小，而不是按下瞬间跳到迷你形态。
  final bool invertProgress;

  /// 整页右滑返回（用于无横向滚动内容的页面，如榜单设置）。
  /// 默认只接管左缘窄条，避免与页面内横向列表/PageView 冲突。
  final bool fullWidthSwipe;

  /// 横屏播放器不需要透明 morph / 边缘包装，避免 Android 合成器把
  /// 路由背景留在内容之上。
  final bool bypassOnLandscape;
  final bool landscapeLayout;

  @override
  State<EdgeSwipeDismiss> createState() => _EdgeSwipeDismissState();
}

class _EdgeSwipeDismissState extends State<EdgeSwipeDismiss>
    with SingleTickerProviderStateMixin {
  bool _tracking = false;
  double _drag = 0;

  // 水平位移仅决定收拢进度，窗口位置由路由统一计算。
  double _morph = 0;
  _CardDismissSession? _session;
  ModalRoute<Object?>? _route;
  late ValueNotifier<double> _progress;
  late final AnimationController _settleController;
  CurvedAnimation? _settleCurved;
  AnimationStatusListener? _activeSettleListener;
  Animation<double>? _dragAnimation;
  Animation<double>? _morphAnimation;
  int _settleGeneration = 0;

  @override
  void initState() {
    super.initState();
    _progress = widget.progress ?? cardDismissProgress;
    _settleController = AnimationController(vsync: this)
      ..addListener(() {
        final drag = _dragAnimation;
        if (drag != null && mounted) {
          setState(() => _drag = drag.value);
        }
        final morph = _morphAnimation;
        if (morph != null) {
          _morph = morph.value;
        }
        _syncProgress();
      });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _session = _CardDismissScope.maybeOf(context);
    _route = ModalRoute.of(context);
    if (widget.progress == null) {
      _progress = _session?.progress ?? cardDismissProgress;
    }
  }

  /// 拖动期间让下层页面参与绘制。
  ///
  /// 不透明路由稳定后 `overlayEntries.first.opaque == true`，Overlay 会跳过
  /// 它下面所有条目——页面往右滑时腾出来的那块区域只能看到窗口底色（黑）。
  /// 开始拖动时临时置为 false，松手归位后恢复；只在手势进行中付这份
  /// 绘制开销，平时仍然只画最上面一页。
  ///
  /// [painted] 为 false 时不强行恢复：正在关闭的路由会被 Flutter 自己的
  /// 状态回调置成 false，抢回来反而会让它重新盖住下层。
  void _setUnderlyingPainted(bool painted) {
    final route = _route;
    if (route == null || !route.opaque) return;
    final entries = route.overlayEntries;
    if (entries.isEmpty) return;
    final entry = entries.first;
    if (painted) {
      if (entry.opaque) entry.opaque = false;
      return;
    }
    final animation = route.animation;
    if (animation != null && animation.status != AnimationStatus.completed) {
      return;
    }
    if (!entry.opaque) entry.opaque = true;
  }

  @override
  void dispose() {
    if (_activeSettleListener != null) {
      _settleController.removeStatusListener(_activeSettleListener!);
      _activeSettleListener = null;
    }
    _settleCurved?.dispose();
    _settleCurved = null;
    final progress = _progress;
    if (_session == null && progress.value != 0) {
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (progress.value != 0) progress.value = 0;
        });
      } else {
        progress.value = 0;
      }
    }
    if (_session == null) {
      cardDismissOffset.value = 0;
      edgeDragActive = false;
      // 整页拖动退出需清锁，
      // 否则一次手势退出后后续按钮/手势退出都会被当成已收拢而跳过动画。
      if (widget.fullWidthSwipe) cardDismissLocked = false;
    }
    _settleController.dispose();
    super.dispose();
  }

  // 把当前形态进度发布给过渡层（跟手驱动矩形 morph）。
  void _syncProgress() {
    _progress.value = widget.invertProgress ? 1 - _morph : _morph;
    if (_session == null) {
      final dragging = _drag > 0 || _morph > 0;
      cardDismissOffset.value = _drag;
      edgeDragActive = dragging;
    }
  }

  void _setLocked(bool value) {
    final session = _session;
    if (session != null) {
      session.locked = value;
    } else {
      cardDismissLocked = value;
    }
  }

  void _setDragActive(bool value) {
    if (_session == null) edgeDragActive = value;
  }

  void _settleTo({
    required double targetDrag,
    required double targetMorph,
    required Duration duration,
    double velocityPx = 0,
    double totalSpan = 0,
    VoidCallback? onStart,
    required VoidCallback onComplete,
  }) {
    final settleGeneration = ++_settleGeneration;
    _session?.settlingOut = targetMorph == 1;
    if (_activeSettleListener != null) {
      _settleController.removeStatusListener(_activeSettleListener!);
      _activeSettleListener = null;
    }
    _settleCurved?.dispose();
    var effectiveDuration = duration;
    if (totalSpan > 0 && duration > Duration.zero) {
      final remaining = (targetDrag - _drag).abs();
      final ratio = (remaining / totalSpan).clamp(0.25, 1.0);
      final speedBoost = velocityPx.abs() > 700
          ? (700 / velocityPx.abs()).clamp(0.55, 1.0)
          : 1.0;
      effectiveDuration = Duration(
        milliseconds: (duration.inMilliseconds * ratio * speedBoost).round(),
      );
    }
    _settleController
      ..stop()
      ..duration = motionDuration(context, effectiveDuration);
    final curved = _settleCurved = CurvedAnimation(
      parent: _settleController,
      curve: _route is _AnchorRoute
          ? Curves.easeOutCubic
          : MotionCurve.iosSpring,
    );
    _dragAnimation = Tween<double>(
      begin: _drag,
      end: targetDrag,
    ).animate(curved);
    _morphAnimation = Tween<double>(
      begin: _morph,
      end: targetMorph,
    ).animate(curved);
    onStart?.call();
    void settleListener(AnimationStatus status) {
      if (status != AnimationStatus.completed ||
          settleGeneration != _settleGeneration) {
        if (status == AnimationStatus.completed) {
          _settleController.removeStatusListener(settleListener);
          if (identical(_activeSettleListener, settleListener)) {
            _activeSettleListener = null;
          }
        }
        return;
      }
      _settleController.removeStatusListener(settleListener);
      if (identical(_activeSettleListener, settleListener)) {
        _activeSettleListener = null;
      }
      // 0 时长动画会在 forward() 内同步完成；先清理全局手势状态，
      // 否则透明播放器会一直被当成“正在收起”，只显示半透明遮罩。
      _syncProgress();
      onComplete();
    }

    _activeSettleListener = settleListener;
    _settleController.addStatusListener(settleListener);
    _settleController.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final landscape =
        widget.landscapeLayout ||
        MediaQuery.orientationOf(context) == Orientation.landscape ||
        width > MediaQuery.sizeOf(context).height ||
        View.of(context).physicalSize.width >
            View.of(context).physicalSize.height;
    if (widget.bypassOnLandscape && landscape) {
      return widget.child;
    }
    final route = ModalRoute.of(context);
    final opaqueRoute = route?.opaque ?? true;
    final ios = defaultTargetPlatform == TargetPlatform.iOS;
    // expandablePage 自行驱动页面快照，播放器等透明路由也有自己的动效。
    final page = _session != null || !opaqueRoute
        ? widget.child
        : _slideSurface(context, _morph, widget.child);
    return Stack(
      fit: StackFit.expand,
      children: [
        page,
        Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          // 左缘生效区与 iOS 系统手势区（约 20pt）相比略宽，提高触发
          // 成功率；页面无横向滚动内容时可整页右滑返回。
          right: widget.fullWidthSwipe ? 0 : null,
          width: widget.fullWidthSwipe ? null : (ios ? 40.0 : 32.0),
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            // 识别水平拖动后补上触摸阈值内的距离，不让页面始终落后一截。
            dragStartBehavior: DragStartBehavior.down,
            onHorizontalDragStart: (details) {
              if (_session?.settlingOut == true ||
                  (_route != null && !_route!.canPop)) {
                return;
              }
              if (_session != null && _route?.popGestureEnabled != true) return;
              _settleController.stop();

              _tracking = true;
              _setDragActive(true);
              _setUnderlyingPainted(true);
            },
            onHorizontalDragUpdate: (details) {
              if (!_tracking) return;
              if (_session?.settlingOut == true ||
                  (_route != null && !_route!.canPop)) {
                return;
              }
              if (details.delta.dx <= 0 && _drag <= 0) return;
              final max = MediaQuery.sizeOf(context).width;
              if (max <= 0) return;
              setState(() {
                _drag = (_drag + details.delta.dx).clamp(0.0, max);
                _morph = (_drag / max).clamp(0.0, 1.0);
              });
              _syncProgress();
            },
            onHorizontalDragEnd: (details) {
              if (!_tracking) return;
              _tracking = false;
              if (_session?.settlingOut == true ||
                  (_route != null && !_route!.canPop)) {
                return;
              }
              final velocity = details.primaryVelocity ?? 0;
              if (velocity > 700 || (velocity > -700 && _drag > width * 0.22)) {
                // 从按住的进度继续到终点，完成后只移除一次路由。
                _settleTo(
                  targetDrag: width,
                  targetMorph: 1,
                  duration: _route is _AnchorRoute
                      ? ContainerTransformRoute.defaultReverseDuration
                      : MotionDuration.normal,
                  velocityPx: velocity,
                  totalSpan: width,
                  onComplete: () {
                    if (_session != null && _route?.isCurrent != true) return;
                    widget.onDismissCommit?.call();
                    unawaited(
                      Navigator.of(context).maybePop().then((popped) {
                        // 若目标页通过 PopScope 拦截了返回，解锁并柔和弹回原位，
                        // 避免页面永久卡在屏幕外不可见。
                        if (mounted && (!popped || _route?.isCurrent == true)) {
                          _setLocked(false);
                          _settleTo(
                            targetDrag: 0,
                            targetMorph: 0,
                            duration: MotionDuration.micro,
                            totalSpan: width,
                            onComplete: () => _setUnderlyingPainted(false),
                          );
                        }
                      }),
                    );
                  },
                );
              } else {
                _settleTo(
                  targetDrag: 0,
                  targetMorph: 0,
                  duration: MotionDuration.micro,
                  velocityPx: velocity,
                  totalSpan: width,
                  onComplete: () {
                    _setLocked(false);
                    _setUnderlyingPainted(false);
                  },
                );
              }
            },
            onHorizontalDragCancel: () {
              if (!_tracking) return;
              _tracking = false;
              if (_session?.settlingOut == true) return;
              if (_drag <= 0 && _morph <= 0) {
                _setDragActive(false);
                _setUnderlyingPainted(false);
                return;
              }
              _settleTo(
                targetDrag: 0,
                targetMorph: 0,
                duration: MotionDuration.micro,
                totalSpan: width,
                onComplete: () {
                  _setLocked(false);
                  _setUnderlyingPainted(false);
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

// 列表缓存区的行仍可能挂载，不能朝已经滚出视口的行收拢。
({Rect rect, BorderRadius radius})? _liveAnchor(GlobalKey key) {
  final context = key.currentContext;
  if (context == null || !context.mounted) return null;
  final rect = _anchorRect(context);
  if (rect == null) return null;
  final source = context
      .findAncestorWidgetOfExactType<CardExpandSourceVisibility>();
  if (source?.sourceKey != key) return null;
  final view = View.of(context);
  if (!rect.overlaps(
    Offset.zero & (view.physicalSize / view.devicePixelRatio),
  )) {
    return null;
  }
  final viewport = RenderAbstractViewport.maybeOf(context.findRenderObject());
  if (viewport != null && viewport.attached) {
    final bounds = MatrixUtils.transformRect(
      viewport.getTransformTo(null),
      viewport.paintBounds,
    );
    if (!rect.overlaps(bounds)) return null;
  }
  return (rect: rect, radius: source!.borderRadius);
}
