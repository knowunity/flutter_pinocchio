import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The most a keyed widget and its semantics node may differ in area (either
/// way) before the key is dropped. Stops a keyed decorative box from tagging
/// the page-level node its (empty) content would otherwise fall back to.
const _maxAreaRatio = 4.0;

/// Maps semantics node ids to the `ValueKey<String>` of the widget that owns
/// them, so the snapshot can show `#key` next to each node.
///
/// Matching is structural, via the render tree, not by position. In order:
/// 1. the keyed widget's render object produced a node itself;
/// 2. exactly one actionable node below it (a key on a `Padding` around a
///    button, or a field next to its non-actionable helper text);
/// 3. the nearest node above it, if nothing below has a node, or if that
///    node is actionable (a key on a `Text` inside a button, or a field whose
///    semantics merged into its list item);
/// 4. the single node below it.
///
/// A key is dropped when several actionable nodes sit below it (ambiguous,
/// e.g. a `Column` of buttons) or the chosen node's bounds don't line up with
/// the widget's. When several keys land on one node, the innermost widget's
/// key wins.
///
/// Reads `RenderObject.debugSemantics`, which works in debug and profile
/// builds (the only builds with a VM service). Callers must have built a
/// semantics frame first.
Map<int, String> collectSemanticsKeys(Element? root) {
  final keys = <int, String>{};
  if (root == null) return keys;

  void visit(Element element) {
    final key = element.widget.key;
    if (key is ValueKey<String>) {
      final renderObject = element.renderObject;
      if (renderObject != null && renderObject.attached) {
        final node = _semanticsNodeFor(renderObject);
        if (node != null && _boundsAgree(renderObject, node.$2)) {
          // Pre-order walk: a later (inner) key overwrites an outer one.
          keys[node.$1.id] = key.value;
        }
      }
    }
    element.visitChildren(visit);
  }

  visit(root);
  return keys;
}

/// The semantics node [renderObject]'s widget maps to, paired with the render
/// object that owns that node (used for the bounds check). Null when there is
/// no node or the match is ambiguous.
(SemanticsNode, RenderObject)? _semanticsNodeFor(RenderObject renderObject) {
  final own = renderObject.debugSemantics;
  if (own != null) return (_unmerged(own), renderObject);

  final below = <RenderObject>[];
  void collect(RenderObject child) {
    if (child.debugSemantics != null) {
      below.add(child);
    } else {
      child.visitChildrenForSemantics(collect);
    }
  }

  renderObject.visitChildrenForSemantics(collect);

  final actionable = below.where((r) => _isActionable(r.debugSemantics!));
  if (actionable.length > 1) return null;
  if (actionable.length == 1) {
    return (_unmerged(actionable.single.debugSemantics!), actionable.single);
  }

  final above = _nearestAncestorWithNode(renderObject);
  if (above != null &&
      (below.isEmpty || _isActionable(above.debugSemantics!))) {
    return (_unmerged(above.debugSemantics!), above);
  }
  if (below.length == 1) {
    return (_unmerged(below.single.debugSemantics!), below.single);
  }
  return null;
}

RenderObject? _nearestAncestorWithNode(RenderObject renderObject) {
  for (var r = renderObject.parent; r != null; r = r.parent) {
    if (r.debugSemantics != null) return r;
  }
  return null;
}

bool _isActionable(SemanticsNode node) =>
    _unmerged(node).getSemanticsData().actions != 0;

/// A node merged into its parent isn't emitted on its own; the key belongs to
/// the node that absorbed it.
SemanticsNode _unmerged(SemanticsNode node) {
  var n = node;
  while (n.isMergedIntoParent && n.parent != null) {
    n = n.parent!;
  }
  return n;
}

/// Whether the keyed widget and the node's owner cover roughly the same area:
/// one's center lies inside the other and their areas differ by at most
/// [_maxAreaRatio].
bool _boundsAgree(RenderObject widget, RenderObject owner) {
  final a = _globalBounds(widget);
  final b = _globalBounds(owner);
  if (a == null || b == null) return false;
  final areaA = a.width * a.height;
  final areaB = b.width * b.height;
  if (areaA <= 0 || areaB <= 0) return false;
  final ratio = areaA > areaB ? areaA / areaB : areaB / areaA;
  if (ratio > _maxAreaRatio) return false;
  return a.contains(b.center) || b.contains(a.center);
}

Rect? _globalBounds(RenderObject r) {
  try {
    return MatrixUtils.transformRect(r.getTransformTo(null), r.semanticBounds);
  } catch (_) {
    // Not laid out yet, or detached mid-frame.
    return null;
  }
}
