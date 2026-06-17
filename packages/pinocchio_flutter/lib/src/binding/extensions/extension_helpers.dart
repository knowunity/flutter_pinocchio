import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';

/// Parses an integer-millisecond parameter into a [Duration].
///
/// Returns the parsed [Duration] (or [defaultValue] if the parameter is
/// absent) in `duration`. On parse failure, returns `error` populated with a
/// ready-to-return [PinocchioExtensionResult.invalidParams]; callers should
/// return that result immediately.
///
/// When [requirePositive] is true, zero and negative values are rejected.
({Duration? duration, PinocchioExtensionResult? error}) parseDurationMs(
  Map<String, String> params,
  String key, {
  required Duration defaultValue,
  bool requirePositive = false,
}) {
  final raw = params[key];
  if (raw == null) {
    return (duration: defaultValue, error: null);
  }
  final ms = int.tryParse(raw);
  if (ms == null || (requirePositive && ms <= 0)) {
    return (
      duration: null,
      error: PinocchioExtensionResult.invalidParams(
        'Parameter "$key" must be '
        '${requirePositive ? 'a positive ' : 'a '}number (milliseconds), '
        'got "$raw"',
      ),
    );
  }
  return (duration: Duration(milliseconds: ms), error: null);
}

/// Parses a positive double parameter.
///
/// Returns the parsed value (or [defaultValue] if the parameter is absent)
/// in `value`. On parse failure or non-positive value, returns `error`
/// populated with a [PinocchioExtensionResult.invalidParams]; callers should
/// return that result immediately.
({double? value, PinocchioExtensionResult? error}) parsePositiveDouble(
  Map<String, String> params,
  String key, {
  required double defaultValue,
}) {
  final raw = params[key];
  if (raw == null) {
    return (value: defaultValue, error: null);
  }
  final parsed = double.tryParse(raw);
  if (parsed == null || parsed <= 0) {
    return (
      value: null,
      error: PinocchioExtensionResult.invalidParams(
        'Parameter "$key" must be a positive number, got "$raw"',
      ),
    );
  }
  return (value: parsed, error: null);
}
