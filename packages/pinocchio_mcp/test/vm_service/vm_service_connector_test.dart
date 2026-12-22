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
    late List<Object?> calledIsolates;

    /// Starts a VM service that answers only the methods in [answers], each
    /// after its delay in [delays]. An answer with a `code` is an error.
    ///
    /// Announces [services] once the client listens to the service stream.
    /// [onRequest] runs before each answer, e.g. to change [answers].
    Future<void> serve(
      Map<String, Map<String, dynamic>> answers, {
      Map<String, Duration> delays = const {},
      List<String> services = const [],
      void Function(String method)? onRequest,
    }) async {
      calledIsolates = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      uri = 'ws://127.0.0.1:${server.port}/ws';
      server.transform(WebSocketTransformer()).listen((socket) {
        socket.listen((message) {
          final request = jsonDecode(message as String) as Map<String, dynamic>;
          onRequest?.call(request['method'] as String);
          final params = request['params'] as Map<String, dynamic>?;
          calledIsolates.add(params?['isolateId']);
          final result = answers[request['method']];
          if (result == null) return; // Never answer, like a stuck app.
          final delay = delays[request['method']] ?? Duration.zero;
          Future<void>.delayed(delay, () {
            if (socket.closeCode != null) return;
            socket.add(
              jsonEncode({
                'jsonrpc': '2.0',
                'id': request['id'],
                result.containsKey('code') ? 'error' : 'result': result,
              }),
            );
            if (request['method'] != 'streamListen') return;
            for (final service in services) {
              socket.add(jsonEncode(_serviceRegistered(service)));
            }
          });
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
        await serve(_pinocchioApp);
        final connector = VmServiceConnector();
        addTearDown(connector.disconnect);

        await connector.connect(uri, timeout: const Duration(seconds: 5));

        expect(connector.isConnected, isTrue);
        expect(await connector.hotReload(), isFalse);
      },
    );

    test('a late service stream answer still enables hot reload', () async {
      await serve(
        {
          ..._pinocchioApp,
          'streamListen': {'type': 'Success'},
          'reloadSources': {'type': 'ReloadReport', 'success': true},
        },
        delays: {'streamListen': const Duration(milliseconds: 800)},
      );
      final connector = VmServiceConnector();
      addTearDown(connector.disconnect);

      await connector.connect(uri, timeout: const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(await connector.hotReload(), isTrue);
    });

    group('then an app that stops answering', () {
      const snapshot =
          '${PinocchioExtensions.prefix}${PinocchioExtensions.snapshot}';
      const scrollTo =
          '${PinocchioExtensions.prefix}${PinocchioExtensions.scrollTo}';
      const custom = '${PinocchioExtensions.prefix}myApp.login';
      late Map<String, Map<String, dynamic>> answers;

      Future<VmServiceConnector> connect({
        Map<String, Duration> delays = const {},
        List<String> services = const [],
      }) async {
        answers = {
          ..._pinocchioApp,
          'streamListen': {'type': 'Success'},
        };
        await serve(answers, delays: delays, services: services);
        final connector = VmServiceConnector()
          ..callTimeout = const Duration(milliseconds: 200)
          ..slowCallTimeout = const Duration(seconds: 1);
        addTearDown(connector.disconnect);
        await connector.connect(uri, timeout: const Duration(seconds: 5));
        return connector;
      }

      final notAnswering = throwsA(
        isA<AppNotAnsweringException>().having(
          (e) => '$e',
          'text',
          allOf(
            contains('foreground'),
            contains('awake'),
            contains('paused in the debugger'),
          ),
        ),
      );

      test('fails the call, then works once the app is back', () async {
        final connector = await connect();

        await expectLater(
          connector.call(PinocchioExtensions.snapshot),
          notAnswering,
        );

        answers[snapshot] = {'elements': <Object>[]};
        expect(
          await connector.call(PinocchioExtensions.snapshot),
          contains('elements'),
        );
      });

      test('gives scrollTo and app extensions more time', () async {
        const slow = Duration(milliseconds: 500);
        final connector = await connect(delays: {scrollTo: slow, custom: slow});
        answers[scrollTo] = {'status': 'Success'};
        answers[custom] = {'status': 'Success'};

        await connector.call(PinocchioExtensions.scrollTo);
        await connector.callCustomExtension('myApp.login');
      });

      test('fails hot reload', () async {
        final connector = await connect(services: ['reloadSources']);

        await expectLater(connector.hotReload(), notAnswering);
      });

      test('fails hot restart, then follows a late one', () async {
        final connector = await connect(
          delays: {'s0.hotRestart': const Duration(milliseconds: 1300)},
          services: ['hotRestart'],
        );
        answers['s0.hotRestart'] = {'type': 'Success'};

        await expectLater(connector.hotRestart(), notAnswering);

        answers['getVM'] = {
          'type': 'VM',
          'isolates': [
            {'type': '@Isolate', 'id': 'isolates/2', 'name': 'main'},
          ],
        };
        answers[snapshot] = {'elements': <Object>[]};
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await connector.call(PinocchioExtensions.snapshot);
        expect(calledIsolates.last, 'isolates/2');
      });
    });

    group('then hotRestart', () {
      const firstFrame = 'ext.flutter.didSendFirstFrameRasterizedEvent';
      const getVersion =
          '${PinocchioExtensions.prefix}${PinocchioExtensions.getVersion}';
      late Map<String, Map<String, dynamic>> answers;
      late List<Object?> requests;

      setUp(() {
        requests = [];
        answers = {
          ..._pinocchioApp,
          'streamListen': {'type': 'Success'},
          's0.hotRestart': {'type': 'Success'},
          firstFrame: {'enabled': 'true'},
          getVersion: {'platform': 'ios'},
        };
      });

      Future<VmServiceConnector> connect({
        List<String> services = const ['hotRestart'],
        void Function(String method)? onRequest,
      }) async {
        await serve(
          answers,
          services: services,
          onRequest: (method) {
            requests.add(method);
            onRequest?.call(method);
          },
        );
        final connector = VmServiceConnector();
        addTearDown(connector.disconnect);
        await connector.connect(uri, timeout: const Duration(seconds: 5));
        // The connect tool's version check.
        await connector.call(PinocchioExtensions.getVersion);
        return connector;
      }

      Map<String, dynamic> vmWith(List<String> isolateIds) => {
        'type': 'VM',
        'isolates': [
          for (final id in isolateIds)
            {'type': '@Isolate', 'id': id, 'name': 'main'},
        ],
      };

      test('waits for the new isolate and its first frame', () async {
        var vmReads = 0;
        var frameReads = 0;
        final connector = await connect(
          onRequest: (method) {
            if (!requests.contains('s0.hotRestart')) return;
            // The old isolate is still listed, and the new one comes late.
            if (method == 'getVM') {
              answers['getVM'] = vmWith([
                'isolates/1',
                if (++vmReads > 1) 'isolates/2',
              ]);
            }
            if (method == firstFrame) {
              answers[firstFrame] = {'enabled': '${++frameReads > 1}'};
            }
          },
        );

        await connector.hotRestart();

        expect(vmReads, 2);
        expect(frameReads, 2);
        expect(connector.isConnected, isTrue);
      });

      test('returns without a first frame, like in a hidden app', () async {
        answers[firstFrame] = {'enabled': 'false'};
        final connector = await connect(
          onRequest: (method) {
            if (method == 's0.hotRestart') {
              answers['getVM'] = vmWith(['isolates/2']);
            }
          },
        );

        await connector.hotRestart(
          firstFrameTimeout: const Duration(milliseconds: 200),
        );
      });

      test('fails when the restarted app stops at a breakpoint', () async {
        answers.remove(firstFrame); // Never answers.
        final connector = await connect(
          onRequest: (method) {
            if (method == 's0.hotRestart') {
              answers['getVM'] = vmWith(['isolates/2']);
            }
          },
        );

        await expectLater(
          connector.hotRestart(
            firstFrameTimeout: const Duration(milliseconds: 200),
          ),
          throwsA(_hotRestartError('paused in the debugger')),
        );
      });

      test('fails when no new isolate runs pinocchio, then recovers', () async {
        var restarts = 0;
        final connector = await connect(
          onRequest: (method) {
            if (method == 's0.hotRestart' && ++restarts == 2) {
              answers['getVM'] = vmWith(['isolates/2', 'isolates/3']);
            }
          },
        );

        await expectLater(
          connector.hotRestart(
            isolateTimeout: const Duration(milliseconds: 200),
          ),
          throwsA(_hotRestartError('main() still initializes')),
        );

        // main() was only paused: the next call finds the new isolate.
        answers['getVM'] = vmWith(['isolates/2']);
        await connector.call('didSendFirstFrameRasterizedEvent');
        expect(calledIsolates.last, 'isolates/2');

        await connector.hotRestart();
        expect(calledIsolates.last, 'isolates/3');
      });

      test('fails when the app was not started with flutter run', () async {
        final connector = await connect(services: const []);

        await expectLater(
          connector.hotRestart(),
          throwsA(_hotRestartError('started with `flutter run`')),
        );
      });

      test('restarts an app that is paused in the debugger', () async {
        final connector = await connect(
          onRequest: (method) {
            if (method == 's0.hotRestart') {
              answers['getVM'] = vmWith(['isolates/2']);
            }
          },
        );
        answers.remove(getVersion); // Never answers.

        await connector.hotRestart().timeout(const Duration(seconds: 5));
      });

      test('refuses a web app, which the restart would break', () async {
        answers[getVersion] = {'platform': 'web'};
        final connector = await connect();

        await expectLater(
          connector.hotRestart(),
          throwsA(_hotRestartError('Web apps')),
        );
        expect(requests, isNot(contains('s0.hotRestart')));
      });

      test('a rejected restart fails and keeps the connection', () async {
        answers['s0.hotRestart'] = {
          'code': -32603,
          'message': 'Unable to restart',
        };
        final connector = await connect();

        await expectLater(
          connector.hotRestart(),
          throwsA(_hotRestartError('Unable to restart')),
        );
        expect(
          await connector.call('didSendFirstFrameRasterizedEvent'),
          containsPair('enabled', 'true'),
        );
      });
    });
  });
}

Matcher _hotRestartError(String text) => isA<HotRestartException>().having(
  (e) => e.message,
  'message',
  contains(text),
);

/// The event that announces [service], as the flutter tool's client `s0`.
Map<String, dynamic> _serviceRegistered(String service) => {
  'jsonrpc': '2.0',
  'method': 'streamNotify',
  'params': {
    'streamId': 'Service',
    'event': {
      'type': 'Event',
      'kind': 'ServiceRegistered',
      'timestamp': 0,
      'service': service,
      'method': 's0.$service',
    },
  },
};

/// The answers of an app whose only isolate runs pinocchio_flutter.
const _pinocchioApp = <String, Map<String, dynamic>>{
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
};
