/// Abstract interface for collecting application logs.
///
/// Implementations of this interface are responsible for capturing logs from
/// various sources (e.g., the `logging` package, `logger` package, or custom
/// logging solutions) and forwarding them to the Pinocchio system.
///
/// See also:
/// - [PrintLogCollector] - A generic implementation that can be used with any
///   logging solution by calling [PrintLogCollector.addLog].
/// - `docs/APP_SETUP.md` ("Forward your app's logs") - Copyable collectors for
///   the `logging` and `logger` packages.
abstract class LogCollector {
  /// Starts collecting logs.
  ///
  /// This method is called once during initialization. The [onLog] callback
  /// should be invoked whenever a new log entry is captured.
  ///
  /// The log message passed to [onLog] should be pre-formatted as a string.
  void start(void Function(String log) onLog);

  /// Stops collecting logs and releases any resources.
  ///
  /// After calling this method, no more logs should be forwarded to the
  /// callback provided in [start].
  void dispose();
}
