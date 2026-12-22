<!-- Published pub.dev READMEs load images from main: never rename or delete files under docs/ that they link to. -->
<p align="center">
  <img alt="Pinocchio: let your agent pull the strings of a running Flutter app, for a fraction of the tokens. Maintained by Knowunity." src="https://raw.githubusercontent.com/knowunity/flutter_pinocchio/main/docs/pinocchio.jpg" />
</p>

# Pinocchio

**Let an LLM agent drive a running Flutter app, for a fraction of the tokens.**

Pinocchio connects an AI agent (Claude Code, Cursor, Copilot, Gemini CLI, …) to a Flutter app running
in debug mode, over the Model Context Protocol (MCP). The agent can read the screen, tap, type,
scroll, wait for loads, and check the layout for defects. It has two parts: an **MCP server**
(`pinocchio_mcp`) that the agent talks to, and a **binding** (`pinocchio_flutter`) that you add to
your app.

## How it differs from `marionette_mcp`

Pinocchio is a fork of LeanCode's [`marionette_mcp`](https://github.com/leancodepl/marionette_mcp),
rebuilt around one goal: making agent-driven navigation cheap and reliable. In A/B runs on a
production app it was **63–73 % cheaper per run with ~43 % fewer turns**
([method and numbers](./docs/PERFORMANCE.md)). An agent run costs about *turns × payload per turn*,
and each difference attacks one of the two:

- **One settled result per action.** Every gesture waits for the UI to stop changing and returns the
  new screen. One turn per action instead of *tap → screenshot → re-query*.
- **A dense snapshot.** `screen` returns one line per element (`e14 button "Continue" #key
  [disabled] @x,y`), ~3× denser than JSON. The agent copies a `uid` into its next call.
- **Targeting through semantics.** uids come free from the semantics tree, with no per-widget setup.
- **Results that correct the agent.** A `route:` line, a `Δ` change line, a `⚠` exception flag, and
  errors that say what to do next. Nudges in the result teach where upfront instructions don't.
- **Real waits.** `wait_for_not` blocks on a loading marker instead of the agent running `sleep`.
- **Layout health.** `check_layout` reads overflow, off-screen, clipped, truncated and crashed
  widgets from the render tree instead of eyeballing a screenshot.
- **Several apps at once**, e.g. two simulators, or iOS and Android side by side.

It is **not a drop-in replacement**: the packages and binding are renamed `pinocchio_*`, the server
registers as `pinocchio`, and the tool set is different.

## Install

### 1. Install the MCP server

```bash
dart pub global activate pinocchio_mcp
```

This installs the `pinocchio_mcp` executable into `~/.pub-cache/bin`. Make sure that's on your `PATH`:

```bash
export PATH="$PATH:$HOME/.pub-cache/bin"
```

To update, run the same command again.

### 2. Register the server with your agent

**Claude Code** (user scope, so it's available in every project):

```bash
claude mcp add --scope user --transport stdio pinocchio -- "$HOME/.pub-cache/bin/pinocchio_mcp"
```

**Cursor, Copilot and other MCP clients** — add the server to the client's MCP config (for Cursor,
`~/.cursor/mcp.json` or `<repo>/.cursor/mcp.json`). Use the **absolute** path; most clients don't
expand `~` or `$HOME`:

```jsonc
{
  "mcpServers": {
    "pinocchio": { "command": "/Users/<you>/.pub-cache/bin/pinocchio_mcp", "args": [] }
  }
}
```

#### Server options

Pass options after the executable (in JSON configs, in `"args"`). Each falls back to an environment
variable; the flag wins when both are set.

