// A command-line benchmark: printing results is the point.
// ignore_for_file: avoid_print
import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';

/// Measures the wall-clock latency of settled action results against the
/// running example app (`example/`), as the server's tools produce them.
///
///     dart run tool/bench_snapshot.dart <vm-service-ws-uri> [runs] [-v]
///
/// `-v` prints the settle logs (poll counts, timeouts) of each result.
///
/// Reports two numbers, each over [runs] samples:
/// - `screen`: one settled result on an unchanged screen (settle floor).
/// - `tap+result`: tap a list tile that navigates, then the settled result.
///
/// Uses only server APIs that predate `pinocchio.snapshot`, so the same script
/// can measure a build from before and after that change.
Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    print('usage: dart run tool/bench_snapshot.dart <ws-uri> [runs]');
    return;
  }
  final uri = args.first;
  final runs = args.length > 1 ? int.parse(args[1]) : 20;
  if (args.contains('-v')) {
    logging.hierarchicalLoggingEnabled = true;
    for (final name in ['pinocchio.snapshot', 'pinocchio.settle']) {
      logging.Logger(name)
        ..level = logging.Level.FINE
        ..onRecord.listen((r) => print('  [${r.loggerName}] ${r.message}'));
    }
  }

  final connector = VmServiceConnector();
  await connector.connect(uri);
  final session = FastSession(connector, logging.Logger('bench'));

  Future<void> goTo(String page) =>
      connector.callCustomExtension('appNavigation.goToPage', {'page': page});

  await goTo('settings');
  await session.buildResult('warm-up', expectChange: false);

  final screen = <int>[];
  for (var i = 0; i < runs; i++) {
    final sw = Stopwatch()..start();
    await session.buildResult('screen', expectChange: false);
    screen.add(sw.elapsedMilliseconds);
  }

  final tap = <int>[];
  for (var i = 0; i < runs; i++) {
    await goTo('settings');
    await session.buildResult('reset', expectChange: false);
    final sw = Stopwatch()..start();
    await connector.call(PinocchioExtensions.tap, {'text': 'Items'});
    await session.buildResult('Tapped "Items".');
    tap.add(sw.elapsedMilliseconds);
  }

  await connector.disconnect();
  print('runs: $runs');
  print('screen      ${_stats(screen)}');
  print('tap+result  ${_stats(tap)}');
}

String _stats(List<int> samples) {
  final s = [...samples]..sort();
  int pct(double p) => s[((s.length - 1) * p).round()];
  final mean = s.reduce((a, b) => a + b) / s.length;
  return 'p50 ${pct(0.5)}ms  p95 ${pct(0.95)}ms  '
      'mean ${mean.round()}ms  min ${s.first}ms  max ${s.last}ms';
}
