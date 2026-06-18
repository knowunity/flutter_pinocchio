import 'package:pinocchio_mcp/src/vm_service/tools/core_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:test/test.dart';

/// Connector double serving a flat element list and a semantics tree for the
/// `screenContains` predicate that backs `wait_for` / `wait_for_not`.
class _FakeConnector extends VmServiceConnector {
  List<Map<String, dynamic>> elements = [];
  List<Map<String, dynamic>> tree = [];

  @override
  Future<Map<String, dynamic>> getInteractiveElements() async => {
        'elements': elements,
      };

  @override
  Future<Map<String, dynamic>> callCustomExtension(
    String extensionName, [
    Map<String, dynamic> args = const {},
  ]) async {
    if (extensionName == 'pinocchio.semanticsTree') return {'tree': tree};
    return {};
  }
}

void main() {
  late _FakeConnector connector;

  setUp(() => connector = _FakeConnector());

  test('matches text in the flat actionable list (case-insensitive)', () async {
    connector.elements = [
      {'type': 'Text', 'text': 'Welcome Back'},
    ];
    expect(await screenContains(connector, 'welcome'), isTrue);
  });

  test('matches a key in the flat actionable list', () async {
    connector.elements = [
      {'type': 'Button', 'key': 'submit_button'},
    ];
    expect(await screenContains(connector, 'submit_button'), isTrue);
  });

  test('falls through to the semantics tree (labels/identifiers)', () async {
    connector
      ..elements = []
      ..tree = [
        {
          'label': 'Generating answer',
          'identifier': 'loading',
          'children': <dynamic>[],
        },
      ];
    expect(await screenContains(connector, 'loading'), isTrue);
    expect(await screenContains(connector, 'generating'), isTrue);
  });

  test('returns false when neither source contains the query', () async {
    connector.elements = [
      {'type': 'Text', 'text': 'Home'},
    ];
    expect(await screenContains(connector, 'absent'), isFalse);
  });
}
