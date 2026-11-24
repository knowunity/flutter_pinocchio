import 'package:logging/logging.dart' as logging;
import 'package:pinocchio_mcp/src/fast/session.dart';
import 'package:pinocchio_mcp/src/fast/targeting.dart';
import 'package:pinocchio_mcp/src/formatting.dart';
import 'package:pinocchio_mcp/src/vm_service/tools/tool_runner.dart';
import 'package:pinocchio_mcp/src/vm_service/pinocchio_extensions.dart';
import 'package:mcp_dart/mcp_dart.dart';

JsonSchema get _uidSchema => JsonSchema.string(
  description: 'Element uid from the snapshot (e.g. "e14"). Preferred.',
);

/// Registers the lower-traffic gesture escape hatches: `swipe`, `long_press`,
/// `double_tap`, `pinch_zoom`. Each addresses its target `uid ≫ key > label > '
/// text ≫ x,y`, performs the gesture, waits for the UI to settle, and returns
/// the new screen.
void registerGestureTools(
  McpServer server,
  FastSession session,
  logging.Logger logger,
) {
  final connector = session.connector;
  server
    ..registerTool(
      'swipe',
      description:
          'Swipe/drag. Element mode: uid/key/text + direction '
          '(left/right/up/down) + optional distance. Coordinate mode: '
          'startX/startY/endX/endY. For PageView, carousel, Dismissible, '
          'Slider. Returns the settled screen.',
      annotations: const ToolAnnotations(title: 'Swipe'),
      inputSchema: ToolInputSchema(
        properties: {
          'uid': _uidSchema,
          'key': JsonSchema.string(description: 'Element to swipe on.'),
          'text': JsonSchema.string(description: 'Element text.'),
          'direction': JsonSchema.string(
            description: 'left, right, up, or down.',
          ),
          'distance': JsonSchema.number(
            description: 'Distance in px (default 200).',
          ),
          'startX': JsonSchema.number(
            description: 'Start x (coordinate mode).',
          ),
          'startY': JsonSchema.number(
            description: 'Start y (coordinate mode).',
          ),
          'endX': JsonSchema.number(description: 'End x (coordinate mode).'),
          'endY': JsonSchema.number(description: 'End y (coordinate mode).'),
        },
      ),
      callback: (args, extra) async {
        try {
          final swipeArgs = <String, dynamic>{};
          if (args.containsKey('startX')) {
            if (!args.containsKey('startY') ||
                !args.containsKey('endX') ||
                !args.containsKey('endY')) {
              return errorResult(
                'Coordinate swipe needs startX, startY, endX, endY.',
              );
            }
            swipeArgs['startX'] = args['startX'].toString();
            swipeArgs['startY'] = args['startY'].toString();
            swipeArgs['endX'] = args['endX'].toString();
            swipeArgs['endY'] = args['endY'].toString();
          } else {
            if (!args.containsKey('direction')) {
              return errorResult(
                'Element swipe needs a direction (left/right/up/down).',
              );
            }
            final uid = parseUid(args['uid']);
            if (uid != null) {
              final e = await session.resolveUid(uid);
              swipeArgs['x'] = e.cx.toString();
              swipeArgs['y'] = e.cy.toString();
            } else {
              swipeArgs.addAll(buildMatcher(args));
            }
            swipeArgs['direction'] = args['direction'] as String;
            if (args.containsKey('distance')) {
              swipeArgs['distance'] = args['distance'].toString();
            }
          }
          await connector.call(PinocchioExtensions.swipe, swipeArgs);
          return session.buildResult('Swiped.');
        } on StaleUidException catch (e) {
          return session.staleResult(e.message);
        } catch (e) {
          return errorResult('swipe failed: $e');
        }
      },
    )
    ..registerTool(
      'long_press',
      description:
          'Long-press an element (uid/key/label/text/x,y), then return '
          'the settled screen.',
      annotations: const ToolAnnotations(title: 'Long Press'),
      inputSchema: ToolInputSchema(
        properties: {
          'uid': _uidSchema,
          'key': JsonSchema.string(description: 'Key of the element.'),
          'label': JsonSchema.string(description: 'Accessibility name.'),
          'text': JsonSchema.string(description: 'Text of the element.'),
          'x': JsonSchema.number(description: 'x — last resort.'),
          'y': JsonSchema.number(description: 'y — last resort.'),
        },
      ),
      callback: (args, extra) async {
        try {
          final m = await session.gestureMatcher(args);
          if (m == null) return errorResult('long_press needs a target.');
          await connector.call(PinocchioExtensions.longPress, m);
          return session.buildResult('Long pressed ${describeTarget(args)}.');
        } on StaleUidException catch (e) {
          return session.staleResult(e.message);
        } catch (e) {
          return errorResult('long_press failed: $e');
        }
      },
    )
    ..registerTool(
      'double_tap',
      description:
          'Double-tap an element (uid/key/label/text/x,y), then return '
          'the settled screen.',
      annotations: const ToolAnnotations(title: 'Double Tap'),
      inputSchema: ToolInputSchema(
        properties: {
          'uid': _uidSchema,
          'key': JsonSchema.string(description: 'Key of the element.'),
          'label': JsonSchema.string(description: 'Accessibility name.'),
          'text': JsonSchema.string(description: 'Text of the element.'),
          'x': JsonSchema.number(description: 'x — last resort.'),
          'y': JsonSchema.number(description: 'y — last resort.'),
        },
      ),
      callback: (args, extra) async {
        try {
          final m = await session.gestureMatcher(args);
          if (m == null) return errorResult('double_tap needs a target.');
          await connector.call(PinocchioExtensions.doubleTap, m);
          return session.buildResult('Double tapped ${describeTarget(args)}.');
        } on StaleUidException catch (e) {
          return session.staleResult(e.message);
        } catch (e) {
          return errorResult('double_tap failed: $e');
        }
      },
    )
    ..registerTool(
      'pinch_zoom',
      description:
          'Pinch-zoom on an element (uid/key/text/x,y). scale>1 zooms '
          'in, <1 out. Returns the settled screen.',
      annotations: const ToolAnnotations(title: 'Pinch Zoom'),
      inputSchema: ToolInputSchema(
        properties: {
          'uid': _uidSchema,
          'key': JsonSchema.string(description: 'Key of the element.'),
          'text': JsonSchema.string(description: 'Text of the element.'),
          'x': JsonSchema.number(description: 'x — last resort.'),
          'y': JsonSchema.number(description: 'y — last resort.'),
          'scale': JsonSchema.number(
            description: 'Zoom scale (>1 in, <1 out).',
          ),
          'start_distance': JsonSchema.number(
            description: 'Initial finger distance px (default 200).',
          ),
        },
        required: ['scale'],
      ),
      callback: (args, extra) async {
        final scale = (args['scale'] as num).toDouble();
        if (scale <= 0) return errorResult('scale must be a positive number.');
        final startDistance = (args['start_distance'] as num?)?.toDouble();
        if (startDistance != null && startDistance <= 0) {
          return errorResult('start_distance must be a positive number.');
        }
        try {
          final m = await session.gestureMatcher(args);
          if (m == null) return errorResult('pinch_zoom needs a target.');
          await connector.call(PinocchioExtensions.pinchZoom, {
            ...m,
            'scale': scale,
            if (startDistance != null) 'startDistance': startDistance,
          });
          return session.buildResult('Pinch zoomed ${describeTarget(args)}.');
        } on StaleUidException catch (e) {
          return session.staleResult(e.message);
        } catch (e) {
          return errorResult('pinch_zoom failed: $e');
        }
      },
    );
}
