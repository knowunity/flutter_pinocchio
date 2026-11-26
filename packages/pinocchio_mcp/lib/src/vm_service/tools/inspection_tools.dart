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
          'app start / last hot reload. New exceptions are auto-flagged in '
          'action results — this is the pull for stack-trace detail.',
      annotations: const ToolAnnotations(title: 'Logs', readOnlyHint: true),
      inputSchema: const ToolInputSchema(properties: {}),
      // A VmServiceExtensionException's text reaches the agent via the
      // runner — it carries setup instructions for enabling log collection.
      callback: runner.wrap('logs', (args, conn) async {
        final response = await conn.connector.call(PinocchioExtensions.getLogs);
        final logs = response['logs'] as List;
        final count = response['count'] as int;
        // Keep the new-error baseline in sync so a manual log read does not
        // make the next action's `⚠` flag re-report these same entries.
        conn.lastLogCursor = (response['cursor'] as int?) ?? conn.lastLogCursor;

        if (count == 0) return textResult('No logs collected');

        final buffer = StringBuffer()
          ..writeln('$count log entr${count == 1 ? 'y' : 'ies'}:\n');
        for (final log in logs) {
          buffer.writeln(log);
        }
        return textResult(buffer.toString());
      }),
    );
}
