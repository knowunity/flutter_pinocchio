import 'package:pinocchio_mcp/src/fast/settle.dart';
import 'package:test/test.dart';

void main() {
  group('flatHash', () {
    test('is independent of element order', () {
      final a = [
        {'type': 'Button', 'key': 'k1', 'text': 'A'},
        {'type': 'Text', 'key': null, 'text': 'B'},
      ];
      final b = [
        {'type': 'Text', 'key': null, 'text': 'B'},
        {'type': 'Button', 'key': 'k1', 'text': 'A'},
      ];
      expect(flatHash(a), flatHash(b));
    });

    test('distinguishes sets that differ by type, key, or text', () {
      final base = [
        {'type': 'Button', 'key': 'k1', 'text': 'A'},
      ];
      final diffText = [
        {'type': 'Button', 'key': 'k1', 'text': 'B'},
      ];
      final diffKey = [
        {'type': 'Button', 'key': 'k2', 'text': 'A'},
      ];
      final extra = [
        {'type': 'Button', 'key': 'k1', 'text': 'A'},
        {'type': 'Text', 'key': null, 'text': 'C'},
      ];
      expect(flatHash(base), isNot(flatHash(diffText)));
      expect(flatHash(base), isNot(flatHash(diffKey)));
      expect(flatHash(base), isNot(flatHash(extra)));
    });

    test('ignores changes outside type/key/text (e.g. jittering bounds)', () {
      final t0 = [
        {'type': 'Button', 'key': 'k1', 'text': 'A', 'bounds': {'x': 10}},
      ];
      final t1 = [
        {'type': 'Button', 'key': 'k1', 'text': 'A', 'bounds': {'x': 11}},
      ];
      expect(flatHash(t0), flatHash(t1));
    });
  });

  group('awaitSettled', () {
    List<Map<String, dynamic>> set(String text) => [
          {'type': 'Text', 'key': null, 'text': text},
        ];

    test('settles after stableReads consecutive identical reads', () async {
      var calls = 0;
      final result = await awaitSettled(
        () async {
          calls++;
          return set('stable');
        },
        pollInterval: Duration.zero,
        stableReads: 2,
      );
      // First read seeds the hash; two further identical reads confirm settled.
      expect(calls, 3);
      expect(result, set('stable'));
    });

    test('resets the stable counter when the set keeps changing', () async {
      final reads = <List<Map<String, dynamic>>>[
        set('a'),
        set('b'),
        set('c'),
        set('c'),
        set('c'),
      ];
      var i = 0;
      final result = await awaitSettled(
        () async => reads[i++],
        pollInterval: Duration.zero,
        stableReads: 2,
      );
      expect(i, 5); // a, b, c (seed), c, c (settled)
      expect(result, set('c'));
    });

    test('returns the last read when it never settles before timeout', () async {
      var n = 0;
      final result = await awaitSettled(
        () async => set('changing-${n++}'),
        pollInterval: const Duration(milliseconds: 1),
        stableReads: 2,
        timeout: const Duration(milliseconds: 10),
      );
      // Each read differs, so it can never settle; it returns the final read.
      expect(result.single['text'], startsWith('changing-'));
    });
  });
}
