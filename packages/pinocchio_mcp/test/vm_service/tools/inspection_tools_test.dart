import 'package:pinocchio_mcp/src/vm_service/tools/inspection_tools.dart';
import 'package:test/test.dart';

/// A boxed logger entry with a stack trace, like the Knowunity app writes:
/// 12 lines, about 600 characters.
String _boxed(int i) => [
  '┌──────────────────────────────────────────',
  '│ #$i GET /api/v1/feed failed',
  for (var f = 0; f < 9; f++) '│ #$f   package:app/src/feed.dart:${100 + f}:7',
  '└──────────────────────────────────────────',
].join('\n');

void main() {
  group('formatLogs', () {
    test('caps multi-line entries by lines and characters, newest kept', () {
      final logs = [for (var i = 1; i <= 500; i++) _boxed(i)];

      final text = formatLogs(
        logs,
        maxLines: defaultLogLines,
        maxChars: defaultLogChars,
      );

      expect(text.length, lessThan(defaultLogChars + 300));
      expect(
        '\n'.allMatches(text).length,
        lessThanOrEqualTo(defaultLogLines + 3),
      );
      expect(text, contains('#500 GET'));
      expect(text, isNot(contains('#480 GET')));
      expect(text, startsWith('The newest '));
      expect(text, contains('of 500 log entries'));
      expect(text, contains('pass limit and max_chars for more'));
      // Oldest first, like the full log.
      expect(text.indexOf('#499 GET'), lessThan(text.indexOf('#500 GET')));
    });

    test('shows the start of an entry too big on its own', () {
      final huge = ['error\n${'x' * 20000}'];

      final text = formatLogs(huge, maxLines: 100, maxChars: 8000);

      expect(text, startsWith('The start of the newest of 1 log entries'));
      expect(text, contains('\nerror\n'));
      expect(text, contains('more characters)'));
      expect(text.length, lessThan(8300));
    });

    test('returns everything without caps or within them', () {
      final logs = [for (var i = 1; i <= 500; i++) _boxed(i)];
      expect(
        formatLogs(logs, maxLines: null, maxChars: null),
        contains('#1 GET'),
      );
      expect(
        formatLogs(['a', 'b'], maxLines: 100, maxChars: 8000),
        '2 log entries:\n\na\nb\n',
      );
    });

    test('says so when there are no logs', () {
      expect(
        formatLogs([], maxLines: 100, maxChars: 8000),
        'No logs collected',
      );
    });
  });

  group('parseLogCap', () {
    test('falls back when absent or not a number', () {
      expect(parseLogCap(null, 100), 100);
      expect(parseLogCap('many', 100), 100);
    });

    test('reads numbers and numeric strings', () {
      expect(parseLogCap(20, 100), 20);
      expect(parseLogCap(20.0, 100), 20);
      expect(parseLogCap('20', 100), 20);
    });

    test('0 or less means no cap', () {
      expect(parseLogCap(0, 100), isNull);
      expect(parseLogCap(-1, 100), isNull);
    });
  });
}
