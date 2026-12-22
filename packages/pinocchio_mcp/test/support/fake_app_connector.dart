import 'dart:async';

import 'package:pinocchio_mcp/src/version.g.dart' as v;
import 'package:pinocchio_mcp/src/vm_service/app_connector.dart';

/// A scripted [AppConnector] that records [calls] and can [drop].
class FakeAppConnector implements AppConnector {
  FakeAppConnector({
    this.uri = 'ws://fake/ws',
    this.version = v.version,
    this.platform,
    this.versionHangs = false,
  });

  final String uri;

  /// Whether `getVersion` never answers, like an app paused in the debugger.
  final bool versionHangs;

  String version;

  /// What `getVersion` reports as `platform`; left out when null.
  String? platform;

  List<Map<String, dynamic>> tree = [];

  /// What `snapshot` reports as the current route; left out when null.
  String? route;

  final calls = <String>[];

  /// The args of each call in [calls], in the same order.
  final callArgs = <Map<String, dynamic>>[];

  int disconnectCount = 0;

  final _done = Completer<void>();
  bool _connected = true;

  @override
  bool get isConnected => _connected;

  @override
  Future<void> get done => _done.future;

  @override
  Future<Map<String, dynamic>> call(
    String extensionName, [
    Map<String, dynamic> args = const {},
  ]) async {
    if (!_connected) throw const NotConnectedException();
    calls.add(extensionName);
    callArgs.add(args);
    if (versionHangs && extensionName == PinocchioExtensions.getVersion) {
      return Completer<Map<String, dynamic>>().future;
    }
    return switch (extensionName) {
      PinocchioExtensions.getVersion => {
        'version': version,
        'platform': ?platform,
      },
      PinocchioExtensions.snapshot => {'tree': tree, 'route': ?route},
      _ => {},
    };
  }

  @override
  Future<bool> hotReload() async => true;

  /// Runs on `hotRestart`, e.g. to change [tree] or throw.
  void Function()? onHotRestart;

  @override
  Future<void> hotRestart() async => onHotRestart?.call();

  @override
  Future<void> disconnect() async {
    disconnectCount++;
    _close();
  }

  /// Closes the connection from the app's side.
  void drop() => _close();

  void _close() {
    _connected = false;
    if (!_done.isCompleted) _done.complete();
  }
}

/// A [ConnectorFactory] that keeps every connector it hands out in [opened].
class FakeConnectorFactory {
  final opened = <FakeAppConnector>[];

  String version = v.version;

  /// Reported by the next connector; see [FakeAppConnector.platform].
  String? platform;

  /// Makes the next connector's `getVersion` never answer.
  bool versionHangs = false;

  List<Map<String, dynamic>> tree = [];

  Future<AppConnector> call(String uri, Object? logger) async {
    final connector = FakeAppConnector(
      uri: uri,
      version: version,
      platform: platform,
      versionHangs: versionHangs,
    )..tree = tree;
    opened.add(connector);
    return connector;
  }
}
