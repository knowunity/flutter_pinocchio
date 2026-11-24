import 'package:pinocchio_mcp/src/vm_service/tools/core_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:test/test.dart';

/// Connector double serving a flat element list and a semantics tree for the
/// `screenContains` predicate that backs `wait_for` / `wait_for_not`.
class _FakeConnector extends VmServiceConnector {
  List<Map<String, dynamic>> elements = [];
  List<Map<String, dynamic>> tree = [];

  @override
  Future<Map<String, dynamic>> call(
    String extensionName, [
    Map<String, dynamic> args = const {},
  ]) async {
    switch (extensionName) {
      case PinocchioExtensions.interactiveElements:
        return {'elements': elements};
      case PinocchioExtensions.semanticsTree:
        return {'tree': tree};
      default:
        return {};
    }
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

  group('parseTimeout', () {
    test('uses the default when neither arg is present', () {
      expect(
        parseTimeout({}, defaultMs: 10000),
        const Duration(milliseconds: 10000),
      );
    });

    test('reads timeout_ms (num)', () {
      expect(
        parseTimeout({'timeout_ms': 5000}, defaultMs: 10000),
        const Duration(milliseconds: 5000),
      );
    });

    test('reads timeout in SECONDS as the alias', () {
      expect(
        parseTimeout({'timeout': 3}, defaultMs: 10000),
        const Duration(seconds: 3),
      );
    });

    test('accepts a numeric STRING (what agents tend to pass)', () {
      expect(
        parseTimeout({'timeout': '120'}, defaultMs: 10000),
        const Duration(seconds: 120),
      );
    });

    test('timeout_ms wins over timeout when both are present', () {
      expect(
        parseTimeout({'timeout_ms': 2000, 'timeout': 99}, defaultMs: 10000),
        const Duration(milliseconds: 2000),
      );
    });

    test('clamps to capMs (wait_for_not behavior)', () {
      // 120s requested, but wait_for_not caps at 20s and re-calls.
      expect(
        parseTimeout({'timeout': '120'}, defaultMs: 20000, capMs: 20000),
        const Duration(milliseconds: 20000),
      );
    });
  });
}
