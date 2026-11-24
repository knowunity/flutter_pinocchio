import 'package:logging/logging.dart' as logging;
import 'package:mcp_dart/mcp_dart.dart';
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/fast/targeting.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';

/// The single error-handling wrapper every MCP tool (except `connect` /
/// `disconnect`, which own the version handshake) goes through.
///
/// [wrap] hands the tool body the connection it acts on and maps any throw to
/// an error [CallToolResult] the same way for every tool:
/// - [StaleUidException] → the message plus a fresh screen
///   ([FastSession.staleResult]), so the agent recovers in one turn;
/// - [VmServiceExtensionException] → the VM service's own error text (it often
///   carries setup instructions);
/// - anything else → `"<tool> failed: <error>"`.
///
/// Unexpected failures are logged with the tool name.
final class ToolRunner {
  ToolRunner(this._logger, this._session);

  final logging.Logger _logger;
  final FastSession _session;

  /// Wraps [body] as the `callback` for `McpServer.registerTool`.
  ToolFunction wrap(
    String name,
    Future<CallToolResult> Function(Map<String, dynamic> args, FastSession conn)
    body,
  ) {
    return (args, extra) async {
      try {
        return await body(args, _session);
      } on StaleUidException catch (e) {
        return _session.staleResult(e.message);
      } on VmServiceExtensionException catch (e, st) {
        _logger.warning('$name failed', e, st);
        return errorResult(e.error ?? e.message);
      } catch (e, st) {
        _logger.warning('$name failed', e, st);
        return errorResult('$name failed: $e');
      }
    };
  }
}

/// A plain error [CallToolResult] (`isError: true`) carrying [message].
CallToolResult errorResult(String message) =>
    CallToolResult(isError: true, content: [TextContent(text: message)]);

/// A plain text [CallToolResult] carrying [message].
CallToolResult textResult(String message) =>
    CallToolResult(content: [TextContent(text: message)]);
