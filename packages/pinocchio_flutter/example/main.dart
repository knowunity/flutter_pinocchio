// Initialize the Pinocchio binding before runApp, in debug builds only.
// A full multi-page app lives in the repository's example/ folder:
// https://github.com/knowunity/flutter_pinocchio/tree/main/example
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:pinocchio_flutter/pinocchio_flutter.dart';

void main() {
  if (kDebugMode) {
    PinocchioBinding.ensureInitialized();
  } else {
    WidgetsFlutterBinding.ensureInitialized();
  }
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return const Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: Text('Hello, Pinocchio')),
    );
  }
}
