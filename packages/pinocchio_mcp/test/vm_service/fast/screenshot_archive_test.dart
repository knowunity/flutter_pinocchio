import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/screenshot_archive.dart';
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:test/test.dart';

/// A connector double that serves a scripted snapshot plus a fixed set of
/// base64 PNG frames from `takeScreenshots`, and counts how often it is asked.
class _FakeConnector extends VmServiceConnector {
  _FakeConnector(this.frames);

  final List<String> frames;
  String? route;
  int screenshotCalls = 0;
  Object? screenshotError;

  @override
  Future<Map<String, dynamic>> getInteractiveElements() async => {
    'elements': <Map<String, dynamic>>[],
  };

  @override
  Future<Map<String, dynamic>> callCustomExtension(
    String extensionName, [
    Map<String, dynamic> args = const {},
  ]) async {
    switch (extensionName) {
      case 'pinocchio.semanticsTree':
        return {
          'tree': [
            {
              'id': 1,
              'role': 'button',
              'label': 'Go',
              'rect': [0, 0, 100, 40],
              'actions': ['tap'],
            },
          ],
        };
      case 'pinocchio.currentRoute':
        return {'route': route};
      default:
        return {};
    }
  }

  @override
  Future<Map<String, dynamic>> getLogs() async => {'count': 0, 'logs': []};

  @override
  Future<Map<String, dynamic>> takeScreenshots() async {
    screenshotCalls++;
    if (screenshotError != null) throw screenshotError!;
    return {'screenshots': frames};
  }
}

String _png(String tag) => base64Encode(utf8.encode('png-$tag'));

List<Map<String, dynamic>> _manifest(Directory dir) =>
    File('${dir.path}/manifest.jsonl')
        .readAsLinesSync()
        .where((l) => l.isNotEmpty)
        .map((l) => jsonDecode(l) as Map<String, dynamic>)
        .toList();

Directory _onlySession(Directory root) =>
    root.listSync().whereType<Directory>().single;

void main() {
  late Directory root;
  late logging.Logger logger;

  setUp(() {
    root = Directory.systemTemp.createTempSync('pinocchio_archive_test');
    logger = logging.Logger('test');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  test('fromEnv is null when the dir var is unset or blank', () {
    expect(ScreenshotArchive.fromEnv(logger), isNull);
  });

  test('writes one numbered PNG per action into a session folder', () async {
    final connector = _FakeConnector([_png('a')])..route = '/home';
    final archive = ScreenshotArchive.rootedAt(root.path, logger)
      ..startSession('ws://127.0.0.1:8181/ws');
    final session = FastSession(connector, logger, archive: archive);

    await session.buildResult('Tapped e1 "Go".');
    await session.buildResult('Navigated to /profile.');

    final dir = _onlySession(root);
    final pngs =
        dir
            .listSync()
            .whereType<File>()
            .map((f) => f.uri.pathSegments.last)
            .where((n) => n.endsWith('.png'))
            .toList()
          ..sort();

    expect(pngs, ['0000_tapped-e1-go.png', '0001_navigated-to-profile.png']);
    expect(
      File('${dir.path}/0000_tapped-e1-go.png').readAsBytesSync(),
      base64Decode(_png('a')),
    );
  });

  test('records a manifest line per frame with action and route', () async {
    final connector = _FakeConnector([_png('a')])..route = '/home';
    final archive = ScreenshotArchive.rootedAt(root.path, logger)
      ..startSession('conn');
    final session = FastSession(connector, logger, archive: archive);

    await session.buildResult('Tapped e1 "Go".');
    connector.route = '/profile';
    await session.buildResult('Navigated to /profile.');

    final entries = _manifest(_onlySession(root));
    expect(entries, hasLength(2));
    expect(entries[0]['seq'], 0);
    expect(entries[0]['action'], 'Tapped e1 "Go".');
    expect(entries[0]['route'], '/home');
    expect(entries[1]['seq'], 1);
    expect(entries[1]['route'], '/profile');
  });

  test(
    'startSession isolates frames and restarts numbering per connection',
    () async {
      final connector = _FakeConnector([_png('a')]);
      final archive = ScreenshotArchive.rootedAt(root.path, logger);
      final session = FastSession(connector, logger, archive: archive);

      archive.startSession('first');
      await session.buildResult('a');
      archive.startSession('second');
      await session.buildResult('b');

      final sessions = root.listSync().whereType<Directory>().toList();
      expect(sessions, hasLength(2));
      for (final s in sessions) {
        expect(_manifest(s).single['seq'], 0);
      }
    },
  );

  test('a capture failure never breaks the action result', () async {
    final connector = _FakeConnector([_png('a')])
      ..screenshotError = StateError('boom');
    final archive = ScreenshotArchive.rootedAt(root.path, logger)
      ..startSession('conn');
    final session = FastSession(connector, logger, archive: archive);

    final result = await session.buildResult('Tapped e1 "Go".');

    expect(result.isError, anyOf(isNull, isFalse));
    expect(connector.screenshotCalls, 1);
    expect(_onlySession(root).listSync().whereType<File>(), isEmpty);
  });

  test('splits multiple views into per-view files', () async {
    final connector = _FakeConnector([_png('l'), _png('r')]);
    final archive = ScreenshotArchive.rootedAt(root.path, logger)
      ..startSession('conn');
    final session = FastSession(connector, logger, archive: archive);

    await session.buildResult('Tapped e1 "Go".');

    final names =
        _onlySession(root)
            .listSync()
            .whereType<File>()
            .map((f) => f.uri.pathSegments.last)
            .where((n) => n.endsWith('.png'))
            .toList()
          ..sort();
    expect(names, [
      '0000_tapped-e1-go_view0.png',
      '0000_tapped-e1-go_view1.png',
    ]);
  });
}
