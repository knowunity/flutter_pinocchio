import 'package:pinocchio_flutter/src/binding/pinocchio_extension_names.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';
import 'package:pinocchio_flutter/src/binding/register_extension.dart';
import 'package:pinocchio_flutter/src/binding/register_extension_internal.dart';
import 'package:pinocchio_flutter/src/services/element_tree_finder.dart';
import 'package:pinocchio_flutter/src/services/log_store.dart';
import 'package:pinocchio_flutter/src/version.g.dart' as v;

/// Help text returned by `pinocchio.getLogs` when no log collector has been
/// configured. Carries setup instructions for the user.
const _logCollectorMissingHelp = '''Log collection is not configured.

To enable it, pass a LogCollector to PinocchioConfiguration:

  PinocchioBinding.ensureInitialized(
    PinocchioConfiguration(logCollector: collector),
  );

For the "logging" or "logger" package, copy the ready-made collector from
docs/APP_SETUP.md ("Forward your app's logs"):
https://github.com/knowunity/flutter_pinocchio/blob/main/docs/APP_SETUP.md#5-forward-your-apps-logs-optional

For anything else, use PrintLogCollector and call collector.addLog(message)
from your own logging listener.''';

/// Registers read-only informational `pinocchio.*` extensions.
///
/// [logStoreProvider] is read at call time (not capture time) because the
/// log store can be created lazily when the binding is configured with a
/// log collector.
void registerInfoExtensions({
  required ElementTreeFinder elementTreeFinder,
  required LogStore? Function() logStoreProvider,
}) {
  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.getVersion,
    callback: (params) async {
      return PinocchioExtensionResult.success({'version': v.version});
    },
  );

  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.interactiveElements,
    callback: (params) async {
      final elements = elementTreeFinder.findInteractiveElements();
      return PinocchioExtensionResult.success({'elements': elements});
    },
  );

  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.getLogs,
    callback: (params) async {
      final logStore = logStoreProvider();
      if (logStore == null) {
        return PinocchioExtensionResult.error(0, _logCollectorMissingHelp);
      }
      final logs = logStore.getLogs();
      return PinocchioExtensionResult.success({
        'logs': logs,
        'count': logs.length,
      });
    },
  );

  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.listExtensions,
    callback: (params) async {
      return PinocchioExtensionResult.success({
        'extensions': [
          for (final ext in customExtensionRegistry)
            {
              'name': ext.name,
              if (ext.description != null) 'description': ext.description,
            },
        ],
      });
    },
  );
}
