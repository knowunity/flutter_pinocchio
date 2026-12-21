import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pinocchio_flutter/pinocchio_flutter.dart';

// Runs in its own file: a process can hold only one binding.
void main() {
  test('ensureInitialized keeps its config and returns the same binding', () {
    const configuration = PinocchioConfiguration(
      maxScreenshotSize: Size(320, 240),
    );
    final first = PinocchioBinding.ensureInitialized(configuration);
    final second = PinocchioBinding.ensureInitialized();

    expect(first.configuration, same(configuration));
    expect(second, same(first));
    expect(PinocchioBinding.instance, same(first));
    expect(WidgetsBinding.instance, same(first));
  });
}
