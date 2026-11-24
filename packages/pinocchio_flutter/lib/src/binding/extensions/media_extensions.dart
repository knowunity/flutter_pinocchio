import 'package:pinocchio_flutter/src/binding/pinocchio_extension_names.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';
import 'package:pinocchio_flutter/src/binding/register_extension_internal.dart';
import 'package:pinocchio_flutter/src/services/screencast_server.dart';
import 'package:pinocchio_flutter/src/services/screenshot_service.dart';

/// Registers media-related `pinocchio.*` extensions: takeScreenshots,
/// startScreencast, stopScreencast.
void registerMediaExtensions({
  required ScreenshotService screenshotService,
  required ScreencastServer screencastServer,
}) {
  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.takeScreenshots,
    callback: (params) async {
      final screenshots = await screenshotService.takeScreenshots();
      return PinocchioExtensionResult.success({'screenshots': screenshots});
    },
  );

  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.startScreencast,
    callback: (params) async {
      try {
        final maxWidth = int.tryParse(params['maxWidth'] ?? '');
        final maxHeight = int.tryParse(params['maxHeight'] ?? '');
        final wsPort = int.tryParse(params['wsPort'] ?? '');

        final result = await screencastServer.startScreencast(
          maxWidth: maxWidth,
          maxHeight: maxHeight,
          wsPort: wsPort,
        );
        return PinocchioExtensionResult.success(result);
      } on StateError catch (e) {
        return PinocchioExtensionResult.error(0, e.message);
      }
    },
  );

  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.stopScreencast,
    callback: (params) async {
      await screencastServer.stopScreencast();
      return PinocchioExtensionResult.success({
        'message': 'Screencast stopped',
      });
    },
  );
}
