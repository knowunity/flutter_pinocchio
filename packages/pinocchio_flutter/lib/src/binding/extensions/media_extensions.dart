import 'package:pinocchio_flutter/src/binding/pinocchio_extension_names.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';
import 'package:pinocchio_flutter/src/binding/register_extension_internal.dart';
import 'package:pinocchio_flutter/src/services/screenshot_service.dart';

/// Registers media-related `pinocchio.*` extensions: takeScreenshots.
void registerMediaExtensions({required ScreenshotService screenshotService}) {
  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.takeScreenshots,
    callback: (params) async {
      final screenshots = await screenshotService.takeScreenshots();
      return PinocchioExtensionResult.success({'screenshots': screenshots});
    },
  );
}
