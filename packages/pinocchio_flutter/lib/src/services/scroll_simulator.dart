import 'package:flutter/widgets.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_configuration.dart';
import 'package:pinocchio_flutter/src/services/gesture_dispatcher.dart';
import 'package:pinocchio_flutter/src/services/hit_test_utils.dart';
import 'package:pinocchio_flutter/src/services/widget_finder.dart';
import 'package:pinocchio_flutter/src/services/widget_matcher.dart';

/// Simulates scrolling gestures to make widgets visible.
class ScrollSimulator {
  const ScrollSimulator(this._gestureDispatcher, this._widgetFinder);

  final GestureDispatcher _gestureDispatcher;
  final WidgetFinder _widgetFinder;

  static const _delta = 64.0;
  static const _fallbackMaxScrollAttempts = 50;
  static const _defaultMaxScrollAttemptsCap = 200;
  static const _attemptPadding = 20;
  static const _positionEpsilon = 0.5;
  static const _stallAttemptsBeforeReverse = 2;

  /// Scrolls until the widget matching [matcher] is visible.
  ///
  /// Scrolls the [Scrollable] around the target (or, while the target isn't
  /// built yet, the first on-screen [Scrollable] that can scroll) until any
  /// widget matching [matcher] is hittable or max attempts are exhausted.
  ///
  /// Throws an [Exception] if:
  /// - The target widget is not found
  /// - No [Scrollable] widget is found in the tree
  /// - The target widget is not visible after all attempts are exhausted
  Future<void> scrollUntilVisible(
    WidgetMatcher matcher,
    PinocchioConfiguration configuration,
  ) async {
    final scrollable = _findScrollableElement(matcher, configuration);
    if (scrollable == null) {
      throw Exception('No Scrollable widget found in the tree');
    }

    // Get the scroll direction
    final scrollableWidget = scrollable.widget as Scrollable;
    final direction = scrollableWidget.axisDirection;
    final position = _resolveScrollPosition(scrollable);

    // Calculate move step based on direction
    final initialMoveStep = switch (direction) {
      AxisDirection.up => const Offset(0, _delta),
      AxisDirection.down => const Offset(0, -_delta),
      AxisDirection.left => const Offset(_delta, 0),
      AxisDirection.right => const Offset(-_delta, 0),
    };
    final maxScrollAttempts = _calculateMaxScrollAttempts(position);
    final towardEnd = _startTowardEnd(
      matcher,
      configuration,
      scrollable,
      direction,
      position,
    );

    // Scroll until visible
    await _dragUntilVisible(
      matcher,
      scrollable,
      position,
      towardEnd ? initialMoveStep : -initialMoveStep,
      towardEnd,
      maxScrollAttempts,
      configuration,
    );
  }

  /// Whether to search toward the end of the list first.
  ///
  /// A match that is built but off screen (in the cache extent) tells the
  /// way. Without one, search toward the start first unless the list is
  /// already there: that side is finite, while a paginated list keeps
  /// growing at the end and may never reach it within the attempt budget.
  bool _startTowardEnd(
    WidgetMatcher matcher,
    PinocchioConfiguration configuration,
    Element scrollable,
    AxisDirection direction,
    ScrollPosition position,
  ) {
    final viewport = scrollable.renderObject;
    if (viewport is RenderBox && viewport.hasSize && viewport.attached) {
      for (final target in _widgetFinder.findAllElements(
        matcher,
        configuration,
      )) {
        final box = target.renderObject;
        if (box is! RenderBox || !box.hasSize || !box.attached) continue;
        final center = viewport.globalToLocal(
          box.localToGlobal(box.size.center(Offset.zero)),
        );
        final (along, extent) = switch (axisDirectionToAxis(direction)) {
          Axis.vertical => (center.dy, viewport.size.height),
          Axis.horizontal => (center.dx, viewport.size.width),
        };
        // Leading edge = where the list starts: top/left, or bottom/right
        // for a reversed list.
        final reversed = axisDirectionIsReversed(direction);
        if (along < 0) return reversed;
        if (along > extent) return !reversed;
      }
    }
    return position.extentBefore <= _positionEpsilon;
  }

  /// The [Scrollable] to drag: the nearest one around a match that is on
  /// screen, else the first on-screen [Scrollable] with room to scroll.
  ///
  /// "On screen" means hittable: a [Scrollable] in a hidden [IndexedStack]
  /// child or a route below the current one has a size but never receives
  /// the drag, so scrolling it can't reveal anything.
  Element? _findScrollableElement(
    WidgetMatcher matcher,
    PinocchioConfiguration configuration,
  ) {
    Element? offscreenAncestor;
    for (final target in _widgetFinder.findAllElements(
      matcher,
      configuration,
    )) {
      final ancestor = _findScrollableAncestor(target);
      if (ancestor == null) continue;
      if (isElementHittable(ancestor)) return ancestor;
      offscreenAncestor ??= ancestor;
    }

    final root = WidgetsBinding.instance.rootElement;
    if (root == null) {
      return offscreenAncestor;
    }

    Element? fallbackScrollable;
    Element? scrollableWithRange;
    Element? onscreenWithRange;

    void visit(Element element) {
      if (onscreenWithRange != null) {
        return;
      }

      if (element.widget is Scrollable) {
        fallbackScrollable ??= element;
        final position = _tryResolveScrollPosition(element);
        if (position != null && _hasScrollableRange(position)) {
          scrollableWithRange ??= element;
          if (isElementHittable(element)) {
            onscreenWithRange = element;
            return;
          }
        }
      }

      element.visitChildren(visit);
    }

    visit(root);
    return onscreenWithRange ??
        offscreenAncestor ??
        scrollableWithRange ??
        fallbackScrollable;
  }

