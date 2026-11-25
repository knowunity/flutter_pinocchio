import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:pinocchio_flutter/src/binding/extensions/semantics_extensions.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_names.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';
import 'package:pinocchio_flutter/src/binding/register_extension_internal.dart';
import 'package:pinocchio_flutter/src/services/layout_error_sink.dart';

/// A single layout/visual defect detected on the current screen, tied back to a
/// semantics `uid` where one can be matched by rect.
@immutable
class LayoutIssue {
  const LayoutIssue({
    required this.type,
    required this.detail,
    required this.severity,
    this.uid,
    this.role,
    this.label,
    this.rect,
    this.method,
  });

  /// One of: `crashed`, `overflow`, `offscreen`, `clipped`, `zerosize`,
  /// `truncated`, `overlap`.
  final String type;
  final String detail;

  /// `high` or `medium`.
  final String severity;

  /// Semantics node id of the offending element, when one matches by rect.
  final int? uid;
  final String? role;
  final String? label;

  /// Global logical rect `[left, top, width, height]`, when known.
  final List<int>? rect;

  /// For `truncated`: how truncation was determined (e.g.
  /// `didExceedMaxLines`).
  final String? method;

  Map<String, dynamic> toJson() => {
    'type': type,
    if (uid != null) 'uid': uid,
    if (role != null) 'role': role,
    if (label != null && label!.isNotEmpty) 'label': label,
    if (rect != null) 'rect': rect,
    'detail': detail,
    'severity': severity,
    if (method != null) 'method': method,
  };
}

/// Registers `pinocchio.layoutHealth` — an on-demand render-tree walk that
/// returns a structured `{issues, counts}` report of layout/visual defects on
/// the current screen, each tied to a uid where possible. On-demand (not
/// per-action) because it is a heavier walk and verification is a deliberate
/// step.
///
/// [errorSink] supplies overflow the framework already reported (harvested, not
/// recomputed). It must be installed by the binding before any frame.
void registerLayoutHealthExtension(LayoutErrorSink errorSink) {
  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.layoutHealth,
    callback: (params) async {
      final includeOverlap = params['include_overlap'] == 'true';
      final binding = WidgetsBinding.instance;
      // Reuse the semantics path's force-enable + frame so the semantics rects
      // (used for uid tagging and off-screen) are current.
      await ensureSemanticsFrame();
      final view = binding.platformDispatcher.views.first;
      final dpr = view.devicePixelRatio;
      final viewSize = view.physicalSize / dpr;
      final root = binding.renderViews.isEmpty
          ? null
          : binding.renderViews.first;

      final result = collectLayoutIssues(
        root: root,
        semantics: describeCurrentSemanticsTree(dpr: dpr),
        viewSize: viewSize,
        overflowErrors: errorSink.drain(),
        includeOverlap: includeOverlap,
      );

      return PinocchioExtensionResult.success({
        'issues': [for (final i in result.issues) i.toJson()],
        'counts': countByType(result.issues),
        'checked': result.checked,
      });
    },
  );
}

/// Issue types reported in `counts` (always present, zero when none found).
/// `overlap` is only ever populated when `include_overlap` is set; its key is
/// always present so the count shape is stable for consumers.
const _issueTypes = [
  'crashed',
  'overflow',
  'offscreen',
  'clipped',
  'zerosize',
  'truncated',
  'overlap',
];

/// Output ordering: crashed first (the screen is broken regardless of anything
/// else), then by descending real-world impact.
const _typeOrder = {
  'crashed': 0,
  'overflow': 1,
  'offscreen': 2,
  'clipped': 3,
  'zerosize': 4,
  'truncated': 5,
  'overlap': 6,
};

/// Tallies issues by type, including the always-present zero entries.
Map<String, int> countByType(List<LayoutIssue> issues) {
  final counts = {for (final t in _issueTypes) t: 0};
  for (final i in issues) {
    counts[i.type] = (counts[i.type] ?? 0) + 1;
  }
  return counts;
}

