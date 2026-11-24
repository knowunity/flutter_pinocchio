import 'package:args/command_runner.dart';
import 'package:pinocchio_mcp/src/mcp_server_runner.dart';

class McpCommand extends Command<int> {
  McpCommand() {
    argParser
      ..addOption(
        'log-level',
        abbr: 'l',
        defaultsTo: 'INFO',
        help: 'Log level (FINEST, FINER, FINE, CONFIG, INFO, WARNING, SEVERE).',
      )
      ..addOption(
        'log-file',
        help: 'Path to log file. If not set, logs to stderr.',
      );
  }

  @override
  String get name => 'mcp';

  @override
  String get description => 'Run the Pinocchio MCP server (stdio transport).';

  @override
  Future<int> run() async {
    final logLevel = (argResults!.option('log-level') ?? 'INFO').toUpperCase();
    final logFile = argResults!.option('log-file');

    return runMcpServer(logLevel: logLevel, logFile: logFile);
  }
}
