import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pinocchio_flutter/src/services/log_collector.dart';

/// Configuration for the Pinocchio extensions.
///
/// Provides support for custom app-specific widgets.
/// Standard Flutter widgets (TextField, Button, Text, etc.) are supported by
/// default.
///
/// What the agent sees on screen comes from the semantics tree, so custom
/// widgets only need correct semantics (which Material/Cupertino widgets and
/// explicit `Semantics(...)` annotations already provide) to show up.
class PinocchioConfiguration {
  const PinocchioConfiguration({
    this.extractText,
    this.maxScreenshotSize = const Size(2000, 2000),
    this.logCollector,
    this.currentRoute,
    this.openDeepLink,
  });

  /// Extracts text content from an app-specific widget instance.
  ///
  /// Used for text-based matching: the `tap`, `scroll_to`, and other
  /// interaction tools can match elements by their text content using the
  /// `text` parameter.
  ///
  /// This callback is called only after checking built-in Flutter widgets
  /// (Text, RichText, EditableText, TextField, TextFormField).
  /// Return the text content of your custom widgets, or null if not applicable.
  ///
  /// Example:
  /// ```dart
  /// PinocchioConfiguration(
  ///   extractText: (element) {
  ///     final widget = element.widget;
  ///     if (widget is MyCustomLabel) return widget.labelText;
  ///     if (widget is MyCustomInput) return widget.controller.text;
  ///     return null;
  ///   },
  /// )
  /// ```
  final String? Function(Element element)? extractText;

  /// Maximum size for screenshots in physical pixels.
  ///
  /// If set, captured screenshots will be downscaled to fit within this size
  /// while preserving aspect ratio. Set to null to disable resizing.
  final Size? maxScreenshotSize;

  /// Optional log collector for capturing application logs.
  ///
  /// If not provided, the `logs` MCP tool returns an error with
  /// instructions on how to configure logging.
  ///
  /// For the `logging` or `logger` package, copy the collector from
  /// `docs/APP_SETUP.md` ("Forward your app's logs") into the app.
  ///
  /// ## Using PrintLogCollector for custom logging
  ///
  /// ```dart
  /// final collector = PrintLogCollector();
  /// PinocchioBinding.ensureInitialized(
  ///   PinocchioConfiguration(logCollector: collector),
  /// );
  /// // Call collector.addLog(message) from your logging listener
  /// ```
  final LogCollector? logCollector;

  /// Resolves the app's current route/location, powering
  /// the `route:` line in snapshots (reported by `pinocchio.snapshot`).
  ///
  /// App-specific because route state lives in the app's router (e.g. GoRouter).
  /// A typical implementation walks the element tree to the `Navigator` and
  /// reads the router's current location. Return null (or leave this unset) if
  /// the route cannot be resolved — the route line is then omitted.
  ///
  /// Example:
  /// ```dart
  /// PinocchioConfiguration(
  ///   currentRoute: () => GoRouter.of(navigatorContext)
  ///       .routerDelegate.currentConfiguration.uri.toString(),
  /// )
  /// ```
  final String? Function()? currentRoute;

  /// Opens a deep link / route in the app, powering `pinocchio.openDeepLink`
  /// (and the server's `navigate` tool).
  ///
  /// App-specific because navigation goes through the app's router / deep-link
  /// service. [reset] asks for a hard navigation reset (clearing the stack)
  /// where supported. Leave unset if the app has no deep-link entry point.
  ///
  /// Example:
  /// ```dart
  /// PinocchioConfiguration(
  ///   openDeepLink: (link, {reset = false}) =>
  ///       container.read(appLinkServiceProvider.notifier).openDeepLink(link),
  /// )
  /// ```
  final FutureOr<void> Function(String link, {bool reset})? openDeepLink;

  /// Extracts text from a widget (built-in + custom).
  String? extractTextFromWidget(Element element) {
    final builtInText = _extractBuiltInText(element.widget);
    return builtInText ?? extractText?.call(element);
  }

  // Built-in Flutter widget support

  static String? _extractBuiltInText(Widget widget) {
    if (widget is Text) {
      return widget.data ?? widget.textSpan?.toPlainText();
    }
    if (widget is RichText) {
      return widget.text.toPlainText();
    }
    if (widget is EditableText) {
      return widget.controller.text;
    }
    if (widget is TextField) {
      return widget.controller?.text;
    }
    if (widget is TextFormField) {
      return widget.controller?.text;
    }
    return null;
  }
}
