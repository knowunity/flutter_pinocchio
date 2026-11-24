import 'package:pinocchio_flutter/src/binding/pinocchio_configuration.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_names.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';
import 'package:pinocchio_flutter/src/binding/register_extension_internal.dart';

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
