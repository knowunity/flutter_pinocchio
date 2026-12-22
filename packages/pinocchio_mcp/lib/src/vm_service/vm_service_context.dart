import 'dart:async';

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
import 'package:vm_service/utils.dart';

typedef ConnectorFactory =
    Future<AppConnector> Function(String uri, logging.Logger logger);

/// Turns [input] into the WebSocket URI of a VM service. Takes the URI as
/// `flutter run` prints it, its WebSocket form, or a DevTools link that carries
/// one in `uri=`. Returns null when it is none of these.
String? _webSocketUri(String input) {
  try {
    var uri = Uri.parse(input.trim());
    final devToolsTarget = uri.queryParameters['uri'];
    if (devToolsTarget != null) uri = Uri.parse(devToolsTarget);
    if (!const {'http', 'https', 'ws', 'wss'}.contains(uri.scheme) ||
        uri.host.isEmpty) {
      return null;
    }
    return convertToWebSocketUrl(serviceProtocolUrl: uri).toString();
  } on FormatException {
    return null;
  } on ArgumentError {
    return null; // Broken percent-encoding in the query.
  }
}

/// Holds the connected apps and registers the MCP tools that act on them.
final class VmServiceContext {
  VmServiceContext({
    bool jsonMode = false,
    String? screenshotDir,
    ConnectorFactory? connectorFactory,
    Duration handshakeTimeout = VmServiceConnector.connectTimeout,
  }) : _jsonMode = jsonMode,
       _handshakeTimeout = handshakeTimeout,
       _screenshotDir = screenshotDir,
       _connectorFactory = connectorFactory ?? _connectVmService,
       _logger = logging.Logger('VmServiceContext');

  final bool _jsonMode;
  final String? _screenshotDir;
  final ConnectorFactory _connectorFactory;

  /// How long `connect` waits for the binding's version answer.
  final Duration _handshakeTimeout;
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
  /// Connection tools (`connect`, `disconnect`, `apps`) are registered here
  /// because they manage the registry and own the version-compatibility
  /// handshake with the binding. Everything else is delegated to themed
  /// registration functions, all wrapped by [runner] and given the optional
  /// `app` parameter by [AppToolServer].
  void registerTools(McpServer server) {
    _registerConnectionTools(server);
    final appTools = AppToolServer(server);
    registerCoreTools(appTools, runner);
    registerGestureTools(appTools, runner);
    registerInspectionTools(appTools, runner);
    registerLayoutTools(appTools, runner);
    registerExtensionTools(appTools, runner);
    registerSystemTools(appTools, runner);
  }

  void _registerConnectionTools(McpServer server) {
    server
      ..registerTool(
        'connect',
        description:
            'Connects to a Flutter app via its VM service URI and returns its '
            'first screen. Must be called before any other tool. Pass the URI '
            'as `flutter run` prints it (http://127.0.0.1:PORT/TOKEN=/); its '
            'ws://…/ws form and a DevTools link work too. Already connected '
            'apps stay connected: connect several apps (e.g. two simulators) '
            'and pick one per call with the "app" parameter.',
        annotations: const ToolAnnotations(title: 'Connect to App'),
        inputSchema: ToolInputSchema(
          properties: {
            'uri': JsonSchema.string(
              description:
                  'VM service URI as `flutter run` prints it (e.g., '
                  'http://127.0.0.1:8181/AbC=/), its ws://…/ws form, or a '
                  'DevTools link.',
            ),
            'name': JsonSchema.string(
              description:
                  'Name to address this app by in the "app" parameter of '
                  'other tools. Defaults to the platform ("ios", "android", '
                  '…; "ios2" if taken), or "app1", "app2", … when unknown.',
            ),
          },
          required: ['uri'],
        ),
        callback: (args, extra) =>
            connectApp(args['uri'] as String, name: args['name'] as String?),
      )
      ..registerTool(
        'disconnect',
        description:
            'Disconnects from a connected app. The other connected apps stay '
            'connected.',
        annotations: const ToolAnnotations(title: 'Disconnect from App'),
        inputSchema: ToolInputSchema(properties: {'app': appSchema}),
        callback: (args, extra) => disconnectApp(args['app'] as String?),
      )
      ..registerTool(
        'apps',
        description:
            'Lists the connected apps: the name to pass as "app" and the VM '
            'service URI.',
        annotations: const ToolAnnotations(
          title: 'Connected Apps',
          readOnlyHint: true,
        ),
        inputSchema: const ToolInputSchema(properties: {}),
        callback: (args, extra) async => listApps(),
      );
  }

