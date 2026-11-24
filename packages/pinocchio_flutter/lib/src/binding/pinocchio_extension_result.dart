import 'dart:developer';

/// Result type returned by Pinocchio extension callbacks.
sealed class PinocchioExtensionResult {
  const PinocchioExtensionResult();

  /// Creates a successful result with the given [data].
  const factory PinocchioExtensionResult.success(Map<String, dynamic> data) =
      PinocchioExtensionSuccess;

  /// Creates an error result with the given [code] and [detail].
  const factory PinocchioExtensionResult.error(int code, String detail) =
      PinocchioExtensionError;

  /// Creates an invalid parameters error result with the given [detail].
  /// Maps to [ServiceExtensionResponse.invalidParams] (-32602).
  const factory PinocchioExtensionResult.invalidParams(String detail) =
      PinocchioExtensionInvalidParams;
}

/// Successful result with custom data.
/// The helper will add `type` and `method` markers automatically, and a
/// `status: "Success"` marker unless [data] already sets `status`.
class PinocchioExtensionSuccess extends PinocchioExtensionResult {
  const PinocchioExtensionSuccess(this.data);

  /// The response data. `type` and `method` are added by the registration
  /// helper; `status` defaults to "Success" when not set here.
  final Map<String, dynamic> data;
}

/// Error result mapped to [ServiceExtensionResponse.error] with a custom code.
class PinocchioExtensionError extends PinocchioExtensionResult {
  const PinocchioExtensionError(this.code, this.detail)
    : assert(
        code >= 0 && code <= 16,
        'Error code ($code) must be in the range 0..16 (maps to error codes -32016..-32000).',
      );

  /// Offset from [ServiceExtensionResponse.extensionErrorMin] (-32016).
  /// Valid range: 0..16 (maps to error codes -32016..-32000).
  final int code;

  /// Human-readable error detail.
  final String detail;
}

/// Invalid parameters error mapped to
/// [ServiceExtensionResponse.invalidParams] (-32602).
class PinocchioExtensionInvalidParams extends PinocchioExtensionResult {
  const PinocchioExtensionInvalidParams(this.detail);

  /// Human-readable detail about which parameter is invalid/missing.
  final String detail;
}
