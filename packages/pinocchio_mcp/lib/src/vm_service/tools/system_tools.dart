import 'package:pinocchio_mcp/src/vm_service/tools/tool_runner.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// Registers MCP tools that control the Flutter app's dev workflow rather
/// than its UI: `hot_reload`.
void registerSystemTools(AppToolServer server, ToolRunner runner) {
  server.registerTool(
    'hot_reload',
    description:
        'Performs a hot reload of the Flutter app. This reloads the Dart code without restarting the app, preserving the current state. Useful after making code changes to see them reflected in the running app. Requires an active connection established via connect.',
    annotations: const ToolAnnotations(title: 'Hot Reload'),
    inputSchema: const ToolInputSchema(properties: {}),
    callback: runner.wrap('hot_reload', (args, conn) async {
      final reloaded = await conn.connector.hotReload();
      if (reloaded) return textResult('Hot reload completed successfully');
      return errorResult('Hot reload failed. The app may need a full restart.');
    }),
  );
}
