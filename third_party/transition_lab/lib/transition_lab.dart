// Copyright (c) 2026 RB105. MIT license; see LICENSE and VENDORED.md.
// ContainerTransformRoute and its container-only branch of _ZoomTransition.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Colors;
import 'package:flutter/widgets.dart';

const Curve _cardStackCurve = Curves.easeOutCubic;

/// A page dealt onto a card stack, with a slight tilt and a sitting-back page
/// underneath. The host may provide a 0..1 dismiss fraction for a horizontal
/// back gesture; this keeps gesture and button returns on the same path.
class CardStackRoute<T> extends PageRoute<T> {
  CardStackRoute({
    required this.builder,
    this.duration = defaultDuration,
    this.reverseDuration,
    this.tilt = 0.2,
    this.radius = 18,
    this.coveredScale = 0.94,
    this.coveredOverlayColor = const Color(0x73000000),
    super.settings,
  });

  static const defaultDuration = Duration(milliseconds: 420);
  static const defaultReverseDuration = Duration(milliseconds: 420);

  final WidgetBuilder builder;
  final Duration duration;
  final Duration? reverseDuration;
  final double tilt;
  final double radius;
  final double coveredScale;
  final Color coveredOverlayColor;

  /// 0 means fully open and 1 means fully dismissed.
  ValueListenable<double>? get dismissProgress => null;

  /// Allows hosts to wrap [animation] (e.g. deferring frame-0 start past
  /// heavy first-open page construction).
  Animation<double> get transitionAnimation => animation!;

  @override
  Duration get transitionDuration => duration;
  @override
  Duration get reverseTransitionDuration => reverseDuration ?? duration;
  @override
  bool get opaque => false;
  @override
  bool get maintainState => true;
  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;

  Color underlayBackdropColor(BuildContext context) => Colors.black;

  Color resolvedCoveredOverlayColor(BuildContext context) =>
      coveredOverlayColor;

  /// Underlay corner radius in screen pixels at [depth] (`0` = flat/rest,
  /// `1` = fully covered). Interpolating smoothly to `0` avoids an abrupt
  /// rounded-to-square snap on the final frame, especially in split-view.
  double underlayCornerRadius(BuildContext context, double depth) =>
      depth <= 0 ? 0.0 : 45.0 * depth.clamp(0.0, 1.0);

  /// Moving card corner radius in screen pixels at [away] (`0` = settled,
  /// `1` = off-screen).
  double cardCornerRadius(BuildContext context, double away) =>
      away <= 0 ? 0.0 : 45.0;

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      buildUnderlayTransition;

