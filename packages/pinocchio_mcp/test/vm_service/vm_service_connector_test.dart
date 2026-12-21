import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:test/test.dart';

void main() {
  group('VmServiceConnector.callCustomExtension', () {
    late VmServiceConnector connector;

    setUp(() {
      connector = VmServiceConnector();
    });

    test('throws ArgumentError when extension name is empty', () {
      expect(
        () => connector.callCustomExtension(''),
        throwsA(isA<ArgumentError>()),
      );
    });

    test(
      'throws ArgumentError when extension name contains ext.flutter. prefix',
      () {
        expect(
          () => connector.callCustomExtension('ext.flutter.myExtension'),
          throwsA(
            isA<ArgumentError>().having(
              (e) => e.message,
              'message',
              contains('must not include the "ext.flutter." prefix'),
            ),
          ),
        );
      },
    );

    test('throws NotConnectedException when not connected', () async {
      await expectLater(
        connector.callCustomExtension('myExtension'),
        throwsA(isA<NotConnectedException>()),
      );
    });

    test('accepts valid extension name with default empty args', () async {
      // Should throw NotConnectedException (not ArgumentError),
      // meaning validation passed.
      await expectLater(
        connector.callCustomExtension('deckNavigation.goToSlide'),
        throwsA(isA<NotConnectedException>()),
      );
    });

    test('accepts valid extension name with custom args', () async {
      await expectLater(
        connector.callCustomExtension('deckNavigation.goToSlide', {
          'slideNumber': '3',
        }),
        throwsA(isA<NotConnectedException>()),
      );
    });
  });

  group('VmServiceConnector.call', () {
    late VmServiceConnector connector;

    setUp(() {
      connector = VmServiceConnector();
    });

    test('throws NotConnectedException when not connected', () async {
      await expectLater(
        connector.call(PinocchioExtensions.pressBackButton),
        throwsA(isA<NotConnectedException>()),
      );
    });

    test('throws NotConnectedException with args when not connected', () async {
      await expectLater(
        connector.call(PinocchioExtensions.tap, {'key': 'my_button'}),
        throwsA(isA<NotConnectedException>()),
      );
    });
  });

  group('VmServiceConnector.connect', () {
    late HttpServer server;
    late String uri;

    /// Starts a VM service that answers only the methods in [answers].
    Future<void> serve(Map<String, Map<String, dynamic>> answers) async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      uri = 'ws://127.0.0.1:${server.port}/ws';
      server.transform(WebSocketTransformer()).listen((socket) {
        socket.listen((message) {
          final request = jsonDecode(message as String) as Map<String, dynamic>;
          final result = answers[request['method']];
          if (result == null) return; // Never answer, like a stuck app.
          socket.add(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': request['id'],
              'result': result,
            }),
          );
        });
      });
    }

    tearDown(() => server.close(force: true));

    test('gives up with a hint when the app does not answer', () async {
      await serve({});
      final connector = VmServiceConnector();

      await expectLater(
        connector.connect(uri, timeout: const Duration(milliseconds: 700)),
        throwsA(
          isA<TimeoutException>().having(
            (e) => e.message,
            'message',
            allOf(contains(uri), contains('paused in the debugger')),
          ),
        ),
      );
      expect(connector.isConnected, isFalse);
      await connector.done;
    });

    test(
      'carries on without the service stream, then hot reload fails',
      () async {
        await serve({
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
        });
        final connector = VmServiceConnector();
        addTearDown(connector.disconnect);

        await connector.connect(uri, timeout: const Duration(seconds: 5));

        expect(connector.isConnected, isTrue);
        expect(await connector.hotReload(), isFalse);
      },
    );
  });
}
