import 'package:logging/logging.dart' as logging;
import 'package:mcp_dart/mcp_dart.dart';
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/fast/snapshot.dart';
import 'package:pinocchio_mcp/src/fast/targeting.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:test/test.dart';

/// A connector double that scripts the snapshot (semantics tree + route) and
/// records the semantics actions and coordinate taps the targeting layer
/// dispatches.
class _FakeConnector extends VmServiceConnector {
  List<Map<String, dynamic>> tree = [];
  String? route;

  /// A scrollable list split into pages. When set, the snapshot serves
  /// `pages[page]`; `scrollUp`/`scrollLeft` advance a page and
  /// `scrollDown`/`scrollRight` go back one, clamped at both ends.
  List<List<Map<String, dynamic>>> pages = [];
  int page = 0;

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
      case PinocchioExtensions.snapshot:
        return {'tree': pages.isEmpty ? tree : pages[page], 'route': route};
      case PinocchioExtensions.semanticsAction:
        final id = int.parse(args['id'] as String);
        final action = args['action'] as String;
        semCalls.add((id: id, action: action));
        if (pages.isNotEmpty) {
          if (action == 'scrollUp' || action == 'scrollLeft') {
            page = (page + 1).clamp(0, pages.length - 1);
          } else if (action == 'scrollDown' || action == 'scrollRight') {
            page = (page - 1).clamp(0, pages.length - 1);
          }
        }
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

String textOf(CallToolResult r) => (r.content.first as TextContent).text;

Snapshot _snap(List<Entry> entries, {List<num>? root}) =>
    Snapshot(entries: entries, route: null, rootRect: root);

Map<String, dynamic> _node(int id, String label) => {
  'id': id,
  'role': 'button',
  'label': label,
  'rect': [0, id * 50, 100, 40],
  'actions': ['tap'],
};

/// A vertical list (node 100) showing [labels] as buttons 1..n. [actions]
/// are the list's semantics actions.
List<Map<String, dynamic>> _listPage(
  List<String> labels, {
  List<String> actions = const ['scrollV'],
}) => [
  {
    'id': 100,
    'role': 'group',
    'rect': [0, 0, 400, 800],
    'actions': actions,
  },
  for (final (i, label) in labels.indexed) _node(i + 1, label),
];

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

