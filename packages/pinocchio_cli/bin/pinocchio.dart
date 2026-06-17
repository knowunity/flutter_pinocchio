import 'dart:io';

import 'package:pinocchio_cli/src/cli/pinocchio_command_runner.dart';

Future<void> main(List<String> arguments) async {
  final exitCode = await PinocchioCommandRunner().run(arguments);
  exit(exitCode);
}
