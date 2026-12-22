import 'package:pinocchio_mcp/src/vm_service/app_connector.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_context.dart';
import 'package:test/test.dart';

import '../../support/fake_app_connector.dart';
import '../../support/recording_server.dart';

Map<String, dynamic> _node(int id, String role, String label) => {
  'id': id,
  'role': role,
  'label': label,
  'rect': [0, id * 50, 100, 40],
  'actions': ['tap'],
};

/// A form whose "Add comment" button only shows once text is entered.
class _FormConnector extends FakeAppConnector {
  _FormConnector() {
    tree = [_node(1, 'textField', 'Message'), _node(2, 'button', 'Cancel')];
  }

  @override
  Future<Map<String, dynamic>> call(
    String extensionName, [
    Map<String, dynamic> args = const {},
  ]) async {
    final response = await super.call(extensionName, args);
    if (extensionName == PinocchioExtensions.enterText) {
      tree = [tree.first, _node(3, 'button', 'Add comment')];
    }
    return extensionName == PinocchioExtensions.semanticsAction
        ? {'status': 'Success'}
        : response;
  }
}

void main() {
  late _FormConnector connector;
  late RecordingServer server;

  setUp(() async {
    connector = _FormConnector();
    final context = VmServiceContext(
      connectorFactory: (uri, logger) async => connector,
    );
    server = RecordingServer();
    context.registerTools(server);
    await context.connectApp('ws://127.0.0.1:1/ws');
    await server.callbacks['screen']!({}, toolExtra);
  });

  Future<String> type(String submitLabel) async {
    final result = await server.callbacks['type']!({
      'text': 'Hello',
      'label': 'Message',
      'submit_label': submitLabel,
    }, toolExtra);
    return textsOf(result).join('\n');
  }

  test('taps a submit button that only appears after typing', () async {
    final text = await type('Add comment');

    expect(text, startsWith('Typed and submitted.'));
    expect(connector.callArgs, contains(equals({'id': '3', 'action': 'tap'})));
    // Compared with the screen before the call, not the one after typing.
    expect(text, contains('Δ: screen changed (+1 −1)'));
  });

  test('lists the labels after typing when the button is missing', () async {
    final text = await type('Publish');

    expect(text, contains('text WAS typed, but the SUBMIT tap failed'));
    expect(text, contains('Add comment'));
    expect(text, isNot(contains('Cancel')));
  });
}
