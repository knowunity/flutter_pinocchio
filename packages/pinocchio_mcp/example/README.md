# Example

Install the server:

```bash
dart pub global activate --source git https://github.com/knowunity/flutter_pinocchio.git \
  --git-path packages/pinocchio_mcp --git-ref 0.6.0
```

Register it with your MCP client. For Claude Code:

```bash
claude mcp add --scope user --transport stdio pinocchio -- "$HOME/.pub-cache/bin/pinocchio_mcp"
```

Other clients take a JSON config. Use the absolute path:

```json
{
  "mcpServers": {
    "pinocchio": { "command": "/Users/<you>/.pub-cache/bin/pinocchio_mcp", "args": [] }
  }
}
```

Then add [`pinocchio_flutter`](https://github.com/knowunity/flutter_pinocchio/tree/main/packages/pinocchio_flutter)
to your app, run it in debug mode, and ask your agent to connect to the VM service URI that
`flutter run` prints.

A full multi-page app to try it on lives in the repository's
[`example/`](https://github.com/knowunity/flutter_pinocchio/tree/main/example) folder.
