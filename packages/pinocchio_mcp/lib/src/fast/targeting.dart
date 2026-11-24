import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/fast/snapshot.dart';
import 'package:pinocchio_mcp/src/formatting.dart';
import 'package:pinocchio_mcp/src/vm_service/pinocchio_extensions.dart';

/// Raised when a uid no longer resolves to an on-screen element. Tools catch it
/// and reply with [FastSession.staleResult] (the error plus a fresh snapshot)
/// so the agent recovers in one turn.
class StaleUidException implements Exception {
  StaleUidException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Target resolution and semantics-action dispatch for the v2 tool surface:
/// `uid ≫ key > label > text ≫ x,y`. Operates on the session's last snapshot
/// and connector, re-capturing (and refreshing [FastSession.lastSnapshot])
/// when a uid/label is not in the current snapshot.
extension FastTargeting on FastSession {
  /// The current entry for [uid]: from the last snapshot, else (one retry)
  /// from a fresh capture. Throws [StaleUidException] when the element is gone.
  Future<Entry> resolveUid(int uid) async {
    final last = lastSnapshot?.byUid(uid);
    if (last != null) return last;
    final fresh = await captureSnapshot(connector);
    lastSnapshot = fresh;
    final retry = fresh.byUid(uid);
    if (retry != null) return retry;
    throw StaleUidException(
      'stale uid e$uid — that element is no longer on screen.',
    );
  }

  /// Resolves a label query against the last snapshot: an exact match beats a
  /// substring; ambiguity and misses throw with an actionable candidate list.
  Future<Entry> resolveLabel(String query) async {
    final snap = lastSnapshot ??= await captureSnapshot(connector);
    final q = query.toLowerCase();
    var hits = snap.entries
        .where((e) => e.name.toLowerCase().contains(q))
        .toList();
    final exact = hits.where((e) => e.name.toLowerCase() == q).toList();
    if (exact.length == 1) hits = exact;
    if (hits.length == 1) return hits.first;
    if (hits.isEmpty) {
      final names = snap.entries
          .map((e) => e.name)
          .where((n) => n.isNotEmpty)
          .toSet()
          .take(25)
          .join('", "');
      throw StateError(
        'no element labeled "$query". Labels on this screen: "$names"',
      );
    }
    final listing = hits.map((e) => e.line()).join('\n  ');
    throw StateError(
      'label "$query" is ambiguous (${hits.length} matches):\n  $listing\n'
      'Use the uid of the right one.',
    );
  }

  /// Performs a semantics action by node [id], surfacing the binding's
  /// status/message contract (expected failures come back as
  /// `{status: Error}` results — RPC error details would be swallowed by the
  /// transport).
  Future<void> semAction(int id, String action, [String? text]) async {
    final resp = await connector.call(PinocchioExtensions.semanticsAction, {
      'id': '$id',
      'action': action,
      if (text != null) 'text': text,
    });
    if (resp['status'] != 'Success') {
      throw StateError(
        (resp['message'] as String?) ??
            'semanticsAction $action on e$id failed',
      );
    }
  }

  /// Taps an entry: a semantics action by uid when possible (scrolling it on
  /// screen first if needed), else a coordinate tap at its current center.
  Future<void> tapEntry(Entry e) async {
    if (e.id != null && e.actions.contains('tap')) {
      final root = lastSnapshot?.rootRect;
      final offscreen =
          root != null &&
          (e.cx < root[0] ||
              e.cx > root[0] + root[2] ||
              e.cy < root[1] ||
              e.cy > root[1] + root[3]);
      if (offscreen) {
        await semAction(e.id!, 'showOnScreen');
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      try {
        await semAction(e.id!, 'tap');
        return;
      } catch (err) {
        if (!err.toString().contains('stale')) rethrow;
        // Node id died between snapshot and tap — re-locate by role+name once.
        final fresh = await captureSnapshot(connector);
        lastSnapshot = fresh;
        final again = fresh.entries
            .where(
              (x) => x.role == e.role && x.name == e.name && x.name.isNotEmpty,
            )
            .toList();
        if (again.length == 1 && again.first.id != null) {
          await semAction(again.first.id!, 'tap');
          return;
        }
        throw StaleUidException(
          'stale uid e${e.id} ("${e.name}") — element no longer on screen.',
        );
      }
    }
    await connector.call(
      PinocchioExtensions.tap,
      buildMatcher({'x': e.cx, 'y': e.cy}),
    );
  }

  /// Focuses a text-field entry (semantics tap preferred), ready for typing.
  Future<void> focusEntry(Entry e) async {
    await tapEntry(e);
    await Future<void>.delayed(const Duration(milliseconds: 350));
  }

  /// The key (preferred) or uid available at (x,y) in the last snapshot — what
  /// the agent could have addressed instead of raw coordinates. Powers the
  /// coordinate-tap nudge.
  String? addressHintAt(num x, num y) {
    final snap = lastSnapshot;
    if (snap == null) return null;
    ({num area, String hint})? best;
    for (final e in snap.entries) {
      final r = e.rect;
      if (x >= r[0] && x <= r[0] + r[2] && y >= r[1] && y <= r[1] + r[3]) {
        final hint = e.key != null
            ? '#${e.key}'
            : (e.id != null ? 'e${e.id}' : null);
        if (hint != null && (best == null || e.area < best.area)) {
          best = (area: e.area, hint: hint);
        }
      }
    }
    return best?.hint;
  }

  /// Matcher for gesture tools: uid/label → current center coordinates; else
  /// pass-through key/text/x,y. Returns null when no target is supplied.
  Future<Map<String, dynamic>?> gestureMatcher(
    Map<String, dynamic> args,
  ) async {
    final uid = parseUid(args['uid']);
    if (uid != null) {
      final e = await resolveUid(uid);
      return buildMatcher({'x': e.cx, 'y': e.cy});
    }
    if (args['label'] case final String label) {
      final e = await resolveLabel(label);
      return buildMatcher({'x': e.cx, 'y': e.cy});
    }
    if (args['key'] != null || args['text'] != null || coordsOf(args) != null) {
      return buildMatcher(args);
    }
    return null;
  }
}
