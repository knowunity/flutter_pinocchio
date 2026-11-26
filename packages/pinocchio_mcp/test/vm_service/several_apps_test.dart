import 'package:mcp_dart/mcp_dart.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_context.dart';
import 'package:test/test.dart';

import '../support/fake_app_connector.dart';

/// Records what [VmServiceContext.registerTools] registers, so a test can read
/// the schemas and call the tools the way an MCP client would.
class _RecordingServer extends McpServer {
  _RecordingServer() : super(const Implementation(name: 'test', version: '0'));

  final schemas = <String, ToolInputSchema?>{};
  final callbacks = <String, ToolFunction>{};

  @override
  RegisteredTool registerTool(
    String name, {
    String? title,
    String? description,
    ToolInputSchema? inputSchema,
    ToolOutputSchema? outputSchema,
    ToolAnnotations? annotations,
    Map<String, dynamic>? meta,
    required ToolFunction callback,
  }) {
    schemas[name] = inputSchema;
    callbacks[name] = callback;
    return super.registerTool(
      name,
      title: title,
      description: description,
      inputSchema: inputSchema,
      outputSchema: outputSchema,
      annotations: annotations,
      meta: meta,
      callback: callback,
    );
  }
}

/// The tools never read the request context, so an inert one will do.
final _extra = RequestHandlerExtra(
  signal: BasicAbortController().signal,
  requestId: 1,
  sendNotification: (notification, {relatedTask}) async {},
  sendRequest: <T extends BaseResultData>(request, resultFactory, options) =>
      throw UnimplementedError(),
);

List<String> textsOf(CallToolResult r) => [
  for (final c in r.content)
    if (c is TextContent) c.text,
];

