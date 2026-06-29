import 'dart:convert';

import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/vm_service/tools/tool_runner.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// Registers the advanced escape hatch `extension`, for invoking app-specific
/// VM service extensions that are not part of pinocchio's built-in surface.
void registerExtensionTools(
  McpServer server,
  VmServiceConnector connector,
  logging.Logger logger,
) {
  // Intentionally no readOnlyHint/idempotentHint — behavior depends entirely
  // on the target extension.
  server.registerTool(
    'extension',
    description:
        'Call an app-specific VM service extension (name WITHOUT the '
        '"ext.flutter." prefix), e.g. "deckNavigation.goToSlide". Advanced '
        'escape hatch for app extensions outside pinocchio\'s built-in tools. '
        'Arguments are passed as-is to the extension.',
    annotations: const ToolAnnotations(title: 'Extension'),
    inputSchema: ToolInputSchema(
      properties: {
        'name': JsonSchema.string(
          description: 'Extension name without the "ext.flutter." prefix.',
        ),
        'args': JsonSchema.object(
          description: 'Optional key-value arguments passed as-is.',
          properties: {},
        ),
      },
      required: ['name'],
    ),
    callback: (args, extra) async {
      final name = args['name'] as String;
      final extArgs =
          (args['args'] as Map?)?.cast<String, dynamic>() ?? const {};
      logger.info('Calling extension: $name with args: $extArgs');
      return runTool(logger, 'extension', () async {
        final response = await connector.callCustomExtension(name, extArgs);
        return textResult(jsonEncode(response));
      });
    },
  );
}