  group('scrollToLabel', () {
    List<String> scrolls() => connector.semCalls
        .where((c) => c.action.startsWith('scroll'))
        .map((c) => c.action)
        .toList();

    test('shows an element already in the tree without scrolling', () async {
      connector.pages = [
        _listPage(['Alpha', 'Beta']),
      ];
      final e = await session.scrollToLabel('Beta');
      expect(e.id, 2);
      expect(connector.semCalls, [(id: 2, action: 'showOnScreen')]);
    });

    test('scrolls forward until the label appears', () async {
      connector.pages = [
        _listPage(['A']),
        _listPage(['B']),
        _listPage(['Target']),
      ];
      final e = await session.scrollToLabel('Target');
      expect(e.name, 'Target');
      expect(scrolls(), ['scrollUp', 'scrollUp']);
      expect(connector.semCalls.last, (id: 1, action: 'showOnScreen'));
    });

    test('diffs the result against the screen before the scroll', () async {
      connector.pages = [
        _listPage(['A1', 'A2', 'A3']),
        _listPage(['B1', 'B2', 'B3']),
        _listPage(['Target', 'C2', 'C3']),
      ];
      final seen = await session.buildResult('first'); // the agent's view
      expect(textOf(seen), contains('e1 button "A1"'));

      await session.scrollToLabel('Target');
      final text = textOf(await session.buildResult('Scrolled to "Target".'));

      expect(text, isNot(contains('Δ: unchanged')));
      expect(text, contains('Δ: screen changed (+3 −3)'));
    });

    test(
      'reports an unchanged screen when the label was already on it',
      () async {
        connector.pages = [
          _listPage(['Alpha', 'Beta']),
        ];
        await session.buildResult('first');

        await session.scrollToLabel('Beta');
        final text = textOf(await session.buildResult('Scrolled to "Beta".'));

        expect(scrolls(), isEmpty);
        expect(text, contains('Δ: unchanged'));
      },
    );

    test('reverses once the end is reached', () async {
      connector.pages = [
        _listPage(['Target']),
        _listPage(['B']),
        _listPage(['C']),
      ];
      connector.page = 1;
      final e = await session.scrollToLabel('Target');
      expect(e.name, 'Target');
      // forward to the end, no change, then back to the start.
      expect(scrolls(), ['scrollUp', 'scrollUp', 'scrollDown', 'scrollDown']);
    });

    test('uses horizontal actions for a horizontal scrollable', () async {
      List<Map<String, dynamic>> row(String label) => [
        {
          'id': 100,
          'role': 'group',
          'rect': [0, 0, 400, 100],
          'actions': ['scrollH'],
        },
        _node(1, label),
      ];
      connector.pages = [row('A'), row('Target')];
      await session.scrollToLabel('Target');
      expect(scrolls(), ['scrollLeft']);
    });

    test('skips a scrollable image, even a larger one', () async {
      connector.tree = [
        {
          'id': 300,
          'role': 'image',
          'rect': [0, 0, 400, 900],
          'actions': ['scrollV'],
        },
        ..._listPage(['A']),
      ];
      connector.failIds = {100}; // stop after the first scroll
      await expectLater(session.scrollToLabel('Target'), throwsStateError);
      expect(connector.semCalls.first, (id: 100, action: 'scrollUp'));
    });

    test('searches toward the start first when the list can go back', () async {
      // A paginated list: far more pages ahead than the scroll budget.
      const both = ['scrollV', 'scrollUp', 'scrollDown'];
      connector.pages = [
        _listPage(['Target'], actions: both),
        for (var i = 1; i < 60; i++) _listPage(['Item $i'], actions: both),
      ];
      connector.page = 2;
      final e = await session.scrollToLabel('Target');
      expect(e.name, 'Target');
      expect(scrolls(), ['scrollDown', 'scrollDown']);
    });

    test('scrolls a list that lines up with a scrollable image', () async {
      connector.tree = [
        {
          'id': 2,
          'role': 'image',
          'rect': [0, 0, 400, 800],
          'actions': ['tap', 'scrollV', 'scrollH'],
        },
        {
          'id': 152,
          'role': 'group',
          'rect': [0, 4, 400, 796],
          'actions': ['scrollV'],
        },
      ];
      connector.failIds = {152}; // stop after the first scroll
      await expectLater(session.scrollToLabel('Target'), throwsStateError);
      expect(connector.semCalls.first, (id: 152, action: 'scrollUp'));
    });

    test('ignores bidi isolates around names', () async {
      connector.tree = [
        _node(1, 'Biology · \u2068Emma Kanner\u2069 · 484 views'),
      ];
      final e = await session.scrollToLabel(
        'biology · emma kanner · 484 views',
      );
      expect(e.id, 1);
    });

    test('scrolls the largest scrollable', () async {
      connector.tree = [
        {
          'id': 200,
          'role': 'group',
          'rect': [0, 0, 400, 100],
          'actions': ['scrollH'],
        },
        ..._listPage(['A']),
      ];
      connector.failIds = {100}; // stop after the first scroll
      await expectLater(session.scrollToLabel('Target'), throwsStateError);
      expect(connector.semCalls.first, (id: 100, action: 'scrollUp'));
    });

    test('fails after scrolling both ends', () async {
      connector.pages = [
        _listPage(['A']),
        _listPage(['B']),
      ];
      await expectLater(
        session.scrollToLabel('Target'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('both ends'),
          ),
        ),
      );
    });

    test('fails after maxScrolls', () async {
      connector.pages = [
        for (var i = 0; i < 10; i++) _listPage(['Item $i']),
      ];
      await expectLater(
        session.scrollToLabel('Target', maxScrolls: 3),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('after 3 scrolls'),
          ),
        ),
      );
      expect(scrolls(), hasLength(3));
    });

    test('fails when nothing scrolls and the label is missing', () async {
      connector.tree = [_node(1, 'Save')];
      await expectLater(
        session.scrollToLabel('Target'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('nothing on screen scrolls'),
          ),
        ),
      );
      expect(connector.semCalls, isEmpty);
    });

    test('fails on an ambiguous label', () async {
      connector.pages = [
        _listPage(['Item one', 'Item two']),
      ];
      await expectLater(
        session.scrollToLabel('Item'),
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

    test('resolves a label to its center coordinates', () async {
      session.lastSnapshot = _snap([
        _btn(1, 'Go', rect: [0, 0, 100, 40]),
      ]);
      expect(await session.gestureMatcher({'label': 'go'}), {'x': 50, 'y': 20});
    });

    test('ignores a text argument', () async {
      expect(await session.gestureMatcher({'text': 'Go'}), isNull);
    });

    test('returns null when no target is supplied', () async {
      expect(await session.gestureMatcher({'direction': 'up'}), isNull);
    });
  });
}
