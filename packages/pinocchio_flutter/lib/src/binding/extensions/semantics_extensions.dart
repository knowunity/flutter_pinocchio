// Semantics flag reads use the deprecated-but-functional hasFlag API; the
// replacement (SemanticsFlags + Tristate) isn't publicly exported in this SDK.
// ignore_for_file: deprecated_member_use
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';
import 'package:pinocchio_flutter/src/binding/register_extension_internal.dart';

/// Held for the session so semantics stay generated across calls (re-enabling +
/// pumping a frame on every call would be slow). Shared by `semanticsTree` and
/// `semanticsAction`.
SemanticsHandle? _semanticsHandle;

/// Registers the semantics `pinocchio.*` extensions on the binding:
///
/// - `pinocchio.semanticsTree` — the accessibility model (roles, labels,
///   values, states, actions, hierarchy) as a richer "what is on screen"
///   description than the flat interactive-element list.
/// - `pinocchio.semanticsAction` — dispatches a [SemanticsAction] on a node by
///   id (ids come from `semanticsTree` snapshots), powering uid-first taps.
///
/// These are pure-Flutter (no app dependencies), so they live in the binding.
void registerSemanticsExtensions() {
  // Returns the SEMANTICS tree. Force-enables semantics and waits a frame so
  // the tree is built before reading it.
  registerInternalPinocchioExtension(
    name: 'pinocchio.semanticsTree',
    callback: (params) async {
      await ensureSemanticsFrame();
      final dpr = WidgetsBinding
          .instance
          .platformDispatcher
          .views
          .first
          .devicePixelRatio;
      return PinocchioExtensionResult.success({
        'tree': describeCurrentSemanticsTree(dpr: dpr),
      });
    },
  );

  _registerSemanticsAction();
}

/// Force-enables semantics (held for the session via [_semanticsHandle]) and
/// awaits a frame so the tree is built before it is read. Shared by
/// `pinocchio.semanticsTree` and `pinocchio.layoutHealth`.
Future<void> ensureSemanticsFrame() async {
  final binding = WidgetsBinding.instance;
  _semanticsHandle ??= binding.ensureSemantics();
  binding.ensureVisualUpdate();
  await binding.endOfFrame;
}

/// Describes the current semantics tree as the list of node maps the server
/// consumes (`id`, `role`, `label`, `rect`, `actions`, `children`, …) — the
/// same shape `pinocchio.semanticsTree` emits. Returns empty when no semantics
/// are generated. Callers must have run [ensureSemanticsFrame] first.
///
/// [dpr] pre-scales rects to logical points (the root semantics transform maps
/// to physical pixels). Shared with `pinocchio.layoutHealth` for uid tagging
/// and off-screen detection.
List<Map<String, dynamic>> describeCurrentSemanticsTree({double dpr = 1.0}) {
  final root =
      WidgetsBinding.instance.pipelineOwner.semanticsOwner?.rootSemanticsNode;
  if (root == null) return const [];
  return [
    _describeSemanticsNode(
      root,
      Matrix4.identity()..scale(1.0 / dpr, 1.0 / dpr),
    ),
  ];
}

/// `pinocchio.semanticsAction` is registered directly via
/// [developer.registerExtension] rather than through
/// [registerInternalPinocchioExtension], because its contract requires
/// *expected* failures (stale id, unsupported action) to come back as a
/// **successful** RPC whose body is `{status: "Error", message}` — the server's
/// `FastTargeting.semAction` inspects `status` and its stale-recovery greps the
/// `message` for "stale". The internal helper unconditionally stamps
/// `status: "Success"` onto every success result and maps errors to RPC errors
/// (whose detail the transport swallows), so neither of its paths can express
/// this contract.
void _registerSemanticsAction() {
  developer.registerExtension('ext.flutter.pinocchio.semanticsAction', (
    method,
    params,
  ) async {
    developer.ServiceExtensionResponse fail(String message) =>
        developer.ServiceExtensionResponse.result(
          jsonEncode({'status': 'Error', 'message': message}),
        );
    try {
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

      return developer.ServiceExtensionResponse.result(
        jsonEncode({'status': 'Success', 'id': id, 'action': actionName}),
      );
    } catch (e) {
      return developer.ServiceExtensionResponse.error(-32000, e.toString());
    }
  });
}

/// Describes a semantics subtree as the JSON map shape the server consumes.
///
/// Exposed for testing the role/state/action/rect mapping without a live VM
/// service (the `pinocchio.semanticsTree` extension can only be invoked over
/// the VM service). [dpr] mirrors the device-pixel-ratio pre-scale the
/// extension applies so emitted rects are logical points.
@visibleForTesting
Map<String, dynamic> describeSemanticsNodeForTest(
  SemanticsNode node, {
  double dpr = 1.0,
}) => _describeSemanticsNode(
  node,
  Matrix4.identity()..scale(1.0 / dpr, 1.0 / dpr),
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
) {
  final transform = node.transform == null
      ? inherited
      : (inherited.clone()..multiply(node.transform!));
  final data = node.getSemanticsData();

  final children = <Map<String, dynamic>>[];
  node.visitChildren((child) {
    children.add(_describeSemanticsNode(child, transform));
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
    if (d.hasAction(SemanticsAction.increase) ||
        d.hasAction(SemanticsAction.decrease))
      'adjust',
    if (d.hasAction(SemanticsAction.setText)) 'setText',
  ];
}
