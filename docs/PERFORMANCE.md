# Performance and lessons

How much cheaper an LLM agent gets at driving a Flutter app with Pinocchio than with plain
`marionette_mcp`, and the design lessons behind it. Every lesson here comes from a measured run.
The tool surface these numbers shaped is in [`TOOL_SURFACE.md`](./TOOL_SURFACE.md).

## Method

- **Agents:** headless Claude Code (`claude -p`) on Claude Opus, the same model for every condition.
- **App:** a large production Flutter app, on a freshly erased iOS simulator for every run.
- **Scenarios:** each scenario states the *goal*, not the taps. Two scenarios:
  - **A** — a multi-step flow that ends in a multi-minute AI-generation wait, then a quiz.
  - **B** — a sign-up funnel of ~30 steps, then a short chat exchange.
- **Conditions:** the scenario text is byte-identical across conditions; only the MCP server and
  binding change. Most conditions are 5 runs.
- **Metric:** cost per passing run, read next to turns and pass rate. Tokens sum up every kind of
  friction (screenshots, re-querying the tree, retries after a missed tap, extra reasoning) into
  one number that is hard to game.

## The cost model

About **99 % of a run's cost is cached input**: the whole conversation, re-sent on every turn. On
scenario A:

| condition | cache-read tokens / run | output tokens / run |
|---|--:|--:|
| plain `marionette_mcp` | ~13–20 M | ~12–18 k |
| + settle and action-returns-state | ~6 M | ~11 k |
| + `wait_for_not` | ~3.5–3.9 M | ~6–8 k |

So, to a first approximation:

> **cost ≈ turns × context size per turn**

Every lever attacks one of the two: **fewer turns** (collapse the perceive → act → re-check loop)
or **less payload per turn** (no screenshots, a compact snapshot).

## Results

Cost is relative to the plain `marionette_mcp` baseline of the same scenario.

**Scenario A** (long AI-generation wait):

| condition | cost vs baseline | turns | pass |
|---|--:|--:|--:|
| plain `marionette_mcp` | — | 102 | 4/5 |
| + settle and action-returns-state | −57 % | 83 | 5/5 |
| + `wait_for_not` on a loading marker | −68 % | 62 | 4/5 |
| **Pinocchio** (server + `pinocchio_flutter` binding) | **−63 %** | **58** | **5/5** |

**Scenario B** (sign-up funnel + chat):

| condition | cost vs baseline | turns | pass |
|---|--:|--:|--:|
| plain `marionette_mcp` | — | 141 | 5/5 |
| + uid targeting (`SemanticsNode.id`) | −66 % | 102 | 4/5 |
| + `wait_for_not` on a loading marker | −77 % | 74 | 5/5 |
| **Pinocchio** (server + binding) | **−73 %** | **79** | **5/5** |

Pinocchio is **63–73 % cheaper with 43–44 % fewer turns** than the baseline, at a clean 5/5 on both
scenarios.

> The last row of each table costs a little more than the row above it. That is noise, not a
> regression: 5/5 vs 4/5 passes (a failed run is cheaper, so more passes lift the median of passing
> runs), n = 5 variance, and build-cache warmth. Trust the behavioral deltas below (screenshots,
> sleeps) over the last percentage point.

## What each lever bought

1. **Settle + action-returns-state** — the foundational win (about −50 %). Every gesture waits for
   the UI to stop changing, then returns the settled snapshot as its result. The dominant pattern
   *tap → screenshot → re-query to see what changed* becomes one turn instead of three.

2. **No more screenshots** — the biggest payload lever. Images are the most expensive cached bytes.
   Once elements were addressable (uid, key, label, plus in-result nudges), the agent stopped
   reaching for screenshots:

   | | plain `marionette_mcp` | + settle and action-returns-state |
   |---|--:|--:|
   | screenshots / run | **23** | **0.8** |

   That alone cut cache-read tokens from ~20 M to ~6 M.

3. **uid targeting** — a line-grammar snapshot (`e14 button "Continue" #key [disabled] @x,y`), ~3×
   denser than JSON. The agent's job becomes *copy the identifier into the next call* instead of
   reasoning from a screenshot. Coordinate taps fell from 100 % to about 0 %.

4. **`wait_for_not` + a loading marker** — on a genuine multi-minute block (AI generation), the agent
   used to fake waiting with `Bash sleep`. A `Semantics(identifier: 'loading')` on the blocking
   screen plus a `⏳` nudge in the result steers it to `wait_for_not`, which blocks cleanly:

   | | before | Pinocchio |
   |---|--:|--:|
   | `Bash sleep` commands (all runs) | **30** | **0** |
   | runs using `wait_for_not` | 0 | **5 / 5** |

   The `⏳` nudge fired only on the one marked blocker (no false nudges). The 20 s cap and the
   "still present, call again" re-call loop worked: one run re-called it across the cap until
   generation finished.

