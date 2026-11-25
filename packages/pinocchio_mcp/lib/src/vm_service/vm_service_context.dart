import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/screenshot_archive.dart';
import 'package:pinocchio_mcp/src/version.g.dart' as v;
import 'package:pinocchio_mcp/src/vm_service/app_connection.dart';
import 'package:pinocchio_mcp/src/vm_service/connection_registry.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/core_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/extension_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/gesture_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/inspection_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/layout_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/system_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/tool_runner.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:mcp_dart/mcp_dart.dart';

typedef ConnectorFactory =
    Future<AppConnector> Function(String uri, logging.Logger logger);

/// Holds the connected apps and registers the MCP tools that act on them.
final class VmServiceContext {
  VmServiceContext({
    bool jsonMode = false,
    String? screenshotDir,
    ConnectorFactory? connectorFactory,
  }) : _jsonMode = jsonMode,
       _screenshotDir = screenshotDir,
       _connectorFactory = connectorFactory ?? _connectVmService,
       _logger = logging.Logger('VmServiceContext');

  final bool _jsonMode;
  final String? _screenshotDir;
  final ConnectorFactory _connectorFactory;
  final logging.Logger _logger;

  final connections = ConnectionRegistry();

  /// The shared error-handling wrapper every non-lifecycle tool goes through.
  late final ToolRunner runner = ToolRunner(_logger, connections);

  static Future<AppConnector> _connectVmService(
    String uri,
    logging.Logger logger,
  ) async {
    final connector = VmServiceConnector(logger);
    await connector.connect(uri);
    return connector;
  }

  /// Registers all VM service related tools with the MCP server.
  ///
  /// Connection lifecycle tools (`connect`, `disconnect`) are registered here
  /// because they own the version-compatibility handshake with the binding
  /// and don't fit the standard tool error-handling shape. Everything else
  /// is delegated to themed registration functions, all wrapped by [runner].
  void registerTools(McpServer server) {
    _registerConnectionTools(server);
    registerCoreTools(server, runner);
    registerGestureTools(server, runner);
    registerInspectionTools(server, runner);
    registerLayoutTools(server, runner);
    registerExtensionTools(server, runner);
    registerSystemTools(server, runner);
  }

  void _registerConnectionTools(McpServer server) {
    server
      ..registerTool(
        'connect',
        description:
            'Connects to a Flutter app via its VM service URI. This must be called before using any other tools. The VM service URI is typically in the format ws://127.0.0.1:PORT/ws and can be found in the Flutter app output when running in debug mode.',
        annotations: const ToolAnnotations(title: 'Connect to App'),
        inputSchema: ToolInputSchema(
          properties: {
            'uri': JsonSchema.string(
              description:
                  'VM service URI (e.g., ws://127.0.0.1:8181/ws). This is printed in the Flutter app console when running in debug mode.',
            ),
          },
          required: ['uri'],
        ),
        callback: (args, extra) => connectApp(args['uri'] as String),
      )
      ..registerTool(
        'disconnect',
        description:
            'Disconnects from the currently connected Flutter app. After disconnecting, you must call connect again to use any other tools.',
        annotations: const ToolAnnotations(title: 'Disconnect from App'),
        inputSchema: const ToolInputSchema(properties: {}),
        callback: (args, extra) => disconnectAll(),
      );
  }

  /// Body of the `connect` tool. Replaces any connected app.
  Future<CallToolResult> connectApp(String uri) async {
    _logger.info('Connecting to app at $uri');

    try {
      await connections.closeAll();

      final name = connections.defaultName();
      final logger = logging.Logger(AppConnection.loggerName(name));
      final connector = await _connectorFactory(uri, logger);

      // Version compatibility check — unwind the connection on mismatch
      // so the next call to connect can start fresh.
      try {
        final bindingVersion =
            (await connector.call(PinocchioExtensions.getVersion))['version']
                as String;
        if (bindingVersion != v.version) {
          await connector.disconnect();
          return errorResult(
            'Version mismatch: pinocchio_mcp is ${v.version}, '
            'but pinocchio_flutter binding is $bindingVersion. '
            'Please ensure both packages are the same version.',
          );
        }
      } catch (err) {
        _logger.warning('Failed to check binding version', err);
        await connector.disconnect();
        return errorResult(
          'Failed to verify pinocchio_flutter binding version. '
          'Please ensure pinocchio_flutter is up to date. '
          'Error: $err',
        );
      }

      final screenshotDir = _screenshotDir;
      final connection = AppConnection(
        name: name,
        connector: connector,
        logger: logger,
        jsonMode: _jsonMode,
        archive: screenshotDir == null
            ? null
            : ScreenshotArchive.rootedAt(screenshotDir, logger),
      );
      connections.add(connection);

      // Return the initial screen so the agent starts with a snapshot. That
      // first result also baselines the log cursor, so pre-existing logs are
      // not flagged as new.
      connection.archive?.startSession(uri);
      return connection.session.buildResult(
        'Connected to app at $uri.',
        expectChange: false,
      );
    } catch (err) {
      _logger.severe('Failed to connect to app', err);
      return errorResult('Failed to connect to app: $err');
    }
  }

  /// Body of the `disconnect` tool.
  Future<CallToolResult> disconnectAll() async {
    _logger.info('Disconnecting from app');

    try {
      await connections.closeAll();
      return textResult('Successfully disconnected from app');
    } catch (err) {
      _logger.severe('Error during disconnect', err);
      return errorResult('Error during disconnect: $err');
    }
  }
}
