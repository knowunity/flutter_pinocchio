import 'dart:convert';

import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:test/test.dart';

/// A [VmServiceConnector] test double returning a scripted `pinocchio.snapshot`
/// response, so the result anatomy can be exercised without a live VM service.
class _FakeConnector extends VmServiceConnector {
  List<Map<String, dynamic>> tree = [];
  String? route;
  bool framesPaused = false;

  /// The app's log cursor (total lines ever logged).
  int logCursor = 0;

  @override
  Future<Map<String, dynamic>> call(
    String extensionName, [
    Map<String, dynamic> args = const {},
  ]) async {
    switch (extensionName) {
      case PinocchioExtensions.snapshot:
        return {
          'tree': tree,
          'route': route,
          'logs': {'cursor': logCursor, 'lines': <String>[]},
          if (framesPaused) 'framesPaused': true,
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

  test('reports elements that only moved as a change', () async {
    connector.tree = [node(1, 'Save'), node(2, 'Next')];
    await session.buildResult('first');

    connector.tree = [
      {
        ...node(1, 'Save'),
        'rect': [0, 323, 100, 40],
      },
      node(2, 'Next'),
    ];
    final text = textOf(await session.buildResult('Scrolled to #save.'));
    expect(text, contains('Δ: 1 element(s) moved'));
    expect(text, isNot(contains('unchanged')));
  });

  test('raises the new-error flag when the log cursor advances', () async {
    connector
      ..tree = [node(1, 'Save')]
      ..logCursor = 2;

    // The first result baselines the cursor — pre-existing logs aren't "new".
    final clean = textOf(await session.buildResult('first'));
    expect(clean, isNot(contains('new app error')));

    connector.logCursor = 5; // three new entries
    final flagged = textOf(await session.buildResult('again'));
    expect(flagged, contains('⚠ 3 new app error(s)'));

    final quiet = textOf(await session.buildResult('third'));
    expect(quiet, isNot(contains('new app error')));
  });

  test('warns when the app draws no frames', () async {
    connector.tree = [node(1, 'Save')];
    final visible = textOf(await session.buildResult('first'));
    expect(visible, isNot(contains('not drawing frames')));

    connector.framesPaused = true;
    final hidden = textOf(await session.buildResult('Tapped #save.'));
    expect(hidden, contains('⏸ the app is not drawing frames'));
  });

  test('shows the ValueKey the binding attached to a node', () async {
    connector.tree = [
      {...node(1, 'Save'), 'key': 'save_button'},
    ];

    final text = textOf(
      await session.buildResult('screen', expectChange: false),
    );
    expect(text, contains('e1 button "Save" #save_button'));
  });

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

      connector.tree = [
        {
          ...node(2, 'Next'),
          'rect': [0, 323, 100, 40],
        },
      ];
      final moved =
          jsonDecode(textOf(await jsonSession.buildResult('scrolled')))
              as Map<String, dynamic>;
      expect(moved['delta'], {'moved': 1});

      final stale =
          jsonDecode(textOf(await jsonSession.staleResult('gone')))
              as Map<String, dynamic>;
      expect(stale['error'], 'gone');
      expect(stale['elements'], isA<List<dynamic>>());
    });
  });
}
