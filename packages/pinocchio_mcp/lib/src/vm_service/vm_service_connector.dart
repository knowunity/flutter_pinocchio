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

  /// The isolates from before a hot restart whose new isolate is not found
  /// yet. Empty once [_isolateId] is current.
  Set<String?> _replacedIsolates = const {};

  /// The platform from the last `getVersion` answer, which the `connect` tool
  /// asks for. Kept because a paused app could not answer [hotRestart].
  String? _platform;
  StreamSubscription<Event>? _serviceEventSubscription;

  /// Whether the service event stream answered, so hot reload and hot restart
  /// can find the flutter tool's services.
  bool _serviceStreamJoined = false;

  final Map<String, String?> _registeredServices = {};
  final Map<String, List<Completer<String?>>> _pendingServiceRequests = {};

  @override
  Future<void> get done => _done.future;

  /// Returns true if currently connected to a VM service.
  @override
  bool get isConnected => _service != null && _isolateId != null;

  /// How long [connect] waits for the app before it gives up.
  static const connectTimeout = Duration(seconds: 30);

  /// How long a call to a built-in extension may take.
  Duration callTimeout = const Duration(seconds: 30);

  /// How long calls that can be slow on purpose may take: hot reload and hot
  /// restart (they compile), `scrollTo` (up to 200 drags) and the app's own
  /// extensions.
  Duration slowCallTimeout = const Duration(minutes: 2);

  /// Connects to a VM service at the given URI.
  ///
  /// Throws [TimeoutException] when the app does not answer within [timeout].
  /// Single-use: throws [StateError] if this connector was used before.
  Future<void> connect(String uri, {Duration timeout = connectTimeout}) async {
    if (_service != null || _done.isCompleted) {
      throw StateError(
        'VmServiceConnector is single-use; create a new one per connection',
      );
    }

    _logger.info('Connecting to VM service at $uri');

    try {
      await _connect(uri).timeout(timeout);
    } on TimeoutException {
      _logger.severe('VM service at $uri did not answer within $timeout');
      await disconnect();
      throw TimeoutException(appNotAnsweringMessage(uri, timeout), timeout);
    } catch (err) {
      _logger.severe('Failed to connect to VM service', err);
      await disconnect();
      rethrow;
    }
  }

  Future<void> _connect(String uri) async {
    final service = await vmServiceConnectUri(uri);
    // connect timed out while the socket was opening; nobody owns it now.
    if (_done.isCompleted) {
      await service.dispose();
      return;
    }
    _service = service;
    unawaited(service.onDone.then((_) => _markDone()));
    _serviceEventSubscription = service.onServiceEvent.listen((e) {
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
    // DDS sometimes never answers this; carry on without service events.
    // The flag is set by the future itself, so a late answer still counts.
    final joined = service
        .streamListen(EventStreams.kService)
        .then<void>((_) => _serviceStreamJoined = true);
    try {
      await joined.timeout(const Duration(milliseconds: 500));
    } catch (err) {
      _logger.info('Skipped the service event stream: $err');
    }

    final isolateId = await _findIsolateWithPinocchioExtensions();
    if (_done.isCompleted) return; // connect timed out meanwhile.
    _isolateId = isolateId;
    _logger.info('Connected to isolate: $_isolateId');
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

    final slow =
        extensionName == PinocchioExtensions.scrollTo ||
        !PinocchioExtensions.all.contains(extensionName);
    try {
      final response = await _answerWithin(
        slow ? slowCallTimeout : callTimeout,
        () async {
          if (_replacedIsolates.isNotEmpty) await _findRestartedIsolate();
          return _service!.callServiceExtension(
            '${PinocchioExtensions.prefix}$extensionName',
            isolateId: _isolateId,
            args: args,
          );
        }(),
      );

      final responseJson = response.json;
      if (responseJson == null) {
        throw VmServiceExtensionException(
          'Extension $extensionName returned null response',
        );
      }

      _logger.finest('Extension response: $responseJson');
      if (extensionName == PinocchioExtensions.getVersion) {
        _platform = responseJson['platform'] as String?;
      }

      return responseJson;
    } on RPCError catch (e) {
      _logger.severe('Error calling extension $extensionName', e);
      throw extensionExceptionFromRpcError(extensionName, e);
    } catch (err) {
      _logger.severe('Error calling extension $extensionName', err);
      rethrow;
    }
  }

  /// [answer], or an [AppNotAnsweringException] after [limit].
  Future<T> _answerWithin<T>(Duration limit, Future<T> answer) => answer
      .timeout(limit, onTimeout: () => throw AppNotAnsweringException(limit));

  /// Performs a hot reload of the Flutter app.
  ///
  /// Returns information about the reload result.
  /// Throws [NotConnectedException] if not connected.
  @override
  Future<bool> hotReload() async {
    _ensureConnected();

    _logger.info('Performing hot reload');

    // Without service events we can't see the flutter tool's reload, and the
    // VM's own reloadSources doesn't rebuild the widgets.
    if (!_serviceStreamJoined) {
      _logger.warning('Hot reload unavailable: no service event stream');
      return false;
    }

    try {
      final method = await _waitForServiceRegistration('reloadSources');
      if (method == null) {
        final report = await _answerWithin(
          slowCallTimeout,
          _service!.reloadSources(_isolateId!),
        );
        _logger.fine('Hot reload completed: success=${report.success}');
        return report.success ?? false;
      } else {
        final result = await _answerWithin(
          slowCallTimeout,
          _service!.callMethod(method, isolateId: _isolateId!),
        );
        _logger.fine('Hot reload completed: result=${result.json}');
        return result.json?['type'] == 'Success';
      }
    } catch (err) {
      _logger.severe('Hot reload failed', err);
      rethrow;
    }
  }

  @override
  Future<void> hotRestart({
    Duration isolateTimeout = connectTimeout,
    Duration firstFrameTimeout = const Duration(seconds: 10),
  }) async {
    _ensureConnected();

    // The web debugger's hotRestart only works after `flutter run` compiled
    // for it. Called on its own it fails and takes the running app down.
    if (_platform == 'web') {
      throw const HotRestartException(
        'Web apps cannot be hot restarted from here. Press R in the '
        '`flutter run` terminal instead, then disconnect and connect again.',
      );
    }

    _logger.info('Performing hot restart');

    final method = _serviceStreamJoined
        ? await _waitForServiceRegistration('hotRestart')
        : null;
    if (method == null) {
      throw const HotRestartException(
        'No hot restart service found. The app must be started with '
        '`flutter run`, and that process must still be running.',
      );
    }

    final vm = await _answerWithin(callTimeout, _service!.getVM());
    final oldIsolates = {for (final i in vm.isolates ?? <IsolateRef>[]) i.id};
    try {
      await _answerWithin(
        slowCallTimeout,
        // Set by the answer itself, so a restart that finishes after the limit
        // still moves the next call to the new isolate.
        _service!
            .callMethod(method)
            .then((_) => _replacedIsolates = oldIsolates),
      );
    } on RPCError catch (err) {
      _logger.severe('Hot restart failed', err);
      throw HotRestartException(
        '${err.message.trim()}. Check the `flutter run` output, e.g. for a '
        'compile error.',
      );
    }

    await _waitForNewIsolate(isolateTimeout);
    await _waitForFirstFrame(firstFrameTimeout);
  }

  /// Moves the connection to the isolate that replaced [_replacedIsolates].
  Future<void> _findRestartedIsolate() async {
    _isolateId = await _findIsolateWithPinocchioExtensions(
      except: _replacedIsolates,
    );
    _replacedIsolates = const {};
    _logger.info('Restarted into isolate: $_isolateId');
  }

  /// Waits for the restarted app to register the pinocchio extensions, which
  /// happens some time into its `main()`. If that takes longer than [timeout],
  /// the next [call] looks again.
  Future<void> _waitForNewIsolate(Duration timeout) async {
    final sw = Stopwatch()..start();
    while (true) {
      _ensureConnected(); // The app may quit while it restarts.
      try {
        return await _findRestartedIsolate().timeout(timeout);
      } on Exception catch (err) {
        if (sw.elapsed >= timeout) {
          _logger.severe('No new isolate after the hot restart', err);
          throw HotRestartException(
            'The app restarted, but Pinocchio did not start within '
            '${timeout.inSeconds} s. Check that main() still initializes '
            'pinocchio_flutter and does not fail before that. If it is paused '
            'in the debugger, resume it and call screen.',
          );
        }
      }
      await Future<void>.delayed(_restartPollInterval);
    }
  }

  /// Waits until the app has drawn its first frame. Before that the screen is
  /// empty, e.g. while `main()` still runs its setup ahead of `runApp`.
  ///
  /// Gives up silently after [timeout] while the app still answers: a hidden
  /// app draws no frames. Throws [HotRestartException] when it doesn't answer.
  Future<void> _waitForFirstFrame(Duration timeout) async {
    final sw = Stopwatch()..start();
    while (sw.elapsed < timeout) {
      try {
        final response = await call(
          'didSendFirstFrameRasterizedEvent',
        ).timeout(timeout);
        if (response['enabled'] == 'true') return;
      } on TimeoutException {
        throw const HotRestartException(
          'The app restarted but does not answer. It is probably paused in '
          'the debugger, e.g. at a breakpoint in main(). Resume it, then call '
          'screen.',
        );
      }
      await Future<void>.delayed(_restartPollInterval);
    }
    _logger.warning('No first frame within $timeout after the hot restart');
  }

  static const _restartPollInterval = Duration(milliseconds: 100);

  /// Extension whose presence marks the isolate running pinocchio_flutter.
  static const _probeExtension =
      '${PinocchioExtensions.prefix}${PinocchioExtensions.getLogs}';

  /// Finds the first isolate that has the pinocchio extensions, skipping the
  /// ones with an id in [except].
  ///
  /// Throws an exception if no suitable isolate is found.
  Future<String> _findIsolateWithPinocchioExtensions({
    Set<String?> except = const {},
  }) async {
    final vm = await _service!.getVM();
    if (vm.isolates == null || vm.isolates!.isEmpty) {
      throw Exception('No isolates found in the VM');
    }

    // Find the first isolate that has the getLogs extension
    for (final isolateRef in vm.isolates!) {
      if (isolateRef.id == null || except.contains(isolateRef.id)) {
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

/// The error text for an app at [uri] that did not answer within [after].
String appNotAnsweringMessage(String uri, Duration after) =>
    'No answer from the app at $uri after ${after.inSeconds} s. Check that '
    'the device is awake, the app is not paused in the debugger, and the URI '
    'is current (it changes on every flutter run).';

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
