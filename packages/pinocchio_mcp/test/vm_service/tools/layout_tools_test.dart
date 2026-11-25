import 'package:pinocchio_mcp/src/vm_service/tools/layout_tools.dart';
import 'package:test/test.dart';

void main() {
  group('formatLayoutReport', () {
    test('clean screen reports OK with the checked count', () {
      final out = formatLayoutReport({'issues': <Object?>[], 'checked': 87});
      expect(out, 'LAYOUT — OK (87 checked)');
    });

    test('renders issues in line-grammar with uid/role/label handles', () {
      final out = formatLayoutReport({
        'checked': 40,
        'issues': [
          {
            'type': 'crashed',
            'uid': 12,
            'role': 'button',
            'label': 'Submit',
            'detail': 'boom',
            'severity': 'high',
          },
          {
            'type': 'offscreen',
            'uid': 52,
            'role': 'button',
            'label': 'Next',
            'detail': '40px below viewport, not tappable',
            'severity': 'high',
          },
          {
            'type': 'truncated',
            'uid': 31,
            'role': 'text',
            'label': 'Welcome to…',
            'detail': 'text truncated',
            'severity': 'medium',
            'method': 'didExceedMaxLines',
          },
        ],
      });

      final lines = out.split('\n');
      expect(lines.first, 'LAYOUT — 3 issue(s):');
      expect(lines[1], contains('high'));
      expect(lines[1], contains('crashed'));
      expect(lines[1], contains('e12 button "Submit" — boom'));
      // 'medium' is abbreviated; method is appended in parentheses.
      expect(lines[3], contains('med '));
      expect(lines[3], contains('e31 text "Welcome to…"'));
      expect(lines[3], contains('text truncated (didExceedMaxLines)'));
    });

    test('an issue without a uid handle still renders its detail', () {
      final out = formatLayoutReport({
        'checked': 5,
        'issues': [
          {
            'type': 'overflow',
            'detail': 'overflowed 8px right',
            'severity': 'high',
          },
        ],
      });
      expect(out, contains('overflow'));
      expect(out, contains('— overflowed 8px right'));
    });
  });
}
