import 'package:flutter_test/flutter_test.dart';
import 'package:pinocchio_flutter/src/services/log_store.dart';

void main() {
  group('LogStore cursor', () {
    test('since returns only lines added after the cursor', () {
      final store = LogStore()..add('a');
      final cursor = store.cursor;
      store
        ..add('b')
        ..add('c');
      expect(store.since(cursor), ['b', 'c']);
      expect(store.since(store.cursor), isEmpty);
    });

    test('limit keeps the most recent lines', () {
      final store = LogStore();
      for (var i = 0; i < 5; i++) {
        store.add('$i');
      }
      expect(store.since(0, limit: 2), ['3', '4']);
    });

    test('cursor keeps counting past the capacity cap', () {
      final store = LogStore();
      for (var i = 0; i < LogStore.maxLogs; i++) {
        store.add('old');
      }
      final cursor = store.cursor;
      store
        ..add('new1')
        ..add('new2');
      expect(store.cursor, LogStore.maxLogs + 2);
      expect(store.count, LogStore.maxLogs);
      expect(store.since(cursor), ['new1', 'new2']);
    });

    test('clear empties lines but keeps the cursor', () {
      final store = LogStore()
        ..add('a')
        ..add('b');
      final cursor = store.cursor;
      store
        ..clear()
        ..add('c');
      expect(store.since(cursor), ['c']);
      expect(store.since(0), ['c']);
    });
  });
}
