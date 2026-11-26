import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/screenshot_archive.dart';
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/vm_service/app_connector.dart';

/// One connected app and its per-app state.
final class AppConnection {
  AppConnection({
    required this.name,
    required this.uri,
    required this.connector,
    required this.logger,
    bool jsonMode = false,
    ScreenshotArchive? archive,
  }) : session = FastSession(
         connector,
         logger,
         jsonMode: jsonMode,
         archive: archive,
       );

  /// Registry key, e.g. `app1`.
  final String name;

  /// The VM service URI the app was connected at.
  final String uri;

  final AppConnector connector;

  final logging.Logger logger;

  final FastSession session;

  /// Serializes tool calls on this app.
  final ConnectionLock lock = ConnectionLock();

  ScreenshotArchive? get archive => session.archive;

  static String loggerName(String name) => 'pinocchio.app.$name';
}

/// Async mutex: [run] bodies execute one at a time, in call order. A body
/// that throws does not block the next.
final class ConnectionLock {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() body) {
    final result = _tail.then((_) => body());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}
