import 'package:logging/logging.dart' as logging;
import 'package:mcp_dart/mcp_dart.dart';
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/fast/targeting.dart';
import 'package:pinocchio_mcp/src/vm_service/app_connection.dart';
import 'package:pinocchio_mcp/src/vm_service/app_connector.dart';
import 'package:pinocchio_mcp/src/vm_service/connection_registry.dart';

/// The single error-handling wrapper every MCP tool (except `connect` /
/// `disconnect`, which own the version handshake) goes through.
///
/// [wrap] looks up the connection the tool acts on in the
/// [ConnectionRegistry], hands its session to the tool body, and maps any throw
/// to an error [CallToolResult] the same way for every tool:
/// - [StaleUidException] → the message plus a fresh screen
///   ([FastSession.staleResult]), so the agent recovers in one turn;
/// - [VmServiceExtensionException] → the VM service's own error text (it often
///   carries setup instructions);
/// - anything else, including [NotConnectedException] when no app is
///   connected → `"<tool> failed: <error>"`.
///
/// Unexpected failures are logged with the tool name, on the connection's
/// logger when there is one.
final class ToolRunner {
  ToolRunner(this._logger, this._registry);

  final logging.Logger _logger;
  final ConnectionRegistry _registry;

  /// Wraps [body] as the `callback` for `McpServer.registerTool`.
  ToolFunction wrap(
    String name,
    Future<CallToolResult> Function(Map<String, dynamic> args, FastSession conn)
    body,
  ) {
    return (args, extra) async {
      AppConnection? connection;
      try {
        connection = _registry.single();
        return await body(args, connection.session);
      } on StaleUidException catch (e) {
        return connection!.session.staleResult(e.message);
      } on VmServiceExtensionException catch (e, st) {
        (connection?.logger ?? _logger).warning('$name failed', e, st);
        return errorResult(e.error ?? e.message);
      } catch (e, st) {
        (connection?.logger ?? _logger).warning('$name failed', e, st);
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
