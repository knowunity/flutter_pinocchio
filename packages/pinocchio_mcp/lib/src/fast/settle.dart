import 'package:logging/logging.dart' as logging;

final _log = logging.Logger('pinocchio.settle');

/// How long to wait between actionable-set reads while settling.
const settlePollInterval = Duration(milliseconds: 150);

/// Number of consecutive identical reads that count as "settled".
const settleStableReads = 2;

/// Hard cap on a single settle — a cosmetic animation loop must not block here.
const settleTimeout = Duration(milliseconds: 3500);

/// Polls [fetch] until [hash] of its result stops changing for [stableReads]
/// consecutive reads, or [timeout] elapses; returns the last read.
///
/// The timing knobs are injectable so the debounce can be exercised
/// deterministically in tests; production callers use the defaults.
Future<T> awaitSettled<T>(
  Future<T> Function() fetch, {
  required String Function(T) hash,
  Duration pollInterval = settlePollInterval,
  int stableReads = settleStableReads,
  Duration timeout = settleTimeout,
}) async {
  final sw = Stopwatch()..start();
  String? lastHash;
  var stable = 0;

  while (true) {
    final last = await fetch();
    final h = hash(last);
    if (h == lastHash) {
      if (++stable >= stableReads) return last;
    } else {
      stable = 0;
      lastHash = h;
    }
    if (sw.elapsed >= timeout) {
      _log.fine('settle timed out after ${sw.elapsedMilliseconds}ms');
      return last;
    }
    await Future<void>.delayed(pollInterval);
  }
}

/// Order-independent fingerprint of a semantics tree used to detect settling.
///
/// Keyed on `role|key|label` per node so animation-driven rect changes and
/// streaming values do not count as a change, while elements appearing,
/// disappearing, or changing label do.
String treeHash(List<dynamic> tree) {
  final lines = <String>[];
  void walk(Map<String, dynamic> n) {
    lines.add('${n['role']}|${n['key']}|${n['label']}');
    for (final child in (n['children'] as List?) ?? const []) {
      walk(child as Map<String, dynamic>);
    }
  }

  for (final n in tree) {
    walk(n as Map<String, dynamic>);
  }
  lines.sort();
  return lines.join('\n');
}
