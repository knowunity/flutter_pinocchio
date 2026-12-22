import 'package:mcp_dart/mcp_dart.dart';
import 'package:pinocchio_mcp/src/vm_service/app_connector.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_context.dart';
import 'package:test/test.dart';

import '../../support/fake_app_connector.dart';
import '../../support/recording_server.dart';

List<Map<String, dynamic>> _screen(String label) => [
  {
    'id': 1,
    'role': 'button',
    'label': label,
    'rect': [0, 0, 100, 40],
  },
];

void main() {
  late FakeAppConnector app;
  late RecordingServer server;
  late VmServiceContext context;

  setUp(() async {
    final factory = FakeConnectorFactory()..tree = _screen('Checkout');
    context = VmServiceContext(connectorFactory: factory.call);
    server = RecordingServer();
    context.registerTools(server);
    await context.connectApp('ws://127.0.0.1:1/ws');
    app = factory.opened.single;
  });

  Future<CallToolResult> hotRestart() async =>
      await server.callbacks['hot_restart']!(const {}, toolExtra);

  test('hot_restart returns the new screen without a diff', () async {
    context.connections.all.single.session.lastLogCursor = 40;
    app.onHotRestart = () => app.tree = _screen('Home');

    final result = await hotRestart();

    expect(result.isError, isFalse);
    expect(
      textsOf(result).single,
      allOf(contains('Home'), isNot(contains('Δ'))),
    );
    // The old isolate's log cursor means nothing in the new one.
    expect(app.callArgs.last, isNot(contains('logsSince')));
  });

  test('hot_restart reports why it failed', () async {
    app.onHotRestart = () => throw const HotRestartException('No service.');

    final result = await hotRestart();

    expect(result.isError, isTrue);
    expect(textsOf(result).single, 'hot_restart failed: No service.');
  });

  test('a restart that fails halfway drops the old screen', () async {
    app.onHotRestart = () {
      app.tree = _screen('Home');
      throw const HotRestartException('Paused.');
    };
    await hotRestart();

    final result = await server.callbacks['long_press']!(const {
      'label': 'Checkout',
    }, toolExtra);

    expect(result.isError, isTrue);
    expect(textsOf(result).single, contains('no element labeled "Checkout"'));
  });
}
