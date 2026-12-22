import 'package:flutter/widgets.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_configuration.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_names.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';
import 'package:pinocchio_flutter/src/binding/register_extension_internal.dart';
import 'package:pinocchio_flutter/src/services/route_transition_waiter.dart';

/// Registers `pinocchio.openDeepLink`, which navigates to a deep link / route
/// through the app-supplied [PinocchioConfiguration.openDeepLink] hook, so the
/// binding stays router-agnostic (no `go_router`/Riverpod dependency).
///
/// The current route is reported by `pinocchio.snapshot`.
void registerOpenDeepLinkExtension({
  required PinocchioConfiguration configuration,
}) {
  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.openDeepLink,
    callback: (params) async {
      final link = params['link'];
      if (link == null || link.isEmpty) {
        return const PinocchioExtensionResult.invalidParams(
          'Missing required parameter: link',
        );
      }

      final opener = configuration.openDeepLink;
      if (opener == null) {
        return const PinocchioExtensionResult.error(
          0,
          'No openDeepLink hook configured. Provide '
          'PinocchioConfiguration.openDeepLink to enable navigation.',
        );
      }

      final reset = params['reset'] == 'true';
      await opener(link, reset: reset);
      return PinocchioExtensionResult.success({'link': link, 'reset': reset});
    },
  );
}

/// How long [pressBackButton] waits for a route transition to finish before
/// giving up.
const defaultTransitionTimeout = Duration(seconds: 5);

/// Registers `pinocchio.pressBackButton`. [handlePopRoute] is the binding's
/// own [WidgetsBinding.handlePopRoute], the method a real back press reaches.
void registerPressBackButtonExtension({
  required Future<bool> Function() handlePopRoute,
}) {
  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.pressBackButton,
    callback: (params) => pressBackButton(handlePopRoute: handlePopRoute),
  );
}

/// Presses the back button, first waiting for any route transition to finish,
/// and returns once the transition it started has finished too. Until then the
/// semantics tree still shows the old page.
///
/// Popping mid-transition breaks a page-based `Navigator` (the shape
/// `go_router` produces) that refuses the pop: it trips an assertion in
/// `navigator.dart` before the Navigator's internal lock resets, so every
/// later navigation fails too. See
/// https://github.com/leancodepl/marionette_mcp/issues/113.
///
/// If a transition is still running after [transitionTimeout], returns an
/// error instead of popping anyway.
@visibleForTesting
Future<PinocchioExtensionResult> pressBackButton({
  required Future<bool> Function() handlePopRoute,
  Duration transitionTimeout = defaultTransitionTimeout,
}) async {
  final settled = await waitForRouteTransitions(timeout: transitionTimeout);
  if (!settled) {
    return PinocchioExtensionResult.error(
      0,
      'A route transition was still running after '
      '${transitionTimeout.inMilliseconds}ms. The back button press was not '
      'delivered, to avoid popping the route mid-transition.',
    );
  }

  // Acts like a normal, non-predictive back.
  final leaving = topRoutes();
  final didPop = await handlePopRoute();
  // Without frames (app hidden) the transition can't finish. A timeout is not
  // an error here: the back press was delivered.
  if (WidgetsBinding.instance.framesEnabled) {
    await waitForRouteTransitions(timeout: transitionTimeout, leaving: leaving);
  }
  return PinocchioExtensionResult.success({
    'didPop': didPop,
    'message': didPop
        ? 'Back button pressed, route was popped'
        : 'Back button pressed, no route to pop (app may exit)',
  });
}
