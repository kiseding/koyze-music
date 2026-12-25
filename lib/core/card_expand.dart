import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:koyze/core/theme/app_colors.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';
import 'motion/motion_tokens.dart';
import 'motion/transition_snapshot.dart';
import 'page_transition_style.dart';
import '../core/logging/app_log.dart';

/// 经典平推与卡片展开共用路由，仅锚点模式消费入口几何和快照。
typedef _ExpandOrigin = ({Rect rect, bool fromPopup, BorderRadius? radius});

_ExpandOrigin? _pendingOrigin;
ui.Image? _cardExpandSnapshot;
int _cardExpandCaptureGeneration = 0;

/// go_router 每次改栈都会重跑 pageBuilder，[consumeCardExpandRect] 又是
/// 一次性的。同一条路由（同一个 [Page.key]）必须记住第一次吃到的源矩形，
/// 否则从叠在上面的设置页返回后会变成不透明普通页：卡片 morph 没了，
/// 自绘右滑也没了（[_CardExpandRoute] 并没有 iOS 系统返回手势）。
final Map<LocalKey, _ExpandOrigin> _originByPage = {};
final Map<LocalKey, ui.Image> _expandSnapshotByPage = <LocalKey, ui.Image>{};
final Map<LocalKey, int> _expandGenerationByPage = <LocalKey, int>{};
final Map<LocalKey, GlobalKey> _expandSourceByPage = {};
GlobalKey? _pendingSourceKey;
int? _pendingCaptureGeneration;
LocalKey? _claimedCapturePage;

/// 已经建过一次的页面。改栈时整栈的 pageBuilder 都会重跑，祖先页重跑时
/// 不能把这次 push 新记录的原点抢走——否则真正被 push 的那一页永远拿不到
/// 源矩形，只能退化成横向滑入。层级越深越明显：设置 → 本地音乐 → 文件管理
/// 的第三层就是这样。所以只有 [Page.key] 第一次出现才有资格消费。
final Set<LocalKey> _expandPageSeen = <LocalKey>{};

_ExpandOrigin? _adoptExpandOrigin(ValueKey<String> pageKey, Rect? explicit) {
  final origin = explicit == null
      ? _pendingOrigin
      : (rect: explicit, fromPopup: false, radius: null);
  if (origin == null) return _originByPage[pageKey];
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
  return origin;
}

ui.Image? _adoptExpandSnapshot(ValueKey<String> pageKey, ui.Image? explicit) {
  final snapshot = explicit ?? _cardExpandSnapshot;
  _cardExpandSnapshot = null;
  if (snapshot == null) return _expandSnapshotByPage[pageKey];
  final previous = _expandSnapshotByPage[pageKey];
  if (previous != null && !identical(previous, snapshot)) {
    previous.dispose();
  }
  _expandSnapshotByPage[pageKey] = snapshot;
  return snapshot;
}

