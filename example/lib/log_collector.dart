// Copied verbatim from docs/APP_SETUP.md, step 5 — keep the two in sync.
import 'dart:async';

import 'package:logging/logging.dart';
import 'package:pinocchio_flutter/pinocchio_flutter.dart';

/// Forwards `package:logging` records to Pinocchio's `logs` tool.
class LoggingLogCollector implements LogCollector {
  StreamSubscription<LogRecord>? _subscription;

  @override
  void start(void Function(String log) onLog) {
    _subscription?.cancel();
    _subscription = Logger.root.onRecord.listen((record) {
      // HH:mm:ss.SSS
      final time = record.time.toIso8601String().substring(11, 23);
      final line = StringBuffer(
        '[$time][${record.level.name}][${record.loggerName}] ${record.message}',
      );
      if (record.error != null) line.write('\n  Error: ${record.error}');
      if (record.stackTrace != null) line.write('\n${record.stackTrace}');
      onLog(line.toString());
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _subscription = null;
  }
}
