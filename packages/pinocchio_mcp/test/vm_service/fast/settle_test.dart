import 'package:pinocchio_mcp/src/fast/settle.dart';
import 'package:test/test.dart';

void main() {
  group('treeHash', () {
    Map<String, dynamic> n(
      String role,
      String? key,
      String label, [
      List<Map<String, dynamic>> children = const [],
    ]) => {
      'role': role,
      if (key != null) 'key': key,
      'label': label,
      'rect': [0, 0, 10, 10],
      'children': children,
    };

    test('is independent of sibling order', () {
      expect(
        treeHash([
          n('group', null, '', [n('button', 'k1', 'A'), n('text', null, 'B')]),
        ]),
        treeHash([
          n('group', null, '', [n('text', null, 'B'), n('button', 'k1', 'A')]),
        ]),
      );
    });

    test('distinguishes trees that differ by role, key, label, or nodes', () {
      final base = treeHash([n('button', 'k1', 'A')]);
      expect(base, isNot(treeHash([n('text', 'k1', 'A')])));
      expect(base, isNot(treeHash([n('button', 'k2', 'A')])));
      expect(base, isNot(treeHash([n('button', 'k1', 'B')])));
      expect(
        base,
        isNot(
          treeHash([
            n('group', null, '', [n('button', 'k1', 'A')]),
          ]),
        ),
      );
    });

    test('ignores rects and values (animation, streaming)', () {
      final t0 = {...n('slider', null, 'Vol'), 'value': '3'};
      final t1 = {
        ...n('slider', null, 'Vol'),
        'value': '7',
        'rect': [5, 5, 10, 10],
      };
      expect(treeHash([t0]), treeHash([t1]));
    });
  });

  group('awaitSettled', () {
    String id(String s) => s;

    test('settles after stableReads consecutive identical reads', () async {
      var calls = 0;
      final result = await awaitSettled(
        () async {
          calls++;
          return 'stable';
        },
        hash: id,
        pollInterval: Duration.zero,
        stableReads: 2,
      );
      // First read seeds the hash; two further identical reads confirm settled.
      expect(calls, 3);
      expect(result, 'stable');
    });

    test('resets the stable counter when the value keeps changing', () async {
      final reads = ['a', 'b', 'c', 'c', 'c'];
      var i = 0;
      final result = await awaitSettled(
        () async => reads[i++],
        hash: id,
        pollInterval: Duration.zero,
        stableReads: 2,
      );
      expect(i, 5); // a, b, c (seed), c, c (settled)
      expect(result, 'c');
    });

    test(
      'returns the last read when it never settles before timeout',
      () async {
        var n = 0;
        final result = await awaitSettled(
          () async => 'changing-${n++}',
          hash: id,
          pollInterval: const Duration(milliseconds: 1),
          stableReads: 2,
          timeout: const Duration(milliseconds: 10),
        );
        // Each read differs, so it can never settle; it returns the final read.
        expect(result, startsWith('changing-'));
      },
    );
  });
}
