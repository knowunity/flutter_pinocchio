# Performance and lessons

How much cheaper an LLM agent gets at driving a Flutter app with Pinocchio than with plain
`marionette_mcp`, and the design lessons behind it. Every lesson here comes from a measured run. The
tool surface these numbers shaped is in [`TOOL_SURFACE.md`](./TOOL_SURFACE.md).

## The cost model

About **99 % of a run's cost is cached input**: the whole conversation, re-sent on every turn. So:

> **cost ≈ turns × context size per turn**

Every lever below attacks one of the two: **fewer turns** (collapse the perceive → act → re-check
loop) or **less payload per turn** (no screenshots, a compact snapshot).

## Results

Headless Claude Code on Claude Opus drove a large production Flutter app, on a freshly erased iOS
simulator per run. Scenarios state the *goal*, not the taps, and are byte-identical across
conditions; only the MCP server changes. Most conditions are 5 runs. Each row adds one lever; cost is
per passing run, relative to plain `marionette_mcp`.

**A**: a multi-step flow ending in a multi-minute AI-generation wait, then a quiz.

| condition | cost | turns | pass |
|---|--:|--:|--:|
| plain `marionette_mcp` | — | 102 | 4/5 |
| + settle and action-returns-state | −57 % | 83 | 5/5 |
| + `wait_for_not` on a loading marker | −68 % | 62 | 4/5 |
| **Pinocchio** | **−63 %** | **58** | **5/5** |

**B**: a ~30-step sign-up funnel, then a short chat.

| condition | cost | turns | pass |
|---|--:|--:|--:|
| plain `marionette_mcp` | — | 141 | 5/5 |
| + uid targeting | −66 % | 102 | 4/5 |
| + `wait_for_not` on a loading marker | −77 % | 74 | 5/5 |
| **Pinocchio** | **−73 %** | **79** | **5/5** |

**63–73 % cheaper, ~43 % fewer turns, 5/5 on both.** The last row costing a bit more than the one
above is noise (more passes, n = 5, build-cache warmth). Trust the behavioral deltas in the lessons
over the last percentage point.

## Lessons

### The perception loop is the enemy

With plain `marionette_mcp` the agent did *tap → screenshot → re-query the tree to see what
changed*: three turns per action. Making every gesture settle and return the settled snapshot makes
it one. This is the foundational ~−50 %; everything else stacks on top.

### Screenshots are the biggest payload sink

The agent reaches for a screenshot when it's *uncertain*, which happens when elements aren't
addressable. Make the snapshot answer "what's on screen, what changed, where am I", and screenshots
drop from **23 per run to 0.8**, cutting cache reads from ~20 M to ~6 M tokens. A screenshot is the
last-resort check for how things *look*, never the primary way to perceive.

A line grammar helps: `e14 button "Continue" #continue [disabled] @195,748` is ~3× denser than JSON,
and the agent only has to copy the identifier into its next call.

### uids come from semantics; keys are for scripts

`uid = SemanticsNode.id`, so buttons, fields and list tiles get one with no per-widget work. Agents
targeted by uid ~100 % of the time and by key ~0 %; coordinate taps fell from 100 % to about 0 %.
**Don't add `ValueKey`s everywhere for agent navigation.** Keep them as locale-stable handles for
scripts and `find.byKey` tests.

### Nudge in the result; don't lecture upfront

Teaching inside a tool result changes behavior; upfront instructions often don't. An upfront "prefer
uids" did nothing, but a coordinate tap that echoes the element's uid switched the agent on the next
turn. With `wait_for` merely available, agents used `Bash sleep` for weeks; a `⏳ … call
wait_for_not(…), do NOT sleep` line in the result got 4–5 of 5 runs to adopt it.

So **errors must be recovery scripts**: what happened, the current state, and the next step, with a
fresh snapshot, so recovery takes one turn. Silent no-ops spiral into screenshots.

### There is no generic "wait until idle"

Waiting for a build is the harness's job: long-poll build status server-side (about 20 fewer turns
per run). Waiting inside the app is `wait_for_not(<visible loading marker>)`.

We designed a "network idle" detector and rejected it: analytics, token refresh, image loads and
websockets mean idle never arrives cleanly. Frame settling doesn't help either, because the UI has
already settled on a spinner. Wait for a specific observable condition, never for global idle.

With a marker, `Bash sleep` calls went from **30 to 0** across runs, and all 5 runs used
`wait_for_not`, including one that re-called it past the 20 s cap until generation finished.

### Loading screens must be addressable

A bare `CircularProgressIndicator` emits no semantics, so the agent can't see it. Put
`Semantics(identifier: 'loading', label: <localized>)` on the loading container. The identifier is
locale-stable (the nudge fired in a French-language run); the label must be non-empty, or the node
is dropped as noise and the nudge never fires. Often the route line is an even better handle. The
contract is in [`APP_SETUP.md`](./APP_SETUP.md#loading-markers-the-wait_for_not-contract).

### Mark only genuine blocking loaders

A marker on a tap-to-skip intro improved nothing: the agent correctly taps through it, and the marker
only nudged it toward waiting. We reverted it. Mark only long, non-skippable loads.

### Latency below the MCP boundary is not agent cost

Fusing the ~6 VM-service round trips per action into one in-app call is a latency and robustness win,
not a token win: the agent gets one result per action either way. It's easy to dress a latency
change up as a cost change. The fused `pinocchio.snapshot` poll did ship (−10 % on a static screen,
a wash during navigation), but for a structural reason: it deleted the server's position-based key
matching.

### Don't fool yourself

- Compare passing runs only, with the pass rate next to cost: a run that gives up early is cheaper.
- Keep the scenario byte-identical and goal-level; change only the instrumentation.
- Don't strip the agent's project instructions and skills. Every real run pays for them.
- Build-cache warmth and transient crashes add noise. Trust behavioral deltas over the last dollar.

## Layout health: detection, not cost

On the same screens, `check_layout` (4–5 calls, no screenshots) caught a tab label clipped by 18 px,
a clipped empty-state image and a truncated error overlay that screenshot-only agents called clean.
The metric here is the defect report, not tokens. See
[layout health](./TOOL_SURFACE.md#layout-health-check_layout).

## Caveats

Small n, one model, one app, two scenarios: the percentages are directional. Some later runs also had
the harness-side build-status long-poll, which isn't part of Pinocchio; the screenshot and sleep
deltas don't depend on it.

## Takeaway

The 80/20 was **collapse the perceive → act loop and stop sending screenshots**. `wait_for_not`
removes specific busy-wait turns, and is as much about not faking a wait as about cost.
