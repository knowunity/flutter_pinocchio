import 'package:mcp_dart/mcp_dart.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/core_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_context.dart';
import 'package:test/test.dart';

import '../../support/fake_app_connector.dart';
import '../../support/recording_server.dart';

void main() {
  late FakeConnectorFactory factory;
  late RecordingServer server;

  setUp(() async {
    factory = FakeConnectorFactory()
      ..tree = [
        {
          'id': 1,
          'role': 'button',
          'label': 'Biology',
          'rect': [0, 100, 400, 60],
          'actions': ['tap'],
        },
      ];
    final context = VmServiceContext(connectorFactory: factory.call);
    server = RecordingServer();
    context.registerTools(server);
    await context.connectApp('ws://127.0.0.1:1/ws');
    factory.opened.single.route = '/search';
    await server.callbacks['screen']!({}, toolExtra);
  });

  Future<String> navigate(String route) async {
    final result = await server.callbacks['navigate']!({
      'route': route,
    }, toolExtra);
    return (result.content.first as TextContent).text;
  }

  test('says so when the app ignored the route', () async {
    final text = await navigate('/');

    expect(
      text,
      startsWith(
        'Navigation to / had no effect: still on /search. The app did not '
        'open that route from this screen.',
      ),
    );
  });

  test('reports success when the route changed', () async {
    factory.opened.single.route = '/home';

    expect(await navigate('/home'), startsWith('Navigated to /home.'));
  });

  test('waits do not hint at a missed target on an unchanged screen', () async {
    for (final (tool, text) in [
      ('wait_for', 'Biology'),
      ('wait_for_not', 'Chemistry'),
    ]) {
      final result = await server.callbacks[tool]!({'text': text}, toolExtra);
      expect(
        (result.content.first as TextContent).text,
        isNot(contains('Δ: unchanged')),
        reason: tool,
      );
    }
  });

  group('navigateOutcome', () {
    test('is a success when asked for the current route', () {
      expect(
        navigateOutcome(
          '/search',
          before: '/search',
          after: '/search',
          unchanged: true,
        ),
        'Navigated to /search.',
      );
      expect(
        navigateOutcome(
          'https://example.com/search?q=1',
          before: '/search',
          after: '/search',
          unchanged: true,
        ),
        'Navigated to https://example.com/search?q=1.',
      );
    });

    test('is a success when the screen changed on the same route', () {
      expect(
        navigateOutcome(
          '/know/2',
          before: '/know',
          after: '/know',
          unchanged: false,
        ),
        'Navigated to /know/2.',
      );
    });
  });
}