  Element? _findScrollableAncestor(Element element) {
    Element? scrollableAncestor;
    element.visitAncestorElements((Element ancestor) {
      if (ancestor.widget is Scrollable) {
        scrollableAncestor = ancestor;
        return false;
      }
      return true;
    });
    return scrollableAncestor;
  }

  /// Repeatedly drags the scrollable until the target is visible.
  Future<void> _dragUntilVisible(
    WidgetMatcher targetMatcher,
    Element scrollable,
    ScrollPosition position,
    Offset initialMoveStep,
    bool startTowardEnd,
    int maxScrollAttempts,
    PinocchioConfiguration configuration,
  ) async {
    var moveStep = initialMoveStep;
    var searchingTowardEnd = startTowardEnd;
    var hasReversedDirection = false;
    var stalledAttempts = 0;
    var drags = 0;

    for (var i = 0; i < maxScrollAttempts; i++) {
      // Any match counts: the first one in tree order may be an offstage
      // copy of the widget on screen.
      final targets = _widgetFinder.findAllElements(
        targetMatcher,
        configuration,
      );
      if (targets.any(isElementHittable)) {
        return;
      }

      final atCurrentEdgeBeforeDrag = searchingTowardEnd
          ? position.extentAfter <= _positionEpsilon
          : position.extentBefore <= _positionEpsilon;
      if (atCurrentEdgeBeforeDrag) {
        if (!hasReversedDirection) {
          hasReversedDirection = true;
          searchingTowardEnd = !searchingTowardEnd;
          moveStep = -moveStep;
          stalledAttempts = 0;
          continue;
        }
        break;
      }

      final renderObject = scrollable.renderObject;
      if (renderObject is! RenderBox) {
        throw Exception('Scrollable does not have a RenderBox');
      }

      final center = renderObject.size.center(Offset.zero);
      final globalPosition = renderObject.localToGlobal(center);

      final to = globalPosition + moveStep;
      final beforePosition = position.pixels;
      await _gestureDispatcher.drag(globalPosition, to);
      drags++;

      final afterPosition = position.pixels;
      final moved = (afterPosition - beforePosition).abs() > _positionEpsilon;
      final atCurrentEdgeAfterDrag = searchingTowardEnd
          ? position.extentAfter <= _positionEpsilon
          : position.extentBefore <= _positionEpsilon;

      if (atCurrentEdgeAfterDrag) {
        if (!hasReversedDirection) {
          hasReversedDirection = true;
          searchingTowardEnd = !searchingTowardEnd;
          moveStep = -moveStep;
          stalledAttempts = 0;
          continue;
        }
        break;
      }

      if (moved) {
        stalledAttempts = 0;
        continue;
      }

      stalledAttempts++;
      if (stalledAttempts < _stallAttemptsBeforeReverse) {
        continue;
      }

      if (!hasReversedDirection) {
        // We likely hit the edge in the current direction. Reverse once and
        // scan the opposite side of the list.
        hasReversedDirection = true;
        searchingTowardEnd = !searchingTowardEnd;
        moveStep = -moveStep;
        stalledAttempts = 0;
        continue;
      }

      break;
    }

    // Target still not visible after max scrolls
    final matches = _widgetFinder
        .findAllElements(targetMatcher, configuration)
        .length;
    final target = targetMatcher.toJson();
    throw StateError(
      matches == 0
          ? 'Widget not found after $drags scroll attempts: nothing matches '
                '$target'
          : 'Widget not visible after $drags scroll attempts: $matches '
                'element(s) match $target, none of them on screen',
    );
  }

  ScrollPosition _resolveScrollPosition(Element scrollable) {
    final position = _tryResolveScrollPosition(scrollable);
    if (position == null) {
      throw Exception('Scrollable element does not expose ScrollableState');
    }
    return position;
  }

  ScrollPosition? _tryResolveScrollPosition(Element scrollable) {
    if (scrollable is! StatefulElement) {
      return null;
    }
    final state = scrollable.state;
    if (state is! ScrollableState) {
      return null;
    }
    return state.position;
  }

  bool _hasScrollableRange(ScrollPosition position) {
    return (position.maxScrollExtent - position.minScrollExtent).abs() >
        _positionEpsilon;
  }

  int _calculateMaxScrollAttempts(ScrollPosition position) {
    final scrollExtent = (position.maxScrollExtent - position.minScrollExtent)
        .abs();
    if (!scrollExtent.isFinite) {
      return _fallbackMaxScrollAttempts
          .clamp(1, _defaultMaxScrollAttemptsCap)
          .toInt();
    }

    final oneWayAttempts = (scrollExtent / _delta).ceil();

    // Allow one full pass in one direction and another after reverse,
    // with a small buffer for viewport alignment near edges.
    final adaptiveAttempts = oneWayAttempts * 2 + _attemptPadding;
    return adaptiveAttempts.clamp(1, _defaultMaxScrollAttemptsCap).toInt();
  }
}