/// Walks the render tree + the described semantics tree and returns the layout
/// issues on the current screen. Pure (no VM service / extension plumbing) so
/// it is unit-testable from a `testWidgets` render tree.
///
/// - [root] is the root render object (a `RenderView`); null yields no
///   render-tree issues.
/// - [semantics] is the output of [describeCurrentSemanticsTree] — supplies
///   uids (matched to render boxes by rect center) and powers off-screen.
/// - [overflowErrors] are harvested framework overflow reports (see
///   [LayoutErrorSink]).
@visibleForTesting
({List<LayoutIssue> issues, int checked}) collectLayoutIssues({
  required RenderObject? root,
  required List<Map<String, dynamic>> semantics,
  required Size viewSize,
  List<CapturedLayoutError> overflowErrors = const [],
  bool includeOverlap = false,
}) {
  final nodes = _flattenSemantics(semantics);
  final issues = <LayoutIssue>[];
  var checked = 0;

  // overflow — harvested from the framework, no rect/uid available.
  for (final e in overflowErrors) {
    issues.add(
      LayoutIssue(
        type: 'overflow',
        severity: 'high',
        detail: e.isOverflow
            ? 'overflowed ${_trimNum(e.pixels!)}px ${e.direction}'
            : e.message,
      ),
    );
  }

  // off-screen — an interactive (tappable) element whose rect lies ENTIRELY
  // outside the viewport (positioned off-screen / unreachable). Two guards keep
  // this false-positive free for scrollable content: partially on-screen
  // elements are not flagged, and `hidden` nodes are skipped — the framework
  // marks items scrolled outside a scrollable's viewport hidden, so a
  // below-the-fold list item is "scrolled away (expected)", not a bug.
  for (final n in nodes) {
    if (n['hidden'] == true) continue;
    final rect = _rectOf(n);
    if (rect == null) continue;
    final actions = (n['actions'] as List?)?.cast<String>() ?? const [];
    if (!actions.contains('tap')) continue;
    final dir = _offscreenDirection(rect, viewSize);
    if (dir == null) continue;
    issues.add(
      LayoutIssue(
        type: 'offscreen',
        severity: 'high',
        uid: n['id'] as int?,
        role: n['role'] as String?,
        label: n['label'] as String?,
        rect: _rectInts(rect),
        detail: '$dir, not tappable',
      ),
    );
  }

  // Render-tree detectors (crashed, zero-size, truncated, clipped). Tie each to
  // a uid by matching its rect center to a semantics node. `clip` is the global
  // intersection of the non-scroll clip boundaries enclosing this node — see
  // [_clipRectOf] for why scroll viewports are deliberately excluded. `scrollAxis`
  // is the axis of the nearest enclosing scrollable, so clipped can suppress cuts
  // along it (an item at a carousel/list edge is expected to be clipped there).
  void visit(RenderObject node, Rect? clip, Axis? scrollAxis) {
    checked++;
    _detectRenderIssue(node, nodes, issues);
    if (clip != null) _detectClipped(node, clip, scrollAxis, nodes, issues);
    final own = _clipRectOf(node);
    final childClip = own == null
        ? clip
        : (clip == null ? own : clip.intersect(own));
    node.visitChildren(
      (child) => visit(child, childClip, _scrollAxisOf(node) ?? scrollAxis),
    );
  }

  if (root != null) visit(root, null, null);

  // overlap — heuristic and false-positive-prone, so only when explicitly
  // requested via `include_overlap`. Operates on the semantics tree (ancestry
  // + tap actions), not the render tree.
  if (includeOverlap) _detectOverlap(semantics, issues);

  issues.sort(
    (a, b) => (_typeOrder[a.type] ?? 99).compareTo(_typeOrder[b.type] ?? 99),
  );
  return (issues: issues, checked: checked);
}

