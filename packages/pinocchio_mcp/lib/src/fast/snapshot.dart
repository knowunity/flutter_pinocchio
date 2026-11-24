import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/settle.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';

final _log = logging.Logger('pinocchio.snapshot');

/// More specific roles win when collapsing overlapping semantic nodes.
const roleRank = <String, int>{
  'textField': 10,
  'slider': 9,
  'switch': 9,
  'checkbox': 9,
  'radio': 9,
  'button': 8,
  'link': 7,
  'header': 6,
  'image': 5,
  'text': 4,
  'tappable': 3,
  'group': 1,
};

/// A single addressable element in a settled snapshot. Carries everything the
/// line-grammar renderer and target-resolution logic need: a uid (semantics
/// node id), role, accessibility name, ValueKey, states, available actions,
/// value, and screen rect.
class Entry {
  Entry({
    required this.id,
    required this.role,
    required this.name,
    required this.rect,
    this.key,
    this.identifier,
    List<String>? states,
    List<String>? actions,
    this.value = '',
  }) : states = List<String>.from(states ?? const <String>[]),
       actions = List<String>.from(actions ?? const <String>[]);

  int? id;
  String role;
  String name;
  String? key;

  /// Locale-stable `SemanticsProperties.identifier` (e.g. `loading`) — a
  /// developer-set automation handle that survives localization, unlike [name].
  /// Used to detect loading affordances regardless of the app's display language.
  String? identifier;
  List<String> states;
  List<String> actions;
  String value;
  List<num> rect;

  num get cx => rect[0] + rect[2] / 2;
  num get cy => rect[1] + rect[3] / 2;
  num get area => rect[2] * rect[3];

  /// Identity used for delta detection between snapshots. Includes states and
  /// value so a toggle/selection flip registers as a change, not "unchanged".
  String get fingerprint => '$id|$role|$name|$key|${states.join(',')}|$value';

  /// Renders the element as one line of the snapshot grammar:
  /// `[* ]e<id> role "name" #key [states] =value @x,y`.
  String line({bool isNew = false}) {
    final parts = <String>[];
    if (id != null) parts.add('e$id');
    parts.add(role);
    if (name.isNotEmpty) parts.add('"$name"');
    if (key != null) parts.add('#$key');
    if (states.isNotEmpty) parts.add('[${states.join(',')}]');
    if (value.isNotEmpty) parts.add('=$value');
    parts.add('@${cx.round()},${cy.round()}');
    return '${isNew ? '* ' : ''}${parts.join(' ')}';
  }

  /// The same fields as [line], as a JSON object — used by the opt-in JSON
  /// output mode so machine consumers carry exactly the text grammar's data.
  Map<String, dynamic> toJson({bool isNew = false}) => {
    if (id != null) 'uid': id,
    'role': role,
    if (name.isNotEmpty) 'name': name,
    if (key != null) 'key': key,
    if (states.isNotEmpty) 'states': states,
    if (value.isNotEmpty) 'value': value,
    'x': cx.round(),
    'y': cy.round(),
    if (isNew) 'new': true,
  };
}

/// A settled screen: the deduped element list plus the current route and
/// whether semantic uids were available (false → flat-fallback, no uids).
class Snapshot {
  Snapshot({
    required this.entries,
    this.route,
    this.rootRect,
    required this.hasUids,
  });

  final List<Entry> entries;
  final String? route;
  final List<num>? rootRect;
  final bool hasUids;

  Set<String> get fingerprints => entries.map((e) => e.fingerprint).toSet();

  Entry? byUid(int uid) {
    for (final e in entries) {
      if (e.id == uid) return e;
    }
    return null;
  }
}

/// Collapses whitespace/quotes and truncates an accessibility name so it fits
/// on one snapshot line (newline → `·`, `"` → `'`, cap 60 chars).
String sanitizeName(String raw) {
  var s = raw.replaceAll('\n', ' · ').replaceAll('"', "'");
  if (s.length > 60) s = '${s.substring(0, 57)}…';
  return s;
}

