import 'package:pinocchio_flutter/src/binding/pinocchio_configuration.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_names.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';
import 'package:pinocchio_flutter/src/binding/register_extension_internal.dart';

/// Registers the navigation `pinocchio.*` extensions, both driven by
/// app-supplied [PinocchioConfiguration] hooks so the binding stays
/// router-agnostic (no `go_router`/Riverpod dependency):
///
/// - `pinocchio.currentRoute` — the current route/location (snapshot header).
/// - `pinocchio.openDeepLink` — navigates to a deep link / route.
void registerNavigationExtensions({
  required PinocchioConfiguration configuration,
}) {
  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.currentRoute,
    callback: (params) async {
      // Null when no resolver is configured — the server omits the route line.
      return PinocchioExtensionResult.success({
        'route': configuration.currentRoute?.call(),
      });
    },
  );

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
