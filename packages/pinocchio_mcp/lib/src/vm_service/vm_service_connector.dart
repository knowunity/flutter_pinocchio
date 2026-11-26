import 'dart:async';
import 'dart:convert';

import 'package:logging/logging.dart' as logging;
import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';
import 'package:pinocchio_mcp/src/vm_service/app_connector.dart';

export 'package:pinocchio_mcp/src/vm_service/app_connector.dart';

/// Manages the connection to a Flutter app's VM service and calls its
/// `pinocchio.*` extensions via [VmServiceConnector.call].
class VmServiceConnector implements AppConnector {
  VmServiceConnector([logging.Logger? logger])
    : _logger = logger ?? logging.Logger('VmServiceConnector');

  final logging.Logger _logger;
  final _done = Completer<void>();
  VmService? _service;
  String? _isolateId;
  StreamSubscription<Event>? _serviceEventSubscription;

  final Map<String, String?> _registeredServices = {};
  final Map<String, List<Completer<String?>>> _pendingServiceRequests = {};

  @override
  Future<void> get done => _done.future;

  /// Returns true if currently connected to a VM service.
  @override
  bool get isConnected => _service != null && _isolateId != null;

  /// Connects to a VM service at the given URI.
  ///
  /// Single-use: throws [StateError] if this connector was used before.
  Future<void> connect(String uri) async {
    if (_service != null || _done.isCompleted) {
      throw StateError(
        'VmServiceConnector is single-use; create a new one per connection',
      );
    }

    _logger.info('Connecting to VM service at $uri');

    try {
      final service = _service = await vmServiceConnectUri(uri);
      unawaited(service.onDone.then((_) => _markDone()));
      _serviceEventSubscription = _service!.onServiceEvent.listen((e) {
        switch (e.kind) {
          case EventKind.kServiceRegistered:
            final serviceName = e.service!;
            _registeredServices[serviceName] = e.method;
            _logger.info('Service registered: $serviceName -> ${e.method}');
            if (_pendingServiceRequests.containsKey(serviceName)) {
              for (final completer in _pendingServiceRequests[serviceName]!) {
                completer.complete(e.method);
              }
              _pendingServiceRequests.remove(serviceName);
            }
          case EventKind.kServiceUnregistered:
            _registeredServices.remove(e.service!);
            _logger.info('Service unregistered: ${e.service}');
          default:
            _logger.info('Service event: $e');
        }
      });
      await _service!.streamListen(EventStreams.kService);

      _isolateId = await _findIsolateWithPinocchioExtensions();
      _logger.info('Connected to isolate: $_isolateId');
    } catch (err) {
      _logger.severe('Failed to connect to VM service', err);
      await disconnect();
      rethrow;
    }
  }

  void _markDone() {
    if (!_done.isCompleted) _done.complete();
  }

  /// Disconnects from the current VM service.
  @override
  Future<void> disconnect() async {
    if (_service != null) {
      _logger.info('Disconnecting from VM service');
      await _serviceEventSubscription?.cancel();
      _serviceEventSubscription = null;
      await _service!.dispose();
      _service = null;
      _isolateId = null;
      _registeredServices.clear();
      _pendingServiceRequests.clear();
      _logger.fine('Disconnected');
    }
    _markDone();
  }