| Flag | Env fallback | Default | Effect |
|---|---|---|---|
| `--json` / `--no-json` | `PINOCCHIO_JSON=1` (or `true`) | off | Return action results as JSON instead of the text grammar. |
| `--screenshot-dir <path>` | `PINOCCHIO_SCREENSHOT_DIR` | off | Save a PNG of every settled screen under `<path>` for later review ([details](./docs/TOOL_SURFACE.md#screenshot-archive-opt-in)). |
| `-l`, `--log-level <level>` | — | `INFO` | `FINEST` … `SEVERE`. |
| `--log-file <path>` | — | stderr | Write logs to a file. |

Run `pinocchio_mcp --help` for the full list.

### 3. Add the binding to your app

```bash
flutter pub add pinocchio_flutter
```

Requires Flutter 3.41.9 or later. Initialize `PinocchioBinding` **before** `runApp`, in debug builds
only:

```dart
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:pinocchio_flutter/pinocchio_flutter.dart';

void main() {
  if (kDebugMode) {
    PinocchioBinding.ensureInitialized(
      PinocchioConfiguration(
        // logCollector / currentRoute / openDeepLink — all optional
      ),
    );
  } else {
    WidgetsFlutterBinding.ensureInitialized();
  }
  runApp(const MyApp());
}
```

The defaults work for standard Material and Cupertino widgets. [`docs/APP_SETUP.md`](./docs/APP_SETUP.md)
covers the optional hooks (current route, deep links, logs, app-specific extensions), custom
widgets, loading markers, and using it alongside `flutter test`.

### 4. Connect and drive

Run your app in debug mode (`flutter run`) and copy the VM service URI from the output. Then tell
your agent to connect and what to do, for example: *"Connect to http://127.0.0.1:52341/abc=/, open
Settings and turn on dark mode."* `connect` must come before any other tool. After that, every
action returns the updated screen.

## Tools

The core loop is `screen` / `tap` / `type` / `wait_for` / `wait_for_not`; the rest are escape hatches.

| Group | Tools |
|---|---|
| Perception | `screen` |
| Interaction | `tap`, `type`, `scroll_to`, `swipe`, `long_press`, `double_tap`, `pinch_zoom`, `back` |
| Waiting | `wait_for`, `wait_for_not` |
| Navigation | `navigate` |
| Diagnostics | `check_layout`, `screenshot`, `logs`, `extension` |
| Session | `connect`, `disconnect`, `apps`, `hot_reload`, `hot_restart` |

Targets resolve in the order `uid` ≫ `key` > `label` ≫ `x,y`. Every action returns the settled
screen with a `route:` line and a `Δ` change line. The full reference and result format are in
[`docs/TOOL_SURFACE.md`](./docs/TOOL_SURFACE.md).

## Several apps

One server can drive several apps at once: two simulators signed in as two accounts that talk to
each other, or the same flow on iOS and Android.

- `connect` to each VM service URI. Each app gets a name: its platform (`ios`, `android`, …; `ios2`
  when `ios` is taken), or one you pass as `name`.
- Every tool takes an optional `app` parameter. With one app connected, leave it out. With several,
  a call without `app` fails and lists the connected apps, so a call never lands on the wrong device.
- `apps` lists the connected apps. While several are connected, every result starts with an
  `app: <name>` line.

Details: [Several apps](./docs/TOOL_SURFACE.md#several-apps).

## Documentation

| Doc | What it covers |
|---|---|
| [`docs/APP_SETUP.md`](./docs/APP_SETUP.md) | Adding Pinocchio to an app: binding, hooks, logs, custom widgets, loading markers. |
| [`docs/TOOL_SURFACE.md`](./docs/TOOL_SURFACE.md) | Every tool, the result format, layout health, several apps, and the design rules. |
| [`docs/PERFORMANCE.md`](./docs/PERFORMANCE.md) | The measured savings, how they were measured, and the lessons behind them. |
| [`docs/ARCHITECTURE.md`](./docs/ARCHITECTURE.md) | The packages, the data flow, why it's a fork, and how upstream fixes come in. |

## Limitations

- **Debug builds only.** Pinocchio relies on the VM service, which release builds don't have, and
  the setup above initializes the binding only under `kDebugMode`.
- **You paste the VM service URI.** Copy the `http://127.0.0.1:…/…=/` link from the `flutter run`
  output.
- **The agent doesn't know your product.** It can see and drive the UI, but tell it the target
  screen, the expected labels or keys, and any preconditions for reliable flows.
- **Simulated input is best effort.** Gestures, focus and text entry can behave differently with
  some platforms, overlays or custom gesture handling. If a flow is flaky, add semantics labels or
  keys to the widgets involved.

## Contributing

Clone the repo and build the server from source:

```bash
git clone https://github.com/knowunity/flutter_pinocchio.git
cd flutter_pinocchio
dart pub get
dart tool/generate_version.dart                 # regenerate version.g.dart after a version bump
dart compile exe packages/pinocchio_mcp/bin/pinocchio_mcp.dart -o build/pinocchio_mcp
```

Point your agent at the absolute path of `build/pinocchio_mcp` instead of the `~/.pub-cache/bin`
install, and use a `path:` dependency on `packages/pinocchio_flutter` in your app. The toolchain is
pinned with [FVM](https://fvm.app) in `.fvmrc` (Flutter 3.41.9); prefix commands with `fvm` if your
global Flutter differs.

---

Built on LeanCode's [`marionette_mcp`](https://github.com/leancodepl/marionette_mcp). Licensed under
Apache-2.0: see [`LICENSE`](./LICENSE) and [`NOTICE`](./NOTICE). How upstream fixes are ported:
[`docs/ARCHITECTURE.md`](./docs/ARCHITECTURE.md#upstream-fixes).

<p align="center">
  <a href="https://knowunity.com">
    <img alt="Built and maintained by Knowunity" src="https://raw.githubusercontent.com/knowunity/flutter_pinocchio/main/docs/knowunity.png" />
  </a>
</p>