void _detectRenderIssue(
  RenderObject node,
  List<Map<String, dynamic>> nodes,
  List<LayoutIssue> issues,
) {
  // crashed — a RenderErrorBox is the red/inline error widget; the screen is
  // broken. Highest severity.
  if (node is RenderErrorBox) {
    final rect = _globalRect(node);
    final tag = rect == null ? null : _tagByRect(nodes, rect);
    issues.add(
      LayoutIssue(
        type: 'crashed',
        severity: 'high',
        uid: tag?.uid,
        role: tag?.role,
        label: tag?.label,
        rect: rect == null ? null : _rectInts(rect),
        detail: node.message.split('\n').first,
      ),
    );
    return;
  }

  if (node is RenderParagraph) {
    final rect = _globalRect(node);
    final text = node.text.toPlainText(includeSemanticsLabels: false).trim();
    // truncated — the framework already cut this text by maxLines/ellipsis.
    if (node.didExceedMaxLines) {
      final tag = rect == null ? null : _tagByRect(nodes, rect);
      issues.add(
        LayoutIssue(
          type: 'truncated',
          severity: 'medium',
          uid: tag?.uid,
          role: tag?.role,
          label: tag?.label ?? text,
          rect: rect == null ? null : _rectInts(rect),
          detail: 'text truncated',
          method: 'didExceedMaxLines',
        ),
      );
    }
    // zero-size — content-bearing text collapsed to ~0 in some dimension.
    if (text.isNotEmpty && _isZeroSize(node)) {
      _addZeroSize(node, rect, nodes, issues, 'text not visible (0 size)');
    }
    return;
  }

  // zero-size — a loaded image collapsed to ~0.
  if (node is RenderImage && node.image != null && _isZeroSize(node)) {
    _addZeroSize(
      node,
      _globalRect(node),
      nodes,
      issues,
      'image not visible (0 size)',
    );
    return;
  }

  // invisible — content wrapped in a fully-transparent opacity layer. Only a
  // hidden TAP TARGET counts: an invisible button/control is a real reachability
  // bug, whereas opacity-0 decorative/animation layers (route transitions,
  // fade-in placeholders) are intentional and ubiquitous — flagging every one
  // drowns the report (observed on every real screen in the Gate-5 run).
  if (node is RenderOpacity && node.opacity < 0.01 && node.child != null) {
    final rect = _globalRect(node);
    final tag = rect == null ? null : _tappableTagByRect(nodes, rect);
    if (tag != null) {
      issues.add(
        LayoutIssue(
          type: 'zerosize',
          severity: 'medium',
          uid: tag.uid,
          role: tag.role,
          label: tag.label,
          rect: rect == null ? null : _rectInts(rect),
          detail: 'invisible (opacity ${_trimNum(node.opacity)})',
        ),
      );
    }
  }
}

void _addZeroSize(
  RenderObject node,
  Rect? rect,
  List<Map<String, dynamic>> nodes,
  List<LayoutIssue> issues,
  String detail,
) {
  final tag = rect == null ? null : _tagByRect(nodes, rect);
  issues.add(
    LayoutIssue(
      type: 'zerosize',
      severity: 'medium',
      uid: tag?.uid,
      role: tag?.role,
      label: tag?.label,
      rect: rect == null ? null : _rectInts(rect),
      detail: detail,
    ),
  );
}

bool _isZeroSize(RenderBox box) {
  if (!box.hasSize) return false;
  final s = box.size;
  return s.width < 0.5 || s.height < 0.5;
}

/// The global clip rect [node] imposes on its descendants, or null if it is not
/// an active clip.
///
/// Only **non-scroll** clips count (`ClipRect`/`RRect`/`Oval`/`Path` with
/// clipping enabled). Scroll viewports clip too, but content scrolled past a
/// viewport edge is expected — and a node fully scrolled out is marked `hidden`
/// (handled by off-screen). So a fixed clip boundary — a card, an avatar circle,
/// a constrained container — is the only thing that makes a clipped tap target a
/// real defect.
Rect? _clipRectOf(RenderObject node) {
  final behavior = switch (node) {
    RenderClipRect(:final clipBehavior) => clipBehavior,
    RenderClipRRect(:final clipBehavior) => clipBehavior,
    RenderClipOval(:final clipBehavior) => clipBehavior,
    RenderClipPath(:final clipBehavior) => clipBehavior,
    _ => Clip.none,
  };
  if (behavior == Clip.none) return null;
  // The bounding rect under-reports rounded/oval/path clips (the clip is
  // inscribed within it) — deliberately conservative to avoid corner-clip
  // false positives.
  return _globalRect(node);
}

/// The scroll axis [node] establishes for its descendants if it is a scroll
/// viewport (`ListView`/`CustomScrollView`/`GridView` → `RenderViewport`), else
/// null. Used by [_detectClipped] to suppress clipping along the scroll axis.
Axis? _scrollAxisOf(RenderObject node) =>
    node is RenderViewportBase ? axisDirectionToAxis(node.axisDirection) : null;

