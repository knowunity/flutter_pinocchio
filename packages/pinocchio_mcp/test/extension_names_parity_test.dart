import 'dart:io';

import 'package:pinocchio_mcp/src/vm_service/pinocchio_extensions.dart';
import 'package:test/test.dart';

/// The server and the binding live in packages that can't import each other
/// (pure Dart vs. Flutter), so each keeps its own list of extension names.
/// This reads the binding's list from source and checks the two match.
void main() {
  test('server and binding define the same built-in extension names', () {
    final bindingFile = File(
      '../pinocchio_flutter/lib/src/binding/pinocchio_extension_names.dart',
    );
    expect(
      bindingFile.existsSync(),
      isTrue,
      reason: 'binding name list not found at ${bindingFile.path}',
    );

    final bindingNames = RegExp(r"static const \w+ = '([^']+)';")
        .allMatches(bindingFile.readAsStringSync())
        .map((m) => m.group(1)!)
        .toSet();

    expect(bindingNames, isNotEmpty);
    expect(
      PinocchioExtensions.all.toSet(),
      bindingNames,
      reason:
          'Update PinocchioExtensions (pinocchio_mcp) and '
          'PinocchioExtensionNames (pinocchio_flutter) together.',
    );
    expect(
      PinocchioExtensions.all.length,
      PinocchioExtensions.all.toSet().length,
      reason: 'PinocchioExtensions.all has duplicates',
    );
  });
}
