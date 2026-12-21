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
/// Returns `true` once no route is transitioning, or `false` if [timeout]
/// elapses first.
Future<bool> waitForRouteTransitions({required Duration timeout}) async {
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

    while (_isAnyRouteTransitioning()) {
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

bool _isAnyRouteTransitioning() {
  final root = WidgetsBinding.instance.rootElement;
  if (root == null) {
    return false;
  }

  var transitioning = false;
  void visit(Element element) {
    if (transitioning) {
      return;
    }
    if (element is StatefulElement && element.state is NavigatorState) {
      transitioning = _isTransitioning(element.state as NavigatorState);
      if (transitioning) {
        return;
      }
    }
    element.visitChildren(visit);
  }

  visit(root);

  return transitioning;
}

bool _isTransitioning(NavigatorState navigator) {
  if (navigator.userGestureInProgress) {
    return true;
  }

  // Returning true on the first route makes popUntil a read-only peek at the
  // top route, the one a pop would act on.
  Route<dynamic>? top;
  navigator.popUntil((route) {
    top = route;
    return true;
  });

  final route = top;

  return route is TransitionRoute && (route.animation?.isAnimating ?? false);
}
