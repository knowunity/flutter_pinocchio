// Imports only the public library, so dropping an export breaks this file.
import 'package:args/args.dart';
import 'package:pinocchio_mcp/pinocchio_mcp.dart';
import 'package:test/test.dart';

void main() {
  test('exposes the server runner and its options', () {
    final Future<int> Function(ServerConfig) run = runMcpServer;
    expect(run, isNotNull);

    final parser = ArgParser();
    addServerOptions(parser);
    final config = ServerConfig.fromArgs(
      parser.parse(['--json', '--screenshot-dir', 'shots']),
      environment: const {},
    );
    expect(config.jsonMode, isTrue);
    expect(config.screenshotDir, 'shots');
  });

  test('exposes the package version', () {
    expect(version, matches(RegExp(r'^\d+\.\d+\.\d+')));
  });
}