## Layout health: detection, not cost

An A/B over the same screens (a chat screen and every bottom-navigation tab): agents with
`check_layout` against agents with screenshots only.

| arm | calls per run | result |
|---|---|---|
| `check_layout` | 4–5 × `check_layout`, 0 screenshots | deterministic, sensitive, cheaper |
| screenshots only | 3–5 × `screenshot` | under-detects, flaky |

`check_layout` caught real defects the screenshot arm called clean: a tab label clipped by 18 px, an
empty-state image clipped to almost nothing, and a truncated error overlay. The first live runs also
showed three false-positive classes, all since fixed (see
[layout health](./TOOL_SURFACE.md#layout-health-check_layout)). The metric here is the defect
report, not tokens.

## Snapshot latency

The binding's `pinocchio.snapshot` call returns the semantics tree with `ValueKey`s attached, the
route, and new log lines in one call, so each settle poll is one VM-service round trip. Before, each
poll walked the widget tree, then called for the semantics tree, the route, and the logs, and the
server matched keys to nodes by position. Measured with
[`packages/pinocchio_mcp/tool/bench_snapshot.dart`](../packages/pinocchio_mcp/tool/bench_snapshot.dart)
against `example/` on an iOS simulator, p50 of 20 results, two runs each:

| result | before | after |
|---|--:|--:|
| `screen` on a static screen | 347–349 ms | 308–316 ms (−10 %) |
| tap a list tile that navigates, + result | 536–538 ms | 550–577 ms (+3–7 %) |

Both are dominated by the settle floor (150 ms poll interval × 2 stable reads). The static case
saves the three trailing calls. The navigation case is a wash: during a route transition the
semantics tree keeps changing for a poll or two longer than the old widget walk did. The reason to
ship it was the deleted code, not the clock (see [lesson 11](#11-latency-below-the-mcp-boundary-is-not-agent-cost)).

Measure on a foreground app. A hidden macOS window draws no frames, so its snapshot can't change;
results then carry a `⏸ the app is not drawing frames` line instead of hanging.

## Lessons

### 1. The cost is the conversation, not the work

About 99 % of a run's cost is the transcript re-sent every turn: **cost ≈ turns × payload per
turn**. Optimize for fewer turns and smaller payloads. A faster internal implementation that changes
neither does not make a run cheaper (see [lesson 11](#11-latency-below-the-mcp-boundary-is-not-agent-cost)).

### 2. The perception loop is the enemy

The dominant pattern with plain `marionette_mcp` was *tap → screenshot → re-query the tree to see
what changed*: three turns per action. Making every gesture settle and return the settled snapshot
as its result makes it one turn. This is the foundational ~−50 %; everything else stacks on top.

### 3. Screenshots are the biggest payload sink

The agent reaches for a screenshot when it is *uncertain*, which happens when elements aren't
addressable. Make the snapshot answer "what's on screen, what changed, where am I", and screenshots
drop from ~23 per run to ~1. Never present the screenshot as a primary perception tool; it is the
last-resort check for how things *look*.

### 4. Line grammar beats JSON (~3× denser)

`e14 button "Continue" #continue [disabled] @195,748` — one line per real element, fixed field
order. JSON repeats key names per element and triples the token count. The model only has to copy
an identifier into the next call, and the sigils make that unambiguous.

### 5. uids come free from semantics; keys are for scripts

`uid = SemanticsNode.id`, acted on through `semanticsOwner.performAction`. Interactive widgets
(buttons, fields, list tiles) already emit semantics, so they get a uid with no per-widget work. In
the uid runs, agents targeted by uid ~100 % of the time and by key ~0 %. So:

- **Don't add `ValueKey`s everywhere for agent navigation.** Semantics already covers it. Keys earn
  their keep as locale-stable handles for repeatable scripts and `find.byKey` tests.
- The real gap is **non-interactive widgets** (spinners, decorative containers), which emit no
  semantics by default (see [lesson 8](#8-a-loading-screen-must-be-addressable)).

### 6. Nudge in the result; don't lecture upfront

Teaching inside a tool result changes behavior. Instructions given upfront often don't. Two
measured cases:

- A coordinate tap on an addressable element echoes its uid in the result. The agent switches to
  uid taps on the next turn. An upfront "prefer uids" did nothing.
- A detected loading screen appends `⏳ … call wait_for_not(…), do NOT sleep`. 4–5 of 5 runs
  adopted it. With the tool merely available, agents used `Bash sleep` instead of `wait_for` for weeks.

It follows that **errors must be recovery scripts**: what happened, the current state, the
alternatives, and the explicit next step, *including a fresh snapshot*, so recovery takes one turn.
Silent no-ops (a coordinate tap that hit nothing, a toggle that didn't change) spiral into
screenshots.

### 7. There is no generic "wait until the app is idle"

There are two different waits, with two different answers:

- **Waiting for a build** (the app is compiling) is the harness's job. Have the build-status check
  long-poll on the server side (hold the call open, return when the state changes) instead of letting
  the agent busy-poll. In our runs that removed about 20 turns per run.
- **Waiting inside the app** (AI generation, a slow request): **`wait_for_not(<visible loading
  marker>)`**, which blocks until one specific element disappears.

A **generic "network idle" detector is a dead end.** We designed one (an in-flight HTTP counter) and
rejected it: real apps have analytics, error reporting, tracking, token refresh, image loads and
websockets, so "idle" never arrives cleanly or fires between unrelated bursts. Wait for a specific
observable condition, never for global idle.

Frame settling doesn't help *during* a wait either: while generation runs, the UI has already
settled on a spinner. Settle detects transitions, not pending background work.

### 8. A loading screen must be addressable

A bare `CircularProgressIndicator` emits no semantics, so it is invisible to the snapshot and the
agent can't target it. The fix is a **`Semantics(identifier: 'loading', label: <localized>)`** on
the loading *container*:

- **`identifier`** (`SemanticsProperties.identifier`) is a locale-stable handle. The server finds the
  marker by it in any UI language (validated: the nudge fired in a French-language run). A
  `ValueKey` does not work here, because a key only shows up on a widget that has its own semantics
  node.
- **The `label` must be non-empty.** The server drops empty `group` nodes as noise, so a label-less
  marker silently never fires the nudge. A small app-side wrapper widget with a default label
  guarantees this.
- Often the **route line** is an even better handle: a load that ends in navigation changes the
  route, with no marker needed.

The contract is in [`APP_SETUP.md`](./APP_SETUP.md#loading-markers-the-wait_for_not-contract).

### 9. Mark only genuine blocking loaders

The marker on the AI-generation screen worked (sleeps 30 → 0). A marker on a short, **tap-to-skip**
intro sequence **did not** improve anything: the agent (correctly) taps through it, and the marker
only nudged it toward waiting on something meant to be tapped. We reverted that marker.

The loading identifier belongs on **non-skippable, genuinely long blocking loads** (AI generation,
real network blocks). Confirm each one before marking it.

### 10. Measuring it yourself: don't fool yourself

- **Compare passing runs only**, and always read the pass rate next to cost: a run that gives up
  early is cheaper because it failed faster.
- **Keep the scenario byte-identical across conditions.** Only the instrumentation changes.
- **Watch build-cache noise.** How often the agent checks build status depends on a warm or cold
  build cache, and it can make a change look better than it is. Trust behavioral deltas
  (screenshots, sleeps) over the last dollar.
- **Expect transient infrastructure failures** (process or transport crashes) in every condition.
  Don't attribute them to a change.
- **Keep the scenario goal-level** (no keys or coordinates in it) and **don't strip the
  environment**. The project instructions and skills an agent loads are real cost that every real
  run pays; stripping them games the benchmark.

### 11. Latency below the MCP boundary is not agent cost

Fusing the ~6 VM-service round trips per action into one in-app call is a **latency and robustness**
win, **not** a token win. Those round trips are all below the MCP boundary, and the agent receives
one result per action either way. That is why Pinocchio settles over the wire instead of
in-process. Judge such work by wall-clock time and flakiness, not cost per run; it's easy to dress
a latency change up as a cost change.

The one fusion that did ship is the per-poll [`pinocchio.snapshot`](#snapshot-latency) call, and it
shipped for a structural reason: the binding can attach `ValueKey`s to semantics nodes directly,
which deleted the server's position-based key matching and the flat widget walk.

## Caveats

Read these before quoting the numbers.

- **Small n, stochastic agent.** Most conditions are 5 runs. Medians are directional, not precise.
- **Outside factors in the turn counts.** Some later conditions also ran with a harness-side
  long-poll for build status (see [lesson 7](#7-there-is-no-generic-wait-until-the-app-is-idle)),
  which is not part of Pinocchio. The screenshot and sleep deltas don't depend on it.
- **One model, one app, two scenarios.** A different model or app would need a new baseline.
- **There is a fixed floor.** Part of every run is the agent's own project instructions and skills,
  loaded as cached input. It is the same in every condition, so the deltas stay clean, but it means
  the relative savings depend on how large that floor is for you.

## Takeaway

The 80/20 was **collapse the perceive → act loop and stop sending screenshots**. That's where most
of the savings came from. `wait_for_not` removes specific busy-wait turns and is as much about
robustness, and not faking a wait, as about cost.
