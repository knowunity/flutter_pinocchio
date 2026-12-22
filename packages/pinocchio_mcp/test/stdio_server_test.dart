import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pinocchio_mcp/pinocchio_mcp.dart';
import 'package:pinocchio_mcp/src/vm_service/pinocchio_extensions.dart';
import 'package:test/test.dart';

/// Runs the real executable, since only a process can show that it exits.
void main() {
  late Process process;
  late Stream<Map<String, dynamic>> responses;

  setUp(() async {
    process = await Process.start(Platform.resolvedExecutable, [
      'run',
      'bin/pinocchio_mcp.dart',
    ]);
    addTearDown(() => process.kill(ProcessSignal.sigkill));
    unawaited(process.stderr.drain<void>());
    responses = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .map((line) => jsonDecode(line) as Map<String, dynamic>)
        .asBroadcastStream();
    // Keeps stdout drained when a test doesn't read it.
    responses.listen((_) {});
  });

  void send(Map<String, dynamic> message) =>
      process.stdin.writeln(jsonEncode({'jsonrpc': '2.0', ...message}));

  Future<void> callConnect(String uri) async {
    final initialized = responses.firstWhere((m) => m['id'] == 1);
    send({
      'id': 1,
      'method': 'initialize',
      'params': {
        'protocolVersion': '2025-06-18',
        'capabilities': <String, dynamic>{},
        'clientInfo': {'name': 'test', 'version': '1.0.0'},
      },
    });
    await initialized;
    send({'method': 'notifications/initialized'});
    send({
      'id': 2,
      'method': 'tools/call',
      'params': {
        'name': 'connect',
        'arguments': {'uri': uri},
      },
    });
  }

  Future<void> expectExitsWhenStdinCloses() async {
    await process.stdin.close();
    // Less than the 30 s a connect in flight may take.
    expect(await process.exitCode.timeout(const Duration(seconds: 15)), 0);
  }

  test('exits when stdin closes', () async {
    await expectExitsWhenStdinCloses();
  });

  test('disconnects the apps when stdin closes', () async {
    final app = await _FakeApp.start(answers: true);
    final connected = responses.firstWhere((m) => m['id'] == 2);
    await callConnect(app.uri);
    await connected;

    await expectExitsWhenStdinCloses();

    // An app the server didn't disconnect sees no close frame.
    expect(await app.closeCode, WebSocketStatus.noStatusReceived);
  });

  test('exits while connect waits for an app that never answers', () async {
    final app = await _FakeApp.start(answers: false);
    await callConnect(app.uri);
    await app.firstRequest;

    await expectExitsWhenStdinCloses();
  });
}

/// A VM service with one app isolate. With `answers: false` it accepts the
/// connection but never replies.
class _FakeApp {
  _FakeApp._(this._server, this._answers) {
    _server.transform(WebSocketTransformer()).listen((socket) {
      socket.listen(
        (message) => _onRequest(socket, message as String),
        onDone: () => _closeCode.complete(socket.closeCode),
      );
    });
  }

  static Future<_FakeApp> start({required bool answers}) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    return _FakeApp._(server, answers);
  }

  final HttpServer _server;
  final bool _answers;
  final _firstRequest = Completer<void>();
  final _closeCode = Completer<int?>();

  String get uri => 'ws://127.0.0.1:${_server.port}/ws';
  Future<void> get firstRequest => _firstRequest.future;
  Future<int?> get closeCode => _closeCode.future;

  void _onRequest(WebSocket socket, String message) {
    if (!_firstRequest.isCompleted) _firstRequest.complete();
    if (!_answers) return;
    final request = jsonDecode(message) as Map<String, dynamic>;
    final result = _results[request['method']];
    socket.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': request['id'],
        if (result != null)
          'result': result
        else
          'error': {'code': -32601, 'message': 'Method not found'},
      }),
    );
  }

  static const _results = <String, Map<String, dynamic>>{
    'streamListen': {'type': 'Success'},
    'getVM': {
      'type': 'VM',
      'isolates': [
        {'type': '@Isolate', 'id': 'isolates/1', 'name': 'main'},
      ],
    },
    'getIsolate': {
      'type': 'Isolate',
      'id': 'isolates/1',
      'name': 'main',
      'extensionRPCs': [
        '${PinocchioExtensions.prefix}${PinocchioExtensions.getLogs}',
      ],
    },
    '${PinocchioExtensions.prefix}${PinocchioExtensions.getVersion}': {
      'version': version,
    },
  };
}
