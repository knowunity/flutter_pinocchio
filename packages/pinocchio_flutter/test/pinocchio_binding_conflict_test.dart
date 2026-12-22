import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pinocchio_flutter/pinocchio_flutter.dart';

// Runs in its own file: a process can hold only one binding.
void main() {
  test('prints the error too when another binding is already installed', () {
    WidgetsFlutterBinding.ensureInitialized();

    final printed = <String?>[];
    final originalDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) => printed.add(message);
    addTearDown(() => debugPrint = originalDebugPrint);

    // Swallows the error, like an app's own error handler can.
    Object? swallowed;
    runZonedGuarded(
      PinocchioBinding.ensureInitialized,
      (error, _) => swallowed = error,
    );

    expect(swallowed, isFlutterError);
    expect(printed, [contains('a WidgetsFlutterBinding is already installed')]);
  });
}
