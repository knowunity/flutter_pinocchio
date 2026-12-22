import 'package:pinocchio_mcp/src/vm_service/tools/tool_runner.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// Registers MCP tools that control the Flutter app's dev workflow rather
/// than its UI: `hot_reload`, `hot_restart`.
void registerSystemTools(AppToolServer server, ToolRunner runner) {
  server
    ..registerTool(
      'hot_reload',
      description:
          'Performs a hot reload of the Flutter app. This reloads the Dart code without restarting the app, preserving the current state. Useful after making code changes to see them reflected in the running app. Requires an active connection established via connect.',
      annotations: const ToolAnnotations(title: 'Hot Reload'),
      inputSchema: const ToolInputSchema(properties: {}),
      callback: runner.wrap('hot_reload', (args, conn) async {
        final reloaded = await conn.connector.hotReload();
        if (reloaded) return textResult('Hot reload completed successfully');
        return errorResult('Hot reload failed. Try hot_restart.');
      }),
    )
    ..registerTool(
      'hot_restart',
      description:
          'Restarts the Flutter app from main() with the current code and '
          'returns the settled first screen. The in-memory app state is lost; '
          'data saved on the device stays. Use it to start a flow from the '
          'beginning, or after a change hot_reload does not pick up, e.g. in '
          'main(). Needs an app started with `flutter run`; does not work on '
          'web.',
      annotations: const ToolAnnotations(title: 'Hot Restart'),
      inputSchema: const ToolInputSchema(properties: {}),
      callback: runner.wrap('hot_restart', (args, conn) async {
        try {
          await conn.connector.hotRestart();
        } finally {
          // Both belong to the old isolate, which is also gone when the
          // restart fails halfway, e.g. at a breakpoint in main().
          conn
            ..lastSnapshot = null
            ..lastLogCursor = null;
        }
        return conn.buildResult('Hot restart completed.', expectChange: false);
      }),
    );
}
