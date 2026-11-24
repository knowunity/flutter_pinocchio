import 'dart:convert';

import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:test/test.dart';

/// A [VmServiceConnector] test double returning scripted snapshot/route/log
/// data, so the result anatomy can be exercised without a live VM service.
class _FakeConnector extends VmServiceConnector {
  List<Map<String, dynamic>> tree = [];
  List<Map<String, dynamic>> elements = [];
  String? route;
  int logCount = 0;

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
      case PinocchioExtensions.currentRoute:
        return {'route': route};
      case PinocchioExtensions.getLogs:
        return {
          'count': logCount,
          'logs': List<String>.filled(logCount, 'log'),
        };
      default:
        return {};
    }
  }
}

Map<String, dynamic> node(int id, String label) => {
  'id': id,
  'role': 'button',
  'label': label,
  'rect': [0, id * 50, 100, 40],
  'actions': ['tap'],
};

String textOf(CallToolResult r) => (r.content.first as TextContent).text;

void main() {
  late _FakeConnector connector;
  late FastSession session;

  setUp(() {
    connector = _FakeConnector();
    session = FastSession(connector, logging.Logger('test'));
  });

  test('renders the action line, route, and element list', () async {
    connector
      ..route = '/home'
      ..tree = [node(1, 'Save')];

    final result = await session.buildResult('Tapped #save.');
    final text = textOf(result);

    expect(result.isError, anyOf(isNull, isFalse));
    expect(text, contains('Tapped #save.'));
    expect(text, contains('route: /home'));
    expect(text, contains('1 element(s):'));
    expect(text, contains('e1 button "Save"'));
  });

  test('flags an unchanged screen only when a change was expected', () async {
    connector.tree = [node(1, 'Save')];
    await session.buildResult('first'); // seeds lastSnapshot

    final expecting = textOf(await session.buildResult('again'));
    expect(expecting, contains('Δ: unchanged'));

    final notExpecting = textOf(
      await session.buildResult('refresh', expectChange: false),
    );
    expect(notExpecting, isNot(contains('Δ: unchanged')));
  });

  test('reports added and removed elements as a screen change', () async {
    connector.tree = [node(1, 'Save')];
    await session.buildResult('first');

    connector.tree = [node(2, 'Next')]; // Save gone, Next appeared
    final text = textOf(await session.buildResult('Tapped #save.'));
    expect(text, contains('Δ: screen changed (+1 −1)'));
    expect(text, contains('* e2 button "Next"')); // new element marked
  });

  test('raises the new-error flag when the log count grows', () async {
    connector
      ..tree = [node(1, 'Save')]
      ..logCount = 2;
    await session.baselineErrors(); // baseline at 2 — not "new"

    final clean = textOf(await session.buildResult('first'));
    expect(clean, isNot(contains('new app error')));

    connector.logCount = 5; // three new entries
    final flagged = textOf(await session.buildResult('again'));
    expect(flagged, contains('⚠ 3 new app error(s)'));
  });

  test(
    'falls back to a uid-less snapshot when no semantics tree exists',
    () async {
      connector
        ..tree = []
        ..elements = [
          {
            'type': 'Button',
            'key': 'k',
            'text': 'Hello',
            'bounds': {'x': 0, 'y': 0, 'width': 10, 'height': 10},
          },
        ];

      final text = textOf(
        await session.buildResult('screen', expectChange: false),
      );
      expect(text, contains('uid addressing unavailable'));
      expect(text, contains('#k'));
    },
  );

  test('nudges toward wait_for_not when a loading affordance is up', () async {
    connector.tree = [
      {
        'id': 1,
        'role': 'group',
        'label': 'Loading…',
        'identifier': 'loading',
        'rect': [0, 0, 100, 100],
        'actions': <String>[],
      },
    ];

    final text = textOf(await session.buildResult('Tapped #go.'));
    expect(text, contains('⏳'));
    expect(text, contains('wait_for_not(text: "loading")'));
  });

  test('staleResult returns an error with the fresh screen inline', () async {
    connector
      ..route = '/home'
      ..tree = [node(3, 'Retry')];

    final result = await session.staleResult('stale uid e9 — element is gone.');
    final text = textOf(result);

    expect(result.isError, isTrue);
    expect(text, contains('stale uid e9'));
    expect(text, contains('CURRENT screen'));
    expect(text, contains('e3 button "Retry"'));
  });

  group('JSON mode', () {
    late FastSession jsonSession;

    setUp(() {
      jsonSession = FastSession(
        connector,
        logging.Logger('test'),
        jsonMode: true,
      );
    });

    test('emits the same fields as the text grammar', () async {
      connector
        ..route = '/home'
        ..tree = [node(1, 'Save')];

      final map =
          jsonDecode(textOf(await jsonSession.buildResult('Tapped #save.')))
              as Map<String, dynamic>;

      expect(map['action'], 'Tapped #save.');
      expect(map['route'], '/home');
      expect(map['hasUids'], isTrue);
      final el = (map['elements'] as List).single as Map<String, dynamic>;
      expect(el['uid'], 1);
      expect(el['role'], 'button');
      expect(el['name'], 'Save');
      expect(el['x'], 50);
    });

    test('encodes the delta and a stale recovery as JSON', () async {
      connector.tree = [node(1, 'Save')];
      await jsonSession.buildResult('first');

      connector.tree = [node(2, 'Next')];
      final delta =
          jsonDecode(textOf(await jsonSession.buildResult('again')))
              as Map<String, dynamic>;
      expect(delta['delta'], {'added': 1, 'removed': 1});

      final stale =
          jsonDecode(textOf(await jsonSession.staleResult('gone')))
              as Map<String, dynamic>;
      expect(stale['error'], 'gone');
      expect(stale['elements'], isA<List<dynamic>>());
    });
  });
}
