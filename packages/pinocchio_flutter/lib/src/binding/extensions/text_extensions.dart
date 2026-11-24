import 'package:pinocchio_flutter/src/binding/pinocchio_configuration.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_names.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';
import 'package:pinocchio_flutter/src/binding/register_extension_internal.dart';
import 'package:pinocchio_flutter/src/services/text_input_simulator.dart';
import 'package:pinocchio_flutter/src/services/widget_matcher.dart';

/// Registers text-input `pinocchio.*` extensions: enterText.
void registerTextExtensions({
  required TextInputSimulator textInputSimulator,
  required PinocchioConfiguration configuration,
}) {
  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.enterText,
    callback: (params) async {
      final matcher = WidgetMatcher.fromJson(params);
      final input = params['input'];

      if (input == null) {
        return PinocchioExtensionResult.invalidParams(
          'Missing required parameter: input',
        );
      }

      await textInputSimulator.enterText(matcher, input, configuration);

      return PinocchioExtensionResult.success({
        'message': 'Entered text into element matching: ${matcher.toJson()}',
      });
    },
  );
}
