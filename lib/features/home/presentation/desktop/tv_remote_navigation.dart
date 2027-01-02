import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../../core/widgets/play_pulse_button.dart';
import '../../../../core/widgets/tv_focusable.dart';

/// Keep directional movement inside the current pane until the row ends.
/// Navigator routes and the sidebar have separate focus scopes, so Flutter's
/// default traversal alone cannot cross their boundaries.
class TvRemoteNavigation {
  final sidebar = FocusScopeNode(debugLabel: 'tv-sidebar');
  final content = FocusNode(debugLabel: 'tv-content', canRequestFocus: false);
  final drawer = FocusNode(debugLabel: 'tv-drawer', canRequestFocus: false);
  final bar = FocusNode(debugLabel: 'tv-playback', canRequestFocus: false);
  final _last = <FocusNode, FocusNode>{};
  FocusNode? _beforeBar;
  FocusNode? _beforeDrawer;
  FocusNode? _beforePlayer;

  void rememberFocus() {
    final current = FocusManager.instance.primaryFocus;
    if (current == null || current is FocusScopeNode) return;
    for (final pane in [sidebar, content, drawer, bar]) {
      if (pane.hasFocus) {
        _last[pane] = current;
        break;
      }
    }
  }

  void dispose() {
    for (final node in [sidebar, content, drawer, bar]) {
      node.dispose();
    }
  }

  bool _available(FocusNode? node) {
    final context = node?.context;
    if (node == null ||
        node.parent == null ||
        context == null ||
        !context.mounted ||
        node is FocusScopeNode ||
        !node.canRequestFocus ||
        node.skipTraversal) {
      return false;
    }
    if (context.findAncestorWidgetOfExactType<TvTextEntry>() != null &&
        context.findAncestorWidgetOfExactType<EditableText>() != null) {
      return false;
    }
    final box = context.findRenderObject();
    if (box is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        box.size.isEmpty) {
      return false;
    }
    return ModalRoute.isCurrentOf(context) ?? true;
  }

  Iterable<FocusNode> _items(FocusNode pane) =>
      pane.traversalDescendants.where(_available);

  bool _focus(FocusNode? target) {
    if (!_available(target)) return false;
    target!.requestFocus();
    revealTvFocus(target.context!);
    return true;
  }

  bool _enter(FocusNode pane, {bool first = false}) {
    final previous = _last[pane];
    if (!first &&
        previous != null &&
        previous.ancestors.contains(pane) &&
        _focus(previous)) {
      return true;
    }
    final items = _items(pane);
    if (pane == sidebar) {
      TvFocusable? item(FocusNode n) =>
          n.context!.findAncestorWidgetOfExactType<TvFocusable>();
      final selected = items.where((n) => item(n)?.selected == true);
      if (_focus(selected.firstOrNull)) return true;
      final home = items.where((n) => item(n)?.autofocus == true);
      if (_focus(home.firstOrNull)) return true;
    }
    // LayoutBuilder can attach a visually earlier control later than its
    // siblings. Enter at the leading edge of the first visible row.
    final bounds = pane.rect;
    FocusNode? firstVisible;
    Rect? firstRect;
    for (final node in items) {
      final rect = node.rect;
      if (!bounds.overlaps(rect)) continue;
      if (firstRect == null ||
          rect.top < firstRect.top - 8 ||
          ((rect.top - firstRect.top).abs() <= 8 &&
              rect.left < firstRect.left)) {
        firstVisible = node;
        firstRect = rect;
      }
    }
    return _focus(firstVisible ?? items.firstOrNull);
  }

  void focusSidebar({bool home = false}) {
    if (home) {
      final first = _items(sidebar).where(
        (n) =>
            n.context!
                .findAncestorWidgetOfExactType<TvFocusable>()
                ?.autofocus ==
            true,
      );
      if (_focus(first.firstOrNull)) return;
    }
    _enter(sidebar);
  }

  void focusContent({bool first = false}) {
    if (!_enter(content, first: first)) focusSidebar();
  }

  void focusBar() {
    if (!bar.hasFocus) _beforeBar = FocusManager.instance.primaryFocus;
    final play = _items(bar).where(
      (n) =>
          n.context!.findAncestorWidgetOfExactType<PlayPulseButton>() != null,
    );
    if (!_focus(play.firstOrNull)) _enter(bar);
  }

