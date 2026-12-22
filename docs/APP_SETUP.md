# Adding Pinocchio to a Flutter app

All the machinery lives in the `pinocchio_flutter` binding. Adding Pinocchio to an app means: depend
on the package, swap the binding, and supply a couple of optional hooks. The MCP server side is in
the [README](../README.md#install).

## 1. Depend on the package

Add `pinocchio_flutter` to your app's dependencies as shown in the
[README](../README.md#3-add-the-binding-to-your-app), then run `flutter pub get`. It needs Flutter
3.41.9 or later.

## 2. Swap the binding (debug builds only)

Initialize `PinocchioBinding` **before** `runApp`, only in debug builds, so it never ships:

```dart
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:pinocchio_flutter/pinocchio_flutter.dart';

import 'log_collector.dart'; // optional, see step 5

void main() {
  if (kDebugMode) {
    PinocchioBinding.ensureInitialized(
      PinocchioConfiguration(
        logCollector: LoggingLogCollector(), // optional, see step 5
        currentRoute: _currentRoute,         // optional, see step 3
        openDeepLink: _openDeepLink,         // optional, see step 3
      ),
    );
    registerAppSpecificExtensions();         // optional, see step 4
  } else {
    WidgetsFlutterBinding.ensureInitialized();
  }
  runApp(const MyApp());
}
```

> **`PinocchioBinding` must be the only `WidgetsBinding` in the process.** If a test binding
> (`flutter test`, `integration_test`) is initialized first, `ensureInitialized()` throws. Guard with
> `kDebugMode && !Platform.environment.containsKey('FLUTTER_TEST')` (`Platform` is from `dart:io`, so
> not on web), or use a separate test entrypoint that doesn't initialize Pinocchio.

### With Sentry

`SentryFlutter.init` creates its own binding if there isn't one yet. Initialize Pinocchio before it, not
inside `appRunner`:

```dart
Future<void> main() async {
  if (kDebugMode) {
    PinocchioBinding.ensureInitialized();
  }
  await SentryFlutter.init(
    (options) => options.dsn = '<your dsn>',
    appRunner: () => runApp(const MyApp()),
  );
}
```

Sentry then uses the Pinocchio binding, which turns off its frame tracking in debug builds.

### Combining with another binding

If another package also needs its own binding, build one binding class that mixes in both, and
initialize that instead of `PinocchioBinding`. Put `PinocchioBindingMixin` last:

```dart
class AppBinding extends WidgetsFlutterBinding
    with OtherBindingMixin, PinocchioBindingMixin {
  AppBinding(this.configuration);

  @override
  final PinocchioConfiguration configuration;
}

void main() {
  if (kDebugMode) {
    PinocchioBindingMixin.ensureInitialized(
      () => AppBinding(PinocchioConfiguration(/* as above */)),
    );
  } else {
    WidgetsFlutterBinding.ensureInitialized();
  }
  runApp(const MyApp());
}
```

Use `PinocchioBindingMixin.instance` to reach it later; `PinocchioBinding.instance` throws for a
combined binding.

The binding registers every `ext.flutter.pinocchio.*` VM service extension itself: gestures,
`enterText`, `snapshot` (semantics tree + keys + route + new logs in one call), `semanticsAction`,
`layoutHealth`, `takeScreenshots`, `getLogs`, `getVersion`, `pressBackButton` and `openDeepLink`.

## 3. Supply the route and deep-link hooks (optional)

The binding doesn't depend on any router. The two app-specific pieces come in through
`PinocchioConfiguration` callbacks. With `go_router`, for example:

```dart
// Powers the `route:` line in every result.
String? _currentRoute() {
  final root = WidgetsBinding.instance.rootElement;
  if (root == null) return null;
  BuildContext? navContext;
  void find(Element e) {
    if (navContext != null) return;
    if (e.widget is Navigator) { navContext = e; return; }
    e.visitChildren(find);
  }
  find(root);
  if (navContext == null) return null;
  return GoRouter.of(navContext!).routerDelegate.currentConfiguration.uri.toString();
}

// Powers the `navigate` tool.
void _openDeepLink(String link, {bool reset = false}) {
  myDeepLinkHandler.open(link); // honor `reset` with a full stack reset where it matters
}
```

Leave a hook `null` if the app can't provide it. Without `currentRoute`, results have no route line.
Without `openDeepLink`, `navigate` returns a clear "no hook configured" error.

## 4. Register app-specific extensions (optional)

Helpers that depend on your app's internals, such as seeding test data or toggling a feature flag,
stay in the app. Register them through the public API instead of hand-writing `dart:developer`
extensions:

```dart
void registerAppSpecificExtensions() {
  registerPinocchioExtension(
    name: 'myapp.setFeatureFlag',
    callback: (params) async {
      final flag = params['flag']!;
      final enabled = params['enabled'] == 'true';
      await featureFlags.set(flag, enabled);
      return PinocchioExtensionResult.success({'flag': flag, 'enabled': enabled});
    },
  );
}
```

The agent calls these with the server's `extension` tool, passing `name` and an `args` object.
Arguments arrive in the callback as `Map<String, String>`, so parse non-string values yourself.

## 5. Forward your app's logs (optional)

The `logs` tool reads whatever the app hands to a `LogCollector`. Pinocchio ships no adapter for a
logging library. Copy the one that matches yours into the app (e.g. `lib/log_collector.dart`). It
uses only the public `LogCollector` interface and the logging package your app already depends on.

**[`logging`](https://pub.dev/packages/logging)** — listens to `Logger.root`:

```dart
import 'dart:async';

import 'package:logging/logging.dart';
import 'package:pinocchio_flutter/pinocchio_flutter.dart';

/// Forwards `package:logging` records to Pinocchio's `logs` tool.
class LoggingLogCollector implements LogCollector {
  StreamSubscription<LogRecord>? _subscription;

  @override
  void start(void Function(String log) onLog) {
    _subscription?.cancel();
    _subscription = Logger.root.onRecord.listen((record) {
      // HH:mm:ss.SSS
      final time = record.time.toIso8601String().substring(11, 23);
      final line = StringBuffer(
        '[$time][${record.level.name}][${record.loggerName}] ${record.message}',
      );
      if (record.error != null) line.write('\n  Error: ${record.error}');
      if (record.stackTrace != null) line.write('\n${record.stackTrace}');
      onLog(line.toString());
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _subscription = null;
  }
}
```

Pass `LoggingLogCollector()` as `logCollector` (step 2). Only records at or above `Logger.root.level`
reach it: set `Logger.root.level = Level.ALL` in debug builds to capture everything.

**[`logger`](https://pub.dev/packages/logger)** — one object is both the collector and a `LogOutput`:

```dart
import 'package:logger/logger.dart';
import 'package:pinocchio_flutter/pinocchio_flutter.dart';

/// A `package:logger` output that forwards to Pinocchio's `logs` tool.
class LoggerLogCollector extends LogOutput implements LogCollector {
  void Function(String log)? _onLog;

  @override
  void start(void Function(String log) onLog) {
    _onLog = onLog;
  }

  @override
  void output(OutputEvent event) {
    for (final line in event.lines) {
      _onLog?.call(line);
    }
  }

  @override
  void dispose() {
    _onLog = null;
  }
}
```

Hand the same instance to the binding and to your `Logger`:

```dart
final logCollector = LoggerLogCollector();
PinocchioBinding.ensureInitialized(
  PinocchioConfiguration(logCollector: logCollector),
);
final logger = Logger(output: MultiOutput([ConsoleOutput(), logCollector]));
```

The collector drops lines until the binding starts it, so the same `Logger` setup is safe in release
builds, where Pinocchio isn't initialized.

**Anything else** — use `PrintLogCollector` from `pinocchio_flutter` and call
`collector.addLog(line)` from your own listener.

Without a `logCollector`, the `logs` tool returns a message explaining how to add one.

## Custom widgets and content

The snapshot is built from the semantics tree, so a custom widget shows up in `screen` as long as it
has semantics. It does if it wraps Material or Cupertino controls, or sets `Semantics(...)`. Agents
target it by uid or `label`. A `ValueKey<String>` on a widget is attached to its semantics node and
shown as `#key`.

`Text.rich` and `RichText` are flattened with `toPlainText()`; no work needed. For content with no
plain text (custom-painted text, `WidgetSpan` content), or to give the agent a summary, wrap it in
`Semantics` with a `label`, and a `value` for dynamic state:

```dart
Semantics(
  label: 'Volume',
  value: '70%',
  child: CustomPaint(painter: _VolumeBarPainter(level: 0.7)),
)
```

Keep `label` human-friendly: screen readers announce it as is.

## Screenshot size

Screenshots are scaled down to fit 2000 × 2000 physical pixels by default. Change that with
`maxScreenshotSize` in `PinocchioConfiguration` (`null` disables resizing).

## Checklist

- [ ] Dependency on `pinocchio_flutter`.
- [ ] `PinocchioBinding.ensureInitialized(PinocchioConfiguration(...))` before `runApp`, under `kDebugMode`
  (or your own binding with `PinocchioBindingMixin`).
- [ ] `currentRoute` and `openDeepLink` hooks supplied, or deliberately left `null`.
- [ ] Custom widgets have semantics (Material/Cupertino controls or `Semantics(...)`).
- [ ] App-specific helpers registered with `registerPinocchioExtension` (optional).
- [ ] A `LogCollector` from step 5 (optional, for `logs`).
- [ ] Loading markers on genuinely long blocking loads only (below).

## Loading markers (the `wait_for_not` contract)

When the agent hits a long blocking load, it should wait with `wait_for_not`, not `Bash sleep`. For
that, the load has to be **addressable**: Pinocchio finds it by a locale-stable semantics
identifier, adds a `⏳` nudge to the action result, and the agent calls `wait_for_not`. (Why:
[loading lessons](./PERFORMANCE.md#loading-screens-must-be-addressable) in `PERFORMANCE.md`.)

**Pinocchio ships no widget for this.** The marker is a plain `Semantics` node in your app:

```dart
Semantics(
  container: true,
  identifier: 'loading',                 // the handle the server looks for: exactly this
  label: 'Generating…',                  // must be non-empty; localize it like any other text
  child: <your loading page or blocking overlay>,
)
```

Wrap it once in a small widget (e.g. `LoadingSemantics`) that supplies a localized default label,
and reuse that. Three rules:

- **`identifier` must be exactly `loading`.** The server defines it once as `loadingIdentifier` in
  `packages/pinocchio_mcp/lib/src/vm_service/pinocchio_extensions.dart`. The app can't import it
  (`pinocchio_mcp` isn't an app dependency), so type the literal.
- **`label` must be non-empty.** Empty `group` nodes are dropped from the snapshot as noise, so a
  marker without a label never fires the nudge.
- **`container: true`**, so the marker is its own semantics node and doesn't get merged away.

### Mark only genuine long blockers

Put the marker **only** on long loads the user can't skip: AI generation, network calls that block
the whole screen. **Don't** mark inline spinners (a streaming reply, a list item loading; the rest of
the screen is usable) or short, tap-to-skip loaders such as an intro animation. The agent should tap
through those, and a marker steers it into waiting instead
([measured and reverted](./PERFORMANCE.md#mark-only-genuine-blocking-loaders)).

A lint can't tell a multi-minute block from a tap-to-skip animation, so this is a convention. Confirm
each target is a real, long, non-skippable block before marking it. When in doubt, leave it unmarked:
an unmarked short load just settles normally.
