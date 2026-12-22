import 'dart:io';

import 'package:logging/logging.dart' as logging;
import 'package:mcp_dart/mcp_dart.dart';
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/vm_service/app_connection.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/tool_runner.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_context.dart';
import 'package:test/test.dart';

import '../support/fake_app_connector.dart';

const _tree = <Map<String, dynamic>>[
  {
    'id': 1,
    'role': 'button',
    'label': 'Save',
    'rect': [0, 0, 100, 40],
    'actions': ['tap'],
  },
];

/// The wrapped tools never read the request context, so an inert one will do.
final _extra = RequestHandlerExtra(
  signal: BasicAbortController().signal,
  requestId: 1,
  sendNotification: (notification, {relatedTask}) async {},
  sendRequest: <T extends BaseResultData>(request, resultFactory, options) =>
      throw UnimplementedError(),
);

String textOf(CallToolResult r) => (r.content.first as TextContent).text;

/// Lets the registry's `done` listeners run.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  late FakeConnectorFactory factory;
  late VmServiceContext context;

  setUp(() {
    factory = FakeConnectorFactory();
    context = VmServiceContext(connectorFactory: factory.call);
  });

  Future<CallToolResult> connect([String uri = 'ws://127.0.0.1:1/ws']) =>
      context.connectApp(uri);

  test(
    'connect returns the same first screen a lone session renders',
    () async {
      factory.tree = _tree;

      final result = await connect();

      final reference =
          await FastSession(
            FakeAppConnector()..tree = _tree,
            logging.Logger.detached('reference'),
          ).buildResult(
            'Connected to app at ws://127.0.0.1:1/ws.',
            expectChange: false,
          );
      expect(result.isError, anyOf(isNull, isFalse));
      expect(textOf(result), textOf(reference));
      expect(
        textOf(result),
        startsWith('Connected to app at ws://127.0.0.1:1/ws.\n'),
      );
      expect(textOf(result), contains('button "Save"'));
    },
  );

  test(
    'connect registers one connection named app1 with its own logger',
    () async {
      await connect();

      final connection = context.connections['app1']!;
      expect(connection.name, 'app1');
      expect(connection.logger.fullName, AppConnection.loggerName('app1'));
      expect(connection.connector, same(factory.opened.single));
    },
  );

  const target = 'ws://127.0.0.1:52341/abc=/ws';
  for (final (input, expected) in [
    ('http://127.0.0.1:52341/abc=/', target),
    ('http://127.0.0.1:52341/abc=', target),
    (' http://127.0.0.1:52341/abc=/\n', target),
    (target, target),
    ('https://example.test/abc=/', 'wss://example.test/abc=/ws'),
    ('http://127.0.0.1:9101?uri=http://127.0.0.1:52341/abc=/', target),
    ('http://127.0.0.1:52341/abc=/devtools/?uri=$target', target),
    (
      'http://127.0.0.1:9101/inspector'
          '?uri=http%3A%2F%2F127.0.0.1%3A52341%2Fabc%3D%2F',
      target,
    ),
  ]) {
    test('connect turns "${input.trim()}" into $expected', () async {
      await connect(input);

      expect(context.connections['app1']!.uri, expected);
    });
  }

  for (final input in [
    '',
    'garbage',
    'localhost:52341/abc=/',
    '127.0.0.1:52341/abc=/',
    'file:///tmp/app',
    'http://127.0.0.1:9101?uri=garbage',
    'http://127.0.0.1:9101?uri=%FF',
  ]) {
    test('connect rejects "$input" without opening a connection', () async {
      final result = await connect(input);

      expect(result.isError, isTrue);
      expect(textOf(result), contains('is not a VM service URI'));
      expect(factory.opened, isEmpty);
    });
  }

  test('a second connect keeps the first app', () async {
    await connect('ws://127.0.0.1:1/ws');
    await connect('ws://127.0.0.1:2/ws');

    expect(context.connections.names, ['app1', 'app2']);
    expect(factory.opened.first.disconnectCount, 0);
    expect(context.connections['app2']!.connector, same(factory.opened.last));
  });

  test('a version mismatch disconnects and leaves no connection', () async {
    factory.version = '0.0.0-other';

    final result = await context.connectApp('ws://127.0.0.1:1/ws');

    expect(result.isError, isTrue);
    expect(textOf(result), startsWith('Version mismatch: pinocchio_mcp is '));
    expect(
      textOf(result),
      contains('but pinocchio_flutter binding is 0.0.0-other.'),
    );
    expect(factory.opened.single.disconnectCount, 1);
    expect(context.connections.isEmpty, isTrue);
  });

  test('a version check that never answers times out and cleans up', () async {
    context = VmServiceContext(
      connectorFactory: factory.call,
      handshakeTimeout: const Duration(milliseconds: 100),
    );
    factory.versionHangs = true;

    final result = await connect();

    expect(result.isError, isTrue);
    expect(textOf(result), contains('paused in the debugger'));
    expect(factory.opened.single.disconnectCount, 1);
    expect(context.connections.isEmpty, isTrue);

    factory.versionHangs = false;
    final retry = await connect();
    expect(retry.isError, anyOf(isNull, isFalse));
    expect(context.connections.names, ['app1']);
  });

  test('disconnect closes the app and succeeds even with none', () async {
    await connect();

    final result = await context.disconnectApp(null);
    expect(textOf(result), 'Successfully disconnected from app');
    expect(factory.opened.single.disconnectCount, 1);
    expect(context.connections.isEmpty, isTrue);

    final again = await context.disconnectApp(null);
    expect(textOf(again), 'Successfully disconnected from app');
  });

  test('each connection gets its own screenshot archive', () async {
    final dir = Directory.systemTemp.createTempSync('pinocchio_ctx_test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final context = VmServiceContext(
      screenshotDir: dir.path,
      connectorFactory: factory.call,
    );

    await context.connectApp('ws://127.0.0.1:1/ws');
    await context.connectApp('ws://127.0.0.1:2/ws');
    final first = context.connections['app1']!.archive;
    final second = context.connections['app2']!.archive;

    expect(first, isNotNull);
    expect(second, isNotNull);
    expect(second, isNot(same(first)));
    expect(second!.sessionPath, isNot(first!.sessionPath));
    expect(second.sessionPath, contains('ws-127-0-0-1-2-ws'));
  });

  test('after the app drops, tools report "not connected"', () async {
    await connect();
    final fn = context.runner.wrap(
      'screen',
      (args, conn) async => textResult('should not run'),
    );

    factory.opened.single.drop();
    await _settle();

    expect(context.connections.isEmpty, isTrue);
    final result = await fn(const {}, _extra);
    expect(result.isError, isTrue);
    expect(
      textOf(result),
      'screen failed: Not connected to any app. '
      'Use the connect tool first with the VM service URI.',
    );
  });
}
