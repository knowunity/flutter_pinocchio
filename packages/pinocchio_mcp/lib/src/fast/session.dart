import 'dart:convert';

import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/screenshot_archive.dart';
import 'package:pinocchio_mcp/src/fast/snapshot.dart';
import 'package:pinocchio_mcp/src/vm_service/app_connector.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// Warning shown when the app draws no frames, which explains a stale or
/// unchanged screen better than [_unchangedWarning] can.
const _framesPausedWarning =
    '⏸ the app is not drawing frames (window hidden, minimized, or app in the '
    'background) — this screen may be stale and actions will not show until '
    'the app is visible again.';

/// Warning appended when an action produced no visible change in the snapshot.
const _unchangedWarning =
    'Δ: unchanged — the action had no visible effect. Likely causes: the target '
    'was missed or wrong, the control is disabled, or a native OS dialog is '
    'covering the app (invisible to this snapshot).';

/// Per-connection state for the "fast" tool surface: the last settled snapshot
/// (for delta detection and uid/label resolution) and the app's log cursor
/// (for the new-error flag).
class FastSession {
  FastSession(
    this.connector,
    this.logger, {
    this.jsonMode = false,
    this.archive,
  });

  final AppConnector connector;
  final logging.Logger logger;

  /// When true, action results are emitted as JSON (opt-in via `--json` or the
  /// `PINOCCHIO_JSON` env var) instead of the default line-grammar text.
  final bool jsonMode;

  /// When set (opt-in via `--screenshot-dir`), every settled screen is
  /// also written to disk for later human review — out of band from the result
  /// returned to the agent, so it adds no token cost.
  final ScreenshotArchive? archive;

  Snapshot? lastSnapshot;

  /// The app's log cursor as of the last action result. Null until the first
  /// result, which baselines it, so logs already present are not reported as
  /// "new".
  int? lastLogCursor;

  /// Captures the settled screen and renders the standard action result:
  /// the action line, the current route, a `Δ` line describing what changed
  /// versus the previous snapshot, a `⚠` new-error flag, a `⏳` loading nudge
  /// when a loading affordance is up, then the element list.
  ///
  /// [expectChange] is false for read-only/idempotent results (connect, screen
  /// refresh, waits) so an unchanged screen is not flagged as a missed action.
  ///
  /// [describe], when set, words the action line from the new snapshot and
  /// whether it has the same elements, moved or not (null without a previous snapshot),
  /// instead of [action].
  Future<CallToolResult> buildResult(
    String action, {
    bool expectChange = true,
    String Function(Snapshot snap, bool? unchanged)? describe,
  }) async {
    final snap = await captureSnapshot(connector, logsSince: lastLogCursor);
    final prev = lastSnapshot;
    lastSnapshot = snap;
    lastLogCursor = snap.logCursor ?? lastLogCursor;

    var added = <String>{};
    var removed = 0;
    var moved = 0; // only counted when nothing was added or removed.
    bool? unchanged; // null = no previous snapshot to diff against.
    if (prev != null) {
      final prevFp = prev.fingerprints;
      final curFp = snap.fingerprints;
      added = curFp.difference(prevFp);
      removed = prevFp.difference(curFp).length;
      unchanged = added.isEmpty && removed == 0;
      if (unchanged) {
        moved = snap.placements.difference(prev.placements).length;
      }
    }
    if (describe != null) action = describe(snap, unchanged);

    await archive?.capture(connector, action: action, route: snap.route);

    final newErrors = snap.newLogCount;
    final loading = _loadingEntry(snap);

    return jsonMode
        ? _renderJson(
            action: action,
            snap: snap,
            added: added,
            removed: removed,
            moved: moved,
            unchanged: unchanged,
            expectChange: expectChange,
            newErrors: newErrors,
            loading: loading,
          )
        : _renderText(
            action: action,
            snap: snap,
            added: added,
            removed: removed,
            moved: moved,
            unchanged: unchanged,
            expectChange: expectChange,
            newErrors: newErrors,
            loading: loading,
          );
  }

  /// Stale-uid recovery in ONE turn: the error message plus a freshly captured
  /// snapshot inline, so the agent re-picks the right element without an extra
  /// perception call. Always an error result.
  Future<CallToolResult> staleResult(String message) async {
    final snap = await captureSnapshot(connector);
    lastSnapshot = snap;
    if (jsonMode) {
      return CallToolResult(
        isError: true,
        content: [
          TextContent(
            text: jsonEncode({
              'error': message,
              'hint': 'pick the right element from "elements"',
              if (snap.route != null) 'route': snap.route,
              'elements': [for (final e in snap.entries) e.toJson()],
            }),
          ),
        ],
      );
    }
    final sb = StringBuffer()
      ..writeln(message)
      ..writeln('Here is the CURRENT screen — pick the right element from it:');
    if (snap.route != null) sb.writeln('route: ${snap.route}');
    _appendElements(sb, snap);
    return CallToolResult(
      isError: true,
      content: [TextContent(text: sb.toString())],
    );
  }

