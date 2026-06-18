import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pinocchio_flutter/src/services/log_collector.dart';

/// Configuration for the Pinocchio extensions.
///
/// Provides support for custom app-specific widgets.
/// Standard Flutter widgets (TextField, Button, Text, etc.) are supported by
/// default.
///
/// Explicit `Semantics(label: ...)` / `Semantics(value: ...)` annotations are
/// surfaced in `get_interactive_elements` as a discovery-only fallback (see
/// `ElementTreeFinder` for the implementation). They are intentionally NOT
/// consulted by [extractTextFromWidget], which is the matcher path used by
/// `tap`/`scroll_to`/`enter_text` — otherwise a `Semantics(label: 'Save',
/// child: ElevatedButton(...))` wrapper would shadow the inner button and
/// redirect interactions to the wrapper node.
class PinocchioConfiguration {
  const PinocchioConfiguration({
    this.isInteractiveWidget,
    this.shouldStopTraversal,
    this.extractText,
    this.maxScreenshotSize = const Size(2000, 2000),
    this.logCollector,
    this.currentRoute,
    this.openDeepLink,
  });

  /// Determines if an app-specific widget type is interactive.
  ///
  /// This is called only after checking built-in Flutter widgets.
  /// Return true for custom widgets that should be included
  /// in the interactive elements tree (e.g., custom buttons, text fields).
  final bool Function(Type type)? isInteractiveWidget;

  /// Determines if traversal should stop at an app-specific widget type.
  ///
  /// This is called only after checking built-in Flutter widgets.
  /// Return true for custom widgets that should stop tree traversal.
  final bool Function(Type type)? shouldStopTraversal;

  /// Extracts text content from an app-specific widget instance.
  ///
  /// This callback serves two purposes:
  /// 1. **Element discovery**: Widgets with extractable text are included in
  ///    the interactive elements tree returned by `get_interactive_elements`,
  ///    even if they are not explicitly interactive. The extracted text is
  ///    exposed in the element's `text` field.
  /// 2. **Text-based matching**: The `tap`, `scroll_to`, and other interaction
  ///    tools can match elements by their text content using the `text`
  ///    parameter.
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
  /// If not provided, the `get_logs` MCP tool will return an error with
  /// instructions on how to configure logging.
  ///
  /// ## Using the `logging` package
  ///
  /// ```dart
  /// import 'package:pinocchio_logging/pinocchio_logging.dart';
  ///
  /// PinocchioBinding.ensureInitialized(
  ///   PinocchioConfiguration(logCollector: LoggingLogCollector()),
  /// );
  /// ```
  ///
  /// ## Using the `logger` package
  ///
  /// ```dart
  /// import 'package:pinocchio_logger/pinocchio_logger.dart';
  ///
  /// final collector = LoggerLogCollector();
  /// PinocchioBinding.ensureInitialized(
  ///   PinocchioConfiguration(logCollector: collector),
  /// );
  /// final logger = Logger(output: MultiOutput([ConsoleOutput(), collector]));
  /// ```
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
  /// `pinocchio.currentRoute` (shown as the `route:` line in snapshots).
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

  /// Checks if a widget type is interactive (built-in + custom).
  bool isInteractiveWidgetType(Type type) {
    return _isBuiltInInteractiveWidget(type) ||
        (isInteractiveWidget?.call(type) ?? false);
  }

  /// Returns whether traversal should stop at the given widget type.
  bool shouldStopAtType(Type type) {
    if (_isBuiltInStopWidget(type)) {
      return true;
    } else if (shouldStopTraversal != null) {
      return shouldStopTraversal!(type);
    } else {
      return false;
    }
  }

  /// Extracts text from a widget (built-in + custom).
  String? extractTextFromWidget(Element element) {
    final builtInText = _extractBuiltInText(element.widget);
    return builtInText ?? extractText?.call(element);
  }

  // Built-in Flutter widget support

  static bool _isBuiltInInteractiveWidget(Type type) {
    return type == Checkbox ||
        type == CheckboxListTile ||
        type == DropdownButton ||
        type == DropdownButtonFormField ||
        type == ElevatedButton ||
        type == FilledButton ||
        type == FloatingActionButton ||
        type == GestureDetector ||
        type == IconButton ||
        type == InkWell ||
        type == OutlinedButton ||
        type == PopupMenuButton ||
        type == Radio ||
        type == RadioListTile ||
        type == Slider ||
        type == Switch ||
        type == SwitchListTile ||
        type == TextButton ||
        type == TextField ||
        type == TextFormField ||
        type == ButtonStyleButton;
  }

  static bool _isBuiltInStopWidget(Type type) {
    return (type != GestureDetector && type != InkWell) &&
        (_isBuiltInInteractiveWidget(type) || type == Text);
  }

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
