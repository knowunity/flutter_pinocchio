import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:pinocchio_flutter/src/binding/extensions/gesture_extensions.dart';
import 'package:pinocchio_flutter/src/binding/extensions/info_extensions.dart';
import 'package:pinocchio_flutter/src/binding/extensions/layout_health_extension.dart';
import 'package:pinocchio_flutter/src/binding/extensions/media_extensions.dart';
import 'package:pinocchio_flutter/src/binding/extensions/navigation_extensions.dart';
import 'package:pinocchio_flutter/src/binding/extensions/semantics_extensions.dart';
import 'package:pinocchio_flutter/src/binding/extensions/text_extensions.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_configuration.dart';
import 'package:pinocchio_flutter/src/services/gesture_dispatcher.dart';
import 'package:pinocchio_flutter/src/services/layout_error_sink.dart';
import 'package:pinocchio_flutter/src/services/log_store.dart';
import 'package:pinocchio_flutter/src/services/screenshot_service.dart';
import 'package:pinocchio_flutter/src/services/scroll_simulator.dart';
import 'package:pinocchio_flutter/src/services/text_input_simulator.dart';
import 'package:pinocchio_flutter/src/services/widget_finder.dart';

/// A custom binding that extends Flutter's default binding to provide
/// integration points for the Pinocchio MCP.
///
/// To combine Pinocchio with another binding, use [PinocchioBindingMixin]
/// instead.
class PinocchioBinding extends WidgetsFlutterBinding
    with PinocchioBindingMixin {
  PinocchioBinding._(this.configuration);

  @override
  final PinocchioConfiguration configuration;

  /// Creates and initializes the binding with the given configuration.
  ///
  /// Returns the singleton instance of [PinocchioBinding].
  static PinocchioBinding ensureInitialized([
    PinocchioConfiguration configuration = const PinocchioConfiguration(),
  ]) {
    return PinocchioBindingMixin.ensureInitialized(
      () => PinocchioBinding._(configuration),
    );
  }

  /// The singleton instance of [PinocchioBinding].
  ///
  /// Throws if the installed binding is not a [PinocchioBinding]. Use
  /// [PinocchioBindingMixin.instance] to also reach a custom binding that
  /// mixes in [PinocchioBindingMixin].
  static PinocchioBinding get instance {
    final binding = PinocchioBindingMixin.instance;
    if (binding is PinocchioBinding) return binding;
    throw FlutterError(
      'The installed binding is ${binding.runtimeType}, not PinocchioBinding. '
      'Use PinocchioBindingMixin.instance to reach a combined binding.',
    );
  }
}

/// Adds the Pinocchio MCP integration points to a [WidgetsBinding].
///
/// Use this to combine Pinocchio with another binding, since Flutter allows
/// only one binding per app:
///
/// ```dart
/// class AppBinding extends WidgetsFlutterBinding
///     with OtherBindingMixin, PinocchioBindingMixin {
///   AppBinding(this.configuration);
///
///   @override
///   final PinocchioConfiguration configuration;
/// }
///
/// void main() {
///   if (kDebugMode) {
///     PinocchioBindingMixin.ensureInitialized(
///       () => AppBinding(const PinocchioConfiguration()),
///     );
///   } else {
///     WidgetsFlutterBinding.ensureInitialized();
///   }
///   runApp(const MyApp());
/// }
/// ```
mixin PinocchioBindingMixin
    on
        BindingBase,
        GestureBinding,
        SchedulerBinding,
        ServicesBinding,
        PaintingBinding,
        SemanticsBinding,
        RendererBinding,
        WidgetsBinding {
  /// Creates the binding with [create], or returns it if it already exists.
  ///
  /// Throws if a different [WidgetsBinding] is already installed, because
  /// Flutter allows only one binding per app. [create] is not called then.
  static T ensureInitialized<T extends PinocchioBindingMixin>(
    T Function() create,
  ) {
    final existing = _existingWidgetsBinding();
    if (existing == null) return create();
    if (existing is T) return existing;
    final error = FlutterError.fromParts([
      ErrorSummary(
        'Cannot initialize $T: a ${existing.runtimeType} is already '
        'installed as the WidgetsBinding.',
      ),
      ErrorDescription('Flutter allows only one WidgetsBinding per app.'),
      ErrorHint(
        'Initialize Pinocchio before anything else creates a binding. To '
        'combine Pinocchio with another binding, create one binding class '
        'that mixes in both, and initialize that one.',
      ),
    ]);
    // Error handlers around main() can swallow the throw, so print it too.
    debugPrint(error.message);
    throw error;
  }

  static WidgetsBinding? _existingWidgetsBinding() {
    try {
      return WidgetsBinding.instance;
    } catch (_) {
      return null;
    }
  }

  /// The singleton instance of [PinocchioBindingMixin].
  static PinocchioBindingMixin get instance =>
      BindingBase.checkInstance(_instance);
  static PinocchioBindingMixin? _instance;

  /// Configuration for the Pinocchio extensions. Override it in the binding
  /// class that mixes this in.
  PinocchioConfiguration get configuration => const PinocchioConfiguration();

  // Service instances
  late final GestureDispatcher _gestureDispatcher;
  LogStore? _logStore;
  late final ScreenshotService _screenshotService;
  late final ScrollSimulator _scrollSimulator;
  late final TextInputSimulator _textInputSimulator;
  late final WidgetFinder _widgetFinder;

  /// Captures framework-reported overflow for `pinocchio.layoutHealth`. Chains
  /// `FlutterError.onError` early (in [initInstances]) so it sees errors from
  /// the first frame on.
  final LayoutErrorSink _layoutErrorSink = LayoutErrorSink();

  @override
  void initInstances() {
    super.initInstances();
    _instance = this;

    // Chain the layout-error tee after super has set Flutter's default handler,
    // so the default behaviour is preserved and errors are never swallowed.
    _layoutErrorSink.install();

    _widgetFinder = WidgetFinder();
    _gestureDispatcher = GestureDispatcher();
    _screenshotService = ScreenshotService(
      maxScreenshotSize: configuration.maxScreenshotSize,
    );
    _scrollSimulator = ScrollSimulator(_gestureDispatcher, _widgetFinder);
    _textInputSimulator = TextInputSimulator(_widgetFinder);

    if (configuration.logCollector != null) {
      _logStore = LogStore();
      configuration.logCollector!.start(_logStore!.add);
    }
  }

  @override
  void initServiceExtensions() {
    super.initServiceExtensions();

    registerInfoExtensions(logStoreProvider: () => _logStore);
    registerGestureExtensions(
      gestureDispatcher: _gestureDispatcher,
      widgetFinder: _widgetFinder,
      scrollSimulator: _scrollSimulator,
      configuration: configuration,
    );
    registerTextExtensions(
      textInputSimulator: _textInputSimulator,
      configuration: configuration,
    );
    registerMediaExtensions(screenshotService: _screenshotService);
    registerSemanticsExtensions(
      configuration: configuration,
      logStoreProvider: () => _logStore,
    );
    registerLayoutHealthExtension(_layoutErrorSink);
    registerOpenDeepLinkExtension(configuration: configuration);

    registerPressBackButtonExtension(handlePopRoute: handlePopRoute);
  }

  @override
  Future<void> reassembleApplication() async {
    _logStore?.clear();
    _layoutErrorSink.clear();
    return super.reassembleApplication();
  }
}