/// Lets the registry's `done` listeners run.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  late FakeConnectorFactory factory;
  late VmServiceContext context;
  late _RecordingServer server;

  setUp(() {
    factory = FakeConnectorFactory();
    context = VmServiceContext(connectorFactory: factory.call);
    server = _RecordingServer();
    context.registerTools(server);
  });

  Future<CallToolResult> tool(
    String name, [
    Map<String, dynamic> args = const {},
  ]) async => await server.callbacks[name]!(args, _extra);

  Future<void> connectAs(String platform, String uri) async {
    factory.platform = platform;
    await context.connectApp(uri);
  }

  group('connect', () {
    test('names the app after its platform, numbering repeats', () async {
      await connectAs('ios', 'ws://127.0.0.1:1/ws');
      await connectAs('ios', 'ws://127.0.0.1:2/ws');
      await connectAs('android', 'ws://127.0.0.1:3/ws');

      expect(context.connections.names, ['ios', 'ios2', 'android']);
    });

    test('falls back to appN when the platform is unknown', () async {
      await context.connectApp('ws://127.0.0.1:1/ws');
      expect(context.connections.names, ['app1']);
    });

    test('takes an explicit name', () async {
      factory.platform = 'ios';
      final result = await tool('connect', {
        'uri': 'ws://127.0.0.1:1/ws',
        'name': 'alice',
      });

      expect(result.isError, isFalse);
      expect(context.connections.names, ['alice']);
    });

    test('rejects a taken name without opening a connection', () async {
      await context.connectApp('ws://127.0.0.1:1/ws', name: 'alice');

      final result = await context.connectApp(
        'ws://127.0.0.1:2/ws',
        name: 'alice',
      );

      expect(result.isError, isTrue);
      expect(
        textsOf(result).single,
        'An app named "alice" is already connected. Pick another name, or '
        'call disconnect with app "alice" first.',
      );
      expect(factory.opened, hasLength(1));
    });

    test('rejects a URI that is already connected', () async {
      await connectAs('ios', 'ws://127.0.0.1:1/ws');

      final result = await context.connectApp('ws://127.0.0.1:1/ws');

      expect(result.isError, isTrue);
      expect(
        textsOf(result).single,
        'The app at ws://127.0.0.1:1/ws is already connected as "ios". '
        'Call disconnect with app "ios" first to reconnect.',
      );
      expect(context.connections.length, 1);
    });

    test(
      'a second app result names it and the apps already connected',
      () async {
        await connectAs('ios', 'ws://127.0.0.1:1/ws');
        await connectAs('android', 'ws://127.0.0.1:2/ws');
        final ios = factory.opened.first;
        ios.calls.clear();

        final result = await tool('connect', {'uri': 'ws://127.0.0.1:3/ws'});

        final texts = textsOf(result);
        expect(texts.first, 'app: android2');
        expect(
          texts[1],
          startsWith(
            'Connected to app at ws://127.0.0.1:3/ws. '
            'Also connected: "ios", "android".\n',
          ),
        );
        expect(ios.calls, isEmpty);
      },
    );
  });

  group('tool calls', () {
    test('every app tool takes an optional "app" parameter', () {
      const connectionTools = {'connect', 'disconnect', 'apps'};
      final appTools = server.schemas.keys.where(
        (n) => !connectionTools.contains(n),
      );

      expect(appTools, isNotEmpty);
      for (final name in appTools) {
        final schema = server.schemas[name]!;
        expect(schema.properties, contains('app'), reason: name);
        expect(schema.required ?? const [], isNot(contains('app')));
      }
    });

    test(
      'with one app, "app" can be left out and output is untagged',
      () async {
        await connectAs('ios', 'ws://127.0.0.1:1/ws');

        final result = await tool('screen');

        expect(result.isError, isFalse);
        expect(textsOf(result).single, startsWith('Current screen.'));
      },
    );

    test('with several apps and no "app", the error names them', () async {
      await connectAs('ios', 'ws://127.0.0.1:1/ws');
      await connectAs('android', 'ws://127.0.0.1:2/ws');

      final result = await tool('screen');

      expect(result.isError, isTrue);
      expect(
        textsOf(result).single,
        'screen failed: Several apps are connected: "ios", "android". '
        'Pass "app" to choose one.',
      );
    });

    test('"app" routes the call to that app and tags the result', () async {
      await connectAs('ios', 'ws://127.0.0.1:1/ws');
      await connectAs('android', 'ws://127.0.0.1:2/ws');
      final [ios, android] = factory.opened;
      ios.calls.clear();
      android.calls.clear();

      final result = await tool('screen', {'app': 'android'});

      expect(textsOf(result).first, 'app: android');
      expect(textsOf(result)[1], startsWith('Current screen.'));
      expect(android.calls, isNotEmpty);
      expect(ios.calls, isEmpty);
    });

    test('an unknown "app" names the connected apps', () async {
      await connectAs('ios', 'ws://127.0.0.1:1/ws');

      final result = await tool('screen', {'app': 'web'});

      expect(result.isError, isTrue);
      expect(
        textsOf(result).single,
        'screen failed: No app named "web" is connected. '
        'Connected apps: "ios".',
      );
    });

    test('dropping one app leaves the other working, untagged', () async {
      await connectAs('ios', 'ws://127.0.0.1:1/ws');
      await connectAs('android', 'ws://127.0.0.1:2/ws');

      factory.opened.first.drop();
      await _settle();

      final result = await tool('screen');
      expect(result.isError, isFalse);
      expect(textsOf(result).single, startsWith('Current screen.'));
      expect(context.connections.names, ['android']);
    });
  });

  group('disconnect', () {
    test('closes only the named app', () async {
      await connectAs('ios', 'ws://127.0.0.1:1/ws');
      await connectAs('android', 'ws://127.0.0.1:2/ws');

      final result = await tool('disconnect', {'app': 'ios'});

      expect(
        textsOf(result).single,
        'Successfully disconnected from app "ios". '
        'Still connected: "android".',
      );
      expect(factory.opened.first.disconnectCount, 1);
      expect(factory.opened.last.disconnectCount, 0);
    });

    test('without "app" among several, names them and closes none', () async {
      await connectAs('ios', 'ws://127.0.0.1:1/ws');
      await connectAs('android', 'ws://127.0.0.1:2/ws');

      final result = await tool('disconnect');

      expect(result.isError, isTrue);
      expect(
        textsOf(result).single,
        'disconnect failed: Several apps are connected: "ios", "android". '
        'Pass "app" to choose one.',
      );
      expect(context.connections.length, 2);
    });

    test('closing the last app reads as before', () async {
      await connectAs('ios', 'ws://127.0.0.1:1/ws');

      final result = await tool('disconnect');

      expect(textsOf(result).single, 'Successfully disconnected from app');
      expect(context.connections.isEmpty, isTrue);
    });
  });

  group('apps', () {
    test('lists name and URI per app', () async {
      await connectAs('ios', 'ws://127.0.0.1:1/ws');
      await context.connectApp('ws://127.0.0.1:2/ws', name: 'bob');

      final result = await tool('apps');

      expect(
        textsOf(result).single,
        'ios  ws://127.0.0.1:1/ws\nbob  ws://127.0.0.1:2/ws',
      );
    });

    test('says so when none is connected', () async {
      final result = await tool('apps');
      expect(textsOf(result).single, 'No app is connected. Use connect first.');
    });
  });
}
