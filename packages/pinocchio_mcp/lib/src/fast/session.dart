import 'dart:convert';

import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/screenshot_archive.dart';
import 'package:pinocchio_mcp/src/fast/snapshot.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// Warning appended when an action produced no visible change in the snapshot.
const _unchangedWarning =
    'Δ: unchanged — the action had no visible effect. Likely causes: the target '
    'was missed or wrong, the control is disabled, or a native OS dialog is '
    'covering the app (invisible to this snapshot).';

/// Locale-stable `SemanticsProperties.identifier` the app sets on
/// loading/generation screens. When present in a snapshot the result nudges
/// the agent to `wait_for_not` instead of letting it busy-wait or sleep.
const loadingIdentifier = 'loading';

/// Per-connection state for the "fast" tool surface: the last settled snapshot
/// (for delta detection and uid/label resolution) and the running app-log
/// count (for the new-error flag).
///
/// Replaces the wrapper's top-level mutable globals so the state is owned by the
/// connection and reset cleanly on (re)connect.
class FastSession {
  FastSession(
    this.connector,
    this.logger, {
    this.jsonMode = false,
    this.archive,
  });

  final VmServiceConnector connector;
  final logging.Logger logger;

  /// When true, action results are emitted as JSON (opt-in via the
  /// `PINOCCHIO_JSON` env flag) instead of the default line-grammar text.
  final bool jsonMode;

  /// When set (opt-in via `PINOCCHIO_SCREENSHOT_DIR`), every settled screen is
  /// also written to disk for later human review — out of band from the result
  /// returned to the agent, so it adds no token cost.
  final ScreenshotArchive? archive;

  Snapshot? lastSnapshot;
  int lastLogCount = 0;

  /// Clears all per-connection state. Call on connect/disconnect.
  void reset() {
    lastSnapshot = null;
    lastLogCount = 0;
  }

  /// Baselines the error counter against the logs already present, so
  /// pre-existing entries are not reported as "new" on the first action.
  Future<void> baselineErrors() async {
    lastLogCount = 0;
    await _newErrorCount();
  }

  /// Captures the settled screen and renders the standard action result:
  /// the action line, the current route, a `Δ` line describing what changed
  /// versus the previous snapshot, a `⚠` new-error flag, a `⏳` loading nudge
  /// when a loading affordance is up, then the element list.
  ///
  /// [expectChange] is false for read-only/idempotent results (connect, screen
  /// refresh) so an unchanged screen is not flagged as a missed action.
  Future<CallToolResult> buildResult(
    String action, {
    bool expectChange = true,
  }) async {
    final snap = await captureSnapshot(connector);
    final prev = lastSnapshot;
    lastSnapshot = snap;

    await archive?.capture(connector, action: action, route: snap.route);

    var added = <String>{};
    var removed = 0;
    bool? unchanged; // null = no previous snapshot to diff against.
    if (prev != null) {
      final prevFp = prev.fingerprints;
      final curFp = snap.fingerprints;
      added = curFp.difference(prevFp);
      removed = prevFp.difference(curFp).length;
      unchanged = added.isEmpty && removed == 0;
    }

    final newErrors = await _newErrorCount();
    final loading = _loadingEntry(snap);

    return jsonMode
        ? _renderJson(
            action: action,
            snap: snap,
            added: added,
            removed: removed,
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
    required bool? unchanged,
    required bool expectChange,
    required int newErrors,
    required Entry? loading,
  }) {
    final sb = StringBuffer()..writeln(action);
    if (snap.route != null) sb.writeln('route: ${snap.route}');

    if (unchanged != null) {
      if (unchanged) {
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
    if (!snap.hasUids) {
      sb.writeln(
        '(uid addressing unavailable — app build lacks pinocchio.semanticsTree; '
        'use key/text/coordinates)',
      );
    }
    return CallToolResult(content: [TextContent(text: sb.toString())]);
  }

  /// Renders the same result as JSON (opt-in). Carries the same fields the
  /// text grammar does so machine consumers don't lose information.
  CallToolResult _renderJson({
    required String action,
    required Snapshot snap,
    required Set<String> added,
    required int removed,
    required bool? unchanged,
    required bool expectChange,
    required int newErrors,
    required Entry? loading,
  }) {
    final map = <String, dynamic>{
      'action': action,
      if (snap.route != null) 'route': snap.route,
      'hasUids': snap.hasUids,
      if (unchanged != null)
        'delta': unchanged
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

  /// Number of app-log entries added since the last check (clamped at 0).
  /// Silently returns 0 if logs are unavailable — the error flag is advisory.
  Future<int> _newErrorCount() async {
    try {
      final resp = await connector.getLogs();
      final count =
          (resp['count'] as int?) ?? ((resp['logs'] as List?)?.length ?? 0);
      final delta = count - lastLogCount;
      lastLogCount = count;
      return delta > 0 ? delta : 0;
    } catch (_) {
      return 0;
    }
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
/// args following the v2 addressing order: uid ≫ key > label > text ≫ x,y.
String describeTarget(Map<String, dynamic> args) {
  final uid = parseUid(args['uid']);
  if (uid != null) return 'e$uid';
  if (args['key'] != null) return '#${args['key']}';
  if (args['label'] != null) return '"${args['label']}"';
  if (args['text'] != null) return '"${args['text']}"';
  final c = coordsOf(args);
  if (c != null) return '@${c.x.round()},${c.y.round()}';
  return 'element';
}
