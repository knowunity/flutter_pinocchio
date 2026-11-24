import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/fast/snapshot.dart';
import 'package:pinocchio_mcp/src/fast/targeting.dart';
import 'package:pinocchio_mcp/src/formatting.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/tool_runner.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:mcp_dart/mcp_dart.dart';

JsonSchema get _uidSchema => JsonSchema.string(
  description:
      'Element uid from the snapshot (e.g. "e14"). Preferred — '
      'most reliable.',
);

/// Registers the v2 core-loop and navigation tools: `screen`, `tap`, `type`,
/// `wait_for`, `wait_for_not`, `navigate`, `back`, `scroll_to`.
///
/// Every action waits for the UI to settle and returns the new screen as a
/// compact element list, so the agent never follows an action with a separate
/// perception call. Targets are addressed `uid ≫ key > label > text ≫ x,y`.
void registerCoreTools(
  McpServer server,
  FastSession session,
  logging.Logger logger,
) {
  final connector = session.connector;
  server
    ..registerTool(
      'screen',
      description:
          'The settled screen as a compact element list (uid, role, name, '
          '#key, [states], @x,y). Normally NOT needed — every action already '
          'returns this; call it only after out-of-band events (hot reload, '
          'native dialog, external changes).',
      annotations: const ToolAnnotations(title: 'Screen', readOnlyHint: true),
      inputSchema: const ToolInputSchema(properties: {}),
      callback: (args, extra) async {
        return runTool(logger, 'screen', () async {
          return session.buildResult('Current screen.', expectChange: false);
        });
      },
    )
    ..registerTool(
      'tap',
      description:
          'Tap an element. Address by uid (from the snapshot — preferred), key '
          '(ValueKey — locale-stable), label (the accessibility "name"), text, '
          'or x/y coordinates (LAST RESORT for elements with no uid/key/label; '
          'a missed coordinate tap fails silently). Returns the settled new '
          'screen.',
      annotations: const ToolAnnotations(title: 'Tap'),
      inputSchema: ToolInputSchema(
        properties: {
          'uid': _uidSchema,
          'key': JsonSchema.string(
            description: 'ValueKey<String> of the element.',
          ),
          'label': JsonSchema.string(
            description: 'Accessibility name from the snapshot.',
          ),
          'text': JsonSchema.string(
            description: 'Visible text of the element.',
          ),
          'x': JsonSchema.number(description: 'x coordinate — last resort.'),
          'y': JsonSchema.number(description: 'y coordinate — last resort.'),
          'coordinates': JsonSchema.object(
            description: 'Screen coordinates — last resort.',
            properties: {
              'x': JsonSchema.number(description: 'x'),
              'y': JsonSchema.number(description: 'y'),
            },
            required: ['x', 'y'],
          ),
        },
      ),
      callback: (args, extra) async {
        final target = describeTarget(args);
        try {
          final uid = parseUid(args['uid']);
          if (uid != null) {
            final e = await session.resolveUid(uid);
            await session.tapEntry(e);
            return session.buildResult(
              'Tapped e$uid${e.name.isNotEmpty ? ' "${e.name}"' : ''}.',
            );
          }
          if (args['key'] != null) {
            // Prefer the snapshot entry (semantics tap — robust during
            // transitions where the widget matcher misses); matcher fallback.
            final key = args['key'] as String;
            final byKey = (session.lastSnapshot?.entries ?? const <Entry>[])
                .where((x) => x.key == key)
                .toList();
            if (byKey.length == 1) {
              await session.tapEntry(byKey.first);
            } else {
              await connector.call(
                PinocchioExtensions.tap,
                buildMatcher({'key': key}),
              );
            }
            return session.buildResult('Tapped #$key.');
          }
          if (args['label'] case final String label) {
            final e = await session.resolveLabel(label);
            await session.tapEntry(e);
            return session.buildResult('Tapped "${e.name}".');
          }
          if (args['text'] != null) {
            await connector.call(
              PinocchioExtensions.tap,
              buildMatcher({'text': args['text']}),
            );
            return session.buildResult('Tapped "${args['text']}".');
          }
          final coords = coordsOf(args);
          if (coords == null) {
            return errorResult(
              'tap needs a target: uid, key, label, text, or x/y.',
            );
          }
          final hint = session.addressHintAt(coords.x, coords.y);
          await connector.call(
            PinocchioExtensions.tap,
            buildMatcher({'x': coords.x, 'y': coords.y}),
          );
          final note = hint == null
              ? ''
              : ' (note: that element is $hint — prefer tapping by it)';
          return session.buildResult('Tapped $target.$note');
        } on StaleUidException catch (e) {
          return session.staleResult(e.message);
        } catch (err) {
          logger.warning('Failed to tap $target', err);
          return errorResult('tap $target failed: $err');
        }
      },
    )
    ..registerTool(
      'type',
      description:
          'Type text into a field, optionally tapping a submit button after — '
          'one call for the fill(+submit) pattern. Field target: uid / key / '
          'label (e.g. the hint text) / x,y / focused:true for the '
          'already-focused field. Submit target: submit_uid / submit_key / '
          'submit_label / submit_text. Errors state which half failed.',
      annotations: const ToolAnnotations(title: 'Type'),
      inputSchema: ToolInputSchema(
        properties: {
          'text': JsonSchema.string(description: 'Text to type.'),
          'uid': _uidSchema,
          'key': JsonSchema.string(description: 'ValueKey of the field.'),
          'label': JsonSchema.string(
            description: 'Accessibility name of the field (e.g. its hint).',
          ),
          'x': JsonSchema.number(description: 'x of the field — last resort.'),
          'y': JsonSchema.number(description: 'y of the field — last resort.'),
          'focused': JsonSchema.boolean(
            description: 'Type into the currently focused field.',
          ),
          'submit_uid': _uidSchema,
          'submit_key': JsonSchema.string(
            description: 'ValueKey of the submit button.',
          ),
          'submit_label': JsonSchema.string(
            description: 'Accessibility name of the submit button.',
          ),
          'submit_text': JsonSchema.string(
            description: 'Visible text of the submit button.',
          ),
        },
        required: ['text'],
      ),
      callback: (args, extra) async {
        final input = args['text'] as String;
        Future<void> enterText(Map<String, dynamic> matcher) => connector.call(
          PinocchioExtensions.enterText,
          {...matcher, 'input': input},
        );

        // Typing and submitting fail independently — report which step broke so
        // the agent recovers in one turn instead of re-typing blindly.
        try {
          final uid = parseUid(args['uid']);
          if (args['key'] != null) {
            await enterText(buildMatcher({'key': args['key']}));
          } else if (uid != null) {
            await session.focusEntry(await session.resolveUid(uid));
            await enterText(buildMatcher({'focused_element': true}));
          } else if (args['label'] case final String label) {
            await session.focusEntry(await session.resolveLabel(label));
            await enterText(buildMatcher({'focused_element': true}));
          } else if (coordsOf(args) case final c?) {
            await connector.call(
              PinocchioExtensions.tap,
              buildMatcher({'x': c.x, 'y': c.y}),
            );
            await Future<void>.delayed(const Duration(milliseconds: 350));
            await enterText(buildMatcher({'focused_element': true}));
          } else if (args['focused'] == true) {
            await enterText(buildMatcher({'focused_element': true}));
          } else {
            return errorResult(
              'type needs a field target: uid, key, label, x/y, or focused:true.',
            );
          }
        } on StaleUidException catch (e) {
          return session.staleResult(
            'TYPING failed (nothing submitted): ${e.message}',
          );
        } catch (e) {
          return errorResult(
            'type: TYPING failed (nothing submitted): $e\n'
            'Target the field by uid, key, label, x/y — or tap it first and use focused:true.',
          );
        }

        final hasSubmit =
            args['submit_uid'] != null ||
            args['submit_key'] != null ||
            args['submit_label'] != null ||
            args['submit_text'] != null;
        if (!hasSubmit)
          return session.buildResult('Typed into ${describeTarget(args)}.');

        try {
          final submitUid = parseUid(args['submit_uid']);
          if (submitUid != null) {
            await session.tapEntry(await session.resolveUid(submitUid));
          } else if (args['submit_key'] != null) {
            await connector.call(
              PinocchioExtensions.tap,
              buildMatcher({'key': args['submit_key']}),
            );
          } else if (args['submit_label'] case final String label) {
            await session.tapEntry(await session.resolveLabel(label));
          } else {
            await connector.call(
              PinocchioExtensions.tap,
              buildMatcher({'text': args['submit_text']}),
            );
          }
          return session.buildResult('Typed and submitted.');
        } catch (e) {
          return errorResult(
            'type: text WAS typed, but the SUBMIT tap failed: $e\n'
            'Do NOT re-type — just tap the submit button (check the snapshot for '
            'its uid/key; it may be hidden behind the keyboard).',
          );
        }
      },
    )
    ..registerTool(
      'wait_for',
      description:
          'Wait until an element with the given text/label appears (for '
          'streaming replies, slow loads). Polls internally — use this instead '
          'of repeated screen calls. Returns the settled screen on match or '
          'after timeout.',
      annotations: const ToolAnnotations(title: 'Wait For', readOnlyHint: true),
      inputSchema: ToolInputSchema(
        properties: {
          'text': JsonSchema.string(
            description: 'Substring to wait for (case-insensitive).',
          ),
          'timeout_ms': JsonSchema.number(
            description: 'Max wait in ms (default 10000).',
          ),
          'timeout': JsonSchema.number(
            description: 'Max wait in SECONDS (alias for timeout_ms/1000).',
          ),
        },
        required: ['text'],
      ),
      callback: (args, extra) async {
        final q = (args['text'] as String).toLowerCase();
        final timeout = parseTimeout(args, defaultMs: 10000);
        final sw = Stopwatch()..start();
        try {
          while (sw.elapsed < timeout) {
            if (await screenContains(connector, q)) {
              return session.buildResult(
                'Found "${args['text']}" after ${sw.elapsedMilliseconds}ms.',
              );
            }
            await Future<void>.delayed(const Duration(milliseconds: 300));
          }
          return session.buildResult(
            'Not found after ${sw.elapsedMilliseconds}ms: "${args['text']}".',
            expectChange: false,
          );
        } catch (e) {
          return errorResult('wait_for failed: $e');
        }
      },
    )
    ..registerTool(
      'wait_for_not',
      description:
          'Wait until an element DISAPPEARS — the inverse of wait_for, and the '
          'right way to sit out a loading/generation state. Pass the loading '
          'screen\'s locale-stable identifier (the action result nudges you '
          'with it, usually "$loadingIdentifier") or the visible label of the spinner. '
          'Blocks (polling internally, up to ~20s) until it is gone, then '
          'returns the settled screen. If the work takes longer than the cap '
          'it returns "still present" — just call it again. Use this instead '
          'of sleeping, timers, or scheduling a wakeup.',
      annotations: const ToolAnnotations(
        title: 'Wait For Not',
        readOnlyHint: true,
      ),
      inputSchema: ToolInputSchema(
        properties: {
          'text': JsonSchema.string(
            description:
                'Substring of the element\'s identifier/label/text to '
                'wait for the ABSENCE of (case-insensitive). For loading '
                'screens pass the nudged identifier, e.g. "$loadingIdentifier".',
          ),
          'timeout_ms': JsonSchema.number(
            description: 'Max wait in ms (default 20000, capped at 20000).',
          ),
          'timeout': JsonSchema.number(
            description:
                'Max wait in SECONDS (alias for timeout_ms/1000); still capped at 20s — '
                'if the work runs longer, just call wait_for_not again.',
          ),
        },
        required: ['text'],
      ),
      callback: (args, extra) async {
        final q = (args['text'] as String).toLowerCase();
        final timeout = parseTimeout(args, defaultMs: 20000, capMs: 20000);
        final sw = Stopwatch()..start();
        try {
          while (sw.elapsed < timeout) {
            if (!await screenContains(connector, q)) {
              return session.buildResult(
                'Gone: "${args['text']}" disappeared after ${sw.elapsedMilliseconds}ms.',
              );
            }
            await Future<void>.delayed(const Duration(milliseconds: 300));
          }
          return session.buildResult(
            'Still present after ${sw.elapsedMilliseconds}ms: "${args['text']}". '
            'If it is a loading/generation state, call wait_for_not again to '
            'keep waiting — do NOT sleep.',
            expectChange: false,
          );
        } catch (e) {
          return errorResult('wait_for_not failed: $e');
        }
      },
    )
    ..registerTool(
      'navigate',
      description:
          'Open a deep link / route directly (e.g. "/my-ai-chat"). The fastest '
          'way to reach a screen when the task allows it. Returns the settled '
          'destination screen.',
      annotations: const ToolAnnotations(title: 'Navigate'),
      inputSchema: ToolInputSchema(
        properties: {
          'route': JsonSchema.string(description: 'Route path or deep link.'),
        },
        required: ['route'],
      ),
      callback: (args, extra) async {
        try {
          await connector.call(PinocchioExtensions.openDeepLink, {
            'link': args['route'] as String,
          });
          return session.buildResult('Navigated to ${args['route']}.');
        } catch (e) {
          return errorResult('navigate failed (route="${args['route']}"): $e');
        }
      },
    )
    ..registerTool(
      'back',
      description:
          'Press the system back button, then return the settled screen.',
      annotations: const ToolAnnotations(title: 'Back'),
      inputSchema: const ToolInputSchema(properties: {}),
      callback: (args, extra) async {
        try {
          await connector.call(PinocchioExtensions.pressBackButton);
          return session.buildResult('Pressed back.');
        } catch (e) {
          return errorResult('back failed: $e');
        }
      },
    )
    ..registerTool(
      'scroll_to',
      description:
          'Scroll until an element is visible (uid / key / text), then return '
          'the settled screen — without tapping it.',
      annotations: const ToolAnnotations(title: 'Scroll To'),
      inputSchema: ToolInputSchema(
        properties: {
          'uid': _uidSchema,
          'key': JsonSchema.string(description: 'Key to scroll to.'),
          'text': JsonSchema.string(description: 'Text to scroll to.'),
        },
      ),
      callback: (args, extra) async {
        try {
          final uid = parseUid(args['uid']);
          if (uid != null) {
            final e = await session.resolveUid(uid);
            await session.semAction(e.id!, 'showOnScreen');
          } else if (args['key'] != null || args['text'] != null) {
            await connector.call(
              PinocchioExtensions.scrollTo,
              buildMatcher(args),
            );
          } else {
            return errorResult('scroll_to needs uid, key, or text.');
          }
          return session.buildResult('Scrolled to ${describeTarget(args)}.');
        } on StaleUidException catch (e) {
          return session.staleResult(e.message);
        } catch (e) {
          return errorResult('scroll_to failed: $e');
        }
      },
    );
}

