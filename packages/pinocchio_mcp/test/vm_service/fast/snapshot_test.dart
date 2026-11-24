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

  group('mergeKeys', () {
    Map<String, dynamic> flatKey(
      String key,
      num x,
      num y,
      num w,
      num h, [
      String? text,
    ]) => {
      'key': key,
      'type': 'Widget',
      if (text != null) 'text': text,
      'bounds': {'x': x, 'y': y, 'width': w, 'height': h},
    };

    test('attaches a key to the nearest co-located entry', () {
      final entries = [
        Entry(id: 1, role: 'button', name: 'Tap', rect: [0, 0, 50, 20]),
      ];
      mergeKeys(entries, [flatKey('btnKey', 0, 0, 50, 20)], [0, 0, 400, 800]);
      expect(entries.single.key, 'btnKey');
    });

    test('promotes an unmatched small keyed widget to its own entry', () {
      final entries = <Entry>[];
      mergeKeys(
        entries,
        [flatKey('lonelyKey', 300, 600, 40, 40, 'Hi')],
        [0, 0, 400, 800],
      );
      expect(entries, hasLength(1));
      expect(entries.single.key, 'lonelyKey');
      expect(entries.single.name, 'Hi');
    });

    test('drops a full-screen keyed wrapper as noise', () {
      final entries = <Entry>[];
      mergeKeys(
        entries,
        [flatKey('scaffold', 0, 0, 400, 800)],
        [0, 0, 400, 800],
      );
      expect(entries, isEmpty);
    });
  });

  group('flatFallbackSnapshot', () {
    test('builds uid-less entries from the flat walk', () {
      final snap = flatFallbackSnapshot([
        {
          'type': 'Button',
          'key': 'k',
          'text': 'Hello',
          'bounds': {'x': 0, 'y': 0, 'width': 10, 'height': 10},
        },
      ], '/home');
      expect(snap.hasUids, isFalse);
      expect(snap.route, '/home');
      expect(snap.entries.single.id, isNull);
      expect(snap.entries.single.key, 'k');
      expect(snap.entries.single.role, 'button');
    });
  });
}
