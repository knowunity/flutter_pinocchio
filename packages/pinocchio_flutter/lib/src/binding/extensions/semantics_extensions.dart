// Semantics flag reads use the deprecated-but-functional hasFlag API; the
// replacement (SemanticsFlags + Tristate) isn't publicly exported in this SDK.
// ignore_for_file: deprecated_member_use
import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_configuration.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_names.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';
import 'package:pinocchio_flutter/src/binding/register_extension_internal.dart';
import 'package:pinocchio_flutter/src/services/log_store.dart';
import 'package:pinocchio_flutter/src/services/semantics_keys.dart';

/// Held for the session so semantics stay generated across calls (re-enabling +
/// pumping a frame on every call would be slow). Shared by `snapshot` and
/// `semanticsAction`.
SemanticsHandle? _semanticsHandle;

/// Most log lines returned by one `pinocchio.snapshot` call. The server only
/// needs the count (which comes from the cursor); the lines are a bounded
/// preview, since settle polls the snapshot several times per action.
const _maxSnapshotLogLines = 50;

/// Registers the semantics `pinocchio.*` extensions on the binding:
///
/// - `pinocchio.snapshot` — everything the server needs to render one action
///   result, in one call: the semantics tree (roles, labels, values, states,
///   actions, hierarchy) with `ValueKey`s attached to their nodes, the current
///   route, and the log lines added since the `logsSince` cursor.
/// - `pinocchio.semanticsAction` — dispatches a [SemanticsAction] on a node by
///   id (ids come from `snapshot` trees), powering uid-first taps.
///
/// These are pure-Flutter (no app dependencies), so they live in the binding.
void registerSemanticsExtensions({
  required PinocchioConfiguration configuration,
  required LogStore? Function() logStoreProvider,
}) {
  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.snapshot,
    callback: (params) async {
      final logsSince = params['logsSince'];
      final since = logsSince == null ? null : int.tryParse(logsSince);
      if (logsSince != null && since == null) {
        return const PinocchioExtensionResult.invalidParams(
          'logsSince must be an int',
        );
      }

      await ensureSemanticsFrame();
      final binding = WidgetsBinding.instance;
      final dpr = binding.platformDispatcher.views.first.devicePixelRatio;
      final logStore = logStoreProvider();
      return PinocchioExtensionResult.success({
        'tree': describeCurrentSemanticsTree(
          dpr: dpr,
          keys: collectSemanticsKeys(binding.rootElement),
        ),
        // Null when no resolver is configured — the server omits the route.
        'route': configuration.currentRoute?.call(),
        // The engine sends no frames while the app is hidden/backgrounded, so
        // the UI (and this tree) won't change until it is visible again.
        if (!binding.framesEnabled) 'framesPaused': true,
        if (logStore != null)
          'logs': {
            'cursor': logStore.cursor,
            // No cursor yet → the caller is baselining; send no backlog.
            'lines': since == null
                ? const <String>[]
                : logStore.since(since, limit: _maxSnapshotLogLines),
          },
      });
    },
  );

  _registerSemanticsAction();
}

/// Upper bound on waiting for a frame before reading the semantics tree.
/// Normally a frame lands within a few ms; the cap keeps a stalled engine
/// from hanging the extension call.
const _frameTimeout = Duration(seconds: 1);

/// Makes sure the semantics tree is built and current before it is read.
/// Shared by `pinocchio.snapshot` and `pinocchio.layoutHealth`.
///
/// Enables semantics (held for the session via [_semanticsHandle]) and forces
/// one frame if no tree exists yet. After that it only waits when a frame is
/// already pending (e.g. right after a tap); otherwise the tree already
/// reflects the last frame. It never requests a frame of its own then:
/// while the window is hidden or occluded the engine produces none, and the
/// wait would hang. `pinocchio.snapshot` reports that state as `framesPaused`.
Future<void> ensureSemanticsFrame() async {
  final binding = WidgetsBinding.instance;
  _semanticsHandle ??= binding.ensureSemantics();
  final hasTree =
      binding.pipelineOwner.semanticsOwner?.rootSemanticsNode != null;
  if (!hasTree) {
    binding.scheduleForcedFrame();
  } else if (!binding.hasScheduledFrame &&
      binding.schedulerPhase == SchedulerPhase.idle) {
    return;
  }
  await binding.endOfFrame.timeout(_frameTimeout, onTimeout: () {});
}

