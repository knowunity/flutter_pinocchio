import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/settle.dart';
import 'package:pinocchio_mcp/src/vm_service/app_connector.dart';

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

  /// Whether the node scrolls (has semantics scroll actions).
  bool get scrolls =>
      actions.contains('scrollV') || actions.contains('scrollH');

  /// Identity used for delta detection between snapshots. Includes states and
  /// value so a toggle/selection flip registers as a change, not "unchanged".
  String get fingerprint => '$id|$role|$name|$key|${states.join(',')}|$value';

  /// [fingerprint] plus the rect, so an element that only moved differs too.
  String get placement => '$fingerprint@${rect.join(',')}';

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

/// A settled screen: the deduped element list, the current route, and how
/// many log lines the app added since the cursor the capture was asked for.
class Snapshot {
  Snapshot({
    required this.entries,
    this.route,
    this.rootRect,
    this.logCursor,
    this.newLogCount = 0,
    this.framesPaused = false,
  });

  final List<Entry> entries;
  final String? route;
  final List<num>? rootRect;

  /// The app's log cursor at capture time; pass it as `logsSince` next time.
  /// Null when the app has no log collector configured.
  final int? logCursor;

  /// Log lines added since the `logsSince` cursor (0 when none was given).
  final int newLogCount;

  /// The app draws no frames (window hidden or app in the background), so
  /// the screen won't change until it is visible again.
  final bool framesPaused;

  Set<String> get fingerprints => entries.map((e) => e.fingerprint).toSet();

  Set<String> get placements => entries.map((e) => e.placement).toSet();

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

/// Captures a settled snapshot with one `pinocchio.snapshot` call per settle
/// poll: the semantics tree (uids, roles, names, states, ValueKeys attached by
/// the binding) deduped to one line per real element, plus the route and the
/// count of log lines added since [logsSince].
Future<Snapshot> captureSnapshot(AppConnector c, {int? logsSince}) async {
  final sw = Stopwatch()..start();
  var polls = 0;
  final resp = await awaitSettled<Map<String, dynamic>>(() {
    polls++;
    return c.call(PinocchioExtensions.snapshot, {
      if (logsSince != null) 'logsSince': '$logsSince',
    });
  }, hash: (r) => treeHash((r['tree'] as List?) ?? const []));
  _log.fine('snapshot settled in ${sw.elapsedMilliseconds}ms ($polls polls)');
  return parseSnapshot(resp, logsSince: logsSince);
}

/// Builds a [Snapshot] from one `pinocchio.snapshot` response.
Snapshot parseSnapshot(Map<String, dynamic> resp, {int? logsSince}) {
  final tree = (resp['tree'] as List?) ?? const [];
  final route = resp['route'] as String?;
  final logCursor = (resp['logs'] as Map?)?['cursor'] as int?;
  final newLogCount = logsSince != null && logCursor != null
      ? (logCursor - logsSince).clamp(0, logCursor)
      : 0;

  final rootRect = tree.isEmpty
      ? null
      : ((tree.first as Map<String, dynamic>)['rect'] as List?)?.cast<num>();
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
          key: n['key'] as String?,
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

  return Snapshot(
    entries: collapseOverlapping(entries),
    route: route,
    rootRect: rootRect,
    logCursor: logCursor,
    newLogCount: newLogCount,
    framesPaused: resp['framesPaused'] == true,
  );
}

/// Collapses parent/child semantic nodes at the same position (tappable + its
/// label or icon, repeated labels) into one entry, keeping the most specific role
/// and — critically — the id of the node that can actually receive the tap.
List<Entry> collapseOverlapping(List<Entry> raw) {
  final out = <Entry>[];
  final merged = <Entry, List<List<num>>>{};
  for (final e in raw) {
    Entry? home;
    // Innermost first: a label belongs to the child, not the root behind it.
    for (final m in out.reversed) {
      final sameSpot = (m.cx - e.cx).abs() <= 8 && (m.cy - e.cy).abs() <= 8;
      final nameCompatible =
          m.name.isEmpty || e.name.isEmpty || m.name == e.name;
      // Two scroll containers at the same spot (a full-screen page view and
      // the list inside it) are different targets for scroll_to.
      final bothScroll = m.scrolls && e.scrolls;
      // Each has its own tap action: one uid can't stand for both.
      final bothTap = m.actions.contains('tap') && e.actions.contains('tap');
      // A full-screen root and a row centred on it share a centre but are
      // different elements: only merge rects within 2x of each other. Check
      // every rect merged so far, since a merge shrinks m.rect to the smallest.
      final similarSize = merged[m]!.every(
        (r) =>
            r[2] <= 2 * e.rect[2] &&
            e.rect[2] <= 2 * r[2] &&
            r[3] <= 2 * e.rect[3] &&
            e.rect[3] <= 2 * r[3],
      );
      if (sameSpot &&
          nameCompatible &&
          !bothScroll &&
          !bothTap &&
          similarSize) {
        home = m;
        break;
      }
    }
    if (home == null) {
      out.add(e);
      merged[e] = [e.rect];
      continue;
    }
    merged[home]!.add(e.rect);
    if ((roleRank[e.role] ?? 0) > (roleRank[home.role] ?? 0)) {
      home.role = e.role;
    }
    if (e.name.length > home.name.length) home.name = e.name;
    if (e.value.isNotEmpty && home.value.isEmpty) home.value = e.value;
    home.identifier ??= e.identifier;
    home.key ??= e.key;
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
