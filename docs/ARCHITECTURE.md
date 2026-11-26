# Architecture

Pinocchio is a **fork of [`marionette_mcp`](https://github.com/leancodepl/marionette_mcp)** that
lets an LLM agent drive a Flutter app at a fraction of the cost of plain `marionette_mcp` (see
[`PERFORMANCE.md`](./PERFORMANCE.md)). It is **not a drop-in replacement**: everything is renamed
`pinocchio_*` (packages, binding class, VM service extensions), the MCP server registers as
`pinocchio` (tool paths `mcp__pinocchio__*`), and no `marionette` names remain.

## Why a fork (not a wrapper, not upstream)

Pinocchio began as a wrapper around `marionette_mcp`. Once the measurements showed which surface
worked, there were three ways forward:

| Option | Pro | Con |
|---|---|---|
| Stay a wrapper | no `marionette_mcp` code to maintain | an extra process hop; can't change `marionette_mcp` internals |
| **Fork** ✅ | full control; the opinionated surface becomes the real surface | the fork is ours to maintain, and upstream fixes are ported by hand |
| Upstream | everyone benefits | slow; an opinionated surface like this is unlikely to be accepted |

We forked. The opinionated surface (line-grammar snapshots, in-result nudges, `wait_for_not`, the
tool set in [`TOOL_SURFACE.md`](./TOOL_SURFACE.md)) is the point of the project and is unlikely to
be accepted upstream as a whole. Upstream git history is preserved, and the `upstream` remote points at
`leancodepl/marionette_mcp`. LeanCode's Apache-2.0 [`LICENSE`](../LICENSE) is kept, and
[`NOTICE`](../NOTICE) credits `marionette_mcp` and states that the files were changed.

## Upstream fixes

We port upstream fixes **by hand**. We never merge or rebase `upstream/main`: after the full rename
and the new tool surface, a merge would conflict on nearly every file.

- **Last upstream commit reviewed:**
  [`26cefd3`](https://github.com/leancodepl/marionette_mcp/commit/26cefd35451f71405b246fb41431dca949c3e7a8)
  (the fork point; 0.5.0 plus 8 commits).
- **When we check:** there is no fixed schedule. We look at upstream when there's a reason to, for
  example a bug we hit that upstream may have fixed.

To review upstream:

1. `git fetch upstream && git log --oneline <last-reviewed>..upstream/main`
2. Pick the fixes worth taking. Skip anything tied to the upstream tool surface we replaced.
3. Port each one as its own commit with a `Ported-from: leancodepl/marionette_mcp@<sha>` trailer,
   and add a `CHANGELOG.md` line.
4. Update **Last upstream commit reviewed** above in the same PR.

## Packages

| Package | Role |
|---|---|
| `pinocchio_mcp` | The MCP server. Settle + action-returns-state + line-grammar snapshot + the v2 tool surface + nudges. Owns the connection registry (one `AppConnection` per app: a `VmServiceConnector`, its session state, and its screenshot archive), transport, the server runner. |
| `pinocchio_flutter` | The in-app binding. Registers the `ext.flutter.pinocchio.*` extensions: gestures, text, semantics tree/action, layout health, route + deep-link config hooks. **All the machinery lives here** — no per-app debug-extensions file. |

## Data flow

```
agent → pinocchio_mcp (settle / format / nudge, over the wire)
      → VM-service RPCs
      → pinocchio_flutter binding (in-app semantics / gesture / layout extensions)
```

After each action the server **settles over the wire**: it polls the app until the screen stops
changing, then returns one result to the agent. Each poll is one `pinocchio.snapshot` call, which
returns the semantics tree with `ValueKey`s already attached, the current route, and the new log
lines. The server finds the app isolate by probing for `ext.flutter.pinocchio.getLogs`.

> Moving settle *in-process* was considered and deliberately scoped out — it's a latency/robustness
> win, not a token-cost win, and the agent already receives one result per action either way. See
> [`PERFORMANCE.md`](./PERFORMANCE.md#latency-below-the-mcp-boundary-is-not-agent-cost).

## Key design decisions

- **Full rename — no `marionette` names.** Packages, binary, binding class (`PinocchioBinding`),
  and the MCP server registration are all `pinocchio`. No back-compat typedefs.
- **All machinery in the binding.** Adopting Pinocchio is "depend on the package, swap the binding,
  supply a couple of config hooks", not a hand-written 400-line debug-extensions file. App-specific
  glue (deep-link routing, route resolution, test-data helpers) comes in through
  `PinocchioConfiguration` callbacks and `registerPinocchioExtension`. See [`APP_SETUP.md`](./APP_SETUP.md).
- **Loading markers are app-owned.** The binding ships no widget. A genuine long blocker is wrapped
  in `Semantics(identifier: 'loading', label: <localized>)`; the server detects it and nudges the
  agent toward `wait_for_not`. The app's `'loading'` literal must match the server's
  `loadingIdentifier` constant (`pinocchio_mcp/lib/src/vm_service/pinocchio_extensions.dart`). The
  contract and where to put markers are in
  [`APP_SETUP.md`](./APP_SETUP.md#loading-markers-the-wait_for_not-contract).

## Status

Server-side settle, the tool surface, the binding, loading-wait, layout health and several apps per
server are all shipped. See [`TOOL_SURFACE.md`](./TOOL_SURFACE.md) for what each tool does and
[`PERFORMANCE.md`](./PERFORMANCE.md) for the measured results.
