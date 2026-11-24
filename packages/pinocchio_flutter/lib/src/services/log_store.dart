import 'dart:collection';

/// Stores collected logs in memory with a maximum capacity.
///
/// This class is used internally by [PinocchioBinding] to store logs
/// received from a [LogCollector].
class LogStore {
  final _logs = Queue<String>();

  /// Total number of logs ever added. Unlike [count], it keeps growing past
  /// [maxLogs], so it works as a cursor for "lines added since".
  int _total = 0;

  /// Maximum number of logs to store. Older logs are discarded when exceeded.
  static const maxLogs = 1000;

  /// Adds a log entry to the store.
  ///
  /// If the store is at capacity, the oldest log entry is removed.
  void add(String log) {
    _logs.add(log);
    _total++;

    // Keep only the most recent logs
    if (_logs.length > maxLogs) {
      _logs.removeFirst();
    }
  }

  /// Returns all collected logs as a list of strings.
  List<String> getLogs() {
    return _logs.toList();
  }

  /// Clears all collected logs. The [cursor] keeps counting, so callers
  /// holding an older cursor see no new lines rather than a negative delta.
  void clear() {
    _logs.clear();
  }

  /// Position after the newest log. Pass it to [since] later to get only the
  /// logs added in between.
  int get cursor => _total;

  /// Logs added after [cursor] that are still stored, newest last. Returns at
  /// most [limit] lines (the most recent ones) when given.
  List<String> since(int cursor, {int? limit}) {
    final added = (_total - cursor).clamp(0, _logs.length);
    final take = limit == null ? added : added.clamp(0, limit);
    return _logs.skip(_logs.length - take).toList();
  }

  /// Returns the number of collected logs.
  int get count => _logs.length;
}
