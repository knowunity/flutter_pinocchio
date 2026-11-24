/// Names of the built-in service extensions registered by the
/// `pinocchio_flutter` binding, without the [prefix].
///
/// The binding keeps its own copy of these names in
/// `pinocchio_flutter/lib/src/binding/pinocchio_extension_names.dart`;
/// `test/extension_names_parity_test.dart` fails if the two lists differ.
abstract final class PinocchioExtensions {
  /// Prefix the VM service puts in front of every extension name.
  static const prefix = 'ext.flutter.';

  static const getVersion = 'pinocchio.getVersion';
  static const listExtensions = 'pinocchio.listExtensions';
  static const interactiveElements = 'pinocchio.interactiveElements';
  static const getLogs = 'pinocchio.getLogs';
  static const tap = 'pinocchio.tap';
  static const doubleTap = 'pinocchio.doubleTap';
  static const longPress = 'pinocchio.longPress';
  static const swipe = 'pinocchio.swipe';
  static const pinchZoom = 'pinocchio.pinchZoom';
  static const scrollTo = 'pinocchio.scrollTo';
  static const enterText = 'pinocchio.enterText';
  static const pressBackButton = 'pinocchio.pressBackButton';
  static const currentRoute = 'pinocchio.currentRoute';
  static const openDeepLink = 'pinocchio.openDeepLink';
  static const semanticsTree = 'pinocchio.semanticsTree';
  static const semanticsAction = 'pinocchio.semanticsAction';
  static const layoutHealth = 'pinocchio.layoutHealth';
  static const takeScreenshots = 'pinocchio.takeScreenshots';
  static const startScreencast = 'pinocchio.startScreencast';
  static const stopScreencast = 'pinocchio.stopScreencast';

  /// Every built-in extension name.
  static const all = [
    getVersion,
    listExtensions,
    interactiveElements,
    getLogs,
    tap,
    doubleTap,
    longPress,
    swipe,
    pinchZoom,
    scrollTo,
    enterText,
    pressBackButton,
    currentRoute,
    openDeepLink,
    semanticsTree,
    semanticsAction,
    layoutHealth,
    takeScreenshots,
    startScreencast,
    stopScreencast,
  ];
}

/// Semantics identifier an app puts on a genuinely long blocking load
/// (`Semantics(identifier: 'loading', label: ...)`).
///
/// When a snapshot contains it, the action result nudges the agent toward
/// `wait_for_not`. Apps type this literal themselves — see the "Loading
/// markers" section of `docs/APP_SETUP.md`.
const loadingIdentifier = 'loading';
