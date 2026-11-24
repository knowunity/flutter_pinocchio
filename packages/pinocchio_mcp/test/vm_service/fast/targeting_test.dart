import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/fast/snapshot.dart';
import 'package:pinocchio_mcp/src/fast/targeting.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:test/test.dart';

/// A connector double that scripts the semantics tree / elements / route and
/// records the semantics actions and coordinate taps the targeting layer
/// dispatches.
class _FakeConnector extends VmServiceConnector {
  List<Map<String, dynamic>> tree = [];
  List<Map<String, dynamic>> elements = [];
  String? route;

  /// node ids whose `semanticsAction` returns a stale Error (triggers recovery).
  Set<int> staleIds = {};

  /// node ids whose `semanticsAction` returns a non-stale Error (hard failure).
  Set<int> failIds = {};

  final List<({int id, String action})> semCalls = [];
  final List<Map<String, dynamic>> taps = [];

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
        return {'count': 0, 'logs': []};
      case PinocchioExtensions.semanticsAction:
        final id = int.parse(args['id'] as String);
        semCalls.add((id: id, action: args['action'] as String));
        if (staleIds.contains(id)) {
          return {'status': 'Error', 'message': 'stale id'};
        }
        if (failIds.contains(id)) return {'status': 'Error', 'message': 'boom'};
        return {'status': 'Success'};
      case PinocchioExtensions.tap:
        taps.add(args);
        return {'status': 'Success'};
      default:
        return {};
    }
  }
}

Entry _btn(
  int id,
  String name, {
  List<num>? rect,
  List<String>? actions,
  String? key,
}) => Entry(
  id: id,
  role: 'button',
  name: name,
  key: key,
  rect: rect ?? [0, id * 50, 100, 40],
  actions: actions ?? ['tap'],
);

Snapshot _snap(List<Entry> entries, {List<num>? root}) =>
    Snapshot(entries: entries, route: null, rootRect: root, hasUids: true);

Map<String, dynamic> _node(int id, String label) => {
  'id': id,
  'role': 'button',
  'label': label,
  'rect': [0, id * 50, 100, 40],
  'actions': ['tap'],
};

void main() {
  late _FakeConnector connector;
  late FastSession session;

  setUp(() {
    connector = _FakeConnector();
    session = FastSession(connector, logging.Logger('test'));
  });

  group('resolveUid', () {
    test(
      'returns the entry from the last snapshot without re-capturing',
      () async {
        session.lastSnapshot = _snap([_btn(1, 'Save')]);
        final e = await session.resolveUid(1);
        expect(e.name, 'Save');
        expect(connector.semCalls, isEmpty); // no recapture needed
      },
    );

    test('re-captures once when the uid is not in the last snapshot', () async {
      session.lastSnapshot = _snap([_btn(1, 'Save')]);
      connector.tree = [_node(2, 'Next')];
      final e = await session.resolveUid(2);
      expect(e.id, 2);
    });

    test('throws StaleUidException when the uid is gone', () async {
      session.lastSnapshot = _snap([_btn(1, 'Save')]);
      connector.tree = []; // recapture finds nothing
      expect(() => session.resolveUid(9), throwsA(isA<StaleUidException>()));
    });
  });

  group('resolveLabel', () {
    test('returns the single match', () async {
      session.lastSnapshot = _snap([_btn(1, 'Save'), _btn(2, 'Cancel')]);
      expect((await session.resolveLabel('save')).id, 1);
    });

    test('prefers an exact match over a substring', () async {
      session.lastSnapshot = _snap([_btn(1, 'Save'), _btn(2, 'Save changes')]);
      expect((await session.resolveLabel('Save')).id, 1);
    });

    test('throws on a miss with the available labels', () async {
      session.lastSnapshot = _snap([_btn(1, 'Save')]);
      expect(
        () => session.resolveLabel('Delete'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Save'),
          ),
        ),
      );
    });

    test('throws on ambiguity listing the candidates', () async {
      session.lastSnapshot = _snap([_btn(1, 'Item one'), _btn(2, 'Item two')]);
      expect(
        () => session.resolveLabel('Item'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('ambiguous'),
          ),
        ),
      );
    });
  });

  group('tapEntry', () {
    test('dispatches a semantics tap by uid', () async {
      session.lastSnapshot = _snap([_btn(1, 'Save')], root: [0, 0, 400, 800]);
      await session.tapEntry(_btn(1, 'Save'));
      expect(connector.semCalls, [(id: 1, action: 'tap')]);
      expect(connector.taps, isEmpty);
    });

    test('scrolls an offscreen element on screen before tapping', () async {
      session.lastSnapshot = _snap([], root: [0, 0, 400, 800]);
      // center y = 5000 → far below the 800-tall root.
      await session.tapEntry(_btn(1, 'Save', rect: [0, 5000, 100, 40]));
      expect(connector.semCalls.map((c) => c.action), ['showOnScreen', 'tap']);
    });

    test(
      'falls back to a coordinate tap when the node cannot receive one',
      () async {
        session.lastSnapshot = _snap([], root: [0, 0, 400, 800]);
        await session.tapEntry(
          _btn(1, 'Save', rect: [0, 0, 100, 40], actions: []),
        );
        expect(connector.semCalls, isEmpty);
        expect(connector.taps.single, {'x': 50, 'y': 20});
      },
    );

    test('recovers from a stale node by re-resolving role+name once', () async {
      session.lastSnapshot = _snap([_btn(1, 'Save')], root: [0, 0, 400, 800]);
      connector.staleIds = {1};
      connector.tree = [_node(2, 'Save')]; // same role+name, fresh id
      await session.tapEntry(_btn(1, 'Save'));
      expect(connector.semCalls.map((c) => c.id), [1, 2]);
    });

    test('rethrows a non-stale semantics failure', () async {
      session.lastSnapshot = _snap([_btn(5, 'Save')], root: [0, 0, 400, 800]);
      connector.failIds = {5};
      expect(
        () => session.tapEntry(_btn(5, 'Save')),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('addressHintAt', () {
    test('prefers a key handle and the smallest covering element', () {
      session.lastSnapshot = _snap([
        Entry(id: 1, role: 'group', name: 'wrap', rect: [0, 0, 200, 200]),
        Entry(
          id: 2,
          role: 'button',
          name: 'Go',
          key: 'goBtn',
          rect: [10, 10, 40, 40],
        ),
      ]);
      expect(session.addressHintAt(20, 20), '#goBtn');
    });

    test('falls back to a uid handle when no key is present', () {
      session.lastSnapshot = _snap([
        _btn(7, 'Go', rect: [0, 0, 50, 50]),
      ]);
      expect(session.addressHintAt(10, 10), 'e7');
    });

    test('returns null when no element covers the point', () {
      session.lastSnapshot = _snap([
        _btn(1, 'Go', rect: [0, 0, 10, 10]),
      ]);
      expect(session.addressHintAt(500, 500), isNull);
    });
  });

  group('gestureMatcher', () {
    test('resolves a uid to its center coordinates', () async {
      session.lastSnapshot = _snap([
        _btn(1, 'Go', rect: [0, 0, 100, 40]),
      ]);
      expect(await session.gestureMatcher({'uid': 'e1'}), {'x': 50, 'y': 20});
    });

    test('passes a key matcher through', () async {
      expect(await session.gestureMatcher({'key': 'k'}), {'key': 'k'});
    });

    test('returns null when no target is supplied', () async {
      expect(await session.gestureMatcher({'direction': 'up'}), isNull);
    });
  });
}