/// clipped — a **tappable, non-image** element materially cut by an enclosing
/// non-scroll clip ([clip]), on an axis the element does NOT scroll along.
///
/// Three guards keep this false-positive-free (tuned against the Gate-5 run):
/// - tap targets only — a clipped *button/tab/text* is a bug; a clipped layout
///   box is not;
/// - **not images** — images are routinely clipped by design (`BoxFit.cover`
///   crop, rounded avatars, full-bleed backgrounds under the nav bar);
/// - **not along [scrollAxis]** — an item at a carousel/list edge is expected to
///   be clipped there (the framework marks fully-scrolled-away items `hidden`;
///   this covers the partially-visible edge item the user simply scrolls to).
void _detectClipped(
  RenderObject node,
  Rect clip,
  Axis? scrollAxis,
  List<Map<String, dynamic>> nodes,
  List<LayoutIssue> issues,
) {
  final rect = _globalRect(node);
  if (rect == null || rect.isEmpty) return;

  final tag = _tappableTagByRect(nodes, rect);
  if (tag == null || tag.role == 'image') return;
  // One render box per tap target is enough — a button is many render objects
  // sharing the uid; flag it once.
  if (tag.uid != null &&
      issues.any((i) => i.type == 'clipped' && i.uid == tag.uid)) {
    return;
  }

  // Only cuts on a non-scroll axis are defects.
  final cuts = <String, double>{
    if (scrollAxis != Axis.horizontal) 'left': clip.left - rect.left,
    if (scrollAxis != Axis.horizontal) 'right': rect.right - clip.right,
    if (scrollAxis != Axis.vertical) 'top': clip.top - rect.top,
    if (scrollAxis != Axis.vertical) 'bottom': rect.bottom - clip.bottom,
  };
  if (cuts.isEmpty) return;
  final worst = cuts.entries.reduce((a, b) => a.value >= b.value ? a : b);
  if (worst.value <= 2) return; // rounding / rounded-corner noise

  // Visible fraction over the non-suppressed axes only (the scroll axis is
  // treated as fully visible, since clipping there is expected).
  final visibleW = scrollAxis == Axis.horizontal
      ? rect.width
      : min(rect.right, clip.right) - max(rect.left, clip.left);
  final visibleH = scrollAxis == Axis.vertical
      ? rect.height
      : min(rect.bottom, clip.bottom) - max(rect.top, clip.top);
  final visibleArea = (visibleW <= 0 || visibleH <= 0)
      ? 0.0
      : visibleW * visibleH;
  final area = rect.width * rect.height;
  final fraction = area <= 0 ? 1.0 : visibleArea / area;
  if (fraction > 0.95) return; // negligible

  issues.add(
    LayoutIssue(
      type: 'clipped',
      severity: fraction < 0.5 ? 'high' : 'medium',
      uid: tag.uid,
      role: tag.role,
      label: tag.label,
      rect: _rectInts(rect),
      detail: fraction < 0.5
          ? 'mostly clipped (${(fraction * 100).round()}% visible)'
          : 'clipped ${_trimNum(worst.value)}px on ${worst.key}',
    ),
  );
}

/// overlap — pairs of **tap targets** whose rects significantly intersect while
/// being neither ancestor nor descendant of one another (a button inside a
/// tappable card legitimately overlaps the card). Heuristic and noisy, so it is
/// only run behind `include_overlap` and never pollutes the default report.
void _detectOverlap(List<dynamic> tree, List<LayoutIssue> issues) {
  final flat = <Map<String, dynamic>>[];
  final ancestors = <int, Set<int>>{};
  void walk(Map<String, dynamic> n, Set<int> anc) {
    final id = n['id'] as int?;
    if (id != null) ancestors[id] = anc;
    flat.add(n);
    final childAnc = id == null ? anc : {...anc, id};
    for (final c in (n['children'] as List?) ?? const []) {
      walk(c as Map<String, dynamic>, childAnc);
    }
  }

  for (final n in tree) {
    walk(n as Map<String, dynamic>, const {});
  }

  // Candidate tap targets with a real rect (tap-ambiguity is the actual harm).
  final cand = <(Map<String, dynamic>, Rect)>[];
  for (final n in flat) {
    if (n['hidden'] == true) continue;
    final actions = (n['actions'] as List?)?.cast<String>() ?? const [];
    if (!actions.contains('tap')) continue;
    final r = _rectOf(n);
    if (r == null || r.isEmpty) continue;
    cand.add((n, r));
  }

  for (var i = 0; i < cand.length; i++) {
    for (var j = i + 1; j < cand.length; j++) {
      final (a, ra) = cand[i];
      final (b, rb) = cand[j];
      final idA = a['id'] as int?;
      final idB = b['id'] as int?;
      if (idA != null && (ancestors[idB]?.contains(idA) ?? false)) continue;
      if (idB != null && (ancestors[idA]?.contains(idB) ?? false)) continue;

      final iw = min(ra.right, rb.right) - max(ra.left, rb.left);
      final ih = min(ra.bottom, rb.bottom) - max(ra.top, rb.top);
      if (iw <= 0 || ih <= 0) continue;
      final minArea = min(ra.width * ra.height, rb.width * rb.height);
      if (minArea <= 0) continue;
      final frac = (iw * ih) / minArea;
      // Below 25%: incidental edge touching. At/above 90%: coincident or
      // intentionally layered tap targets — both ends are noise, only the
      // middle band reads as a genuine tap-ambiguity defect.
      if (frac < 0.25 || frac >= 0.9) continue;

      final otherLabel = (b['label'] as String?)?.isNotEmpty ?? false
          ? ' "${b['label']}"'
          : '';
      issues.add(
        LayoutIssue(
          type: 'overlap',
          severity: 'medium',
          uid: idA,
          role: a['role'] as String?,
          label: a['label'] as String?,
          rect: _rectInts(ra),
          detail:
              'overlaps ${idB != null ? 'e$idB' : 'element'}$otherLabel '
              '(${(frac * 100).round()}% of the smaller tap target)',
        ),
      );
    }
  }
}