/// Resolves a wait timeout from either `timeout_ms` (milliseconds) or `timeout`
/// (seconds — the value agents naturally guess), accepting a num or a numeric
/// string. `timeout_ms` wins when both are present. Falls back to [defaultMs];
/// clamps to [capMs] when given.
Duration parseTimeout(
  Map<String, dynamic> args, {
  required int defaultMs,
  int? capMs,
}) {
  num? parse(Object? v) => v is num ? v : num.tryParse(v?.toString() ?? '');
  final ms = parse(args['timeout_ms']);
  final secs = parse(args['timeout']);
  var resolved =
      ms?.toInt() ?? (secs != null ? (secs * 1000).round() : defaultMs);
  if (capMs != null) resolved = resolved.clamp(0, capMs);
  return Duration(milliseconds: resolved);
}

/// Whether the screen currently shows [q] (case-insensitive), checked against
/// the flat actionable list and, when available, the semantics tree (which
/// also carries labels/identifiers the flat list omits). [q] must already be
/// lower-cased. Powers `wait_for` / `wait_for_not`.
Future<bool> screenContains(VmServiceConnector connector, String q) async {
  final resp = await connector.call(PinocchioExtensions.interactiveElements);
  final els = ((resp['elements'] as List?) ?? const [])
      .cast<Map<String, dynamic>>();
  final inFlat = els.any(
    (e) =>
        (e['text'] as String? ?? '').toLowerCase().contains(q) ||
        (e['key'] as String? ?? '').toLowerCase().contains(q),
  );
  if (inFlat) return true;
  try {
    final tree = await connector.call(PinocchioExtensions.semanticsTree);
    return _treeContains((tree['tree'] as List?) ?? const [], q);
  } catch (_) {
    return false;
  }
}

/// Recursively scans a semantics tree for a node whose label/value/identifier
/// contains [q].
bool _treeContains(List<dynamic> tree, String q) {
  for (final n in tree) {
    final node = n as Map<String, dynamic>;
    final label = (node['label'] as String? ?? '').toLowerCase();
    final value = (node['value'] as String? ?? '').toLowerCase();
    final identifier = (node['identifier'] as String? ?? '').toLowerCase();
    if (label.contains(q) || value.contains(q) || identifier.contains(q)) {
      return true;
    }
    if (_treeContains((node['children'] as List?) ?? const [], q)) return true;
  }
  return false;
}
