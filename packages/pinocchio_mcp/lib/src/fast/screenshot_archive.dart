import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';

/// Persists a PNG of every settled screen to disk for later human review.
///
/// The `screenshot` tool is a last resort because returning pixels to the model
/// is a large payload; writing to disk has no such cost, so this captures every
/// action out of band. Opt-in via `PINOCCHIO_SCREENSHOT_DIR`; best-effort, so a
/// failed capture never breaks the action it accompanies.
class ScreenshotArchive {
  /// Roots an archive at [baseDir] directly; prefer [fromEnv] in production.
  ScreenshotArchive.rootedAt(this._baseDir, this._logger);

  /// Roots an archive at `PINOCCHIO_SCREENSHOT_DIR`, or null when unset (off).
  static ScreenshotArchive? fromEnv(logging.Logger logger) {
    final dir = Platform.environment['PINOCCHIO_SCREENSHOT_DIR']?.trim();
    if (dir == null || dir.isEmpty) return null;
    return ScreenshotArchive.rootedAt(dir, logger);
  }

  final String _baseDir;
  final logging.Logger _logger;

  Directory? _sessionDir;
  int _seq = 0;

  /// Path of the current session's folder, or null before the first connect.
  String? get sessionPath => _sessionDir?.path;

  /// Opens a fresh folder and restarts the counter — call on each connect so
  /// sessions never interleave.
  void startSession(String label) {
    _seq = 0;
    final dir = Directory(
      '$_baseDir/session_${_timestamp(DateTime.now())}_${_sanitize(label)}',
    );
    try {
      dir.createSync(recursive: true);
      _sessionDir = dir;
      _logger.info('Screenshot archive: writing frames to ${dir.path}');
    } catch (err) {
      _logger.warning('Screenshot archive: cannot create ${dir.path}', err);
      _sessionDir = null;
    }
  }

  /// Writes the current frame as the next numbered PNG plus a manifest line.
  /// Never throws.
  Future<void> capture(
    VmServiceConnector connector, {
    required String action,
    String? route,
  }) async {
    final dir = _sessionDir;
    if (dir == null) return;
    final seq = _seq++;
    try {
      final response = await connector.call(
        PinocchioExtensions.takeScreenshots,
      );
      final shots = (response['screenshots'] as List<dynamic>?)?.cast<String>();
      if (shots == null || shots.isEmpty) return;

      final base = '${seq.toString().padLeft(4, '0')}_${_sanitize(action)}';
      for (var i = 0; i < shots.length; i++) {
        final name = shots.length == 1 ? '$base.png' : '${base}_view$i.png';
        File('${dir.path}/$name').writeAsBytesSync(base64Decode(shots[i]));
      }
      _appendManifest(
        dir,
        seq: seq,
        action: action,
        route: route,
        views: shots.length,
      );
    } catch (err) {
      _logger.warning('Screenshot archive: frame $seq capture failed', err);
    }
  }

  void _appendManifest(
    Directory dir, {
    required int seq,
    required String action,
    required String? route,
    required int views,
  }) {
    try {
      final line = jsonEncode({
        'seq': seq,
        'timestampMs': DateTime.now().millisecondsSinceEpoch,
        'action': action,
        if (route != null) 'route': route,
        'views': views,
      });
      File(
        '${dir.path}/manifest.jsonl',
      ).writeAsStringSync('$line\n', mode: FileMode.append);
    } catch (err) {
      _logger.warning('Screenshot archive: manifest write failed', err);
    }
  }

  static String _sanitize(String s) {
    final cleaned = s
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9]+'), '-')
        .replaceAll(RegExp('^-+|-+\$'), '');
    if (cleaned.isEmpty) return 'screen';
    return cleaned.length > 40 ? cleaned.substring(0, 40) : cleaned;
  }

  static String _timestamp(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }
}