  Widget? buildUnderlayTransition(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    bool allowSnapshotting,
    Widget? child,
  ) {
    if (child == null) return null;
    final backdrop = underlayBackdropColor(context);
    final overlayColor = resolvedCoveredOverlayColor(context);
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        secondaryAnimation,
        if (dismissProgress != null) dismissProgress!,
      ]),
      child: child,
      builder: (context, child) {
        final drag = dismissProgress?.value ?? 0;
        final secondary = _cardStackCurve.transform(secondaryAnimation.value);
        final q = drag > 0
            ? secondary * (1 - drag.clamp(0.0, 1.0))
            : secondary;
        final scale = 1 - (1 - coveredScale) * q;
        final screenRadius = underlayCornerRadius(context, q);
        return DecoratedBox(
          decoration: BoxDecoration(color: q <= 0 ? null : backdrop),
          child: Transform.scale(
            scale: scale,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(
                screenRadius <= 0 ? 0 : screenRadius / scale,
              ),
              clipBehavior: screenRadius <= 0 ? Clip.none : Clip.antiAlias,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  color: q <= 0
                      ? null
                      : Color.lerp(
                          overlayColor.withAlpha(0),
                          overlayColor,
                          q,
                        ),
                ),
                child: child,
              ),
            ),
          ),
        );
      },
    );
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

  double _progress(Animation<double> animation) {
    final drag = dismissProgress?.value ?? 0;
    if (drag > 0) return 1 - drag.clamp(0.0, 1.0);
    return _cardStackCurve.transform(animation.value);
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final effectiveAnimation = transitionAnimation;
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        effectiveAnimation,
        if (dismissProgress != null) dismissProgress!,
      ]),
      child: child,
      builder: (context, child) {
        final p = _progress(effectiveAnimation);
        final away = 1 - p;
        final direction =
            Directionality.maybeOf(context) == TextDirection.rtl ? -1.0 : 1.0;
        final size = MediaQuery.sizeOf(context);
        final radius = cardCornerRadius(context, away);
        return Stack(
          fit: StackFit.expand,
          children: [
            Transform.translate(
              offset: Offset(direction * size.width * 1.15 * away, 20 * away),
              child: Transform.rotate(
                angle: direction * tilt * away,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(radius),
                    boxShadow: [
                      if (away > 0)
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.22 * away),
                          blurRadius: 24 * away,
                          offset: Offset(-5 * away, 4 * away),
                        ),
                    ],
                  ),
                  child: ClipRRect(
                    key: const ValueKey('card-stack-page-window'),
                    borderRadius: BorderRadius.circular(radius),
                    clipBehavior: away == 0
                        ? Clip.none
                        : Clip.antiAliasWithSaveLayer,
                    child: child,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A page that grows out of the Dynamic Island position at the top center.
/// The host can provide a horizontal dismiss fraction for the same return path
/// used by the ordinary back button.
class IslandPageRoute<T> extends PageRoute<T> {
  IslandPageRoute({
    required this.builder,
    this.pillSize = const Size(126, 37),
    this.pillTop = 11,
    this.duration = defaultDuration,
    this.reverseDuration = defaultReverseDuration,
    this.cornerRadius = 45,
    this.coveredScale = 0.94,
    this.coveredOverlayColor = const Color(0x73000000),
    super.settings,
  });

  static const defaultDuration = Duration(milliseconds: 520);
  static const defaultReverseDuration = Duration(milliseconds: 420);

  final WidgetBuilder builder;
  final Size pillSize;
  final double pillTop;
  final Duration duration;
  final Duration reverseDuration;
  final double cornerRadius;
  final double coveredScale;
  final Color coveredOverlayColor;
  bool _closing = false;

  ValueListenable<double>? get dismissProgress => null;

  /// Allows hosts to wrap [animation] (e.g. deferring frame-0 start past
  /// heavy first-open page construction).
  Animation<double> get transitionAnimation => animation!;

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

  @override
  bool didPop(T? result) {
    _closing = true;
    return super.didPop(result);
  }

  void markClosing() => _closing = true;

  Color underlayBackdropColor(BuildContext context) => Colors.black;

  Color resolvedCoveredOverlayColor(BuildContext context) =>
      coveredOverlayColor;

  Color islandBackdropColor(BuildContext context) =>
      const Color(0x8C000000).withValues(alpha: 0.28);

  double underlayCornerRadius(BuildContext context, double depth) =>
      depth <= 0 ? 0.0 : cornerRadius * depth.clamp(0.0, 1.0);

  double islandWindowCornerRadius(
    BuildContext context,
    double progress,
    bool closing,
  ) => closing || progress < 1 ? cornerRadius : 0.0;

  @override
  DelegatedTransitionBuilder get delegatedTransition => buildUnderlayTransition;

  Widget? buildUnderlayTransition(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    bool allowSnapshotting,
    Widget? child,
  ) {
    if (child == null) return null;
    final backdrop = underlayBackdropColor(context);
    final overlayColor = resolvedCoveredOverlayColor(context);
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[
        secondaryAnimation,
        if (dismissProgress != null) dismissProgress!,
      ]),
      child: child,
      builder: (context, child) {
        final drag = dismissProgress?.value ?? 0;
        final secondary = Curves.easeOutCubic.transform(
          secondaryAnimation.value,
        );
        final q = drag > 0
            ? secondary * (1 - drag.clamp(0.0, 1.0))
            : secondary;
        final scale = 1 - (1 - coveredScale) * q;
        final screenRadius = underlayCornerRadius(context, q);
        return DecoratedBox(
          decoration: BoxDecoration(color: q <= 0 ? null : backdrop),
          child: Transform.scale(
            scale: scale,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(
                screenRadius <= 0 ? 0 : screenRadius / scale,
              ),
              clipBehavior: screenRadius <= 0 ? Clip.none : Clip.antiAlias,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  color: q <= 0
                      ? null
                      : Color.lerp(
                          overlayColor.withAlpha(0),
                          overlayColor,
                          q,
                        ),
                ),
                child: child,
              ),
            ),
          ),
        );
      },
    );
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
  ) {
    final effectiveAnimation = transitionAnimation;
    return LayoutBuilder(
      builder: (context, constraints) => AnimatedBuilder(
        animation: Listenable.merge(<Listenable>[
          effectiveAnimation,
          if (dismissProgress != null) dismissProgress!,
        ]),
        child: child,
        builder: (context, child) {
          final drag = dismissProgress?.value ?? 0;
          final p = drag > 0
              ? 1 - drag.clamp(0.0, 1.0)
              : Curves.easeOutCubic.transform(effectiveAnimation.value);
          final size = constraints.biggest;
          final pill = Rect.fromLTWH(
            (size.width - pillSize.width) / 2,
            pillTop,
            pillSize.width,
            pillSize.height,
          );
          final full = Offset.zero & size;
          final window = Rect.lerp(pill, full, p)!;
          final opacity = (p / 0.28).clamp(0.0, 1.0);
          final closing = _closing ||
              animation.status == AnimationStatus.reverse ||
              drag > 0;
          final radius = islandWindowCornerRadius(context, p, closing);
          final backdropColor = islandBackdropColor(context);
          final fixedPage = OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: size.width,
            maxWidth: size.width,
            minHeight: size.height,
            maxHeight: size.height,
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: child,
            ),
          );
          return Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(
                color: backdropColor.withValues(alpha: backdropColor.a * p),
              ),
              ClipPath(
                key: const ValueKey('island-page-window'),
                clipper: _RoundedWindowClipper(window, radius),
                clipBehavior: radius == 0
                    ? Clip.none
                    : Clip.antiAliasWithSaveLayer,
                child: Opacity(opacity: opacity, child: fixedPage),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _RoundedWindowClipper extends CustomClipper<Path> {
  const _RoundedWindowClipper(this.rect, this.radius);

  final Rect rect;
  final double radius;

  @override
  Path getClip(Size size) => Path()
    ..addRRect(
      RRect.fromRectAndRadius(
        rect,
        Radius.circular(radius.clamp(0, rect.shortestSide / 2)),
      ),
    );

  @override
  bool shouldReclip(covariant _RoundedWindowClipper oldClipper) =>
      oldClipper.rect != rect || oldClipper.radius != radius;
}

double uiLerp(double a, double b, double t) => a + (b - a) * t;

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

  /// Allows hosts to wrap [animation] (e.g. deferring frame-0 start past
  /// heavy first-open page construction).
  Animation<double> get transitionAnimation => animation!;

  ContainerSource? sourceFor(BuildContext context, Size size, bool closing) =>
      null;
  Color backdropColor(BuildContext context) => const Color(0x33000000);
  Color surfaceColor(BuildContext context) => const Color(0xffffffff);

  BorderRadius frameCornerRadius(
    BuildContext context,
    double progress,
    bool closing,
  ) => _frameRadius(progress, closing);

  BorderRadius windowCornerRadius(
    BuildContext context,
    BorderRadius sourceRadius,
    double progress,
    bool closing,
  ) {
    final closingCornerT = ((progress - 0.25) / 0.75).clamp(0.0, 1.0);
    if (!closing && progress >= 1) {
      return BorderRadius.zero;
    } else if (closingRadius != null) {
      return BorderRadius.lerp(
        sourceRadius,
        BorderRadius.circular(closingRadius!),
        closing ? closingCornerT : progress,
      )!;
    }
    return sourceRadius * (1 - progress);
  }

  /// Opacity of the captured source during the final handoff to the live
  /// source widget. Hosts can reveal the live source underneath gradually.
  double sourceChildOpacity(double progress, bool closing) => 1.0;

  late final CurvedAnimation _progress;
  bool _closing = false;
  @override
  void install() {
    super.install();
    _progress = CurvedAnimation(
      parent: transitionAnimation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeOutCubic.flipped,
    );
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  bool didPop(T? result) {
    _closing = true;
    return super.didPop(result);
  }

  /// Lets a host wrapper that overrides [didPop] keep the closing geometry
  /// stable for the entire reverse animation.
  void markClosing() => _closing = true;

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
    final closing = _closing ||
        animation!.status == AnimationStatus.reverse ||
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
    final radius = windowCornerRadius(context, sourceRadius, p, closing);
    final sourceChild = origin?.child;
    final sourceOpacity = sourceChildOpacity(p, closing);
    // A bitmap gives the source its own cross-fade, as in the upstream route.
    // When capture is unavailable, keep the live destination visible and let
    // the clipping window provide the transform instead of showing a blank
    // frame at the handoff.
    final pageOpacity = origin?.keepVisible == true && sourceChild == null
        ? 1.0
        : (p / 0.3).clamp(0.0, 1.0);
    final backdrop = backdropColor(context);
    Rect centered(Size item) =>
        Alignment.center.inscribe(item, Offset.zero & window.size);
    final frameRadius = frameCornerRadius(context, p, closing);
    final backdropClipRadius = frameRadius == BorderRadius.zero
        ? BorderRadius.zero
        : (closing && p > 0 ? radius : BorderRadius.zero);
    return ClipRRect(
      borderRadius: frameRadius,
      clipBehavior:
          frameRadius == BorderRadius.zero ? Clip.none : Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: ClipRRect(
                borderRadius: backdropClipRadius,
                clipBehavior: backdropClipRadius == BorderRadius.zero
                    ? Clip.none
                    : Clip.antiAlias,
                child: ColoredBox(
                  color: backdrop.withValues(alpha: backdrop.a * p),
                ),
              ),
            ),
          ),
          Positioned.fromRect(
            rect: window,
            child: ClipRRect(
              key: windowKey,
              borderRadius: radius,
              clipBehavior: p == 1 && !closing
                  ? Clip.none
                  : Clip.antiAliasWithSaveLayer,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (pageOpacity < 1 && sourceChild != null)
                    Positioned.fromRect(
                      rect: centered(source.size),
                      child: Opacity(
                        opacity: sourceOpacity,
                        child: IgnorePointer(
                          child: Transform.scale(
                            scale: window.width / source.width,
                            alignment: Alignment.center,
                            child: sourceChild,
                          ),
                        ),
                      ),
                    ),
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
      ),
    );
  }

  BorderRadius _frameRadius(double progress, bool closing) {
    if (!closing && progress >= 1) return BorderRadius.zero;
    return BorderRadius.circular(closingRadius ?? 45);
  }
}
