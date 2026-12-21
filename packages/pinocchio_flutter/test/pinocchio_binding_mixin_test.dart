import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pinocchio_flutter/pinocchio_flutter.dart';

// Runs in its own file: a process can hold only one binding.
void main() {
  test('a combined binding installs both mixins and keeps its config', () {
    const configuration = PinocchioConfiguration(
      maxScreenshotSize: Size(100, 100),
    );
    final binding = PinocchioBindingMixin.ensureInitialized(
      () => _CombinedBinding(configuration),
    );

    expect(WidgetsBinding.instance, same(binding));
    expect(PinocchioBindingMixin.instance, same(binding));
    expect(binding.configuration, same(configuration));
    expect(binding.otherInitialized, isTrue);

    var created = false;
    final second = PinocchioBindingMixin.ensureInitialized(() {
      created = true;
      return _CombinedBinding(const PinocchioConfiguration());
    });
    expect(second, same(binding));
    expect(created, isFalse);

    expect(PinocchioBinding.ensureInitialized, throwsFlutterError);
    expect(() => PinocchioBinding.instance, throwsFlutterError);
  });
}

class _CombinedBinding extends WidgetsFlutterBinding
    with _OtherBindingMixin, PinocchioBindingMixin {
  _CombinedBinding(this.configuration);

  @override
  final PinocchioConfiguration configuration;
}

mixin _OtherBindingMixin on WidgetsBinding {
  bool otherInitialized = false;

  @override
  void initInstances() {
    super.initInstances();
    otherInitialized = true;
  }
}
