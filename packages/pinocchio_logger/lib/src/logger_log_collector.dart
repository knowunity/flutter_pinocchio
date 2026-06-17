import 'package:logger/logger.dart';
import 'package:pinocchio_flutter/pinocchio_flutter.dart';

/// A [LogCollector] that also serves as a [LogOutput] for the logger package.
///
/// This class implements both interfaces, allowing you to pass the same object
/// to both [PinocchioConfiguration] and [Logger].
///
/// ## Example
///
/// ```dart
/// import 'package:logger/logger.dart';
/// import 'package:pinocchio_flutter/pinocchio_flutter.dart';
/// import 'package:pinocchio_logger/pinocchio_logger.dart';
///
/// void main() {
///   final logCollector = LoggerLogCollector();
///
///   PinocchioBinding.ensureInitialized(
///     PinocchioConfiguration(logCollector: logCollector),
///   );
///
///   // Pass the same object as LogOutput to Logger
///   final logger = Logger(
///     output: MultiOutput([
///       ConsoleOutput(),
///       logCollector, // Same object, used as LogOutput
///     ]),
///   );
///
///   logger.d('Debug message');
///   runApp(MyApp());
/// }
/// ```
class LoggerLogCollector extends LogOutput implements LogCollector {
  void Function(String)? _onLog;

  // LogCollector implementation

  @override
  void start(void Function(String log) onLog) {
    _onLog = onLog;
  }

  @override
  void dispose() {
    _onLog = null;
  }

  // LogOutput implementation

  @override
  void output(OutputEvent event) {
    for (final line in event.lines) {
      _onLog?.call(line);
    }
  }
}
