import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:pinocchio_flutter/src/binding/extensions/gesture_extensions.dart';
import 'package:pinocchio_flutter/src/binding/extensions/info_extensions.dart';
import 'package:pinocchio_flutter/src/binding/extensions/layout_health_extension.dart';
import 'package:pinocchio_flutter/src/binding/extensions/media_extensions.dart';
import 'package:pinocchio_flutter/src/binding/extensions/navigation_extensions.dart';
import 'package:pinocchio_flutter/src/binding/extensions/semantics_extensions.dart';
import 'package:pinocchio_flutter/src/binding/extensions/text_extensions.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_configuration.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_names.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';
import 'package:pinocchio_flutter/src/binding/register_extension_internal.dart';
import 'package:pinocchio_flutter/src/services/create_screencast_server.dart';
import 'package:pinocchio_flutter/src/services/element_tree_finder.dart';
import 'package:pinocchio_flutter/src/services/gesture_dispatcher.dart';
import 'package:pinocchio_flutter/src/services/layout_error_sink.dart';
import 'package:pinocchio_flutter/src/services/log_store.dart';
import 'package:pinocchio_flutter/src/services/screencast_server.dart';
import 'package:pinocchio_flutter/src/services/screencast_service.dart';
import 'package:pinocchio_flutter/src/services/screenshot_service.dart';
import 'package:pinocchio_flutter/src/services/scroll_simulator.dart';
import 'package:pinocchio_flutter/src/services/text_input_simulator.dart';
import 'package:pinocchio_flutter/src/services/widget_finder.dart';

/// A custom binding that extends Flutter's default binding to provide
/// integration points for the Pinocchio MCP.
class PinocchioBinding extends WidgetsFlutterBinding {
  /// Creates and initializes the binding with the given configuration.
  ///
  /// Returns the singleton instance of [PinocchioBinding].
  static PinocchioBinding ensureInitialized([
    PinocchioConfiguration configuration = const PinocchioConfiguration(),
  ]) {
    if (_instance == null) {
      PinocchioBinding._(configuration);
    }
    return instance;
  }

  /// The singleton instance of [PinocchioBinding].
  static PinocchioBinding get instance => BindingBase.checkInstance(_instance);
  static PinocchioBinding? _instance;

  PinocchioBinding._(this.configuration);

  /// Configuration for the Pinocchio extensions.
  final PinocchioConfiguration configuration;

  // Service instances
  late final ElementTreeFinder _elementTreeFinder;
  late final GestureDispatcher _gestureDispatcher;
  LogStore? _logStore;
  late final ScreenshotService _screenshotService;
  late final ScrollSimulator _scrollSimulator;
  late final TextInputSimulator _textInputSimulator;
  late final ScreencastServer _screencastServer;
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
    _elementTreeFinder = ElementTreeFinder(configuration);
    _gestureDispatcher = GestureDispatcher();
    _screenshotService = ScreenshotService(
      maxScreenshotSize: configuration.maxScreenshotSize,
    );
    _screencastServer = createScreencastServer(
      screencastServiceFactory: ({Size? maxSize}) =>
          ScreencastService(maxSize: maxSize),
      viewportSizeProvider: () {
        final renderView = renderViews.firstOrNull;
        return renderView?.flutterView.physicalSize ?? Size.zero;
      },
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

    registerInfoExtensions(
      elementTreeFinder: _elementTreeFinder,
      logStoreProvider: () => _logStore,
    );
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
    registerMediaExtensions(
      screenshotService: _screenshotService,
      screencastServer: _screencastServer,
    );
    registerSemanticsExtensions();
    registerLayoutHealthExtension(_layoutErrorSink);
    registerNavigationExtensions(configuration: configuration);

    // pressBackButton stays inline because it calls handlePopRoute(), which
    // is an instance method on the binding itself.
    registerInternalPinocchioExtension(
      name: PinocchioExtensionNames.pressBackButton,
      callback: (params) async {
        // This acts like a normal, non-predictive back.
        // For details, see https://github.com/flutter/flutter/blob/main/packages/flutter/lib/src/widgets/binding.dart#L1196
        final didPop = await handlePopRoute();
        return PinocchioExtensionResult.success({
          'didPop': didPop,
          'message': didPop
              ? 'Back button pressed, route was popped'
              : 'Back button pressed, no route to pop (app may exit)',
        });
      },
    );
  }

  @override
  Future<void> reassembleApplication() async {
    _logStore?.clear();
    _layoutErrorSink.clear();
    await _screencastServer.stopScreencast();
    return super.reassembleApplication();
  }
}
