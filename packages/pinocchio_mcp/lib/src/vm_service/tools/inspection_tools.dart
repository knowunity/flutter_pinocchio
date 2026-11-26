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
          'app start / last hot reload, newest last. Returns at most the last '
          '$defaultLogLines lines and $defaultLogChars characters unless '
          'limit / max_chars say otherwise. New exceptions are auto-flagged '
          'in action results — this is the pull for stack-trace detail.',
      annotations: const ToolAnnotations(title: 'Logs', readOnlyHint: true),
      inputSchema: ToolInputSchema(
        properties: {
          'limit': JsonSchema.integer(
            description:
                'Most lines to return, newest first kept '
                '(default $defaultLogLines, 0 for no line cap).',
          ),
          'max_chars': JsonSchema.integer(
            description:
                'Most characters to return '
                '(default $defaultLogChars, 0 for no character cap).',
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
          formatLogs(
            logs,
            maxLines: parseLogCap(args['limit'], defaultLogLines),
            maxChars: parseLogCap(args['max_chars'], defaultLogChars),
          ),
        );
      }),
    );
}

/// Lines the `logs` tool returns when the agent doesn't pass `limit`. The
/// binding keeps up to 1000 entries, and one entry can span many lines (a
/// boxed logger message, a stack trace).
const defaultLogLines = 100;

/// Characters the `logs` tool returns when the agent doesn't pass
/// `max_chars`.
const defaultLogChars = 8000;

/// A `logs` cap argument: [fallback] when absent or not a number, null (no
/// cap) for 0 or less.
int? parseLogCap(Object? value, int fallback) {
  final cap = switch (value) {
    final num n => n.toInt(),
    final String s => int.tryParse(s),
    _ => null,
  };
  if (cap == null) return fallback;
  return cap > 0 ? cap : null;
}

/// Renders the newest of [logs] that fit in [maxLines] lines and [maxChars]
/// characters (no cap when null), oldest first, saying what was left out.
///
/// Whole entries are kept. When even the newest entry doesn't fit, its first
/// lines are shown: that is where the message and the top of a stack trace
/// are.
String formatLogs(
  List<Object?> logs, {
  required int? maxLines,
  required int? maxChars,
}) {
  if (logs.isEmpty) return 'No logs collected';

  final shown = <String>[];
  var lines = 0;
  var chars = 0;
  var cut = false;
  for (final entry in logs.reversed) {
    final text = '$entry';
    final entryLines = '\n'.allMatches(text).length + 1;
    final fitsLines = maxLines == null || lines + entryLines <= maxLines;
    final fitsChars = maxChars == null || chars + text.length + 1 <= maxChars;
    if (fitsLines && fitsChars) {
      shown.add(text);
      lines += entryLines;
      chars += text.length + 1;
      continue;
    }
    if (shown.isEmpty) {
      shown.add(_head(text, maxLines: maxLines, maxChars: maxChars));
      cut = true;
    }
    break;
  }

  final count = logs.length;
  final String header;
  if (shown.length == count && !cut) {
    header = '$count log entr${count == 1 ? 'y' : 'ies'}:';
  } else {
    final what = cut
        ? 'The start of the newest of $count log entries'
        : 'The newest ${shown.length} of $count log entries';
    header =
        '$what (capped at ${maxLines ?? 'all'} lines / '
        '${maxChars ?? 'all'} characters; pass limit and max_chars for '
        'more, 0 for no cap):';
  }

  final buffer = StringBuffer(header)
    ..writeln()
    ..writeln();
  for (final text in shown.reversed) {
    buffer.writeln(text);
  }
  return buffer.toString();
}

/// The first lines of [text] that fit in [maxLines] and [maxChars].
String _head(String text, {required int? maxLines, required int? maxChars}) {
  var head = text;
  if (maxLines != null) {
    head = head.split('\n').take(maxLines).join('\n');
  }
  if (maxChars != null && head.length > maxChars) {
    head = head.substring(0, maxChars);
  }
  return '$head\n… (${text.length - head.length} more characters)';
}
