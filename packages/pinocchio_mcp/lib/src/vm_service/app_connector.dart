import 'package:pinocchio_mcp/src/vm_service/pinocchio_extensions.dart';

export 'package:pinocchio_mcp/src/vm_service/pinocchio_extensions.dart';

/// Exception thrown when an operation is attempted without an active connection.
class NotConnectedException implements Exception {
  const NotConnectedException();

  @override
  String toString() =>
      'Not connected to any app. Use the connect tool first with the VM service URI.';
}

/// Exception thrown when a VM service extension call fails.
class VmServiceExtensionException implements Exception {
  VmServiceExtensionException(
    this.message, {
    this.errorCode,
    this.error,
    this.stackTrace,
  });

  final String message;
  final int? errorCode;
  final String? error;
  final String? stackTrace;

  @override
  String toString() {
    final buffer = StringBuffer(message);
    if (error != null) {
      buffer.write('\nError: $error');
    }
    if (stackTrace != null) {
      buffer.write('\nStack trace: $stackTrace');
    }
    return buffer.toString();
  }
}

/// Exception thrown when a hot restart fails.
class HotRestartException implements Exception {
  const HotRestartException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A connection to one app's `pinocchio.*` extensions.
abstract interface class AppConnector {
  bool get isConnected;

  /// Completes when the connection closes, from either side.
  Future<void> get done;

  /// Calls the VM service extension [extensionName] (without the
  /// [PinocchioExtensions.prefix]) and returns its JSON response.
  ///
  /// For built-in extensions pass a [PinocchioExtensions] constant, e.g.
  /// `call(PinocchioExtensions.tap, {'key': 'submit'})`. App-supplied names
  /// should go through [CustomExtensionCall.callCustomExtension], which
  /// validates them first.
  ///
  /// Throws [NotConnectedException] if not connected, or
  /// [VmServiceExtensionException] if the extension fails or is missing.
  Future<Map<String, dynamic>> call(
    String extensionName, [
    Map<String, dynamic> args = const {},
  ]);

  /// Returns whether the reload succeeded.
  Future<bool> hotReload();

  /// Restarts the app from `main()` and moves the connection to its new
  /// isolate. Completes once the app has drawn its first frame.
  ///
  /// Throws [NotConnectedException] if not connected, or
  /// [HotRestartException] if the restart failed.
  Future<void> hotRestart();

  /// Safe to call when already closed.
  Future<void> disconnect();
}

extension CustomExtensionCall on AppConnector {
  /// Calls a custom VM service extension registered by the Flutter app.
  ///
  /// Unlike [AppConnector.call], validates [extensionName] first, so use it
  /// for names that come from the user.
  ///
  /// [extensionName] should not include the `ext.flutter.` prefix as it
  /// is added automatically.
  ///
  /// Throws [ArgumentError] if [extensionName] is empty or already
  /// contains the `ext.flutter.` prefix.
  /// Throws [NotConnectedException] if not connected.
  Future<Map<String, dynamic>> callCustomExtension(
    String extensionName, [
    Map<String, dynamic> args = const {},
  ]) {
    if (extensionName.isEmpty) {
      throw ArgumentError.value(
        extensionName,
        'extensionName',
        'must not be empty',
      );
    }
    if (extensionName.startsWith(PinocchioExtensions.prefix)) {
      throw ArgumentError.value(
        extensionName,
        'extensionName',
        'must not include the "ext.flutter." prefix, it is added automatically',
      );
    }
    return call(extensionName, args);
  }
}
