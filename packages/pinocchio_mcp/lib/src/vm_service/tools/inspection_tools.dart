import 'package:pinocchio_mcp/src/vm_service/tools/tool_runner.dart';
import 'package:pinocchio_mcp/src/vm_service/app_connector.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// Registers the diagnostic, last-resort tools: `screenshot` and `logs`.
///
/// The settled snapshot returned by every action answers structure questions;
/// these cover the residue — pixels (`screenshot`) and crash stack traces
/// (`logs`, since new exceptions are auto-flagged in action results).
void registerInspectionTools(AppToolServer server, ToolRunner runner) {
  server
    ..registerTool(
      'screenshot',
      description:
          'Capture screenshots (PNG). LAST RESORT — use only for visual/pixel '
          'questions the element snapshot cannot answer; it is a large payload.',
      annotations: const ToolAnnotations(
        title: 'Screenshot',
        readOnlyHint: true,
      ),
      inputSchema: const ToolInputSchema(properties: {}),
      callback: runner.wrap('screenshot', (args, conn) async {
        final response = await conn.connector.call(
          PinocchioExtensions.takeScreenshots,
        );
        final screenshots = (response['screenshots'] as List<dynamic>)
            .cast<String>();
        if (screenshots.isEmpty) {
          return textResult('No screenshots captured');
        }
        return CallToolResult(
          content: screenshots
              .map((s) => ImageContent(data: s, mimeType: 'image/png'))
              .toList(),
        );
      }),
    )
    ..registerTool(
      'logs',
      description:
          'Application logs (errors and explicit log output) collected since '
          'app start / last hot reload, newest last. Returns the last '
          '$defaultLogLimit lines unless limit says otherwise. New exceptions '
          'are auto-flagged in action results — this is the pull for '
          'stack-trace detail.',
      annotations: const ToolAnnotations(title: 'Logs', readOnlyHint: true),
      inputSchema: ToolInputSchema(
        properties: {
          'limit': JsonSchema.integer(
            description:
                'How many of the newest lines to return '
                '(default $defaultLogLimit, 0 for all).',
          ),
        },
      ),
      // A VmServiceExtensionException's text reaches the agent via the
      // runner — it carries setup instructions for enabling log collection.
      callback: runner.wrap('logs', (args, conn) async {
        final response = await conn.connector.call(PinocchioExtensions.getLogs);
        final logs = (response['logs'] as List).cast<Object?>();
        // Keep the new-error baseline in sync so a manual log read does not
        // make the next action's `⚠` flag re-report these same entries.
        conn.lastLogCursor = (response['cursor'] as int?) ?? conn.lastLogCursor;
        return textResult(
          formatLogs(logs, limit: parseLogLimit(args['limit'])),
        );
      }),
    );
}

/// Lines the `logs` tool returns when the agent doesn't pass `limit`. The
/// binding keeps up to 1000, far more than fits in one tool result.
const defaultLogLimit = 100;

/// The `limit` argument of `logs`: [defaultLogLimit] when absent or not a
/// number, null (no limit) for 0 or less.
int? parseLogLimit(Object? value) {
  final limit = switch (value) {
    final num n => n.toInt(),
    final String s => int.tryParse(s),
    _ => null,
  };
  if (limit == null) return defaultLogLimit;
  return limit > 0 ? limit : null;
}

/// Renders the newest [limit] of [logs] (all when null), saying how many were
/// left out.
String formatLogs(List<Object?> logs, {required int? limit}) {
  if (logs.isEmpty) return 'No logs collected';
  final shown = limit == null || logs.length <= limit
      ? logs
      : logs.sublist(logs.length - limit);
  final count = logs.length;
  final buffer = StringBuffer(
    shown.length == count
        ? '$count log entr${count == 1 ? 'y' : 'ies'}:\n'
        : 'Last ${shown.length} of $count log entries (pass limit for more, '
              '0 for all):\n',
  );
  buffer.writeln();
  for (final log in shown) {
    buffer.writeln(log);
  }
  return buffer.toString();
}