/// Captures a unified snapshot: the semantics tree (uids, roles, names, states)
/// merged with the flat widget walk (ValueKeys), deduped to one line per real
/// element.
///
/// The semantics/route extensions (`pinocchio.semanticsTree`,
/// `pinocchio.currentRoute`) are provided by the binding from Phase 3 onward;
/// until then this degrades to a flat, uid-less fallback snapshot.
Future<Snapshot> captureSnapshot(VmServiceConnector c) async {
  final flat = await awaitSettled(() async {
    final resp = await c.call(PinocchioExtensions.interactiveElements);
    return ((resp['elements'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();
  });

  List<dynamic> tree = const [];
  try {
    final resp = await c.call(PinocchioExtensions.semanticsTree);
    tree = (resp['tree'] as List?) ?? const [];
  } catch (e) {
    _log.fine('semanticsTree unavailable: $e');
  }

  String? route;
  try {
    final resp = await c.call(PinocchioExtensions.currentRoute);
    route = resp['route'] as String?;
  } catch (_) {}

  if (tree.isEmpty) return flatFallbackSnapshot(flat, route);

  final rootRect = ((tree.first as Map<String, dynamic>)['rect'] as List?)
      ?.cast<num>();
  final entries = <Entry>[];

  void walk(Map<String, dynamic> n) {
    final role = n['role'] as String? ?? 'group';
    final label = n['label'] as String? ?? '';
    final value = n['value'] as String? ?? '';
    final actions = ((n['actions'] as List?) ?? const []).cast<String>();
    final rect = ((n['rect'] as List?) ?? const []).cast<num>();
    final isNoise =
        role == 'group' && label.isEmpty && value.isEmpty && actions.isEmpty;
    if (!isNoise && rect.length == 4) {
      entries.add(
        Entry(
          id: n['id'] as int?,
          role: role,
          name: sanitizeName(label),
          value: sanitizeName(value),
          identifier: n['identifier'] as String?,
          states: ((n['state'] as List?) ?? const []).cast<String>(),
          actions: actions,
          rect: rect,
        ),
      );
    }
    for (final child in (n['children'] as List?) ?? const []) {
      walk(child as Map<String, dynamic>);
    }
  }

  for (final n in tree) {
    walk(n as Map<String, dynamic>);
  }

  final merged = collapseOverlapping(entries);
  mergeKeys(merged, flat, rootRect);
  return Snapshot(
    entries: merged,
    route: route,
    rootRect: rootRect,
    hasUids: true,
  );
}

/// Collapses parent/child semantic nodes at the same position (wrapper tappable +
/// inner button, repeated labels) into one entry, keeping the most specific role
/// and — critically — the id of the node that can actually receive the tap.
List<Entry> collapseOverlapping(List<Entry> raw) {
  final out = <Entry>[];
  for (final e in raw) {
    Entry? home;
    for (final m in out) {
      final sameSpot = (m.cx - e.cx).abs() <= 8 && (m.cy - e.cy).abs() <= 8;
      final nameCompatible =
          m.name.isEmpty || e.name.isEmpty || m.name == e.name;
      if (sameSpot && nameCompatible) {
        home = m;
        break;
      }
    }
    if (home == null) {
      out.add(e);
      continue;
    }
    if ((roleRank[e.role] ?? 0) > (roleRank[home.role] ?? 0))
      home.role = e.role;
    if (e.name.length > home.name.length) home.name = e.name;
    if (e.value.isNotEmpty && home.value.isEmpty) home.value = e.value;
    home.identifier ??= e.identifier;
    if (e.actions.contains('tap') && !home.actions.contains('tap')) {
      home.id = e.id ?? home.id;
    }
    home.id ??= e.id;
    for (final s in e.states) {
      if (!home.states.contains(s)) home.states.add(s);
    }
    for (final a in e.actions) {
      if (!home.actions.contains(a)) home.actions.add(a);
    }
    if (e.area < home.area) home.rect = e.rect;
  }
  return out;
}

/// Attaches ValueKeys from the widget walk to the semantic entry at the same
/// position. Unmatched keys on reasonably-sized widgets become fallback entries
/// (full-screen keyed wrappers like scaffolds/initializers are noise — skipped).
void mergeKeys(
  List<Entry> entries,
  List<Map<String, dynamic>> flat,
  List<num>? rootRect,
) {
  final rootArea = rootRect != null
      ? rootRect[2] * rootRect[3]
      : double.maxFinite;
  for (final f in flat) {
    final key = f['key'];
    if (key == null) continue;
    if (f['bounds'] case final Map<String, dynamic> b) {
      final w = b['width'] as num, h = b['height'] as num;
      final cx = (b['x'] as num) + w / 2, cy = (b['y'] as num) + h / 2;
      Entry? best;
      num bestDist = 13;
      for (final e in entries) {
        final d = (e.cx - cx).abs() + (e.cy - cy).abs();
        if (d < bestDist) {
          bestDist = d;
          best = e;
        }
      }
      if (best != null) {
        best.key ??= key.toString();
      } else if (w * h < rootArea * 0.6) {
        entries.add(
          Entry(
            id: null,
            role: (f['type'] as String? ?? 'widget').toLowerCase(),
            name: sanitizeName(f['text'] as String? ?? ''),
            key: key.toString(),
            rect: [b['x'] as num, b['y'] as num, w, h],
          ),
        );
      }
    }
  }
}

/// Builds a uid-less snapshot directly from the flat widget walk, used when the
/// semantics tree is unavailable (app build lacks the semantics extension).
Snapshot flatFallbackSnapshot(List<Map<String, dynamic>> flat, String? route) {
  final entries = <Entry>[];
  for (final f in flat) {
    if (f['bounds'] case final Map<String, dynamic> b) {
      entries.add(
        Entry(
          id: null,
          role: (f['type'] as String? ?? 'widget').toLowerCase(),
          name: sanitizeName(f['text'] as String? ?? ''),
          key: f['key']?.toString(),
          rect: [
            b['x'] as num,
            b['y'] as num,
            b['width'] as num,
            b['height'] as num,
          ],
        ),
      );
    }
  }
  return Snapshot(
    entries: entries,
    route: route,
    rootRect: null,
    hasUids: false,
  );
}