  /// Returns a future that completes with the registered method name for the
  /// given [serviceName].
  ///
  /// If the service is already registered, returns immediately.
  /// Otherwise, waits up to [timeout] for the service to be registered.
  /// Returns `null` if the service is not registered within the timeout.
  Future<String?> _waitForServiceRegistration(
    String serviceName, {
    Duration timeout = const Duration(seconds: 1),
  }) async {
    if (_registeredServices.containsKey(serviceName)) {
      return _registeredServices[serviceName];
    }

    final completer = Completer<String?>();
    _pendingServiceRequests.putIfAbsent(serviceName, () => []).add(completer);

    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pendingServiceRequests[serviceName]?.remove(completer);
        if (_pendingServiceRequests[serviceName]?.isEmpty ?? false) {
          _pendingServiceRequests.remove(serviceName);
        }
        return null;
      },
    );
  }

  /// Ensures that there is an active connection.
  ///
  /// Throws [NotConnectedException] if not connected.
  void _ensureConnected() {
    if (!isConnected) {
      throw const NotConnectedException();
    }
  }

  @override
  Future<Map<String, dynamic>> call(
    String extensionName, [
    Map<String, dynamic> args = const {},
  ]) async {
    _ensureConnected();

    _logger.fine('Calling extension: $extensionName with args: $args');

    try {
      final response = await _service!.callServiceExtension(
        '${PinocchioExtensions.prefix}$extensionName',
        isolateId: _isolateId,
        args: args,
      );

      final responseJson = response.json;
      if (responseJson == null) {
        throw VmServiceExtensionException(
          'Extension $extensionName returned null response',
        );
      }

      _logger.finest('Extension response: $responseJson');

      return responseJson;
    } on RPCError catch (e) {
      _logger.severe('Error calling extension $extensionName', e);
      throw extensionExceptionFromRpcError(extensionName, e);
    } catch (err) {
      _logger.severe('Error calling extension $extensionName', err);
      rethrow;
    }
  }

  /// Performs a hot reload of the Flutter app.
  ///
  /// Returns information about the reload result.
  /// Throws [NotConnectedException] if not connected.
  @override
  Future<bool> hotReload() async {
    _ensureConnected();

    _logger.info('Performing hot reload');

    try {
      final method = await _waitForServiceRegistration('reloadSources');
      if (method == null) {
        final report = await _service!.reloadSources(_isolateId!);
        _logger.fine('Hot reload completed: success=${report.success}');
        return report.success ?? false;
      } else {
        final result = await _service!.callMethod(
          method,
          isolateId: _isolateId!,
        );
        _logger.fine('Hot reload completed: result=${result.json}');
        return result.json?['type'] == 'Success';
      }
    } catch (err) {
      _logger.severe('Hot reload failed', err);
      rethrow;
    }
  }

  /// Extension whose presence marks the isolate running pinocchio_flutter.
  static const _probeExtension =
      '${PinocchioExtensions.prefix}${PinocchioExtensions.getLogs}';

  /// Finds the first isolate that has the pinocchio extensions.
  ///
  /// Throws an exception if no suitable isolate is found.
  Future<String> _findIsolateWithPinocchioExtensions() async {
    final vm = await _service!.getVM();
    if (vm.isolates == null || vm.isolates!.isEmpty) {
      throw Exception('No isolates found in the VM');
    }

    // Find the first isolate that has the getLogs extension
    for (final isolateRef in vm.isolates!) {
      if (isolateRef.id == null) {
        continue;
      }

      try {
        final isolate = await _service!.getIsolate(isolateRef.id!);
        final hasExtension =
            isolate.extensionRPCs?.any((ext) => ext == _probeExtension) ??
            false;

        if (hasExtension) {
          return isolateRef.id!;
        }
      } catch (err) {
        _logger.warning(
          'Failed to check extensions for isolate ${isolateRef.id}',
          err,
        );
        continue;
      }
    }

    throw Exception(
      'No isolate found with $_probeExtension extension. '
      'Make sure the Flutter app has pinocchio_flutter initialized.',
    );
  }
}

/// The [VmServiceExtensionException] for an [RPCError] from calling the
/// extension [extensionName].
///
/// The VM service reports every extension failure with the generic message
/// "Server error"; the extension's own text is in [RPCError.details]. The
/// binding's built-in extensions put JSON `{exception, stack, method}` there:
/// `exception` becomes [VmServiceExtensionException.error] and `stack` its
/// [VmServiceExtensionException.stackTrace]. Any other details (an app
/// extension's own message) become the error as they are. Without details,
/// the error is [RPCError.message].
VmServiceExtensionException extensionExceptionFromRpcError(
  String extensionName,
  RPCError e,
) {
  final details = e.details;
  if (details == null || details.isEmpty) {
    return VmServiceExtensionException(
      'Extension $extensionName failed',
      errorCode: e.code,
      error: e.message,
    );
  }

  Object? decoded;
  try {
    decoded = jsonDecode(details);
  } on FormatException {
    // Plain-text details, e.g. an app extension's own message.
  }
  if (decoded case {'exception': final String exception}) {
    final stack = decoded['stack'];
    return VmServiceExtensionException(
      'Extension $extensionName failed',
      errorCode: e.code,
      error: exception,
      stackTrace: stack is String ? stack : null,
    );
  }
  return VmServiceExtensionException(
    'Extension $extensionName failed',
    errorCode: e.code,
    error: details,
  );
}
