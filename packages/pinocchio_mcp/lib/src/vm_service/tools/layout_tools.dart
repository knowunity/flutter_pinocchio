import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/vm_service/tools/tool_runner.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// Registers the on-demand layout-health tool: `check_layout`.
///
/// Where the settled snapshot answers "what is on this screen?", `check_layout`
/// answers "is this screen broken?" — a deterministic, numeric defect list read
/// from the render tree, so the agent stops re-deriving overflow/off-screen
/// facts from a screenshot.
void registerLayoutTools(
  McpServer server,
  VmServiceConnector connector,
  logging.Logger logger,
) {
  server.registerTool(
    'check_layout',
    description:
        'Deterministic layout-defect report for the current screen — '
        'crashed, overflow, off-screen, zero-size/invisible, and truncated '
        'text, each tied to a uid where possible. THE structural-correctness '
        'gate: call it to verify a screen renders correctly instead of '
        'eyeballing a screenshot (the screenshot is a last-resort aesthetic '
        'check). Returns "LAYOUT — OK" when clean.',
    annotations: const ToolAnnotations(
      title: 'Check Layout',
      readOnlyHint: true,
    ),
    inputSchema: ToolInputSchema(
      properties: {
        'include_overlap': JsonSchema.boolean(
          description:
              'Also report overlapping tap targets (z-fighting / ambiguous '
              'hit areas). Off by default — it is a heuristic detector prone '
              'to false positives on intentionally layered UI. Enable only '
              'when specifically auditing for tap ambiguity.',
        ),
      },
    ),
    callback: (args, extra) async {
      final includeOverlap = args['include_overlap'] == true;
      logger.info('Checking layout health (include_overlap: $includeOverlap)');
      try {
        final response = await connector.call(
          PinocchioExtensions.layoutHealth,
          {if (includeOverlap) 'include_overlap': 'true'},
        );
        return textResult(formatLayoutReport(response));
      } on VmServiceExtensionException catch (err) {
        // The extension is missing when the app build predates Phase 5's
        // binding — surface that clearly rather than as a generic failure.
        logger.warning('layoutHealth unavailable', err);
        return errorResult(
          'layout-health unavailable — this app build lacks '
          '${PinocchioExtensions.prefix}${PinocchioExtensions.layoutHealth} (needs pinocchio_flutter with '
          'the layout-health extension). Fall back to a screenshot.',
        );
      } catch (err) {
        logger.warning('Failed to check layout', err);
        return errorResult(err.toString());
      }
    },
  );
}

/// Renders a `pinocchio.layoutHealth` `{issues, counts, checked}` response as a
/// line-grammar report consistent with the snapshot grammar
/// (`e<uid> <role> "<label>"`), one issue per line. Exposed for unit testing.
///
/// ```
/// LAYOUT — 2 issue(s):
///   high  crashed    e12 button "Submit" — boom
///   med   truncated  e31 text "Welcome to…" — text truncated (didExceedMaxLines)
/// ```
String formatLayoutReport(Map<String, dynamic> response) {
  final issues = (response['issues'] as List?) ?? const [];
  final checked = response['checked'] as int? ?? 0;

  if (issues.isEmpty) return 'LAYOUT — OK ($checked checked)';

  final sb = StringBuffer()..writeln('LAYOUT — ${issues.length} issue(s):');
  for (final raw in issues) {
    final issue = raw as Map<String, dynamic>;
    sb.writeln('  ${_issueLine(issue)}');
  }
  return sb.toString().trimRight();
}

String _issueLine(Map<String, dynamic> issue) {
  final severity = switch (issue['severity'] as String?) {
    'medium' => 'med',
    final s? => s,
    _ => '?',
  };
  final type = issue['type'] as String? ?? '?';

  final handle = <String>[
    if (issue['uid'] case final int uid) 'e$uid',
    if (issue['role'] case final String role) role,
    if (issue['label'] case final String label when label.isNotEmpty)
      '"$label"',
  ].join(' ');

  var detail = issue['detail'] as String? ?? '';
  if (issue['method'] case final String method) detail = '$detail ($method)';

  final prefix = '${severity.padRight(4)} ${type.padRight(10)}';
  return handle.isEmpty ? '$prefix — $detail' : '$prefix $handle — $detail';
}
