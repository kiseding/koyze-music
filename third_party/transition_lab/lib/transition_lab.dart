// Copyright (c) 2026 RB105. MIT license; see LICENSE and VENDORED.md.
// ContainerTransformRoute and its container-only branch of _ZoomTransition.
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// The host resolves this in the coordinate system of the route's surface.
typedef ContainerSource = ({
  Rect rect,
  BorderRadius radius,
  Widget? child,
  bool keepVisible,
});

class ContainerTransformRoute<T> extends PageRoute<T> {
  static const defaultDuration = Duration(milliseconds: 450);
  static const defaultReverseDuration = Duration(milliseconds: 380);

  ContainerTransformRoute({
    required this.builder,
    this.duration = defaultDuration,
    this.reverseDuration = defaultReverseDuration,
    this.closingRadius,
    this.windowKey,
    this.contentKey,
    super.settings,
  });

  final WidgetBuilder builder;
  final Duration duration;
  final Duration reverseDuration;
  final double? closingRadius;
  final Key? windowKey;
  final Key? contentKey;

  @override
  Duration get transitionDuration => duration;
  @override
  Duration get reverseTransitionDuration => reverseDuration;
  @override
  bool get opaque => false;
  @override
  bool get maintainState => true;
  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;

  /// A gesture supplies a fraction of the same path used by a normal pop.
  ValueListenable<double>? get dismissProgress => null;
  ContainerSource? sourceFor(BuildContext context, Size size, bool closing) =>
      null;
  Color surfaceColor(BuildContext context) => const Color(0xffffffff);

  late final CurvedAnimation _progress;
  @override
  void install() {
    super.install();
    _progress = CurvedAnimation(
      parent: animation!,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeOutCubic.flipped,
    );
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  double get openFraction {
    final drag = dismissProgress?.value ?? 0.0;
    return _progress.value * (1 - drag.clamp(0.0, 1.0));
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) =>
      Semantics(
        scopesRoute: true,
        explicitChildNodes: true,
        child: builder(context),
      );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      LayoutBuilder(
        builder: (context, constraints) => AnimatedBuilder(
          animation: Listenable.merge(<Listenable>[
            _progress,
            if (dismissProgress != null) dismissProgress!,
          ]),
          child: child,
          builder: (context, child) =>
              _buildFrame(context, constraints.biggest, child!),
        ),
      );

  Widget _buildFrame(BuildContext context, Size size, Widget child) {
    if (size.isEmpty) return const SizedBox.shrink();
    final p = openFraction;
    final closing = animation!.status == AnimationStatus.reverse ||
        (dismissProgress?.value ?? 0) > 0;
    // At full size the source contributes no pixels. A nested navigator may
    // also still be laying out its ancestors on the first frame.
    final origin = p == 1 ? null : sourceFor(context, size, closing);
    final source = origin?.rect ??
        Rect.fromCenter(
          center: size.center(Offset.zero),
          width: size.width * 0.6,
          height: size.height * 0.6,
        );
    final sourceRadius = origin?.radius ?? BorderRadius.circular(16);
    final window = Rect.lerp(source, Offset.zero & size, p)!;
    final radius = closing && p > 0 && closingRadius != null
        ? BorderRadius.circular(closingRadius!)
        : sourceRadius * (1 - p);
    final sourceChild = origin?.child;
    // A bitmap gives the source its own cross-fade, as in the upstream route.
    // When capture is unavailable, keep the live destination visible and let
    // the clipping window provide the transform instead of showing a blank
    // frame at the handoff.
    final pageOpacity = origin?.keepVisible == true && sourceChild == null
        ? 1.0
        : (p / 0.3).clamp(0.0, 1.0);
    const backdrop = Color(0x59000000);
    Rect centered(Size item) =>
        Alignment.center.inscribe(item, Offset.zero & window.size);
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: ColoredBox(
              color: backdrop.withValues(alpha: backdrop.a * p),
            ),
          ),
        ),
        Positioned.fromRect(
          rect: window,
          child: ClipRRect(
            key: windowKey,
            borderRadius: radius,
            clipBehavior: p == 1 && !closing ? Clip.none : Clip.antiAlias,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (pageOpacity < 1 && sourceChild != null) ...[
                  Positioned.fill(
                    child: ColoredBox(color: surfaceColor(context)),
                  ),
                  Positioned.fromRect(
                    rect: centered(source.size),
                    child: IgnorePointer(
                      child: Transform.scale(
                        scale: window.width / source.width,
                        alignment: Alignment.center,
                        child: sourceChild,
                      ),
                    ),
                  ),
                ],
                // Keep the destination mounted even when fully faded: the
                // gesture can reverse direction or be cancelled at any time.
                Positioned.fromRect(
                  key: const ValueKey('container-transform-destination'),
                  rect: centered(size),
                  child: Opacity(
                    key: contentKey,
                    opacity: pageOpacity,
                    child: child,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
