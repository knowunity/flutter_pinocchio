/// Pinocchio MCP server: run it in-process or reuse its command-line options.
library;

export 'src/mcp_server_runner.dart' show runMcpServer;
export 'src/server_options.dart'
    show ServerConfig, addServerOptions, jsonEnvVar, screenshotDirEnvVar;
export 'src/version.g.dart' show version;
