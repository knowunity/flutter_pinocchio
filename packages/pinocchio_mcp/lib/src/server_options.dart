import 'dart:io';

import 'package:args/args.dart';

/// Env var fallback for `--json`; `1` or `true` turns JSON output on.
const jsonEnvVar = 'PINOCCHIO_JSON';

/// Env var fallback for `--screenshot-dir`.
const screenshotDirEnvVar = 'PINOCCHIO_SCREENSHOT_DIR';

/// Adds the MCP server options to [parser].
void addServerOptions(ArgParser parser) {
  parser
    ..addOption(
      'log-level',
      abbr: 'l',
      defaultsTo: 'INFO',
      help: 'Log level (FINEST, FINER, FINE, CONFIG, INFO, WARNING, SEVERE).',
    )
    ..addOption(
      'log-file',
      help: 'Path to log file. If not set, logs to stderr.',
    )
    ..addFlag(
      'json',
      help:
          'Return action results as JSON instead of text. '
          'Falls back to $jsonEnvVar (1 or true).',
    )
    ..addOption(
      'screenshot-dir',
      valueHelp: 'path',
      help:
          'Save a PNG of every settled screen under this directory, for later '
          'review. Falls back to $screenshotDirEnvVar. Off when unset or empty.',
    );
}

/// MCP server settings. A command-line flag wins over its env var; the env var
/// is only read when the flag was not passed.
final class ServerConfig {
  const ServerConfig({
    this.logLevel = 'INFO',
    this.logFile,
    this.jsonMode = false,
    this.screenshotDir,
  });

  /// Resolves the settings from [results] (parsed with [addServerOptions]),
  /// falling back to [environment] (defaults to [Platform.environment]).
  factory ServerConfig.fromArgs(
    ArgResults results, {
    Map<String, String>? environment,
  }) {
    final env = environment ?? Platform.environment;

    final jsonMode = results.wasParsed('json')
        ? results.flag('json')
        : const {'1', 'true'}.contains(env[jsonEnvVar]?.trim());

    // An explicit empty `--screenshot-dir=` turns the archive off even when
    // the env var is set.
    final rawDir = results.wasParsed('screenshot-dir')
        ? results.option('screenshot-dir')
        : env[screenshotDirEnvVar];
    final screenshotDir = rawDir?.trim();

    return ServerConfig(
      logLevel: (results.option('log-level') ?? 'INFO').toUpperCase(),
      logFile: results.option('log-file'),
      jsonMode: jsonMode,
      screenshotDir: screenshotDir == null || screenshotDir.isEmpty
          ? null
          : screenshotDir,
    );
  }

  final String logLevel;
  final String? logFile;

  /// Whether action results are JSON instead of the default text grammar.
  final bool jsonMode;

  /// Root of the screenshot archive, or null when the archive is off.
  final String? screenshotDir;
}
