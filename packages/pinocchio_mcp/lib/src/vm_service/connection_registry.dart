import 'dart:async';

import 'package:pinocchio_mcp/src/vm_service/app_connection.dart';
import 'package:pinocchio_mcp/src/vm_service/app_connector.dart';

/// The connected apps, keyed by name. Forgets an app whose connection drops.
final class ConnectionRegistry {
  final _byName = <String, AppConnection>{};

  Iterable<AppConnection> get all => _byName.values;

  int get length => _byName.length;

  bool get isEmpty => _byName.isEmpty;

  AppConnection? operator [](String name) => _byName[name];

  /// The lowest free `appN`.
  String defaultName() {
    for (var i = 1; ; i++) {
      final name = 'app$i';
      if (!_byName.containsKey(name)) return name;
    }
  }

  /// Throws [ArgumentError] if the name is taken.
  void add(AppConnection connection) {
    if (_byName.containsKey(connection.name)) {
      throw ArgumentError.value(
        connection.name,
        'connection.name',
        'an app with this name is already connected',
      );
    }
    _byName[connection.name] = connection;
    unawaited(connection.connector.done.then((_) => _onDropped(connection)));
  }

  Future<void> remove(String name) async {
    await _byName.remove(name)?.connector.disconnect();
  }

  Future<void> closeAll() async {
    final connections = _byName.values.toList();
    _byName.clear();
    await Future.wait([for (final c in connections) c.connector.disconnect()]);
  }

  /// Throws [NotConnectedException] when empty, [StateError] when more than
  /// one app is connected.
  AppConnection single() {
    if (_byName.isEmpty) throw const NotConnectedException();
    if (_byName.length > 1) {
      throw StateError(
        'More than one app is connected: ${_byName.keys.join(', ')}',
      );
    }
    return _byName.values.first;
  }

  /// Skips [connection] if it was already removed or replaced under the same
  /// name.
  void _onDropped(AppConnection connection) {
    if (!identical(_byName[connection.name], connection)) return;
    _byName.remove(connection.name);
    connection.logger.warning(
      'App ${connection.name} disconnected (VM service closed)',
    );
    unawaited(
      connection.connector.disconnect().catchError((Object err) {
        connection.logger.fine('Cleanup after drop failed', err);
      }),
    );
  }
}