Rect? _globalRect(RenderObject node) {
  if (node is! RenderBox || !node.attached || !node.hasSize) return null;
  try {
    return node.localToGlobal(Offset.zero) & node.size;
  } catch (_) {
    // An ancestor can be mid-layout or detached even when this node looks
    // ready; skip the node rather than fail the whole layout check.
    return null;
  }
}

/// Which viewport edge a rect is ENTIRELY beyond, or null if it overlaps the
/// viewport at all.
String? _offscreenDirection(Rect r, Size view) {
  if (r.right <= 0) return '${(-r.right).round()}px left of viewport';
  if (r.bottom <= 0) return '${(-r.bottom).round()}px above viewport';
  if (r.left >= view.width) {
    return '${(r.left - view.width).round()}px right of viewport';
  }
  if (r.top >= view.height) {
    return '${(r.top - view.height).round()}px below viewport';
  }
  return null;
}

typedef _Tag = ({int? uid, String? role, String? label});

/// Finds the semantics node whose center is closest to [rect]'s center within
/// 8px on each axis (the same tolerance snapshot collapsing uses), so a
/// render-tree defect can be addressed by its uid.
_Tag? _tagByRect(List<Map<String, dynamic>> nodes, Rect rect) {
  final cx = rect.center.dx, cy = rect.center.dy;
  _Tag? best;
  double bestDist = double.infinity;
  for (final n in nodes) {
    final r = _rectOf(n);
    if (r == null) continue;
    final dx = (r.center.dx - cx).abs(), dy = (r.center.dy - cy).abs();
    if (dx <= 8 && dy <= 8 && dx + dy < bestDist) {
      bestDist = dx + dy;
      best = (
        uid: n['id'] as int?,
        role: n['role'] as String?,
        label: n['label'] as String?,
      );
    }
  }
  return best;
}

/// Finds the **tappable, non-hidden** semantics node attributable to a clipped
/// render box, so clip detection only fires on real tap targets. The framework
/// clips a node's semantics rect to its visible region, so a half-clipped
/// button's semantics center no longer sits at its render-box center — match by
/// the node's center falling *inside* the (unclipped) render-box [rect],
/// choosing the nearest center. Returns null when no tap target maps to it.
_Tag? _tappableTagByRect(List<Map<String, dynamic>> nodes, Rect rect) {
  final c = rect.center;
  _Tag? best;
  double bestDist = double.infinity;
  for (final n in nodes) {
    if (n['hidden'] == true) continue;
    final actions = (n['actions'] as List?)?.cast<String>() ?? const [];
    if (!actions.contains('tap')) continue;
    final r = _rectOf(n);
    if (r == null || !rect.contains(r.center)) continue;
    final dist = (r.center - c).distanceSquared;
    if (dist < bestDist) {
      bestDist = dist;
      best = (
        uid: n['id'] as int?,
        role: n['role'] as String?,
        label: n['label'] as String?,
      );
    }
  }
  return best;
}

List<Map<String, dynamic>> _flattenSemantics(List<dynamic> tree) {
  final out = <Map<String, dynamic>>[];
  void walk(Map<String, dynamic> n) {
    out.add(n);
    for (final c in (n['children'] as List?) ?? const []) {
      walk(c as Map<String, dynamic>);
    }
  }

  for (final n in tree) {
    walk(n as Map<String, dynamic>);
  }
  return out;
}

Rect? _rectOf(Map<String, dynamic> node) {
  final r = (node['rect'] as List?)?.cast<num>();
  if (r == null || r.length != 4) return null;
  return Rect.fromLTWH(
    r[0].toDouble(),
    r[1].toDouble(),
    r[2].toDouble(),
    r[3].toDouble(),
  );
}

List<int> _rectInts(Rect r) => [
  r.left.round(),
  r.top.round(),
  r.width.round(),
  r.height.round(),
];

String _trimNum(double v) =>
    v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);
