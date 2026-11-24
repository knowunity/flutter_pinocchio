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

To enable log collection, provide a LogCollector via PinocchioConfiguration:

Option 1: Using the "logging" package (pub.dev/packages/logging)
  - Add dependency: flutter pub add pinocchio_logging
  - Initialize: PinocchioBinding.ensureInitialized(
      PinocchioConfiguration(logCollector: LoggingLogCollector()),
    );

Option 2: Using the "logger" package (pub.dev/packages/logger)
  - Add dependency: flutter pub add pinocchio_logger
  - Initialize: final collector = LoggerLogCollector();
    PinocchioBinding.ensureInitialized(
      PinocchioConfiguration(logCollector: collector),
    );
    final logger = Logger(output: MultiOutput([ConsoleOutput(), collector]));

Option 3: Using PrintLogCollector for custom logging
  - Initialize: final collector = PrintLogCollector();
    PinocchioBinding.ensureInitialized(
      PinocchioConfiguration(logCollector: collector),
    );
  - Call collector.addLog(message) from your logging listener.

See https://pub.dev/packages/pinocchio_flutter for more details.''';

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
