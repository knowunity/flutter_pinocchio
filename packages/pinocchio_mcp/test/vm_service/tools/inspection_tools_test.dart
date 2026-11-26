import 'package:pinocchio_mcp/src/vm_service/tools/inspection_tools.dart';
import 'package:test/test.dart';

void main() {
  final lines = [for (var i = 1; i <= 250; i++) 'line $i'];

  group('formatLogs', () {
    test('returns only the newest lines, saying how many were left out', () {
      final text = formatLogs(lines, limit: 100);

      expect(
        text,
        startsWith(
          'Last 100 of 250 log entries (pass limit for more, '
          '0 for all):\n\nline 151\n',
        ),
      );
      expect(text, endsWith('line 250\n'));
      expect(text, isNot(contains('line 150\n')));
    });

    test('returns everything without a limit or below it', () {
      expect(formatLogs(lines, limit: null), contains('line 1\n'));
      expect(formatLogs(['a', 'b'], limit: 100), '2 log entries:\n\na\nb\n');
    });

    test('says so when there are no logs', () {
      expect(formatLogs([], limit: 100), 'No logs collected');
    });
  });

  group('parseLogLimit', () {
    test('defaults to $defaultLogLimit', () {
      expect(parseLogLimit(null), defaultLogLimit);
      expect(parseLogLimit('many'), defaultLogLimit);
    });

    test('reads numbers and numeric strings', () {
      expect(parseLogLimit(20), 20);
      expect(parseLogLimit(20.0), 20);
      expect(parseLogLimit('20'), 20);
    });

    test('0 or less means no limit', () {
      expect(parseLogLimit(0), isNull);
      expect(parseLogLimit(-1), isNull);
    });
  });
}
