import 'dart:io';

import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/screenshot_archive.dart';
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/version.g.dart' as v;
import 'package:pinocchio_mcp/src/vm_service/tools/core_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/extension_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/gesture_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/inspection_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/layout_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/system_tools.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/tool_runner.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// Whether opt-in JSON output mode is enabled via the `PINOCCHIO_JSON` env
/// flag (truthy: `1` or `true`). Text is the default.
bool jsonModeFromEnv() {
  final value = Platform.environment['PINOCCHIO_JSON'];
  return value == '1' || value == 'true';
}

/// Context for managing VM service connection and registering MCP tools.
final class VmServiceContext {
  VmServiceContext()
    : connector = VmServiceConnector(),
      _logger = logging.Logger('VmServiceContext') {
    _session = FastSession(
      connector,
      _logger,
      jsonMode: jsonModeFromEnv(),
      archive: ScreenshotArchive.fromEnv(_logger),
    );
    _runner = ToolRunner(_logger, _session);
  }

  final VmServiceConnector connector;
  final logging.Logger _logger;

  /// Per-connection snapshot/error state shared by the action-returning tools.
  late final FastSession _session;

  /// The shared error-handling wrapper every non-lifecycle tool goes through.
  late final ToolRunner _runner;

  /// Registers all VM service related tools with the MCP server.
  ///
  /// Connection lifecycle tools (`connect`, `disconnect`) are registered here
  /// because they own the version-compatibility handshake with the binding
  /// and don't fit the standard tool error-handling shape. Everything else
  /// is delegated to themed registration functions, all wrapped by [_runner].
  void registerTools(McpServer server) {
    _registerConnectionTools(server);
    registerCoreTools(server, _runner);
    registerGestureTools(server, _runner);
    registerInspectionTools(server, _runner);
    registerLayoutTools(server, _runner);
    registerExtensionTools(server, _runner);
    registerSystemTools(server, _runner);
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
        callback: (args, extra) async {
          final uri = args['uri'] as String;
          _logger.info('Connecting to app at $uri');

          try {
            await connector.connect(uri);

            // Version compatibility check — unwind the connection on mismatch
            // so the next call to connect can start fresh.
            try {
              final bindingVersion =
                  (await connector.call(
                        PinocchioExtensions.getVersion,
                      ))['version']
                      as String;
              if (bindingVersion != v.version) {
                await connector.disconnect();
                return CallToolResult(
                  isError: true,
                  content: [
                    TextContent(
                      text:
                          'Version mismatch: pinocchio_mcp is ${v.version}, '
                          'but pinocchio_flutter binding is $bindingVersion. '
                          'Please ensure both packages are the same version.',
                    ),
                  ],
                );
              }
            } catch (err) {
              _logger.warning('Failed to check binding version', err);
              await connector.disconnect();
              return CallToolResult(
                isError: true,
                content: [
                  TextContent(
                    text:
                        'Failed to verify pinocchio_flutter binding version. '
                        'Please ensure pinocchio_flutter is up to date. '
                        'Error: $err',
                  ),
                ],
              );
            }

            // Fresh connection: clear any prior snapshot and baseline the
            // error counter so pre-existing logs are not flagged as new, then
            // return the initial screen so the agent starts with a snapshot.
            _session.reset();
            await _session.baselineErrors();
            _session.archive?.startSession(uri);
            return _session.buildResult(
              'Connected to app at $uri.',
              expectChange: false,
            );
          } catch (err) {
            _logger.severe('Failed to connect to app', err);
            return CallToolResult(
              isError: true,
              content: [TextContent(text: 'Failed to connect to app: $err')],
            );
          }
        },
      )
      ..registerTool(
        'disconnect',
        description:
            'Disconnects from the currently connected Flutter app. After disconnecting, you must call connect again to use any other tools.',
        annotations: const ToolAnnotations(title: 'Disconnect from App'),
        inputSchema: const ToolInputSchema(properties: {}),
        callback: (args, extra) async {
          _logger.info('Disconnecting from app');

          try {
            await connector.disconnect();
            _session.reset();
            return CallToolResult(
              content: [
                const TextContent(text: 'Successfully disconnected from app'),
              ],
            );
          } catch (err) {
            _logger.severe('Error during disconnect', err);
            return CallToolResult(
              isError: true,
              content: [TextContent(text: 'Error during disconnect: $err')],
            );
          }
        },
      );
  }
}
