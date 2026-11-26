import 'package:mcp_dart/mcp_dart.dart';

/// Records what `VmServiceContext.registerTools` registers, so a test can read
/// the schemas and call the tools the way an MCP client would.
class RecordingServer extends McpServer {
  RecordingServer() : super(const Implementation(name: 'test', version: '0'));

  final schemas = <String, ToolInputSchema?>{};
  final callbacks = <String, ToolFunction>{};

  @override
  RegisteredTool registerTool(
    String name, {
    String? title,
    String? description,
    ToolInputSchema? inputSchema,
    ToolOutputSchema? outputSchema,
    ToolAnnotations? annotations,
    Map<String, dynamic>? meta,
    required ToolFunction callback,
  }) {
    schemas[name] = inputSchema;
    callbacks[name] = callback;
    return super.registerTool(
      name,
      title: title,
      description: description,
      inputSchema: inputSchema,
      outputSchema: outputSchema,
      annotations: annotations,
      meta: meta,
      callback: callback,
    );
  }
}

/// The tools never read the request context, so an inert one will do.
final toolExtra = RequestHandlerExtra(
  signal: BasicAbortController().signal,
  requestId: 1,
  sendNotification: (notification, {relatedTask}) async {},
  sendRequest: <T extends BaseResultData>(request, resultFactory, options) =>
      throw UnimplementedError(),
);

List<String> textsOf(CallToolResult r) => [
  for (final c in r.content)
    if (c is TextContent) c.text,
];
