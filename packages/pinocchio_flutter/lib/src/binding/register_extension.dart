import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';
import 'package:pinocchio_flutter/src/binding/register_extension_internal.dart';

/// Callback type for Pinocchio extension handlers.
typedef PinocchioExtensionCallback =
    Future<PinocchioExtensionResult> Function(Map<String, String> params);

/// Registers a custom app-specific service extension.
///
/// Use this to register extensions that follow the same conventions as the
/// built-in Pinocchio extensions. The [callback] returns a
/// [PinocchioExtensionResult] which is pattern-matched to produce the
/// appropriate [ServiceExtensionResponse].
///
/// The `ext.flutter.` prefix is added automatically to [name].
///
/// Throws [ArgumentError] if [name] is empty or already contains the
/// `ext.flutter.` prefix.
void registerPinocchioExtension({
  required String name,
  required PinocchioExtensionCallback callback,
}) {
  if (name.isEmpty) {
    throw ArgumentError.value(name, 'name', 'must not be empty');
  }
  if (name.startsWith('ext.flutter.')) {
    throw ArgumentError.value(
      name,
      'name',
      'must not include the "ext.flutter." prefix, it is added automatically',
    );
  }

  registerInternalPinocchioExtension(name: name, callback: callback);
}
