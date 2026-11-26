import 'package:logging/logging.dart' as logging;
import 'package:mcp_dart/mcp_dart.dart';
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/fast/targeting.dart';
import 'package:pinocchio_mcp/src/vm_service/app_connection.dart';
import 'package:pinocchio_mcp/src/vm_service/connection_registry.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/tool_runner.dart';
import 'package:pinocchio_mcp/src/vm_service/vm_service_connector.dart';
import 'package:test/test.dart';

/// Connector double serving a scripted snapshot tree, so the stale-uid path
/// can capture a fresh snapshot without a live VM service.
class _FakeConnector extends VmServiceConnector {
  List<Map<String, dynamic>> tree = [];

  @override
  Future<Map<String, dynamic>> call(
    String extensionName, [
    Map<String, dynamic> args = const {},
  ]) async => switch (extensionName) {
    PinocchioExtensions.snapshot => {'tree': tree},
    _ => {},
  };
}

/// [ToolRunner] never reads the request context, so an inert one will do.
final _extra = RequestHandlerExtra(
  signal: BasicAbortController().signal,
  requestId: 1,
  sendNotification: (notification, {relatedTask}) async {},
  sendRequest: <T extends BaseResultData>(request, resultFactory, options) =>
      throw UnimplementedError(),
);

String textOf(CallToolResult r) => (r.content.first as TextContent).text;

void main() {
  late _FakeConnector connector;
  late FastSession session;
  late logging.Logger logger;
  late List<logging.LogRecord> records;
  late ConnectionRegistry registry;
  late ToolRunner runner;

  setUp(() {
    connector = _FakeConnector();
    logger = logging.Logger.detached('tool_runner_test')
      ..level = logging.Level.ALL;
    records = [];
    logger.onRecord.listen(records.add);
    registry = ConnectionRegistry();
    final connection = AppConnection(
      name: 'app1',
      uri: 'ws://fake/ws',
      connector: connector,
      logger: logger,
    );
    registry.add(connection);
    session = connection.session;
    runner = ToolRunner(logger, registry);
  });

  Future<CallToolResult> call(
    ToolFunction fn, [
    Map<String, dynamic> args = const {},
  ]) async => await fn(args, _extra);

  test(
    'passes the connection and args to the body and returns its result',
    () async {
      FastSession? seen;
      Map<String, dynamic>? seenArgs;
      final fn = runner.wrap('screen', (args, conn) async {
        seen = conn;
        seenArgs = args;
        return textResult('ok');
      });

      final result = await call(fn, {'uid': 'e1'});

      expect(textOf(result), 'ok');
      expect(result.isError, anyOf(isNull, isFalse));
      expect(seen, same(session));
      expect(seenArgs, {'uid': 'e1'});
      expect(records, isEmpty);
    },
  );

  test(
    'maps a generic failure to "<tool> failed" and logs the tool name',
    () async {
      final fn = runner.wrap('back', (args, conn) async {
        throw StateError('boom');
      });

      final result = await call(fn);

      expect(result.isError, isTrue);
      expect(textOf(result), 'back failed: Bad state: boom');
      final warning = records.singleWhere(
        (r) => r.level == logging.Level.WARNING,
      );
      expect(warning.message, 'back failed');
      expect(warning.error, isA<StateError>());
    },
  );

  test('answers a stale uid with the message plus a fresh screen', () async {
    connector.tree = [
      {
        'id': 7,
        'role': 'button',
        'label': 'Save',
        'rect': [0, 0, 100, 40],
        'actions': ['tap'],
      },
    ];
    final fn = runner.wrap('tap', (args, conn) async {
      throw StaleUidException('stale uid e99 — gone.');
    });

    final result = await call(fn);
    final text = textOf(result);

    expect(result.isError, isTrue);
    expect(text, contains('stale uid e99 — gone.'));
    expect(text, contains('CURRENT screen'));
    expect(text, contains('button "Save"'));
    expect(session.lastSnapshot, isNotNull);
  });

  test('surfaces a VM extension error verbatim', () async {
    final fn = runner.wrap('logs', (args, conn) async {
      throw VmServiceExtensionException(
        'extension failed',
        error: 'Enable log collection by …',
      );
    });

    final result = await call(fn);

    expect(result.isError, isTrue);
    expect(textOf(result), 'Enable log collection by …');
  });

  test('reports "not connected" when no app is connected', () async {
    await registry.closeAll();
    var ran = false;
    final fn = runner.wrap('screen', (args, conn) async {
      ran = true;
      return textResult('ok');
    });

    final result = await call(fn);

    expect(ran, isFalse);
    expect(result.isError, isTrue);
    expect(
      textOf(result),
      'screen failed: Not connected to any app. '
      'Use app.connect tool first with the VM service URI.',
    );
  });
}
