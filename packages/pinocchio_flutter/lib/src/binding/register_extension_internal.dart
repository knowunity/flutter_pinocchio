import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';
import 'package:pinocchio_flutter/src/binding/register_extension.dart';

/// Registers a built-in Pinocchio service extension.
///
/// This is intended for internal use by [PinocchioBinding] only. Unlike
/// [registerPinocchioExtension], it does **not** add the extension to the
/// [customExtensionRegistry].
///
/// The `ext.flutter.` prefix is added automatically to [name].
///
/// Uses [developer.registerExtension] directly, bypassing Flutter's
/// [BindingBase.registerServiceExtension].
void registerInternalPinocchioExtension({
  required String name,
  required PinocchioExtensionCallback callback,
}) {
  final methodName = 'ext.flutter.$name';

  developer.registerExtension(methodName, (method, parameters) async {
    // Wait for the outer event loop, same as Flutter's
    // registerServiceExtension, to avoid handling extensions in the middle
    // of a frame.
    await Future<void>.delayed(Duration.zero);

    late final PinocchioExtensionResult result;
    try {
      result = await callback(parameters);
    } on ArgumentError catch (e) {
      return developer.ServiceExtensionResponse.error(
        developer.ServiceExtensionResponse.invalidParams,
        e.message?.toString() ?? e.toString(),
      );
    } catch (exception, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: exception,
          stack: stack,
          context: ErrorDescription(
            'during a service extension callback for "$method"',
          ),
        ),
      );

      return developer.ServiceExtensionResponse.error(
        developer.ServiceExtensionResponse.extensionError,
        json.encode(<String, String>{
          'exception': exception.toString(),
          'stack': stack.toString(),
          'method': method,
        }),
      );
    }

    switch (result) {
      case PinocchioExtensionSuccess(:final data):
        final responseData = Map<String, Object?>.from(data);
        responseData['type'] = '_extensionType';
        responseData['method'] = method;
        // A callback may set its own `status` (e.g. `semanticsAction`
        // reports expected failures as `status: "Error"` on a successful
        // RPC); otherwise it defaults to "Success".
        responseData.putIfAbsent('status', () => 'Success');
        return developer.ServiceExtensionResponse.result(
          json.encode(responseData),
        );
      case PinocchioExtensionError(:final code, :final detail):
        return developer.ServiceExtensionResponse.error(
          developer.ServiceExtensionResponse.extensionErrorMin + code,
          detail,
        );
      case PinocchioExtensionInvalidParams(:final detail):
        return developer.ServiceExtensionResponse.error(
          developer.ServiceExtensionResponse.invalidParams,
          detail,
        );
    }
  });
}