  void returnFromBar() {
    if (!_focus(_beforeBar)) focusContent();
  }

  void openDrawer() {
    _beforeDrawer = FocusManager.instance.primaryFocus;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (drawer.parent != null) _enter(drawer, first: true);
    });
    // Moving right into an already open drawer does not rebuild the shell.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void leaveDrawer({bool preferContent = false}) {
    final target = _beforeDrawer;
    _beforeDrawer = null;
    if (target != null &&
        (!preferContent || !target.ancestors.contains(bar)) &&
        _focus(target)) {
      return;
    }
    focusContent();
  }

  void rememberPlayerOrigin() {
    _beforePlayer = FocusManager.instance.primaryFocus;
  }

  void restorePlayerOrigin() {
    final origin = _beforePlayer;
    _beforePlayer = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (bar.parent == null) return;
      if (!_focus(origin)) focusBar();
    });
  }

  /// Prefer the same scrollable over fixed buttons that overlap cached rows.
  /// Left/right never jumps diagonally to a control in another section.
  FocusNode? _neighbor(FocusNode pane, FocusNode from, Axis axis, int sign) {
    final horizontal = axis == Axis.horizontal;
    final rect = from.rect;
    final scroll = Scrollable.maybeOf(from.context!, axis: axis);
    var best = double.infinity;
    FocusNode? result;
    for (final candidate in _items(pane)) {
      if (candidate == from) continue;
      final other = candidate.rect;
      final offset = (other.center - rect.center) * sign.toDouble();
      final distance = horizontal ? offset.dx : offset.dy;
      if (distance <= 1) continue;
      final inBand = horizontal
          ? other.top < rect.bottom && other.bottom > rect.top
          : other.left < rect.right && other.right > rect.left;
      if (horizontal && !inBand) continue;
      if (!horizontal &&
          rect.top < other.bottom &&
          rect.bottom > other.top &&
          (offset.dy < (rect.height + other.height) * .35)) {
        continue;
      }
      final sameList =
          scroll != null &&
          Scrollable.maybeOf(candidate.context!, axis: axis) == scroll;
      if (!sameList && !pane.rect.overlaps(other)) continue;
      final across = horizontal ? offset.dy.abs() : offset.dx.abs();
      // Compare row edges so a tall, centered card cannot swallow a short
      // filter row above it. Still prefer the current column within a row.
      final gap = horizontal
          ? distance
          : distance - (rect.height + other.height) / 2;
      final alignmentCost = pane == sidebar && !horizontal
          ? (other.left - rect.left).abs() * .05
          : 48 * across / (across + (inBand ? 340 : 120));
      final score =
          gap + alignmentCost + (scroll != null && !sameList ? 10000 : 0);
      if (score < best) {
        best = score;
        result = candidate;
      }
    }
    return result;
  }

  KeyEventResult handleKey(KeyEvent event, {required VoidCallback exitDrawer}) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final move = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowLeft => (Axis.horizontal, -1),
      LogicalKeyboardKey.arrowRight => (Axis.horizontal, 1),
      LogicalKeyboardKey.arrowUp => (Axis.vertical, -1),
      LogicalKeyboardKey.arrowDown => (Axis.vertical, 1),
      _ => null,
    };
    if (move == null) return KeyEventResult.ignored;
    final (axis, sign) = move;
    final current = FocusManager.instance.primaryFocus;
    final pane = [
      sidebar,
      content,
      drawer,
      bar,
    ].where((p) => p.hasFocus).firstOrNull;
    if (pane == null || !_available(current)) {
      if (pane == content) {
        focusContent();
      } else if (pane == drawer) {
        _enter(drawer, first: true);
      } else {
        focusSidebar();
      }
      return KeyEventResult.handled;
    }
    if (_focus(_neighbor(pane, current!, axis, sign))) {
      return KeyEventResult.handled;
    }
    if (axis == Axis.horizontal) {
      if (pane == sidebar && sign > 0) {
        focusContent();
      } else if (pane == content && sign < 0) {
        focusSidebar();
      } else if (pane == content && sign > 0 && drawer.parent != null) {
        openDrawer();
      } else if (pane == drawer && sign < 0) {
        exitDrawer();
      }
    } else if (pane == bar && sign < 0) {
      returnFromBar();
    } else if (pane != bar && sign > 0) {
      focusBar();
    }
    return KeyEventResult.handled;
  }
}
