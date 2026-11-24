/// Names of the built-in service extensions the binding registers, without
/// the `ext.flutter.` prefix.
///
/// The server keeps its own copy of these names in
/// `pinocchio_mcp/lib/src/vm_service/pinocchio_extensions.dart`; its
/// `test/extension_names_parity_test.dart` fails if the two lists differ.
abstract final class PinocchioExtensionNames {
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
}
