import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/tool_runner.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// Registers the diagnostic, last-resort tools: `screenshot` and `logs`.
///
/// The settled snapshot returned by every action answers structure questions;
/// these cover the residue — pixels (`screenshot`) and crash stack traces
/// (`logs`, since new exceptions are auto-flagged in action results).
void registerInspectionTools(
  McpServer server,
  FastSession session,
  logging.Logger logger,
) {
  final connector = session.connector;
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
      callback: (args, extra) async {
        logger.info('Taking screenshot');
        return runTool(logger, 'screenshot', () async {
          final response = await connector.call(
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
        });
      },
    )
    ..registerTool(
      'logs',
      description:
          'Application logs (errors and explicit log output) collected since '
          'app start / last hot reload. New exceptions are auto-flagged in '
          'action results — this is the pull for stack-trace detail.',
      annotations: const ToolAnnotations(title: 'Logs', readOnlyHint: true),
      inputSchema: const ToolInputSchema(properties: {}),
      callback: (args, extra) async {
        logger.info('Getting application logs');
        try {
          final response = await connector.call(PinocchioExtensions.getLogs);
          final logs = response['logs'] as List;
          final count = response['count'] as int;
          // Keep the new-error baseline in sync so a manual log read does not
          // make the next action's `⚠` flag re-report these same entries.
          session.lastLogCount = count;

          if (count == 0) return textResult('No logs collected');

          final buffer = StringBuffer()
            ..writeln('$count log entr${count == 1 ? 'y' : 'ies'}:\n');
          for (final log in logs) {
            buffer.writeln(log);
          }
          return textResult(buffer.toString());
        } on VmServiceExtensionException catch (err) {
          // Surface the VM service's own error message verbatim — it carries
          // setup instructions for enabling log collection.
          logger.warning('Failed to get logs', err);
          return errorResult(err.error ?? err.message);
        } catch (err) {
          logger.warning('Failed to get logs', err);
          return errorResult(err.toString());
        }
      },
    );
}