  /// Body of the `connect` tool. Adds a connection and keeps the existing
  /// ones.
  Future<CallToolResult> connectApp(String input, {String? name}) async {
    final uri = _webSocketUri(input);
    if (uri == null) {
      return errorResult(
        '"$input" is not a VM service URI. Pass it as `flutter run` prints '
        'it, e.g. http://127.0.0.1:8181/AbC=/.',
      );
    }
    _logger.info('Connecting to app at $uri');

    if (name != null) {
      if (name.isEmpty) return errorResult('"name" must not be empty.');
      if (connections[name] != null) return _nameTaken(name);
    }
    for (final c in connections.all) {
      if (c.uri == uri) {
        return errorResult(
          'The app at $uri is already connected as "${c.name}". '
          'Call disconnect with app "${c.name}" first to reconnect.',
        );
      }
    }

    try {
      // The name may come from the platform, known only after the handshake.
      final connector = await _connectorFactory(
        uri,
        logging.Logger(
          name == null ? 'pinocchio.app' : AppConnection.loggerName(name),
        ),
      );

      // Version compatibility check — unwind the connection on mismatch
      // so the next call to connect can start fresh.
      final String? platform;
      try {
        // An app paused in the debugger passes connect but hangs here.
        final info = await connector
            .call(PinocchioExtensions.getVersion)
            .timeout(_handshakeTimeout);
        final bindingVersion = info['version'] as String;
        if (bindingVersion != v.version) {
          await connector.disconnect();
          return errorResult(
            'Version mismatch: pinocchio_mcp is ${v.version}, '
            'but pinocchio_flutter binding is $bindingVersion. '
            'Please ensure both packages are the same version.',
          );
        }
        platform = info['platform'] as String?;
      } on TimeoutException {
        await connector.disconnect();
        return errorResult(appNotAnsweringMessage(uri, _handshakeTimeout));
      } catch (err) {
        _logger.warning('Failed to check binding version', err);
        await connector.disconnect();
        return errorResult(
          'Failed to verify pinocchio_flutter binding version. '
          'Please ensure pinocchio_flutter is up to date. '
          'Error: $err',
        );
      }

      // No await from here until `add`, so a parallel connect cannot take
      // the same name in between.
      if (name != null && connections[name] != null) {
        await connector.disconnect();
        return _nameTaken(name);
      }
      final appName = name ?? connections.freeName(platform);
      final logger = logging.Logger(AppConnection.loggerName(appName));
      final screenshotDir = _screenshotDir;
      final connection = AppConnection(
        name: appName,
        uri: uri,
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
      final others = [
        for (final n in connections.names)
          if (n != appName) '"$n"',
      ];
      final result = await connection.session.buildResult(
        others.isEmpty
            ? 'Connected to app at $uri.'
            : 'Connected to app at $uri. Also connected: ${others.join(', ')}.',
        expectChange: false,
      );
      return tagWithApp(result, appName, connections);
    } on TimeoutException catch (e) {
      _logger.severe('Failed to connect to app', e);
      return errorResult('Failed to connect to app: ${e.message}');
    } catch (err) {
      _logger.severe('Failed to connect to app', err);
      return errorResult('Failed to connect to app: $err');
    }
  }

  CallToolResult _nameTaken(String name) => errorResult(
    'An app named "$name" is already connected. Pick another name, or call '
    'disconnect with app "$name" first.',
  );

  /// Body of the `disconnect` tool: closes the app [app] names, or the only
  /// one when [app] is null.
  Future<CallToolResult> disconnectApp(String? app) async {
    if (connections.isEmpty) {
      return textResult('Successfully disconnected from app');
    }
    try {
      final connection = connections.resolve(app);
      _logger.info('Disconnecting from app ${connection.name}');
      await connections.remove(connection.name);
      if (connections.isEmpty) {
        return textResult('Successfully disconnected from app');
      }
      final remaining = connections.names.map((n) => '"$n"').join(', ');
      return textResult(
        'Successfully disconnected from app "${connection.name}". '
        'Still connected: $remaining.',
      );
    } on AppSelectionException catch (e) {
      return errorResult('disconnect failed: $e');
    } catch (err) {
      _logger.severe('Error during disconnect', err);
      return errorResult('Error during disconnect: $err');
    }
  }

  /// Body of the `apps` tool.
  CallToolResult listApps() {
    if (connections.isEmpty) {
      return textResult('No app is connected. Use connect first.');
    }
    return textResult(
      [for (final c in connections.all) '${c.name}  ${c.uri}'].join('\n'),
    );
  }
}
