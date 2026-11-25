import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/vm_service/app_connection.dart';
import 'package:pinocchio_mcp/src/vm_service/app_connector.dart';
import 'package:pinocchio_mcp/src/vm_service/connection_registry.dart';
import 'package:test/test.dart';

import '../support/fake_app_connector.dart';

AppConnection _connection(String name, [FakeAppConnector? connector]) =>
    AppConnection(
      name: name,
      connector: connector ?? FakeAppConnector(),
      logger: logging.Logger.detached(name),
    );

/// A connector whose [disconnect] does not complete [done] right away, so a
/// test can deliver the close later with [drop].
class _LateDropConnector extends FakeAppConnector {
  @override
  Future<void> disconnect() async => disconnectCount++;
}

/// Lets the registry's `done` listeners run.
Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  late ConnectionRegistry registry;

  setUp(() => registry = ConnectionRegistry());

  test('holds any number of connections by name', () {
    for (var i = 1; i <= 5; i++) {
      registry.add(_connection('app$i'));
    }

    expect(registry.length, 5);
    expect(registry['app3']?.name, 'app3');
    expect(registry['nope'], isNull);
    expect(registry.all.map((c) => c.name), [
      'app1',
      'app2',
      'app3',
      'app4',
      'app5',
    ]);
  });

  test('rejects a second connection with the same name', () {
    registry.add(_connection('app1'));
    expect(() => registry.add(_connection('app1')), throwsArgumentError);
  });

  test('defaultName picks the lowest free appN', () async {
    expect(registry.defaultName(), 'app1');
    registry
      ..add(_connection('app1'))
      ..add(_connection('app2'))
      ..add(_connection('app3'));
    await registry.remove('app2');
    expect(registry.defaultName(), 'app2');
  });

  test('a dropped connection is removed; the others stay', () async {
    final dropped = FakeAppConnector();
    registry
      ..add(_connection('app1', dropped))
      ..add(_connection('app2'));

    dropped.drop();
    await _settle();

    expect(registry['app1'], isNull);
    expect(registry['app2'], isNotNull);
  });

  test(
    'a late drop does not evict a newer connection with the same name',
    () async {
      final old = _LateDropConnector();
      registry.add(_connection('app1', old));
      await registry.remove('app1');
      final fresh = _connection('app1');
      registry.add(fresh);

      // The old connection reports its close only now.
      old.drop();
      await _settle();

      expect(registry['app1'], same(fresh));
    },
  );

  test('remove and closeAll disconnect the connectors', () async {
    final a = FakeAppConnector();
    final b = FakeAppConnector();
    final c = FakeAppConnector();
    registry
      ..add(_connection('app1', a))
      ..add(_connection('app2', b))
      ..add(_connection('app3', c));

    await registry.remove('app1');
    expect(a.disconnectCount, 1);
    expect(registry.length, 2);

    await registry.closeAll();
    expect(b.disconnectCount, 1);
    expect(c.disconnectCount, 1);
    expect(registry.isEmpty, isTrue);
  });

  test('a drop disconnects the dropped connector to release it', () async {
    final connector = FakeAppConnector();
    registry.add(_connection('app1', connector));

    connector.drop();
    await _settle();

    expect(connector.disconnectCount, 1);
  });

  group('single', () {
    test('throws NotConnectedException when empty', () {
      expect(registry.single, throwsA(isA<NotConnectedException>()));
    });

    test('returns the only connection', () {
      final only = _connection('app1');
      registry.add(only);
      expect(registry.single(), same(only));
    });

    test('throws StateError naming the apps when more than one', () {
      registry
        ..add(_connection('app1'))
        ..add(_connection('app2'));
      expect(
        registry.single,
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('app1, app2'),
          ),
        ),
      );
    });
  });
}
