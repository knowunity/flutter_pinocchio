import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Waits until no [Navigator] in the app is in the middle of a route
/// transition, so a pop can't land on a route that is still animating in.
///
/// Only route transitions count: a spinner, looping video or other animation
/// doesn't delay this, unlike waiting for
/// [SchedulerBinding.transientCallbackCount] to reach zero.
///
/// A popped route is no longer its Navigator's top route, so to wait for a pop
/// to finish, pass the [topRoutes] from before it as [leaving].
///
/// Returns `true` once no route is transitioning, or `false` if [timeout]
/// elapses first.
Future<bool> waitForRouteTransitions({
  required Duration timeout,
  List<Route<dynamic>> leaving = const [],
}) async {
  final scheduler = SchedulerBinding.instance;
  final timedOut = Completer<void>();
  final timer = Timer(timeout, timedOut.complete);

  // Raced against the timeout because endOfFrame never completes if the
  // engine stops producing frames (e.g. the app is in the background).
  Future<void> nextFrame() =>
      Future.any([scheduler.endOfFrame, timedOut.future]);

  try {
    // A push a router applies on its next rebuild only reaches the Navigator
    // once the pending frame runs.
    if (scheduler.hasScheduledFrame) {
      await nextFrame();
    }

    while (_isAnyRouteTransitioning() || leaving.any(_isAnimating)) {
      if (timedOut.isCompleted) {
        return false;
      }
      await nextFrame();
    }

    return true;
  } finally {
    timer.cancel();
  }
}

/// The top route of every [Navigator] in the app.
List<Route<dynamic>> topRoutes() => [
  for (final navigator in _navigators()) ?_topRoute(navigator),
];

bool _isAnyRouteTransitioning() => _navigators().any(
  (navigator) =>
      navigator.userGestureInProgress || _isAnimating(_topRoute(navigator)),
);

List<NavigatorState> _navigators() {
  final navigators = <NavigatorState>[];
  void visit(Element element) {
    if (element is StatefulElement && element.state is NavigatorState) {
      navigators.add(element.state as NavigatorState);
    }
    element.visitChildren(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(visit);

  return navigators;
}

Route<dynamic>? _topRoute(NavigatorState navigator) {
  // Returning true on the first route makes popUntil a read-only peek at the
  // top route, the one a pop would act on.
  Route<dynamic>? top;
  navigator.popUntil((route) {
    top = route;
    return true;
  });

  return top;
}

bool _isAnimating(Route<dynamic>? route) =>
    route is TransitionRoute && (route.animation?.isAnimating ?? false);