/// Describes the current semantics tree as the list of node maps the server
/// consumes (`id`, `role`, `label`, `key`, `rect`, `actions`, `children`, …)
/// — the shape `pinocchio.snapshot` emits. Returns empty when no semantics are
/// generated. Callers must have run [ensureSemanticsFrame] first.
///
/// [dpr] pre-scales rects to logical points (the root semantics transform maps
/// to physical pixels). [keys] maps node ids to `ValueKey`s (see
/// [collectSemanticsKeys]). Shared with `pinocchio.layoutHealth` for uid
/// tagging and off-screen detection.
List<Map<String, dynamic>> describeCurrentSemanticsTree({
  double dpr = 1.0,
  Map<int, String> keys = const {},
}) {
  final root =
      WidgetsBinding.instance.pipelineOwner.semanticsOwner?.rootSemanticsNode;
  if (root == null) return const [];
  return [
    _describeSemanticsNode(
      root,
      Matrix4.identity()..scale(1.0 / dpr, 1.0 / dpr),
      keys,
    ),
  ];
}

/// `pinocchio.semanticsAction` reports *expected* failures (stale id,
/// unsupported action) as a **successful** RPC whose body is
/// `{status: "Error", message}` — the server's `FastTargeting.semAction`
/// inspects `status` and its stale-recovery greps the `message` for "stale".
/// The registration helper keeps a `status` the callback sets, so these come
/// back as success results with an explicit `status: "Error"`.
void _registerSemanticsAction() {
  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.semanticsAction,
    callback: (params) async {
      PinocchioExtensionResult fail(String message) =>
          PinocchioExtensionResult.success({
            'status': 'Error',
            'message': message,
          });

      final id = int.tryParse(params['id'] ?? '');
      if (id == null) {
        return fail('Missing or invalid required parameter: id (int)');
      }

      const actions = <String, SemanticsAction>{
        'tap': SemanticsAction.tap,
        'longPress': SemanticsAction.longPress,
        'setText': SemanticsAction.setText,
        'showOnScreen': SemanticsAction.showOnScreen,
        'focus': SemanticsAction.focus,
        'scrollUp': SemanticsAction.scrollUp,
        'scrollDown': SemanticsAction.scrollDown,
        'scrollLeft': SemanticsAction.scrollLeft,
        'scrollRight': SemanticsAction.scrollRight,
      };

      final actionName = params['action'] ?? '(missing)';
      final action = actions[actionName];
      if (action == null) {
        return fail(
          'Unknown action "$actionName" — valid actions: '
          '${actions.keys.join(', ')}',
        );
      }

      final text = params['text'];
      if (action == SemanticsAction.setText && text == null) {
        return fail('Missing required parameter for setText: text');
      }

      final binding = WidgetsBinding.instance;
      _semanticsHandle ??= binding.ensureSemantics();
      final semanticsOwner = binding.pipelineOwner.semanticsOwner;
      if (semanticsOwner == null) {
        return fail('No semantics owner found');
      }

      final root = semanticsOwner.rootSemanticsNode;
      final node = root == null ? null : _findSemanticsNode(root, id);
      if (node == null) {
        return fail(
          'no semantics node with id $id (stale snapshot — re-fetch the tree)',
        );
      }

      semanticsOwner.performAction(
        id,
        action,
        action == SemanticsAction.setText ? text : null,
      );

      return PinocchioExtensionResult.success({'id': id, 'action': actionName});
    },
  );
}

/// Describes a semantics subtree as the JSON map shape the server consumes.
///
/// Exposed for testing the role/state/action/rect mapping without a live VM
/// service (the `pinocchio.snapshot` extension can only be invoked over the
/// VM service). [dpr] mirrors the device-pixel-ratio pre-scale the extension
/// applies so emitted rects are logical points.
@visibleForTesting
Map<String, dynamic> describeSemanticsNodeForTest(
  SemanticsNode node, {
  double dpr = 1.0,
  Map<int, String> keys = const {},
}) => _describeSemanticsNode(
  node,
  Matrix4.identity()..scale(1.0 / dpr, 1.0 / dpr),
  keys,
);

SemanticsNode? _findSemanticsNode(SemanticsNode node, int id) {
  if (node.id == id) return node;
  SemanticsNode? found;
  node.visitChildren((child) {
    found = _findSemanticsNode(child, id);
    return found == null;
  });
  return found;
}

