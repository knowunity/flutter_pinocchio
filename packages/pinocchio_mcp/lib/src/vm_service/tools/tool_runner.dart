import 'package:logging/logging.dart' as logging;
import 'package:mcp_dart/mcp_dart.dart';
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/fast/targeting.dart';
import 'package:pinocchio_mcp/src/vm_service/app_connection.dart';
import 'package:pinocchio_mcp/src/vm_service/app_connector.dart';
import 'package:pinocchio_mcp/src/vm_service/connection_registry.dart';

/// The single error-handling wrapper every MCP tool (except the connection
/// tools `connect` / `disconnect` / `apps`) goes through.
///
/// [wrap] picks the connection the call acts on from its optional `app`
/// argument ([ConnectionRegistry.resolve]), hands its session to the tool body,
/// and maps any throw to an error [CallToolResult] the same way for every tool:
/// - [StaleUidException] → the message plus a fresh screen
///   ([FastSession.staleResult]), so the agent recovers in one turn;
/// - [VmServiceExtensionException] → `"<tool> failed: <error>"` with the
///   extension's own error text (the exception the binding threw, or an app
///   extension's message, which often carries setup instructions); the stack
///   trace goes to the log only;
/// - anything else, including [NotConnectedException] and
///   [AppSelectionException] → `"<tool> failed: <error>"`.
///
/// While several apps are connected, every result names its app first
/// ([tagWithApp]).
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
      CallToolResult result;
      try {
        connection = _registry.resolve(appArgument(args));
        result = await body(args, connection.session);
      } on StaleUidException catch (e) {
        result = await connection!.session.staleResult(e.message);
      } on VmServiceExtensionException catch (e, st) {
        (connection?.logger ?? _logger).warning('$name failed', e, st);
        result = errorResult('$name failed: ${e.error ?? e.message}');
      } catch (e, st) {
        (connection?.logger ?? _logger).warning('$name failed', e, st);
        result = errorResult('$name failed: $e');
      }
      return connection == null
          ? result
          : tagWithApp(result, connection.name, _registry);
    };
  }
}

/// Registers tools that act on one connected app, adding the optional `app`
/// parameter to each tool's input schema.
///
/// Mirrors the part of [McpServer.registerTool] the tool files use, so they
/// register through it the same way.
final class AppToolServer {
  AppToolServer(this._server);

  final McpServer _server;

  void registerTool(
    String name, {
    required String description,
    required ToolAnnotations annotations,
    required ToolInputSchema inputSchema,
    required ToolFunction callback,
  }) {
    _server.registerTool(
      name,
      description: description,
      annotations: annotations,
      inputSchema: ToolInputSchema(
        properties: {...?inputSchema.properties, 'app': appSchema},
        required: inputSchema.required,
      ),
      callback: callback,
    );
  }
}

/// Schema of the optional `app` argument every app-facing tool takes.
JsonSchema get appSchema => JsonSchema.string(
  description:
      'Name of the connected app to act on (see "apps"). Required only '
      'while several apps are connected.',
);

/// The `app` argument of a tool call, or null when absent.
///
/// Throws [AppSelectionException] when it is not a non-empty string.
String? appArgument(Map<String, dynamic> args) {
  final app = args['app'];
  if (app == null) return null;
  if (app is! String || app.isEmpty) {
    throw const AppSelectionException(
      '"app" must be the name of a connected app.',
    );
  }
  return app;
}

/// [result] with a leading `app: <name>` text item while several apps are
/// connected; unchanged with one, so single-app output costs no extra tokens.
CallToolResult tagWithApp(
  CallToolResult result,
  String name,
  ConnectionRegistry registry,
) {
  if (registry.length < 2) return result;
  return CallToolResult(
    content: [
      TextContent(text: 'app: $name'),
      ...result.content,
    ],
    isError: result.isError,
    structuredContent: result.structuredContent,
    meta: result.meta,
    extra: result.extra,
  );
}

/// A plain error [CallToolResult] (`isError: true`) carrying [message].
CallToolResult errorResult(String message) =>
    CallToolResult(isError: true, content: [TextContent(text: message)]);

/// A plain text [CallToolResult] carrying [message].
CallToolResult textResult(String message) =>
    CallToolResult(content: [TextContent(text: message)]);
