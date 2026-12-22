import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/server_options.dart';
import 'package:pinocchio_mcp/src/version.g.dart';
import 'package:pinocchio_mcp/src/vm_service/connection_registry.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_context.dart';
import 'package:mcp_dart/mcp_dart.dart';

const _instructions = '''
Pinocchio drives a Flutter app running in debug mode. Every action waits for
the UI to settle, then returns the new screen as a compact element list:

  [*] e<uid> role "name" #key [states] =value @x,y

ADDRESS elements in this order:
  1. uid  ("e14") — handle from the snapshot you just received. Most reliable.
  2. key  — ValueKey; locale-stable, best for repeatable scripts.
  3. label — the accessibility "name" shown in the list.
  4. text — visible text (exact).
  5. x,y coordinates — LAST RESORT for elements showing none of the above
     (3rd-party/canvas widgets). A missed coordinate tap fails silently.

Usage:
1. Start the Flutter app in debug mode and note the VM service URI (e.g.,
   http://127.0.0.1:8181/AbC=/).
2. Use "connect" with that URI — it returns the initial screen snapshot.
3. Drive the app with "tap", "type" (fill a field, optionally submit in the
   same call), "scroll_to", "swipe", "back", "navigate" (open a route directly).
4. Use "wait_for" / "wait_for_not" for slow/streaming content instead of
   polling or sleeping.

Several apps: "connect" each VM service URI; existing connections stay. Each
app is named after its platform ("ios", "android", …) unless you pass "name";
"apps" lists them. While more than one app is connected, pass "app" to every
tool (a call without it fails and names the apps), and each result starts
with an `app: <name>` line.

Every action result includes the current `route:`, a `Δ:` line (what changed;
`Δ: unchanged` means the action had no visible effect — wrong target, disabled
control, or a native dialog covering the app), a `⚠` flag when new app errors
appeared (pull details with "logs"), and the settled screen. A leading `*`
marks an element new since the last action — so you normally do NOT call
"screen" or "screenshot" just to see what happened. Use "screenshot" only for
visual/pixel questions the element list cannot answer.
''';

/// Runs the Pinocchio MCP server with the given [config].
///
/// Sets up logging, creates the MCP server with tools, and runs it over stdio
/// until stdin closes or a SIGINT or SIGTERM arrives. Returns the exit code.
///
/// A `connect` call still in flight can keep the process alive after this
/// returns, so pass the result to [exit] when nothing else needs to run.
Future<int> runMcpServer(ServerConfig config) async {
  setupLogging(config.logLevel, config.logFile);

  final vmService = VmServiceContext(
    jsonMode: config.jsonMode,
    screenshotDir: config.screenshotDir,
  );

  final server = McpServer(
    const Implementation(name: 'pinocchio-mcp', version: version),
    options: const McpServerOptions(
      capabilities: ServerCapabilities(tools: ServerCapabilitiesTools()),
      instructions: _instructions,
    ),
  );

  vmService.registerTools(server);

  return _runStdioServer(server, vmService.connections);
}

void setupLogging(String logLevelName, String? logFile) {
  final logLevel = logging.Level.LEVELS.firstWhere(
    (e) => e.name == logLevelName,
    orElse: () => logging.Level.INFO,
  );

  logging.Logger.root.level = logLevel;

  if (logFile != null) {
    final file = File(logFile)..createSync(recursive: true);
    logging.Logger.root.onRecord.listen((record) {
      file.writeAsStringSync(
        '[${record.level.name}][${record.loggerName}][${_formatTime(record.time)}] ${record.message}\n',
        mode: FileMode.append,
      );
    });
  } else {
    logging.Logger.root.onRecord.listen((record) {
      stderr.writeln(
        '[${record.level.name}][${record.loggerName}][${_formatTime(record.time)}] ${record.message}',
      );
    });
  }
}

String _formatTime(DateTime time) {
  return '${time.hour.toString().padLeft(2, '0')}:'
      '${time.minute.toString().padLeft(2, '0')}:'
      '${time.second.toString().padLeft(2, '0')}';
}

Future<int> _runStdioServer(
  McpServer server,
  ConnectionRegistry connections,
) async {
  final logger = logging.Logger('main');

  final transport = StdioServerTransport();
  final exitSignal = ExitSignal();
  final closed = Completer<void>();

  // Set before connecting: stdin may already be closed.
  server.server.onclose = () {
    if (!closed.isCompleted) closed.complete();
  };

  try {
    logger.fine('Running MCP server on stdio');
    await server.connect(transport);
    logger.info('Server started');
  } catch (e, st) {
    logger.severe('Error when starting the Stdio transport', e, st);
    exitSignal.dispose();
    return 1;
  }

  final reason = await Future.any([
    exitSignal.wait.then((signal) => 'Received ${signal.name}'),
    closed.future.then((_) => 'Stdin closed'),
  ]);
  logger.info('$reason, stopping');
  exitSignal.dispose();

  await server.close();
  await transport.close();
  try {
    await connections.closeAll().timeout(const Duration(seconds: 5));
  } catch (e, st) {
    logger.warning('Failed to disconnect all apps: $e', e, st);
  }
  logger.info('Stopped');
  return 0;
}

/// Waits for SIGINT or SIGTERM to signal graceful shutdown.
class ExitSignal {
  ExitSignal() {
    if (!Platform.isWindows) {
      _sigtermSubscription = ProcessSignal.sigterm.watch().listen(
        _handleSignal,
      );
    }
    _sigintSubscription = ProcessSignal.sigint.watch().listen(_handleSignal);
  }

  final _completer = Completer<ProcessSignal>();
  StreamSubscription<ProcessSignal>? _sigtermSubscription;
  late final StreamSubscription<ProcessSignal> _sigintSubscription;

  Future<ProcessSignal> get wait => _completer.future;

  void _handleSignal(ProcessSignal signal) {
    if (!_completer.isCompleted) {
      _completer.complete(signal);
      dispose();
    }
  }

  /// Stops listening for signals.
  void dispose() {
    _sigtermSubscription?.cancel();
    _sigintSubscription.cancel();
  }
}