Map<String, dynamic> _describeSemanticsNode(
  SemanticsNode node,
  Matrix4 inherited,
  Map<int, String> keys,
) {
  final transform = node.transform == null
      ? inherited
      : (inherited.clone()..multiply(node.transform!));
  final data = node.getSemanticsData();

  final children = <Map<String, dynamic>>[];
  node.visitChildren((child) {
    children.add(_describeSemanticsNode(child, transform, keys));
    return true;
  });

  final rect = MatrixUtils.transformRect(transform, node.rect);
  final states = _semanticsStates(data);
  final actions = _semanticsActions(data);

  return <String, dynamic>{
    'id': node.id,
    'role': _semanticsRole(data),
    // `hidden` marks nodes the framework excludes from a11y traversal —
    // notably items scrolled outside a scrollable's viewport. layoutHealth
    // uses it to tell "scrolled away (expected)" from "positioned off-screen
    // (a bug)". Kept off the `state` list so the snapshot grammar is unchanged.
    if (data.hasFlag(SemanticsFlag.isHidden)) 'hidden': true,
    if (data.identifier.isNotEmpty) 'identifier': data.identifier,
    'key': ?keys[node.id],
    if (data.label.isNotEmpty) 'label': data.label,
    if (data.value.isNotEmpty) 'value': data.value,
    if (data.hint.isNotEmpty) 'hint': data.hint,
    if (states.isNotEmpty) 'state': states,
    if (actions.isNotEmpty) 'actions': actions,
    'rect': [
      rect.left.round(),
      rect.top.round(),
      rect.width.round(),
      rect.height.round(),
    ],
    if (children.isNotEmpty) 'children': children,
  };
}

String _semanticsRole(SemanticsData d) {
  if (d.hasFlag(SemanticsFlag.isTextField)) return 'textField';
  if (d.hasFlag(SemanticsFlag.isButton)) return 'button';
  if (d.hasFlag(SemanticsFlag.isLink)) return 'link';
  if (d.hasFlag(SemanticsFlag.isHeader)) return 'header';
  if (d.hasFlag(SemanticsFlag.isImage)) return 'image';
  if (d.hasFlag(SemanticsFlag.isSlider)) return 'slider';
  if (d.hasFlag(SemanticsFlag.hasToggledState)) return 'switch';
  if (d.hasFlag(SemanticsFlag.hasCheckedState)) {
    return d.hasFlag(SemanticsFlag.isInMutuallyExclusiveGroup)
        ? 'radio'
        : 'checkbox';
  }
  if (d.hasAction(SemanticsAction.tap)) return 'tappable';
  if (d.label.isNotEmpty) return 'text';
  return 'group';
}

List<String> _semanticsStates(SemanticsData d) {
  return [
    if (d.hasFlag(SemanticsFlag.hasEnabledState) &&
        !d.hasFlag(SemanticsFlag.isEnabled))
      'disabled',
    if (d.hasFlag(SemanticsFlag.isChecked)) 'checked',
    if (d.hasFlag(SemanticsFlag.isSelected)) 'selected',
    if (d.hasFlag(SemanticsFlag.isToggled)) 'on',
    if (d.hasFlag(SemanticsFlag.isFocused)) 'focused',
    if (d.hasFlag(SemanticsFlag.isObscured)) 'obscured',
    if (d.hasFlag(SemanticsFlag.isReadOnly)) 'readonly',
  ];
}

List<String> _semanticsActions(SemanticsData d) {
  return [
    if (d.hasAction(SemanticsAction.tap)) 'tap',
    if (d.hasAction(SemanticsAction.longPress)) 'longPress',
    if (d.hasAction(SemanticsAction.scrollUp) ||
        d.hasAction(SemanticsAction.scrollDown))
      'scrollV',
    if (d.hasAction(SemanticsAction.scrollLeft) ||
        d.hasAction(SemanticsAction.scrollRight))
      'scrollH',
    // The directions themselves: which way a list can still move tells the
    // server whether it is scrolled away from its start.
    if (d.hasAction(SemanticsAction.scrollUp)) 'scrollUp',
    if (d.hasAction(SemanticsAction.scrollDown)) 'scrollDown',
    if (d.hasAction(SemanticsAction.scrollLeft)) 'scrollLeft',
    if (d.hasAction(SemanticsAction.scrollRight)) 'scrollRight',
    if (d.hasAction(SemanticsAction.increase) ||
        d.hasAction(SemanticsAction.decrease))
      'adjust',
    if (d.hasAction(SemanticsAction.setText)) 'setText',
  ];
}
