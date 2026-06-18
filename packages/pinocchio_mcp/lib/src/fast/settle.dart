import 'package:logging/logging.dart' as logging;

final _log = logging.Logger('pinocchio.settle');

/// How long to wait between actionable-set reads while settling.
const settlePollInterval = Duration(milliseconds: 150);

/// Number of consecutive identical reads that count as "settled".
const settleStableReads = 2;

/// Hard cap on a single settle — a cosmetic animation loop must not block here.
const settleTimeout = Duration(milliseconds: 3500);

/// Reads the flat actionable element list once (one settle sample).
typedef ElementsFetcher = Future<List<Map<String, dynamic>>> Function();

/// Polls [fetch] until the normalized actionable set stops changing for
/// [stableReads] consecutive reads, or [timeout] elapses; returns the last read.
///
/// Settling is defined on the normalized `{type|key|text}` set rather than raw
/// bounds: bounds jitter during animation, but a cosmetic loop does not change
/// the set while a real screen change does.
///
/// The timing knobs are injectable so the debounce can be exercised
/// deterministically in tests; production callers use the defaults.
Future<List<Map<String, dynamic>>> awaitSettled(
  ElementsFetcher fetch, {
  Duration pollInterval = settlePollInterval,
  int stableReads = settleStableReads,
  Duration timeout = settleTimeout,
}) async {
  final sw = Stopwatch()..start();
  String? lastHash;
  var stable = 0;
  var last = <Map<String, dynamic>>[];

  while (sw.elapsed < timeout) {
    last = await fetch();
    final hash = flatHash(last);
    if (hash == lastHash) {
      if (++stable >= stableReads) return last;
    } else {
      stable = 0;
      lastHash = hash;
    }
    await Future<void>.delayed(pollInterval);
  }
  _log.fine('settle timed out after ${sw.elapsedMilliseconds}ms');
  return last;
}

/// Order-independent fingerprint of the actionable set used to detect settling.
///
/// Keyed on `type|key|text` so animation-driven bounds changes do not count as
/// a change, while genuine appearance/disappearance of elements does.
String flatHash(List<Map<String, dynamic>> els) {
  final lines = els.map((e) => '${e['type']}|${e['key']}|${e['text']}').toList()
    ..sort();
  return lines.join('\n');
}
