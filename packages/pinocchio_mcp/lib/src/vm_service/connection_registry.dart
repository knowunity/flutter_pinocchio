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

  Iterable<String> get names => _byName.keys;

  /// A free name based on [base]: [base] itself, else `<base>2`, `<base>3`, ….
  /// Without a [base], the lowest free `appN`.
  String freeName([String? base]) {
    if (base != null && !_byName.containsKey(base)) return base;
    for (var i = base == null ? 1 : 2; ; i++) {
      final name = '${base ?? 'app'}$i';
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

  /// The connection a tool call acts on: the one named [app], or the only
  /// one when [app] is null.
  ///
  /// Throws [NotConnectedException] when no app is connected, and
  /// [AppSelectionException] when [app] names no connected app or is null
  /// while several apps are connected.
  AppConnection resolve(String? app) {
    if (_byName.isEmpty) throw const NotConnectedException();
    final connected = _byName.keys.map((n) => '"$n"').join(', ');
    if (app == null) {
      if (_byName.length == 1) return _byName.values.first;
      throw AppSelectionException(
        'Several apps are connected: $connected. '
        'Pass "app" to choose one.',
      );
    }
    return _byName[app] ??
        (throw AppSelectionException(
          'No app named "$app" is connected. Connected apps: $connected.',
        ));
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

/// A tool call named no connected app, or named none while several are
/// connected.
final class AppSelectionException implements Exception {
  const AppSelectionException(this.message);

  final String message;

  @override
  String toString() => message;
}
