import 'dart:io';

import 'package:args/args.dart';
import 'package:pinocchio_mcp/src/mcp_server_runner.dart';
import 'package:pinocchio_mcp/src/server_options.dart';
import 'package:pinocchio_mcp/src/version.g.dart';

ArgParser buildParser() {
  final parser = ArgParser()
    ..addFlag(
      'help',
      abbr: 'h',
      negatable: false,
      help: 'Print this usage information.',
    )
    ..addFlag('version', negatable: false, help: 'Print the tool version.');
  addServerOptions(parser);
  return parser;
}

void printUsage(ArgParser argParser) {
  stderr
    ..writeln('Pinocchio MCP Server - Flutter app interaction for AI agents')
    ..writeln()
    ..writeln('Usage: pinocchio_mcp [options]')
    ..writeln()
    ..writeln('Options:')
    ..writeln(argParser.usage);
}

Future<int> main(List<String> arguments) async {
  final argParser = buildParser();
  try {
    final results = argParser.parse(arguments);

    if (results.flag('help')) {
      printUsage(argParser);
      return 0;
    }
    if (results.flag('version')) {
      stderr.writeln('pinocchio_mcp version: $version');
      return 0;
    }

    return await runMcpServer(ServerConfig.fromArgs(results));
  } on FormatException catch (e) {
    stderr
      ..writeln(e.message)
      ..writeln();
    printUsage(argParser);
    return 1;
  } on Exception catch (e) {
    stderr.writeln(e.toString());
    return 1;
  }
}
