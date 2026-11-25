import 'dart:async';

import 'package:pinocchio_mcp/src/vm_service/app_connection.dart';
import 'package:test/test.dart';

void main() {
  test('runs bodies one at a time, in call order', () async {
    final lock = ConnectionLock();
    final events = <String>[];
    final gate = Completer<void>();

    final first = lock.run(() async {
      events.add('first start');
      await gate.future;
      events.add('first end');
      return 1;
    });
    final second = lock.run(() async {
      events.add('second');
      return 2;
    });

    await Future<void>.delayed(Duration.zero);
    expect(events, ['first start']);

    gate.complete();
    expect(await first, 1);
    expect(await second, 2);
    expect(events, ['first start', 'first end', 'second']);
  });

  test('a failing body does not block the next one', () async {
    final lock = ConnectionLock();

    final failing = lock.run<int>(() async => throw StateError('boom'));
    final next = lock.run(() async => 'ok');

    await expectLater(failing, throwsStateError);
    expect(await next, 'ok');
  });
}
