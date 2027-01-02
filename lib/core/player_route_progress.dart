import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// 根导航器当前处于打开状态的模态弹窗数量（`PopupRoute`）。
/// 独立侧栏位于 Navigator 之外、不会被模态遮罩覆盖，据此拦截重复点击底部动作
/// 并在切 Tab 时自动收起未关闭的弹窗。
final ValueNotifier<int> rootPopupRouteCount = ValueNotifier<int>(0);

/// 统一模态弹窗（底部弹层 / 对话框）压暗遮罩色。
/// 浅色模式下用极轻的中性墨色（10%）避免把白底压脏，深色模式下为 26% 纯黑；
/// 右侧弹窗路由与左侧独立侧栏压暗层共用同一颜色，消除横屏左右切割缝。
Color koyzeModalScrimColor({required bool isDark}) =>
    (isDark ? const Color(0xFF000000) : const Color(0xFF11131A)).withValues(
      alpha: isDark ? 0.26 : 0.10,
    );

/// 同步右侧 `Navigator` 内模态弹窗的遮罩动画进度给外层 `IndependentSideRail`，
/// 让左侧独立侧栏与右侧内容区以完全一致的透明度和节奏同步压暗。
class RootModalScrimController {
  RootModalScrimController._();

  static final RootModalScrimController instance = RootModalScrimController._();

  final ValueNotifier<double> progress = ValueNotifier<double>(0.0);
  final Map<Object, double> _entries = <Object, double>{};

  void update(Object token, double value) {
    final clamped = value.clamp(0.0, 1.0).toDouble();
    if (_entries[token] == clamped) return;
    _entries[token] = clamped;
    _publish();
  }

  void remove(Object token) {
    if (_entries.remove(token) == null) return;
    _publish();
  }

  double _peak() {
    var maxValue = 0.0;
    for (final v in _entries.values) {
      if (v > maxValue) maxValue = v;
    }
    return maxValue;
  }

  void _publish() {
    final next = _peak();
    if (progress.value == next) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        progress.value = _peak();
      });
    } else {
      progress.value = next;
    }
  }
}

/// 迷你播放条内真实小封面的 GlobalKey，供全屏播放器直接测量落地坐标，
/// 消除公式推算与实际渲染位置（安全区、侧栏、底层缩放等）间的偏差。
final GlobalKey miniPlayerCoverKey = GlobalKey(
  debugLabel: 'mini-player-cover',
);

/// 全屏播放器路由过渡进度（0 = 未打开，1 = 完全打开）。
/// 播放器页与迷你播放条据此做展开/收拢的 morph；主壳不跟随它移动顶栏，
/// 打开时 Tab 栏留在原位，避免末段上滑淡出时闪一下。
/// 拖拽关闭时也直接写该值，让整页元素跟手 morph，松手后由 API 收敛。
final ValueNotifier<double> playerRouteProgress = ValueNotifier<double>(0);

/// Depth of the shell beneath the full-screen player. The route progress is
/// already oriented from the mini-player (0) to the covered shell (1), and
/// therefore also provides the correct reverse direction while dismissing.
double playerUnderlayDepth(double routeProgress) =>
    routeProgress.clamp(0.0, 1.0).toDouble();

/// 移动端先合成底页的玻璃、迷你栏和遮罩，再统一裁剪四角；低内存或精简动效
/// 模式下退回 `Clip.antiAlias`，避免转场每帧分配全屏离屏图层。
Widget playerUnderlaySurface({
  required double depth,
  required double targetRadius,
  required bool desktopWindow,
  required Color background,
  required Color scrim,
  required Widget child,
  bool useSaveLayer = true,
}) {
  final scale = 1 - 0.06 * depth;
  final radius = targetRadius * depth / scale;
  return DecoratedBox(
    decoration: BoxDecoration(
      color: depth <= 0 || desktopWindow ? null : background,
    ),
    child: Transform.scale(
      scale: scale,
      child: ClipRRect(
        key: const ValueKey('player-underlay-window'),
        borderRadius: BorderRadius.circular(radius),
        clipBehavior: radius <= 0
            ? Clip.none
            : (desktopWindow || !useSaveLayer)
            ? Clip.antiAlias
            : Clip.antiAliasWithSaveLayer,
        child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(color: scrim),
          child: child,
        ),
      ),
    ),
  );
}

/// 拖拽关闭已接管后，禁止路由动画继续回写 [playerRouteProgress]，
/// 否则 Navigator 反向动画会先把已收拢的界面弹回全屏再播放关闭动效。
bool playerRouteDismissLocked = false;

/// 全屏播放器路由是否正挂载在 Navigator 中。
///
/// 推入时置为 true，反向动画结束或手势收拢后 pop 时置为 false，dispose 兜底。
/// 外层侧栏必须与底页过渡在同一帧切换布局约束。
final ValueNotifier<bool> playerRouteMounted = ValueNotifier<bool>(false);