  /// Renders the line-grammar text result. The single text-rendering path,
  /// shared with [staleResult] via [_appendElements].
  CallToolResult _renderText({
    required String action,
    required Snapshot snap,
    required Set<String> added,
    required int removed,
    required int moved,
    required bool? unchanged,
    required bool expectChange,
    required int newErrors,
    required Entry? loading,
  }) {
    final sb = StringBuffer()..writeln(action);
    if (snap.route != null) sb.writeln('route: ${snap.route}');
    if (snap.framesPaused) sb.writeln(_framesPausedWarning);

    if (unchanged != null) {
      if (moved > 0) {
        sb.writeln('Δ: $moved element(s) moved');
      } else if (unchanged) {
        if (expectChange) sb.writeln(_unchangedWarning);
      } else {
        sb.writeln('Δ: screen changed (+${added.length} −$removed)');
      }
    }

    if (newErrors > 0) {
      sb.writeln(
        '⚠ $newErrors new app error(s) since the last action (use logs)',
      );
    }

    if (loading != null) {
      final handle = loading.id != null
          ? 'e${loading.id}'
          : '"${loading.name}"';
      sb.writeln(
        '⏳ a loading/generation screen is up ($handle) — it will not "settle" '
        'while it spins. Call wait_for_not(text: "$loadingIdentifier") to block '
        'until it finishes, then re-check. Do NOT sleep, run a timer, or '
        'schedule a wakeup.',
      );
    }

    _appendElements(sb, snap, added: added);
    return CallToolResult(content: [TextContent(text: sb.toString())]);
  }

  /// Renders the same result as JSON (opt-in). Carries the same fields the
  /// text grammar does so machine consumers don't lose information.
  CallToolResult _renderJson({
    required String action,
    required Snapshot snap,
    required Set<String> added,
    required int removed,
    required int moved,
    required bool? unchanged,
    required bool expectChange,
    required int newErrors,
    required Entry? loading,
  }) {
    final map = <String, dynamic>{
      'action': action,
      if (snap.route != null) 'route': snap.route,
      if (snap.framesPaused) 'framesPaused': true,
      if (unchanged != null)
        'delta': moved > 0
            ? {'moved': moved}
            : unchanged
            ? {'unchanged': true}
            : {'added': added.length, 'removed': removed},
      'newErrors': newErrors,
      if (loading != null)
        'loading': loading.id != null ? 'e${loading.id}' : loading.name,
      'elements': [
        for (final e in snap.entries)
          e.toJson(isNew: added.contains(e.fingerprint)),
      ],
    };
    return CallToolResult(content: [TextContent(text: jsonEncode(map))]);
  }

  /// Appends the `N element(s):` header and one grammar line per element.
  /// The single element-list renderer shared by every text result path.
  void _appendElements(StringBuffer sb, Snapshot snap, {Set<String>? added}) {
    sb.writeln('${snap.entries.length} element(s):');
    for (final e in snap.entries) {
      sb.writeln('  ${e.line(isNew: added?.contains(e.fingerprint) ?? false)}');
    }
  }

  /// The first loading/generation affordance in [snap], if any (matched by the
  /// locale-stable [loadingIdentifier]).
  Entry? _loadingEntry(Snapshot snap) {
    for (final e in snap.entries) {
      if (e.identifier == loadingIdentifier) return e;
    }
    return null;
  }
}

/// Parses a uid from a tool arg, accepting either `14` or `"e14"`; returns null
/// when absent or unparseable.
int? parseUid(Object? v) {
  if (v == null) return null;
  return int.tryParse(v.toString().replaceFirst(RegExp('^e'), ''));
}

/// Parses screen coordinates from tool args, accepting either a nested
/// `coordinates: {x, y}` object or flat `x`/`y` fields.
({num x, num y})? coordsOf(Map<String, dynamic> args) {
  num? parse(Object? v) => v is num ? v : num.tryParse(v?.toString() ?? '');
  final c = args['coordinates'];
  final x = parse(c is Map ? c['x'] : args['x']);
  final y = parse(c is Map ? c['y'] : args['y']);
  return (x != null && y != null) ? (x: x, y: y) : null;
}

/// A short human label for the action result line, derived from the matcher
/// args following the addressing order: uid ≫ key > label ≫ x,y.
String describeTarget(Map<String, dynamic> args) {
  final uid = parseUid(args['uid']);
  if (uid != null) return 'e$uid';
  if (args['key'] != null) return '#${args['key']}';
  if (args['label'] != null) return '"${args['label']}"';
  final c = coordsOf(args);
  if (c != null) return '@${c.x.round()},${c.y.round()}';
  return 'element';
}
