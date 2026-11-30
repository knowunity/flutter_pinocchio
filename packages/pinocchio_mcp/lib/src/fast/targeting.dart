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

/// Target resolution and semantics-action dispatch for the tools:
/// `uid ≫ key > label ≫ x,y`. Operates on the session's last snapshot
/// and connector, re-capturing (and refreshing [FastSession.lastSnapshot])
/// when a uid/label is not in the current snapshot. Only captures taken
/// before an action may refresh it: it is the `Δ` baseline of the result.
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
    final hits = _labelHits(snap, query);
    if (hits.length == 1) return hits.first;
    if (hits.isEmpty) {
      throw StateError(
        'no element labeled "$query". '
        'Labels on this screen: "${_labelsOn(snap)}"',
      );
    }
    throw _ambiguous(query, hits);
  }

  /// Scrolls until an element labeled [query] is in the semantics tree, then
  /// brings it on screen with `showOnScreen`. Reaches into lazy lists whose
  /// items aren't built yet: scrolls the largest scrollable node with
  /// semantics scroll actions, re-capturing after each step.
  ///
  /// Starts toward the start of the list when it can still scroll back (that
  /// side is finite; a paginated list may never reach its end), else toward
  /// the end. Reverses once when the screen stops changing, and gives up
  /// after both ends or [maxScrolls] steps.
  ///
  /// Leaves [FastSession.lastSnapshot] alone: it stays the screen the agent
  /// saw before the call, so the result's `Δ` covers the whole scroll.
  Future<Entry> scrollToLabel(String query, {int maxScrolls = 30}) async {
    var snap = await captureSnapshot(connector);
    var scrollable = _largestScrollable(snap);
    var hits = _labelHits(snap, query);
    if (hits.isEmpty && scrollable == null) {
      throw StateError(
        'no element labeled "$query" and nothing on screen scrolls. '
        'Labels on this screen: "${_labelsOn(snap)}"',
      );
    }

    var forward = scrollable == null || !_canScrollBack(scrollable);
    var reversed = false;
    for (var step = 0; hits.isEmpty; step++) {
      if (step == maxScrolls) {
        throw StateError(
          'no element labeled "$query" after $maxScrolls scrolls. '
          'Labels on this screen: "${_labelsOn(snap)}"',
        );
      }
      // The node can get a new id (or briefly drop out) as the list
      // rebuilds: find it again by place.
      scrollable = _sameScrollable(snap, scrollable!);
      if (scrollable == null) {
        throw StateError(
          'no element labeled "$query"; the scrollable disappeared.',
        );
      }
      await semAction(scrollable.id!, _scrollAction(scrollable, forward));
      final next = await captureSnapshot(connector);
      final moved = !_sameEntries(snap, next);
      snap = next;
      hits = _labelHits(snap, query);
      if (!moved && hits.isEmpty) {
        if (reversed) {
          throw StateError(
            'no element labeled "$query": scrolled ${scrollable.line()} to '
            'both ends. Labels on this screen: "${_labelsOn(snap)}"',
          );
        }
        forward = !forward;
        reversed = true;
      }
    }

    if (hits.length > 1) throw _ambiguous(query, hits);
    final target = hits.single;
    await semAction(target.id!, 'showOnScreen');
    return target;
  }

  /// Performs a semantics action by node [id], surfacing the binding's
  /// status/message contract (expected failures, such as a stale id, come
  /// back as `{status: Error}` results rather than RPC errors).
  Future<void> semAction(int id, String action, [String? text]) async {
    final resp = await connector.call(PinocchioExtensions.semanticsAction, {
      'id': '$id',
      'action': action,
      'text': ?text,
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
  /// pass-through key/x,y. Returns null when no target is supplied.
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
    if (args['key'] != null || coordsOf(args) != null) {
      return buildMatcher(args);
    }
    return null;
  }
}

/// Label matches in [snap]: an exact (case-insensitive) match beats substrings.
/// Bidi isolate and mark characters are ignored, so a query typed without the
/// invisible isolates the app puts around a name still matches.
List<Entry> _labelHits(Snapshot snap, String query) {
  final q = _comparable(query);
  final hits = snap.entries
      .where((e) => _comparable(e.name).contains(q))
      .toList();
  final exact = hits.where((e) => _comparable(e.name) == q).toList();
  return exact.length == 1 ? exact : hits;
}

/// [s] lowercased, without bidi isolates (U+2066–U+2069) and marks
/// (U+200E, U+200F).
String _comparable(String s) =>
    s.replaceAll(RegExp('[\u2066-\u2069\u200E\u200F]'), '').toLowerCase();

String _labelsOn(Snapshot snap) => snap.entries
    .map((e) => e.name)
    .where((n) => n.isNotEmpty)
    .toSet()
    .take(25)
    .join('", "');

StateError _ambiguous(String query, List<Entry> hits) {
  final listing = hits.map((e) => e.line()).join('\n  ');
  return StateError(
    'label "$query" is ambiguous (${hits.length} matches):\n  $listing\n'
    'Use the uid of the right one.',
  );
}

bool _scrolls(Entry e) => e.id != null && e.scrolls;

/// The largest node that scrolls, skipping images: a full-screen background
/// image can be scrollable (zoomable) and is larger than the list behind it.
Entry? _largestScrollable(Snapshot snap) {
  Entry? best;
  for (final e in snap.entries.where((e) => _scrolls(e) && e.role != 'image')) {
    if (best == null || e.area > best.area) best = e;
  }
  return best;
}

/// [previous]'s scrollable in [snap]: the same id, else the non-image
/// scrollable whose center is nearest to it, else the largest.
Entry? _sameScrollable(Snapshot snap, Entry previous) {
  final candidates = snap.entries
      .where((e) => _scrolls(e) && e.role != 'image')
      .toList();
  final same = candidates.where((e) => e.id == previous.id).firstOrNull;
  if (same != null) return same;
  Entry? nearest;
  num? best;
  for (final e in candidates) {
    final d = (e.cx - previous.cx).abs() + (e.cy - previous.cy).abs();
    if (best == null || d < best) {
      nearest = e;
      best = d;
    }
  }
  return nearest;
}

/// Whether [e] can still scroll toward the start of its list. Needs the
/// direction actions newer bindings send next to `scrollV` / `scrollH`.
bool _canScrollBack(Entry e) => e.actions.contains('scrollV')
    ? e.actions.contains('scrollDown')
    : e.actions.contains('scrollRight');

/// The semantics action that moves [e]'s content forward (towards the end of
/// the list) or back. In Flutter, `scrollUp` moves content up, which reveals
/// items further down; `scrollLeft` reveals items further right.
String _scrollAction(Entry e, bool forward) {
  if (e.actions.contains('scrollV')) return forward ? 'scrollUp' : 'scrollDown';
  return forward ? 'scrollLeft' : 'scrollRight';
}

/// Whether two snapshots show the same elements at the same places. Rects
/// count: a scroll that keeps the same items on screen still moves them.
bool _sameEntries(Snapshot a, Snapshot b) {
  Set<String> placed(Snapshot s) =>
      s.entries.map((e) => '${e.fingerprint}@${e.rect.join(',')}').toSet();
  final pa = placed(a);
  final pb = placed(b);
  return pa.length == pb.length && pa.containsAll(pb);
}
