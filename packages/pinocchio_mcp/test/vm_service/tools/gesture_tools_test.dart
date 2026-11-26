import 'package:pinocchio_mcp/src/vm_service/pinocchio_extensions.dart';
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
          'id': 14,
          'role': 'list',
          'label': 'Results',
          'rect': [0, 100, 400, 600],
          'actions': ['scrollV'],
        },
      ];
    final context = VmServiceContext(connectorFactory: factory.call);
    server = RecordingServer();
    context.registerTools(server);
    await context.connectApp('ws://127.0.0.1:1/ws');
  });

  Map<String, dynamic> swipeArgs() {
    final connector = factory.opened.single;
    final i = connector.calls.indexOf(PinocchioExtensions.swipe);
    expect(i, isNot(-1), reason: 'pinocchio.swipe was not called');
    return connector.callArgs[i];
  }

  test('swipe(uid, direction) swipes from the element centre', () async {
    final result = await server.callbacks['swipe']!({
      'uid': 'e14',
      'direction': 'up',
      'distance': 300,
    }, toolExtra);

    expect(result.isError, isNot(isTrue));
    expect(swipeArgs(), {
      'x': 200,
      'y': 400,
      'direction': 'up',
      'distance': '300',
    });
  });
}