void _forgetExpandOrigin(LocalKey pageKey) {
  _expandPageSeen.remove(pageKey);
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
  _expandPageSeen.clear();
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

ValueNotifier<bool> _sourceHiddenNotifierFor(GlobalKey key) {
  return _sourceHiddenByKey[key] ??= ValueNotifier<bool>(
    cardExpandSourceHidden.value && identical(cardExpandHiddenKey, key),
  );
}

void _setSourceKeyHidden(GlobalKey key, bool hidden) {
  if (hidden) {
    cardExpandHiddenKey = key;
    cardExpandSourceHidden.value = true;
    _sourceHiddenByKey[key]?.value = true;
    return;
  }
  _sourceHiddenByKey[key]?.value = false;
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
    return ValueListenableBuilder<bool>(
      valueListenable: _sourceHiddenNotifierFor(sourceKey),
      builder: (context, hidden, child) {
        return Opacity(opacity: hidden ? 0 : 1, child: child);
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
    // 文字发虚。
    final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 1.0;
    final snapshot = await boundary.toImage(pixelRatio: dpr.clamp(1.0, 2.0));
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
  final ValueNotifier<double> offset = ValueNotifier<double>(0);
  // 一次返回只选择一次快照。晚到的回读留给取消后的下一次返回。
  ui.Image? returnSnapshot;
  // 松手后从最后一次手指位置开始交接。
  final landing = ValueNotifier<double>(0);
  double? releaseDx;
  bool locked = false;
  bool dragActive = false;

  Animation<double>? _curvedParent;
  bool? _curvedExpanding;
  CurvedAnimation? _curved;

  CurvedAnimation curvedFor(
    Animation<double> parent, {
    required bool expanding,
  }) {
    if (identical(_curvedParent, parent) &&
        _curvedExpanding == expanding &&
        _curved != null) {
      return _curved!;
    }
    _curved?.dispose();
    _curvedParent = parent;
    _curvedExpanding = expanding;
    // 卡片展开沿用 easeOutCubic + 线性反向以保证均匀收拢；普通横滑页拆分为
    // iOS 惯性入场 + 柔和减速退场，告别生硬匀速撞出屏幕边缘。
    return _curved = CurvedAnimation(
      parent: parent,
      curve: expanding ? Curves.easeOutCubic : MotionCurve.iosSpring,
      reverseCurve: expanding ? Curves.linear : MotionCurve.easeOut,
    );
  }

  void dispose() {
    _curved?.dispose();
    _curved = null;
    _curvedParent = null;
    _curvedExpanding = null;
    progress.dispose();
    offset.dispose();
    landing.dispose();
  }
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

/// 二级页统一转场：经典平推，或在锚点模式下从来源展开。
/// 页面级动画只允许出现在 PlayerScreen 内部，由 player_expand_test
/// 文本守卫校验，因此这里不使用标准 Transition 封装组件。
CustomTransitionPage<Object?> expandablePage(
  ValueKey<String> pageKey,
  Widget child, {
  Rect? expandRect,
  ui.Image? expandSnapshot,
  bool fullWidthSwipe = false,
  bool expandFromCard = true,
}) {
  // 只有第一次出现的页面（这次真正被 push 的那一页）才消费原点；
  // 祖先页在改栈时也会重跑 pageBuilder，它们只认自己记住的那一份。
  final firstBuild = _expandPageSeen.add(pageKey);
  final _ExpandOrigin? origin;
  if (expandFromCard &&
      (!firstBuild ||
          activePageTransitionStyle == PageTransitionStyle.anchorShrink)) {
    origin = firstBuild
        ? _adoptExpandOrigin(pageKey, expandRect)
        : _originByPage[pageKey];
    expandSnapshot = firstBuild
        ? _adoptExpandSnapshot(pageKey, expandSnapshot)
        : _expandSnapshotByPage[pageKey];
  } else {
    // 该页明确不做卡片 morph。仍然要把点击时记下的原点丢掉，
    // 否则这张矩形会残留给下一个真正想从卡片展开的页面。
    if (firstBuild) _dropPendingExpandOrigin(pageKey);
    origin = null;
    expandSnapshot = null;
  }
  final sourceRect = origin?.rect;
  final slideOut = origin?.fromPopup ?? false;
  final sourceSnapshot = expandSnapshot;
  final expanding = sourceRect != null;
  return _CardExpandPage(
    key: pageKey,
    returnSourceKey: expanding ? _expandSourceByPage[pageKey] : null,
    // 普通页（无卡片展开）保持不透明：稳定状态下只画最上面一页，下层
    // 页面不参与绘制。左缘手势开始时 [EdgeSwipeDismiss] 会临时把这条
    // 路由的 overlay 条目改成非不透明，让页面往右滑时露出真正的下层
    // 页面而不是窗口底色，松手归位后再恢复。
    // 卡片展开页必须透明才能透视下层做矩形 morph。
    // 整页右滑页也必须透明，飞入/飞出时才能实时露出下层页面。
    opaque: !expanding && !fullWidthSwipe,
    barrierDismissible: expanding,
    barrierColor: const Color(0x00000000),
    // 卡片容器转场保持紧凑节奏；普通横滑页入场 300ms 柔和缓出、退场 260ms 利落收尾。
    transitionDuration: effectsDuration(
      Duration(
        milliseconds: expanding
            ? MotionDuration.container.inMilliseconds - 100
            : 300,
      ),
    ),
    reverseTransitionDuration: effectsDuration(
      Duration(
        milliseconds: expanding && !slideOut
            ? MotionDuration.normal.inMilliseconds - 100
            : 260,
      ),
    ),
    child: child,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final session = _CardDismissScope.maybeOf(context);
      final dismissProgress = session?.progress ?? cardDismissProgress;
      final dismissOffset = session?.offset ?? cardDismissOffset;
      // 普通滑入页的动画起点推迟到页面首帧画完之后：首帧要构建、布局整页，
      // 页面重的时候那几十毫秒会直接算进动画，第一帧就跳过去一大截，观感
      // 就是「点下去卡一下才开始滑」。卡片 morph 有自己的矩形节奏，不动它。
      //
      // 卡片 morph 反向保持线性（配合按尺寸交棒）；普通横滑页走柔和减速退场。
      final parentAnimation = expanding
          ? animation
          : TransitionStart.of(animation);
      final curved =
          session?.curvedFor(parentAnimation, expanding: expanding) ??
          CurvedAnimation(
            parent: parentAnimation,
            curve: expanding ? Curves.easeOutCubic : MotionCurve.iosSpring,
            reverseCurve: expanding ? Curves.linear : MotionCurve.easeOut,
          );
      final Widget transition;
      if (expanding) {
        transition = _CardRevealTransition(
          animation: curved,
          sourceGlobalRect: sourceRect,
          sourceRadius: origin?.radius,
          slideOut: slideOut,
          sourceSnapshot: sourceSnapshot,
          returnSourceKey: _expandSourceByPage[pageKey],
          child: child,
        );
      } else {
        transition = AnimatedBuilder(
          animation: Listenable.merge([curved, dismissProgress, dismissOffset]),
          child: _pageSnapshot(animation, child, dismissProgress),
          builder: (context, child) {
            final dragging = session?.dragActive ?? edgeDragActive;
            final locked = session?.locked ?? cardDismissLocked;
            final t = dragging || locked || dismissProgress.value > 0
                ? dismissProgress.value
                : 1 - curved.value;
            return _slideSurface(context, t.clamp(0.0, 1.0), child!);
          },
        );
      }
      return EdgeSwipeDismiss(
        fullWidthSwipe: fullWidthSwipe,
        // 收拢成型后锁定本路由的反向动画，pop 后不会弹回全屏再收一遍。
        onDismissCommit: () {
          final current = _CardDismissScope.maybeOf(context);
          if (current != null) {
            current.locked = true;
          } else {
            cardDismissLocked = true;
          }
        },
        child: transition,
      );
    },
  );
}

const double kClosingCornerRadius = kTransitionClosingRadius;

/// 位移以左边缘为准，保证手指移动距离和页面位移相同。
Widget _slideSurface(BuildContext context, double t, Widget child) {
  final scale = 1 - 0.045 * t;
  // 在缩放前补偿圆角，绘制出来的半径始终是 36 个逻辑像素。
  final radius = t == 0
      ? BorderRadius.zero
      : BorderRadius.circular(kClosingCornerRadius / scale);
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
          clipBehavior: t == 0 ? Clip.none : Clip.antiAlias,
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
    final depth = widget.progress;
    return ColoredBox(
      color: AppColors.scaffold(context),
      child: Transform.scale(
        scale: 1 - 0.06 * depth,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(kClosingCornerRadius * depth),
          child: RepaintBoundary(key: _surface, child: widget.child),
        ),
      ),
    );
  }
}

/// 转场期间用位图代替实时页面。
///
/// 位移每帧都在变，实时页面就要跟着整页重画：列表文字、封面、顶栏磨砂
/// 全在里面。换成位图后每帧只剩一次贴图，页面多复杂都一样快。
Widget _pageSnapshot(
  Animation<double> animation,
  Widget child,
  ValueNotifier<double> gestureProgress,
) => TransitionSnapshot(
  animations: <Animation<double>>[animation],
  gestureProgress: gestureProgress,
  child: child,
);

class _CardExpandPage extends CustomTransitionPage<Object?> {
  const _CardExpandPage({
    required super.key,
    required super.child,
    required super.transitionsBuilder,
    required super.opaque,
    required super.barrierDismissible,
    required this.returnSourceKey,
    super.barrierColor,
    super.transitionDuration,
    super.reverseTransitionDuration,
  });

  final GlobalKey? returnSourceKey;

  @override
  Route<Object?> createRoute(BuildContext context) =>
      _CardExpandRoute(page: this);
}

/// 卡片页路由：视觉收拢完成（cardDismissLocked）后再 pop 时，反向动画
/// 清零——路由与屏障立即移除，源卡片无需等一段不可见的过渡时间才能点击。
class _CardExpandRoute extends PageRoute<Object?> {
  _CardExpandRoute({required _CardExpandPage page}) : super(settings: page);

  _CardExpandPage get _page => settings as _CardExpandPage;

  final _CardDismissSession session = _CardDismissSession();
  GlobalKey? _hiddenSource;
  bool _visibilityUpdateQueued = false;

  // 由上层路由提供下层动效，根页面和多级子页面都能跟随同一次手势。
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
    final expanding = _originByPage.containsKey(_page.key);
    final parent = animation!;
    final curved = session.curvedFor(
      expanding ? parent : TransitionStart.of(parent),
      expanding: expanding,
    );
    return AnimatedBuilder(
      animation: Listenable.merge([curved, session.progress, session.landing]),
      child: child,
      builder: (context, child) {
        final t = session.progress.value;
        // Hero 预布局临时将上层动画设为 1，底页须保持原尺寸。
        final depth = offstage
            ? 0.0
            : session.locked || session.dragActive || t > 0
            ? 1 - t
            : curved.value;
        return _PageDepth(progress: depth.clamp(0.0, 1.0), child: child!);
      },
    );
  }

  @override
  void install() {
    super.install();
    animation!.addStatusListener(_handleAnimationStatus);
    session.progress.addListener(_syncSourceVisibility);
    session.offset.addListener(_syncSourceVisibility);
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
        (status == AnimationStatus.completed &&
            (session.progress.value > 0 || session.offset.value > 0));
    // 先确定由哪一层绘制，再同步切换源行；无快照时由详情窗口画到最后。
    final source = returning ? _page.returnSourceKey : null;
    if (source == _hiddenSource) return;
    _restoreSource();
    if (source == null) return;
    final anchor = _liveAnchor(source);
    if (anchor == null) return;
    // 横竖屏切换或列表重新排版后，旧快照已无法贴合新尺寸和圆角。
    final original = _originByPage[_page.key];
    if (original?.rect.size == anchor.rect.size &&
        original?.radius == anchor.radius) {
      session.returnSnapshot = _expandSnapshotByPage[_page.key];
    }
    _hiddenSource = source;
    _setSourceKeyHidden(source, true);
  }

  void _restoreSource() {
    session.returnSnapshot = null;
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
  bool get opaque => _page.opaque;

  @override
  bool get barrierDismissible => _page.barrierDismissible;

  @override
  Color? get barrierColor => _page.barrierColor;

  @override
  String? get barrierLabel => _page.barrierLabel;

  @override
  bool get maintainState => _page.maintainState;

  /// 关掉路由级快照。
  ///
  /// Flutter 默认会把「已稳定」的页面缓存成一张图层贴图，过渡期间直接
  /// 复用。卡片页恰恰是**自绘 morph**：窗口矩形、内容缩放、快照交接
  /// 每帧都在变，路由快照与实时绘制交替出现时，收尾那几帧会产生
  /// "旧画面闪一下"的观感。全屏播放器路由早就关掉了它（见
  /// app_router.dart 里 _PlayerTransitionRoute 的注释），卡片页这里
  /// 一直漏着，属于同一个坑的第二个入口。
  @override
  bool get allowSnapshotting => false;

  @override
  Duration get transitionDuration => _page.transitionDuration;

  @override
  Duration get reverseTransitionDuration => _page.reverseTransitionDuration;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: _page.child,
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _CardDismissScope(
    session: session,
    child: Builder(
      builder: (context) => _page.transitionsBuilder(
        context,
        animation,
        secondaryAnimation,
        child,
      ),
    ),
  );

  @override
  bool didPop(Object? result) {
    if (session.locked) {
      controller?.reverseDuration = Duration.zero;
    }
    return super.didPop(result);
  }

  @override
  TickerFuture didPush() {
    // 新页面推入的这一帧要构建、布局整页；动画若从这一帧开始计时，
    // 下一帧直接跳过一大截，看起来就是「点下去先卡一下」。让它先在起点
    // 画完首帧，动画下一帧再从 0 平滑起步。
    TransitionStart.hold();
    return super.didPush();
  }

  @override
  void dispose() {
    final key = _page.key;

    animation?.removeStatusListener(_handleAnimationStatus);
    session.progress.removeListener(_syncSourceVisibility);
    session.offset.removeListener(_syncSourceVisibility);
    _restoreSource();
    super.dispose();
    session.dispose();
    if (key != null) _forgetExpandOrigin(key);
  }
}

/// 从屏幕左缘右滑关闭当前页面。只在边缘窄条接管手势，避免影响页面
/// 内的横向列表、播放器 PageView 和主 Tab 滑动。
///
/// 所有平台都走这一套自绘手势，不再区分“iOS 交给系统”。
///
/// 这里曾经按“不透明路由 = iOS 系统手势可用”跳过自绘手势，前提不成立：
/// 系统左缘返回是由 `CupertinoPageTransitionsBuilder`（`CupertinoPageRoute`
/// 在 iOS 上默认用它）注入的 `_CupertinoBackGestureDetector`，而本文件的
/// `_CardExpandRoute` 是自定义 `PageRoute` 并且重写了 `buildTransitions`，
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
  double _drag = 0;

  // 形态进度（0..1，1 = 完全收拢成卡片）：与位移_独立，
  // 松手收拢时页面一边滑回原位一边持续收拢成卡片，绝不先放大再退出。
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
    if (progress.value != 0) {
      if (SchedulerBinding.instance.schedulerPhase ==
          SchedulerPhase.persistentCallbacks) {
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (progress.value != 0) progress.value = 0;
        });
      } else {
        progress.value = 0;
      }
    }
    final session = _session;
    if (session != null) {
      session.offset.value = 0;
      session.dragActive = false;
      if (widget.fullWidthSwipe) session.locked = false;
    } else {
      cardDismissOffset.value = 0;
      edgeDragActive = false;
      // fullWidthSwipe 不经过 _CardRevealTransition.dispose；必须在这里清锁，
      // 否则一次手势退出后后续按钮/手势退出都会被当成已收拢而跳过动画。
      if (widget.fullWidthSwipe) cardDismissLocked = false;
    }
    _settleController.dispose();
    super.dispose();
  }

  // 把当前形态进度发布给过渡层（跟手驱动矩形 morph）。
  void _syncProgress() {
    _progress.value = widget.invertProgress ? 1 - _morph : _morph;
    final dragging = _drag > 0 || _morph > 0;
    final session = _session;
    if (session != null) {
      session.landing.value = session.releaseDx == null
          ? 0.0
          : (_settleCurved?.value ?? 0.0).clamp(0.0, 1.0);
      session.offset.value = _drag;
      session.dragActive = dragging;
    } else {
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
    final session = _session;
    if (session != null) {
      session.dragActive = value;
    } else {
      edgeDragActive = value;
    }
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
    _session?.releaseDx = targetMorph == 1 ? _drag : null;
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
      // 归位/收拢带 spring 手感，与全屏播放器动效同一曲线族。
      curve: MotionCurve.iosSpring,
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
              if (_session?.releaseDx != null ||
                  (_route != null && !_route!.canPop)) {
                return;
              }
              _settleController.stop();

              _setDragActive(true);
              _setUnderlyingPainted(true);
            },
            onHorizontalDragUpdate: (details) {
              if (_session?.releaseDx != null ||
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
              if (_session?.releaseDx != null ||
                  (_route != null && !_route!.canPop)) {
                return;
              }
              final velocity = details.primaryVelocity ?? 0;
              if (velocity > 700 || (velocity > -700 && _drag > width * 0.22)) {
                // 从当前位置继续滑出屏幕右侧，成型后再 pop。宿主此时锁定
                // 反向动画，路由关闭不再回弹——普通页不能先回原位再播一遍
                // 滑出，那会看到页面"弹回去又飞走"。
                _settleTo(
                  targetDrag: width,
                  targetMorph: 1,
                  duration: MotionDuration.normal,
                  velocityPx: velocity,
                  totalSpan: width,
                  onComplete: () {
                    widget.onDismissCommit?.call();
                    unawaited(
                      Navigator.of(context).maybePop().then((popped) {
                        // 若目标页通过 PopScope 拦截了返回，解锁并柔和弹回原位，
                        // 避免页面永久卡在屏幕外不可见。
                        if (!popped && mounted) {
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
              if (_session?.releaseDx != null) return;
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

class _CardRevealTransition extends StatefulWidget {
  const _CardRevealTransition({
    required this.animation,
    required this.sourceGlobalRect,
    required this.sourceRadius,
    required this.slideOut,
    this.sourceSnapshot,
    this.returnSourceKey,
    required this.child,
  });

  final Animation<double> animation;
  final Rect sourceGlobalRect;
  final BorderRadius? sourceRadius;
  final bool slideOut;
  final ui.Image? sourceSnapshot;
  final GlobalKey? returnSourceKey;
  final Widget child;

  @override
  State<_CardRevealTransition> createState() => _CardRevealTransitionState();
}

class _CardRevealTransitionState extends State<_CardRevealTransition> {
  _CardDismissSession? _session;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _session = _CardDismissScope.maybeOf(context);
  }

  @override
  void dispose() {
    final session = _session;
    if (session != null) {
      if (session.locked) {
        session.locked = false;
        session.progress.value = 0;
      }
    } else if (cardDismissLocked) {
      cardDismissLocked = false;
      cardDismissProgress.value = 0;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) =>
        _buildWindow(context, constraints.biggest),
  );

  Widget _buildWindow(BuildContext context, Size targetSize) {
    if (targetSize.isEmpty) return const SizedBox.shrink();
    final targetRect = Offset.zero & targetSize;
    final backgroundColor = AppColors.scaffold(context);
    final session = _CardDismissScope.maybeOf(context);
    final dismissProgress = session?.progress ?? cardDismissProgress;
    final dismissOffset = session?.offset ?? cardDismissOffset;

    return AnimatedBuilder(
      animation: Listenable.merge([
        widget.animation,
        dismissProgress,
        dismissOffset,
        if (session != null) session.landing,
      ]),
      child: _pageSnapshot(widget.animation, widget.child, dismissProgress),
      builder: (context, child) {
        final current = _CardDismissScope.maybeOf(context);
        final progress = current?.progress ?? dismissProgress;
        final offset = current?.offset ?? dismissOffset;
        final locked = current?.locked ?? cardDismissLocked;
        final dragActive = current?.dragActive ?? edgeDragActive;
        final gestureDriven = dragActive || locked;
        final dismissing =
            gestureDriven ||
            progress.value > 0 ||
            widget.animation.status == AnimationStatus.reverse;
        final key = widget.returnSourceKey;
        final track = dismissing && key != null;
        final live = track ? _liveAnchor(key) : null;
        // 横屏侧栏里的 Navigator 有自己的坐标系；返回时重新换算两角。
        final global = live?.rect ?? widget.sourceGlobalRect;
        final box = this.context.findRenderObject() as RenderBox?;
        final sourceRect = box == null || !box.hasSize
            ? global
            : Rect.fromPoints(
                box.globalToLocal(global.topLeft),
                box.globalToLocal(global.bottomRight),
              );
        final sourceRadius = live?.radius ?? widget.sourceRadius;
        // 弹窗或已被回收的行没有可见落点，沿用平移退出。
        final sliding =
            dismissing && (widget.slideOut || (track && live == null));
        final landing = current?.landing.value ?? 0.0;
        final fingerDx = current?.releaseDx ?? offset.value;
        final double t;
        final Rect currentRect;
        if (sliding) {
          t = 0;
          final dx = gestureDriven
              ? offset.value
              : targetSize.width *
                    (1 - MotionCurve.easeOut.transform(widget.animation.value));
          currentRect = targetRect.shift(Offset(dx, 0));
        } else if (gestureDriven && current != null) {
          // 左缘跟手，纵向位置和尺寸随拖动向锚点靠拢。按住时保留正文，
          // 松手后从同一个矩形继续，取消时沿原轨迹展开。
          final fraction = targetSize.width > 0
              ? (fingerDx / targetSize.width).clamp(0.0, 1.0)
              : 0.0;
          final dragT = 0.5 * fraction;
          final frame = Rect.lerp(targetRect, sourceRect, dragT)!;
          final dragRect = frame.shift(Offset(fingerDx - frame.left, 0));
          t = ui.lerpDouble(dragT, 1.0, landing)!;
          currentRect = Rect.lerp(dragRect, sourceRect, landing)!;
        } else {
          t = gestureDriven
              ? progress.value.clamp(0.0, 1.0)
              : (1 - widget.animation.value).clamp(0.0, 1.0);
          currentRect = Rect.lerp(sourceRect, targetRect, 1 - t)!;
        }
        // 有快照时保留到路由结束，和真实落点同帧交接。不按几何容差
        // 提前撤掉快照，否则落点仍隐藏时会空一帧。
        final ownsSource = live != null && _sourceHiddenNotifierFor(key!).value;
        final sourceSnapshot = dismissing
            ? current?.returnSnapshot
            : widget.sourceSnapshot;
        final returningWithSnapshot = ownsSource && sourceSnapshot != null;
        const landingTolerance = 0.5;
        final handoffReady =
            (currentRect.left - sourceRect.left).abs() <= landingTolerance &&
            (currentRect.top - sourceRect.top).abs() <= landingTolerance &&
            (currentRect.right - sourceRect.right).abs() <= landingTolerance &&
            (currentRect.bottom - sourceRect.bottom).abs() <= landingTolerance;
        if (dismissing && !sliding && handoffReady && !ownsSource) {
          return const SizedBox.shrink();
        }

        final reveal = returningWithSnapshot
            ? ((0.70 - t) / 0.12).clamp(0.0, 1.0)
            : ownsSource
            ? 1.0
            : dismissing
            ? ((1 - t) / 0.35).clamp(0.0, 1.0)
            : widget.sourceSnapshot == null
            ? 1.0
            : ((1 - t) / 0.18).clamp(0.0, 1.0);
        final snapshotOpacity = returningWithSnapshot
            ? ((t - 0.58) / 0.12).clamp(0.0, 1.0)
            : !dismissing && widget.sourceSnapshot != null
            ? ((t - 0.8) / 0.2).clamp(0.0, 1.0)
            : 0.0;
        // 退场全程保持 36 的窗口圆角，贴合落点的交接帧恢复卡片原始四角。
        final closing = BorderRadius.circular(kClosingCornerRadius);
        final radius = !dismissing
            ? (sourceRadius ?? BorderRadius.circular(18)) * t
            : !sliding && handoffReady
            ? sourceRadius ?? closing
            : closing;
        // 全宽入口（例如设置行）的 sourceRect 宽度接近全屏，仅按窗口宽度比
        // 几乎看不出缩放；关闭时额外保证内容随进度至少缩至 1 - 0.35*t，
        // 让设置页/歌单页关闭时的缩放感与半宽快捷卡一致。
        final widthScale = currentRect.width / targetRect.width;
        final preferredScale = dismissing && !sliding
            ? (widthScale < 1 - 0.35 * t ? widthScale : 1 - 0.35 * t)
            : widthScale;
        // 宽而矮的卡片高度变化更快，限制正文高度，避免下沿逐行裁掉内容。
        // 不改变来源快照、窗口轨迹或手势进度。
        final heightScale = targetRect.height > 0
            ? currentRect.height / targetRect.height
            : preferredScale;
        final contentScale = heightScale < preferredScale
            ? heightScale
            : preferredScale;
        // 收拢页先在自己的画布上完成玻璃采样，再把整个画面淡出。
        // 否则子页面的 BackdropFilter 可能读到下层已绘制的 Tab 栏底缘。
        // 真正落点的快照单独绘制，不进入这张供玻璃采样的画布。
        final isolateClosingPage = dismissing && t > 0;

        // 仅在卡片过渡态（非全屏静止且未贴死起点）绘制轻轮廓与微浮阴影，
        // 避免同底色页面之间卡片边缘融成一片；全屏静止态零额外装饰与开销。
        // 关闭收尾阶段随 reveal 一并淡出，避免页面落回卡片前出现残留玻璃边框。
        final inMorph = t > 0.001;
        final rawEdgeFactor = inMorph
            ? ((t * 5.0).clamp(0.0, 1.0) * ((1 - t) * 5.0).clamp(0.0, 1.0))
            : 0.0;
        final edgeFactor = dismissing ? rawEdgeFactor * reveal : rawEdgeFactor;
        final isDark = CupertinoTheme.brightnessOf(context) == Brightness.dark;
        final Widget windowClip = ClipRRect(
          key: const ValueKey('card-reveal-window'),
          borderRadius: radius,
          clipBehavior: radius == BorderRadius.zero
              ? Clip.none
              : Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (!isolateClosingPage)
                ColoredBox(
                  key: const ValueKey('card-reveal-background'),
                  color: backgroundColor.withValues(alpha: reveal),
                ),
              if (snapshotOpacity > 0)
                SizedBox.expand(
                  child: RawImage(
                    image: sourceSnapshot,
                    opacity: AlwaysStoppedAnimation<double>(snapshotOpacity),
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.high,
                  ),
                ),
              // 标题和正文作为整体等比缩放，顶部始终对齐窗口。
              // 关闭收尾阶段 reveal 归零后直接移除目的页子树，防止其内部
              // LiquidGlassBackdrop 在透明状态下继续向离屏画布提交玻璃边框。
              if (reveal > 0.001)
                Opacity(
                  opacity: reveal,
                  key: const ValueKey('card-reveal-page'),
                  child: ClipRect(
                    clipBehavior: isolateClosingPage
                        ? Clip.antiAliasWithSaveLayer
                        : Clip.none,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (isolateClosingPage)
                          Positioned.fill(
                            child: ColoredBox(color: backgroundColor),
                          ),
                        OverflowBox(
                          alignment: Alignment.topCenter,
                          minWidth: targetRect.width,
                          maxWidth: targetRect.width,
                          minHeight: targetRect.height,
                          maxHeight: targetRect.height,
                          child: Transform.scale(
                            alignment: Alignment.topCenter,
                            scale: contentScale,
                            child: SizedBox(
                              width: targetRect.width,
                              height: targetRect.height,
                              child: child,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (!dismissing && edgeFactor > 0.01)
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        border: Border.all(
                          color:
                              (isDark
                                      ? CupertinoColors.white
                                      : CupertinoColors.black)
                                  .withValues(
                                    alpha: (isDark ? 0.14 : 0.09) * edgeFactor,
                                  ),
                          width: 0.8,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );

        return Stack(
          fit: StackFit.expand,
          children: [
            // 在窗口之外保留下层页面的可见缩放，仅轻微压暗。
            ColoredBox(
              color: CupertinoColors.black.withValues(
                alpha: sliding ? 0 : 0.08 * (1 - t),
              ),
            ),
            Positioned.fromRect(
              rect: currentRect,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  boxShadow: [
                    if (edgeFactor > 0.01)
                      BoxShadow(
                        color: CupertinoColors.black.withValues(
                          alpha: (isDark ? 0.28 : 0.12) * edgeFactor,
                        ),
                        blurRadius: 20 * edgeFactor,
                        offset: Offset(0, 5 * edgeFactor),
                      ),
                  ],
                ),
                child: windowClip,
              ),
            ),
          ],
        );
      },
    );
  }
}
