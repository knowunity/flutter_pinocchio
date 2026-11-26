import 'package:flutter/widgets.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_configuration.dart';
import 'package:pinocchio_flutter/src/services/hit_test_utils.dart';
import 'package:pinocchio_flutter/src/services/widget_matcher.dart';

/// Finds widgets in the Flutter widget tree using various matching criteria.
class WidgetFinder {
  /// Finds the first element that matches the given [matcher].
  ///
  /// Traverses the widget tree starting from the root element and returns
  /// the first element whose widget matches the provided matcher.
  ///
  /// Returns null if no matching element is found.
  Element? findElement(
    WidgetMatcher matcher,
    PinocchioConfiguration configuration,
  ) {
    return _findElementFrom(
      matcher,
      WidgetsBinding.instance.rootElement,
      configuration,
    );
  }

  /// Finds every element that matches the given [matcher], in tree order.
  ///
  /// A key can match more than one element: the same keyed widget in a
  /// hidden [IndexedStack] child, a kept-alive tab, or a route below the
  /// current one, or a widget that hands its key on to its child.
  List<Element> findAllElements(
    WidgetMatcher matcher,
    PinocchioConfiguration configuration,
  ) {
    final found = <Element>[];

    void visitor(Element element) {
      if (matcher.matches(element, configuration)) found.add(element);
      element.visitChildren(visitor);
    }

    final root = WidgetsBinding.instance.rootElement;
    if (root != null) visitor(root);
    return found;
  }

  /// Finds the first element that matches the given [matcher] within the subtree
  /// rooted at the given [startElement].
  ///
  /// Returns null if no matching element is found.
  Element? _findElementFrom(
    WidgetMatcher matcher,
    Element? startElement,
    PinocchioConfiguration configuration,
  ) {
    if (startElement == null) {
      return null;
    }

    Element? found;

    void visitor(Element element) {
      if (found != null) {
        return;
      } else if (matcher.matches(element, configuration)) {
        found = element;
      } else {
        element.visitChildren(visitor);
      }
    }

    visitor(startElement);
    return found;
  }

  /// Finds the first element that matches the given [matcher] and is hittable
  /// (i.e. can receive pointer events and is not behind a modal barrier).
  ///
  /// This should be used by tools that dispatch gestures (tap, enter_text)
  /// where matching a non-hittable widget would result in a silent failure.
  /// Tools that need to find offscreen elements (e.g. scroll_to) should use
  /// [findElement] instead.
  Element? findHittableElement(
    WidgetMatcher matcher,
    PinocchioConfiguration configuration,
  ) {
    return _findHittableElementFrom(
      matcher,
      WidgetsBinding.instance.rootElement,
      configuration,
    );
  }

  Element? _findHittableElementFrom(
    WidgetMatcher matcher,
    Element? startElement,
    PinocchioConfiguration configuration,
  ) {
    if (startElement == null) {
      return null;
    }

    Element? found;

    void visitor(Element element) {
      if (found != null) {
        return;
      } else if (matcher.matches(element, configuration) &&
          isElementHittable(element)) {
        found = element;
      } else {
        element.visitChildren(visitor);
      }
    }

    visitor(startElement);
    return found;
  }
}