void setPlayerRouteMounted(bool mounted) {
  if (playerRouteMounted.value == mounted) return;
  if (SchedulerBinding.instance.schedulerPhase ==
      SchedulerPhase.persistentCallbacks) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (playerRouteMounted.value != mounted) {
        playerRouteMounted.value = mounted;
      }
    });
    return;
  }
  playerRouteMounted.value = mounted;
}

/// 播放器转场期间是否由飞行封面接管迷你栏封面位。
///
/// 封面页与横屏双栏存在独立飞行封面，需隐藏迷你栏原位封面避免重影；
/// 竖屏歌词页锚点缩回没有飞行封面，置为 false 保持迷你栏封面可见。
final ValueNotifier<bool> playerFlightArtworkActive = ValueNotifier<bool>(true);

void setPlayerFlightArtworkActive(bool active) {
  if (playerFlightArtworkActive.value == active) return;
  if (SchedulerBinding.instance.schedulerPhase ==
      SchedulerPhase.persistentCallbacks) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (playerFlightArtworkActive.value != active) {
        playerFlightArtworkActive.value = active;
      }
    });
    return;
  }
  playerFlightArtworkActive.value = active;
}

/// 把全屏播放器路由过渡进度同步给主壳。
///
/// 关闭特效时路由时长是 [Duration.zero]，`forward()` 会在这层挂上监听之前
/// 同步走完。只靠监听会把进度留在 0：播放器正文不画出来，透明模态屏障
/// 却盖住整个页面，看起来就是什么都点不动。
class PlayerRouteProgressBridge extends StatefulWidget {
  const PlayerRouteProgressBridge({
    super.key,
    required this.animation,
    required this.child,
  });

  final Animation<double> animation;
  final Widget child;

  @override
  State<PlayerRouteProgressBridge> createState() =>
      _PlayerRouteProgressBridgeState();
}

class _PlayerRouteProgressBridgeState extends State<PlayerRouteProgressBridge> {
  static int _activeBridges = 0;

  ModalRoute<dynamic>? _route;
  bool _syncScheduled = false;

  @override
  void initState() {
    super.initState();
    _activeBridges++;
    if (_activeBridges == 1) {
      playerRouteDismissLocked = false;
    }
    widget.animation.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    _scheduleSync();
  }

  @override
  void didUpdateWidget(covariant PlayerRouteProgressBridge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeListener(_sync);
      widget.animation.addListener(_sync);
      _scheduleSync();
    } else if (!playerRouteDismissLocked &&
        !(_route?.offstage ?? false) &&
        playerRouteProgress.value != widget.animation.value) {
      _scheduleSync();
    }
  }

  void _scheduleSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (mounted) _sync();
    });
  }

  void _sync() {
    if (playerRouteDismissLocked) return;
    // Hero 测量期间动画代理会暂时变成恒为 1 的动画；恢复真实代理时
    // 会再通知。零时长路由可能已在组件挂载前结束，因此挂载时也要补同步。
    if (_route?.offstage ?? false) return;
    // 进度同时被底下的主壳监听，不能在播放器的 build/layout 中写入。
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      _scheduleSync();
      return;
    }
    playerRouteProgress.value = widget.animation.value;
  }

  @override
  void dispose() {
    widget.animation.removeListener(_sync);
    _activeBridges = _activeBridges > 0 ? _activeBridges - 1 : 0;
    final route = _route;
    // 上层子页（如从全屏播放器进入的歌手详情页）通过 delegatedTransition 包裹或
    // 解包底层播放器路由时，会临时销毁并重建桥接组件；此时播放器路由仍活跃在栈上
    // （或已有新桥接实例接管），绝不能把 playerRouteProgress 清零，否则退出子页后
    // 播放器会透明化并露出底层主壳。
    final routeStillActive = route != null && route.isActive;
    if (!routeStillActive && _activeBridges == 0) {
      playerRouteDismissLocked = false;
      // 最终反向 tick 通常已写入 0。手势锁定、移除路由等路径也要复位，
      // 在帧末通知主壳，避免它在 Navigator 正拆除路由时被标脏。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!playerRouteDismissLocked &&
            _activeBridges == 0 &&
            !(route?.isActive ?? false)) {
          playerRouteProgress.value = 0;
        }
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 当全屏播放器完全覆盖屏幕时将底层主壳置为 [Offstage] 并停用后台 [TickerMode]，
/// 避免被遮挡的首页/榜单/歌单/设置页与液态玻璃着色器继续渲染耗电；
/// 拖动手势启动（progress < 1.0）的首帧瞬间恢复可见。
class PlayerCoverageGate extends StatelessWidget {
  const PlayerCoverageGate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: playerRouteProgress,
      child: child,
      builder: (context, progress, child) {
        final covered = progress >= 1.0;
        return Offstage(
          offstage: covered,
          child: TickerMode(enabled: !covered, child: child!),
        );
      },
    );
  }
}
