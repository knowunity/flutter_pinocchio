# Tool surface

The tools Pinocchio exposes over MCP, what they return, and the design rules behind them. The shape
comes from A/B runs of headless agents on a production app; the numbers and the reasoning are in
[`PERFORMANCE.md`](./PERFORMANCE.md).

## Design principles

Everything serves one goal: the fewest agent turns × the smallest payload per turn.

- **One settled result per action.** Every gesture waits for the UI to stop changing and returns the
  settled snapshot. That is the foundational −50 %.
- **Compact is a feature.** Screenshots are ~90 % of context bytes whenever the agent is uncertain,
  and near zero once elements are addressable. The snapshot is line grammar, not JSON.
- **Loud, prescriptive errors.** An agent recovers in one turn from an error that says what to do
  next. Silent no-ops spiral into screenshots.
- **Teach in the result.** A nudge inside a tool result changes behavior; upfront instructions alone
  often don't.
- **Wait for a specific condition, never for "idle".** There is no generic network-idle wait:
  analytics, websockets and token refresh mean idle never arrives cleanly.
- **Coordinates are demoted, never banned.** Third-party and canvas widgets can't carry a uid.

## The core loop (~95 % of calls)

| Tool | Signature | Purpose |
|---|---|---|
| `screen` | `()` | The one perception tool: a settled, deduplicated snapshot ([format](#result-format-line-grammar)). |
| `tap` | `(target)` | Tap an element. `target` = `uid` ≫ `key` > `label` ≫ `x,y` (see [Targeting](#targeting)). uid and label taps act through `SemanticsAction.tap`, after `showOnScreen` if the element is off screen. |
| `type` | `(target, text, submit_*?)` | Focus the field (uid/label: semantics tap; key: by `ValueKey`; `x,y`: a tap there; `focused: true`: the current field), then type. Submit in the same call with `submit_uid` / `submit_key` / `submit_label`. Errors say which half failed. |
| `wait_for` | `(text, timeout_ms ≈ 10 s)` | Block until an element with this text or label appears (polled on the server). For streaming replies and slow loads. Returns the settled snapshot on match, or a clear timeout report. |
| `wait_for_not` | `(text, timeout_ms ≤ 20 s)` | Block until an element disappears. For genuine blocking loads; see [Waiting on loaders](#waiting-on-loaders). |

## Targeting

Semantics is the canonical path. A `uid` is a `SemanticsNode.id` from the snapshot and a `label` is
its accessibility name. Both resolve against the snapshot and act through
`pinocchio.semanticsAction` (`tap`, `showOnScreen`, scroll actions). Order: `uid` ≫ `key` > `label`
≫ `x,y`.

uids come free: interactive widgets already emit semantics, so they are addressable with no
per-widget work. A stale uid returns an error with a fresh snapshot, so recovery takes one turn.

The binding's widget matcher (`WidgetMatcher`) remains only for what semantics can't do:

| Matcher | Used for |
|---|---|
| `KeyMatcher` | `key` targets. A `ValueKey<String>` reaches widgets with no semantics node of their own, and `scroll_to(key)` finds keyed widgets in lazy lists. |
| `CoordinatesMatcher` | `x,y` targets, and the raw gestures (`swipe`, `long_press`, `double_tap`, `pinch_zoom`), which resolve a uid or label to its center and send pointer events there. |
| `FocusedElementMatcher` | `type(focused: true)`, and typing after a uid, label or `x,y` target has focused the field. |

## Gestures and navigation (escape hatches, low traffic)

| Tool | Purpose |
|---|---|
| `swipe`, `long_press`, `double_tap`, `pinch_zoom` | Raw gestures for carousels, dismissibles and zoom. Target by uid, key, label or `x,y`. |
| `scroll_to(target)` | Bring an element into view without tapping. uid → `showOnScreen`. label → scroll the largest scrollable with semantics scroll actions until the label appears (this reaches lazy-list items that aren't built yet), then `showOnScreen`; fails clearly after both ends or 30 scrolls. key → widget matcher. |
| `back` | System back. |
| `navigate(route)` | Open a deep link through the app's `openDeepLink` hook. The fastest way to reach a screen you want to check. |

## Diagnostics and session

| Tool | Purpose |
|---|---|
| `check_layout(include_overlap?)` | Structured layout-defect report. See [Layout health](#layout-health-check_layout). |
| `screenshot` | For pixel questions only. A last resort; the snapshot answers structure. |
| `logs` | App logs, from the app's `LogCollector`: at most the last 100 lines and 8,000 characters unless `limit` / `max_chars` say otherwise (`0` for no cap). New exceptions are flagged in action results automatically; `logs` is for the details. |
| `extension(name, args)` | Call an app-specific extension registered with `registerPinocchioExtension`. |
| `connect(uri, name?)`, `disconnect(app?)`, `apps`, `hot_reload`, `hot_restart` | Session control. `apps` lists the connected apps. `hot_restart` runs the app from `main()` again and returns its first screen; it needs `flutter run` and doesn't work on web. See [Several apps](#several-apps). |

### What to use when

| Intent | Tool |
|---|---|
| What's on screen? Where am I? | The **last action's result** (free); `screen` only after something outside the tools changed the app |
| Activate that thing | `tap(uid)`; `key` for repeatable scripts |
| Fill a field (and submit) | `type`, in one call |
| Wait for a reply or a load | `wait_for` / `wait_for_not` |
| Go to screen X | `navigate(route)` |
| Start over with a clean app state | `hot_restart` |
| Is this screen broken? | `check_layout` |
| Does it *look* right? | `screenshot` |
| Did anything crash? | Flagged in results automatically; `logs` for stack traces |

> There is no `system_dialog` tool. iOS system alerts live in SpringBoard, outside the app's isolate,
> so the VM service can't reach them. Handle them outside Pinocchio, e.g. with `xcrun simctl` or
> `adb`.

## Result format: line grammar

One element grammar everywhere: snapshot lines, errors and nudges.

```
e14 button "Continue" #continue_button [disabled] @195,748
e22 textField "Ask anything..." =“” @187,716
e31 tile "Dark mode" [selected] @58,420
```

`uid role "name" #key [states] =value @x,y`. The uid is the `SemanticsNode.id`. The key is the
`ValueKey` of the widget that owns the node, attached in the binding. States come from semantics
flags. One line per real element.

Why line grammar and not JSON:

- ~3× fewer tokens. JSON repeats key names for every element, and payload is the cost driver.
- The model's job is to **copy an identifier into the next call**. Sigils make that unambiguous;
  models read, they don't parse.
- It is grep-able and degrades gracefully when truncated.

Rules: `"name"` is the only free-form field. Quotes are escaped, newlines fold to `·`, and names
longer than 60 characters are cut with `…`. Field order never changes. An opt-in JSON mode
(`--json`, or `PINOCCHIO_JSON=1`) serves machine consumers such as CI assertions; text is the
default.

## Action-result anatomy

Every action returns:

```
Tapped e14 "Continue".
route: /settings/profile                 ← where the app is now
Δ: screen changed (+12 −9 elements)      ← what changed; * marks new lines below
⚠ 1 new Flutter exception since last action (logs for details)   ← only when present
<snapshot>
```

Rules, each backed by a measured failure:

1. **Action, effect and the fresh screen in one result.** Never make the agent ask "did it work?".
2. **A `route:` line on every result.** The agent always knows which screen it is on.
3. **A toggle-aware `Δ` line.** The fingerprint includes semantic *states*, so selecting a tile reads
   as `Δ: e31 [selected]` instead of a false "unchanged". Elements that only moved, as after a
   short scroll, read as `Δ: 3 element(s) moved`. A result that really is unchanged keeps a
   hint about native dialogs, except after `wait_for` and `wait_for_not`, which don't act on anything.
4. **Errors are recovery scripts:** what happened, the current state, the alternatives, and the
   explicit next step. A stale-uid error *embeds the fresh snapshot*. An ambiguous label lists the
   candidates with their uids. Never silently pick the first match.
5. **Nudge, don't lecture.** A coordinate tap on an addressable element echoes its uid or key in the
   result. (Measured: this changed behavior where instructions didn't.)
6. **Exceptions surface on their own.** The result tells the agent about a crash; the details stay
   behind `logs`.
7. **Token budget:** a typical action result is ≤ ~500 tokens.

## Waiting on loaders

For genuine multi-minute blocks (AI generation, network calls the user can't skip), the agent waits
with `wait_for_not` instead of `Bash sleep`. The app marks a real blocker with
`Semantics(identifier: 'loading')`. Pinocchio finds it, appends a `⏳` nudge to the action result,
and `wait_for_not` blocks on the server for up to 20 s. If the load is still there, the result says
"still present, call again".

Mark only non-skippable long loads. The marker contract and the rules for where it goes are in
[`APP_SETUP.md`](./APP_SETUP.md#loading-markers-the-wait_for_not-contract).

## Layout health (`check_layout`)

A deterministic report of layout defects on the current screen (overflow, off screen, clipped, zero
size, truncated text, crashed), each tied to a uid. It replaces "take a screenshot and hope the
agent notices an 8 px overflow".

A screenshot makes the model re-derive facts the framework already computed. Flutter's render tree
holds them as numbers:

| Defect | Where the fact already lives |
|---|---|
| Overflow | `RenderFlex` computes it during layout and reports it through `FlutterError` ("overflowed by N pixels") |
| Off screen / clipped | `RenderBox.localToGlobal` + `paintBounds`; ancestor clip rects |
| Zero size / invisible | `RenderBox.size` ≈ 0, `RenderOpacity.opacity` ≈ 0 |
| Truncated text | `RenderParagraph.didExceedMaxLines` |
| Crashed | `RenderErrorBox` / `ErrorWidget` in the tree |

```
LAYOUT — 3 issue(s):
  high   overflow   e46 button "Submit" #submit_button   — overflowed 8px right
  high   offscreen  e52 button "Next"                    — 40px below viewport, not tappable
  med    truncated  e31 text "Welcome to the very long…" — ellipsized (didExceedMaxLines)
```

A clean screen returns `LAYOUT — OK (N checked)`. An app whose binding lacks the extension gets a
clear "unavailable" message.

**How it works.** The binding's `pinocchio.layoutHealth` walks the render tree and attaches each
issue to the tap target whose semantics center falls *inside* the issue's unclipped render box.
(Center-to-center matching fails for a half-clipped button, because the framework clips the
semantics rect.) It returns `{issues, counts, checked}`; `counts` always has every detector key.
The `check_layout` tool formats the issues in the same line grammar as the snapshot.

It runs **on demand**, not after every action: the walk is heavier, and checking a screen is a
deliberate step. In practice agents call it on every screen they're asked to check, 4–5 times per
run, without being reminded.

| Detector | Source | Default | Notes |
|---|---|---|---|
| **crashed** | `RenderErrorBox` / `ErrorWidget` walk + build-phase errors | on | One is enough to call the screen broken; reported first, highest severity. |
| **overflow** | the framework's own `FlutterError` overflow report, captured by the binding | on | Harvested, not re-computed. |
| **offscreen** | rect outside the view; skips nodes the framework marks `isHidden` | on | Items scrolled away are hidden (expected); nodes positioned off screen are flagged. |
| **zerosize** | a content-bearing box with size ≈ 0, or opacity ≈ 0 **on a tappable** | on | An invisible *control* is the bug. Plain `Opacity(0)` strips semantics from its subtree, so decorative layers stay silent. |
| **truncated** | `RenderParagraph.didExceedMaxLines` | on | |
| **clipped** | a non-scrolling clip materially cutting a tappable box | on | Skips images (cover crops and full-bleed images clip by design) and cuts along an enclosing scrollable's axis (carousel and list edges). Cuts across the scroll axis are still flagged. |
| **overlap** | tap-target rects overlapping 25–90 %, not ancestor/descendant | **off** (`include_overlap: true`) | Prone to false positives. |

Some clipping is by design (full-bleed images, scroll edges, intentional opacity 0) and may still
need judgment. Keep the screenshot for questions of taste (color, spacing), not structure.

`pinocchio_flutter/test/layout_health_test.dart` plants an overflow, an off-screen button, an
opacity-0 price and an ellipsized title, and asserts exactly those four issues. Known-good screens
(forms, buttons, a 40-item list past the fold) report zero. The A/B against screenshot-only agents
is in [`PERFORMANCE.md`](./PERFORMANCE.md#layout-health-detection-not-cost).

## Several apps

The server can hold several app connections at once: for example two simulators signed in as two
accounts that talk to each other, or the same flow on iOS and Android.

- `connect` adds a connection and keeps the existing ones. The app is named after its platform
  (`ios`, `android`, …; `ios2` when `ios` is taken), or `app1`, `app2`, … when the binding reports
  none. Pass `name` to choose one. Connecting a URI that is already connected fails and names its
  app.
- Every tool except `connect` and `apps` takes an optional `app` parameter:
  - with one app connected, leave it out;
  - with several, a call without `app` fails with an error naming the connected apps. There is no
    hidden "active app", so a call never lands on the wrong device.
- `disconnect(app?)` closes one app; the others stay connected. `apps` lists the name and URI of each
  app.
- While several apps are connected, every result starts with an `app: <name>` line. With one app,
  the output is unchanged.
- When an app's VM service closes, the server forgets that app; the others keep working.

## Screenshot archive (opt-in)

`screenshot` is a last resort *for the agent*: pixels are a large payload, so an agent-driven session
leaves almost no visual record. That's a problem for a person reviewing the run afterwards.

Start the server with **`--screenshot-dir /some/path`** (or `PINOCCHIO_SCREENSHOT_DIR=/some/path`) to
save a PNG of *every settled screen* to disk. Writing to disk costs no tokens, so this has no effect
on what the agent sees:

- Each `connect` opens a fresh `session_<timestamp>_<uri>/` folder under the root.
- Every action (tap, type, navigate, scroll, back, swipe, screen, wait, …) writes the next
  `NNNN_<action>.png` (screens with several views split into `_view0`, `_view1`, …).
- `manifest.jsonl` records `{seq, timestampMs, action, route, views}` per frame: an ordered index of
  the session.

Capture is best effort: a failed grab or write is logged and never breaks the action. With the
option unset, nothing is saved and nothing gets slower.

## Differences from `marionette_mcp`

| `marionette_mcp` | Pinocchio |
|---|---|
| Gestures return "Successfully tapped" | Every action settles and returns the new screen (measured: −50 % cost). |
| A flat element dump (`get_interactive_elements`) | The deduplicated `screen` snapshot from semantics: about half the tokens, more signal. |
| A separate `describe_screen` tool | Folded into `screen`. |
| `tap(type: WidgetType)` and `text` matchers | uid, key, label or `x,y`. Type matchers were ambiguous and unused. |
| `getVersion` as a tool | Dropped: no agent use case. |
| One app per server | [Several apps](#several-apps). |
| — | `wait_for_not`, `check_layout`, `navigate`, nudges, the screenshot archive. |

Coordinates were **not** removed: they're demoted and nudged.

## Implementation notes

- uid = `SemanticsNode.id`; actions go through `semanticsOwner.performAction(id, action)` in the
  binding's `pinocchio.semanticsAction`. For nodes without a usable semantics action: re-resolve by
  fingerprint, then tap the node's current rect by coordinates.
- **Expected failures (stale id, bad action) come back as `{status: "Error", message}` results,
  never as RPC errors.** RPC errors are kept for real failures. The VM service reports each one as
  a generic "Server error" and puts the extension's text in `data.details`; the server reads it
  from there (the `exception` of the binding's JSON, or an app extension's plain message) and
  returns `<tool> failed: <that text>`. Stack traces go to the server log only.
- Each call to the app has a time limit: 30 seconds, or 2 minutes for hot reload, hot restart,
  `scroll_to(key)` and app extensions. After that the tool fails with a hint about what to check. The
  app stays connected.
- A uid is valid for the snapshot it came from. Since every action
  settles and returns a new snapshot, the agent always holds a fresh one.
- Selection state needs both sides: the snapshot shows `[selected]` from semantics flags, and the app
  should set `Semantics(selected:)` on selectable tiles. An accessibility gap is an agent gap.
- Keys are locale-stable, human-readable handles for `find.byKey` scripts. uids cover everything
  keys don't, with no work, so **don't** add `ValueKey`s everywhere for agent navigation (see
  [`PERFORMANCE.md`](./PERFORMANCE.md#uids-come-from-semantics-keys-are-for-scripts)).
