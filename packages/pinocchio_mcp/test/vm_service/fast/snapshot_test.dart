import 'package:pinocchio_mcp/src/fast/snapshot.dart';
import 'package:test/test.dart';

void main() {
  group('sanitizeName', () {
    test('replaces newlines with a middot separator', () {
      expect(sanitizeName('line1\nline2'), 'line1 · line2');
    });

    test('escapes double quotes to single quotes', () {
      expect(sanitizeName('say "hi"'), "say 'hi'");
    });

    test('leaves names of 60 chars or fewer untouched', () {
      final n = 'x' * 60;
      expect(sanitizeName(n), n);
    });

    test('truncates names longer than 60 chars with an ellipsis', () {
      final result = sanitizeName('y' * 70);
      expect(result.length, 58);
      expect(result.endsWith('…'), isTrue);
      expect(result.substring(0, 57), 'y' * 57);
    });
  });

  group('Entry.line', () {
    test('renders the full grammar in invariant field order', () {
      final e = Entry(
        id: 14,
        role: 'button',
        name: 'Save',
        key: 'saveBtn',
        states: ['selected'],
        value: 'on',
        rect: [10, 20, 100, 40],
      );
      expect(e.line(), 'e14 button "Save" #saveBtn [selected] =on @60,40');
    });

    test('omits absent optional fields', () {
      final e = Entry(id: null, role: 'text', name: '', rect: [0, 0, 50, 20]);
      expect(e.line(), 'text @25,10');
    });

    test('prefixes new elements with an asterisk', () {
      final e = Entry(id: 1, role: 'text', name: 'Hi', rect: [0, 0, 10, 10]);
      expect(e.line(isNew: true), startsWith('* '));
    });
  });

  group('Entry.fingerprint', () {
    test('changes when a toggle state flips', () {
      final off = Entry(
        id: 1,
        role: 'switch',
        name: 'Wifi',
        rect: [0, 0, 10, 10],
      );
      final on = Entry(
        id: 1,
        role: 'switch',
        name: 'Wifi',
        states: ['checked'],
        rect: [0, 0, 10, 10],
      );
      expect(off.fingerprint, isNot(on.fingerprint));
    });

    test('changes when the value changes', () {
      final a = Entry(
        id: 1,
        role: 'slider',
        name: 'Vol',
        value: '3',
        rect: [0, 0, 10, 10],
      );
      final b = Entry(
        id: 1,
        role: 'slider',
        name: 'Vol',
        value: '7',
        rect: [0, 0, 10, 10],
      );
      expect(a.fingerprint, isNot(b.fingerprint));
    });
  });

  group('collapseOverlapping', () {
    test('merges co-located nodes, keeping the most specific role', () {
      final tappable = Entry(
        id: 1,
        role: 'tappable',
        name: '',
        actions: ['tap'],
        rect: [0, 0, 100, 40],
      );
      final button = Entry(
        id: 2,
        role: 'button',
        name: 'Submit',
        rect: [2, 2, 96, 36],
      );
      final out = collapseOverlapping([tappable, button]);
      expect(out, hasLength(1));
      expect(out.single.role, 'button');
      expect(out.single.name, 'Submit');
    });

    test('keeps the id of the node that can actually receive the tap', () {
      final label = Entry(
        id: 5,
        role: 'text',
        name: 'Go',
        rect: [0, 0, 50, 20],
      );
      final tapTarget = Entry(
        id: 9,
        role: 'tappable',
        name: 'Go',
        actions: ['tap'],
        rect: [0, 0, 50, 20],
      );
      final out = collapseOverlapping([label, tapTarget]);
      expect(out, hasLength(1));
      expect(out.single.id, 9);
      expect(out.single.actions, contains('tap'));
    });

    test('keeps two scroll containers at the same spot apart', () {
      // A full-screen page view (exposed as an image) and the results list
      // inside it: scroll_to(label:) must still see the list.
      final pageView = Entry(
        id: 2,
        role: 'image',
        name: '',
        actions: ['tap', 'scrollV', 'scrollH'],
        rect: [0, 0, 400, 800],
      );
      final list = Entry(
        id: 152,
        role: 'group',
        name: '',
        actions: ['scrollV'],
        rect: [0, 4, 400, 796],
      );
      final out = collapseOverlapping([pageView, list]);
      expect(out.map((e) => e.id), [2, 152]);
    });

    test(
      'keeps a row centred on the screen apart from the full-screen root',
      () {
        final root = Entry(
          id: 2,
          role: 'image',
          name: '',
          actions: ['tap'],
          rect: [0, 0, 402, 874],
        );
        final row = Entry(
          id: 371,
          role: 'tappable',
          name: 'Create temp account',
          actions: ['tap'],
          rect: [0, 409, 402, 56],
        );
        final out = collapseOverlapping([root, row]);
        expect(out.map((e) => e.id), [2, 371]);
        expect(out.first.name, isEmpty);
        expect(out.first.rect, [0, 0, 402, 874]);
        expect(out.last.role, 'tappable');
        expect(out.last.name, 'Create temp account');
      },
    );

    test('keeps the row apart when a mid-sized node merged into the root '
        'first, in any order', () {
      // Fresh entries per run: collapseOverlapping changes merged entries.
      Map<int, Entry> nodes() => {
        2: Entry(
          id: 2,
          role: 'tappable',
          name: '',
          actions: ['tap'],
          rect: [0, 0, 400, 800],
        ),
        3: Entry(id: 3, role: 'image', name: '', rect: [0, 200, 400, 400]),
        4: Entry(
          id: 4,
          role: 'tappable',
          name: 'Settings',
          actions: ['tap'],
          rect: [0, 300, 400, 200],
        ),
      };
      for (final order in [
        [2, 3, 4],
        [2, 4, 3],
      ]) {
        final n = nodes();
        final out = collapseOverlapping([for (final id in order) n[id]!]);
        expect(out, hasLength(2), reason: 'order $order');
        expect(out.singleWhere((e) => e.name == 'Settings').id, 4);
      }
    });

    test(
      'keeps a tappable root and a tappable child of the same size apart',
      () {
        final root = Entry(
          id: 2,
          role: 'tappable',
          name: '',
          actions: ['tap'],
          rect: [0, 0, 400, 800],
        );
        final child = Entry(
          id: 9,
          role: 'tappable',
          name: 'Skip',
          key: 'skip',
          actions: ['tap'],
          rect: [0, 0, 400, 800],
        );
        final out = collapseOverlapping([root, child]);
        expect(out.map((e) => e.id), [2, 9]);
        expect(out.first.name, isEmpty);
        expect(out.first.key, isNull);
        expect(out.last.name, 'Skip');
        expect(out.last.key, 'skip');
      },
    );

    test('merges a label into the tappable child, not the root behind it', () {
      final out = collapseOverlapping([
        for (final id in [2, 9])
          Entry(
            id: id,
            role: 'tappable',
            name: '',
            actions: ['tap'],
            rect: [0, 0, 400, 800],
          ),
        Entry(id: 10, role: 'text', name: 'Skip', rect: [0, 0, 400, 800]),
      ]);
      expect(out.map((e) => e.id), [2, 9]);
      expect(out.first.name, isEmpty);
      expect(out.last.name, 'Skip');
    });

    test('does not merge nodes that are far apart', () {
      final a = Entry(id: 1, role: 'button', name: 'A', rect: [0, 0, 40, 40]);
      final b = Entry(
        id: 2,
        role: 'button',
        name: 'B',
        rect: [200, 200, 40, 40],
      );
      expect(collapseOverlapping([a, b]), hasLength(2));
    });

    test('unions states across merged nodes', () {
      final a = Entry(
        id: 1,
        role: 'button',
        name: 'X',
        states: ['focused'],
        rect: [0, 0, 40, 40],
      );
      final b = Entry(
        id: 1,
        role: 'button',
        name: 'X',
        states: ['selected'],
        rect: [0, 0, 40, 40],
      );
      final out = collapseOverlapping([a, b]);
      expect(out.single.states, containsAll(['focused', 'selected']));
    });

    test('merges into a home node whose actions/states came from a const [] '
        'cast without throwing', () {
      final home = Entry(
        id: 1,
        role: 'group',
        name: '',
        actions: (const <dynamic>[]).cast<String>(),
        states: (const <dynamic>[]).cast<String>(),
        rect: [0, 0, 100, 40],
      );
      final tapTarget = Entry(
        id: 2,
        role: 'tappable',
        name: '',
        actions: ['tap'],
        states: ['focused'],
        rect: [0, 0, 100, 40],
      );

      late List<Entry> out;
      expect(
        () => out = collapseOverlapping([home, tapTarget]),
        returnsNormally,
      );
      expect(out, hasLength(1));
      expect(out.single.actions, contains('tap'));
      expect(out.single.states, contains('focused'));
    });
  });

  group('collapseOverlapping keys', () {
    test('keeps a key from either merged node', () {
      final wrapper = Entry(
        id: 1,
        role: 'tappable',
        name: '',
        key: 'save',
        actions: ['tap'],
        rect: [0, 0, 100, 40],
      );
      final inner = Entry(
        id: 2,
        role: 'button',
        name: 'Save',
        rect: [2, 2, 96, 36],
      );
      expect(collapseOverlapping([wrapper, inner]).single.key, 'save');
      expect(collapseOverlapping([inner, wrapper]).single.key, 'save');
    });
  });

  group('parseSnapshot', () {
    Map<String, dynamic> resp({int? cursor}) => {
      'route': '/home',
      'tree': [
        {
          'id': 0,
          'role': 'group',
          'rect': [0, 0, 400, 800],
          'children': [
            {
              'id': 3,
              'role': 'button',
              'label': 'Save',
              'key': 'save_btn',
              'actions': ['tap'],
              'rect': [10, 10, 100, 40],
            },
          ],
        },
      ],
      if (cursor != null) 'logs': {'cursor': cursor, 'lines': <String>[]},
    };

    test('builds entries with keys, route, and root rect', () {
      final snap = parseSnapshot(resp());
      expect(snap.route, '/home');
      expect(snap.rootRect, [0, 0, 400, 800]);
      final e = snap.entries.single; // the empty root group is noise
      expect(e.id, 3);
      expect(e.key, 'save_btn');
      expect(e.line(), 'e3 button "Save" #save_btn @60,30');
    });

    test('counts log lines since the given cursor', () {
      expect(parseSnapshot(resp(cursor: 7), logsSince: 4).newLogCount, 3);
      expect(parseSnapshot(resp(cursor: 7), logsSince: 4).logCursor, 7);
    });

    test('reports no new logs when baselining or without a collector', () {
      expect(parseSnapshot(resp(cursor: 7)).newLogCount, 0);
      final none = parseSnapshot(resp(), logsSince: 4);
      expect(none.newLogCount, 0);
      expect(none.logCursor, isNull);
    });
  });
}
