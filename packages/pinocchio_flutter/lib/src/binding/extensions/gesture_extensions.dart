import 'package:flutter/widgets.dart';
import 'package:pinocchio_flutter/src/binding/extensions/extension_helpers.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_configuration.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_names.dart';
import 'package:pinocchio_flutter/src/binding/pinocchio_extension_result.dart';
import 'package:pinocchio_flutter/src/binding/register_extension_internal.dart';
import 'package:pinocchio_flutter/src/services/gesture_dispatcher.dart';
import 'package:pinocchio_flutter/src/services/scroll_simulator.dart';
import 'package:pinocchio_flutter/src/services/widget_finder.dart';
import 'package:pinocchio_flutter/src/services/widget_matcher.dart';

/// Registers gesture-based `pinocchio.*` extensions: tap, doubleTap,
/// longPress, swipe, pinchZoom, scrollTo.
void registerGestureExtensions({
  required GestureDispatcher gestureDispatcher,
  required WidgetFinder widgetFinder,
  required ScrollSimulator scrollSimulator,
  required PinocchioConfiguration configuration,
}) {
  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.tap,
    callback: (params) async {
      final matcher = WidgetMatcher.fromJson(params);
      await gestureDispatcher.tap(matcher, widgetFinder, configuration);
      return PinocchioExtensionResult.success({
        'message': 'Tapped element matching: ${matcher.toJson()}',
      });
    },
  );

  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.doubleTap,
    callback: (params) async {
      final parsed = parseDurationMs(
        params,
        'delay',
        defaultValue: const Duration(milliseconds: 100),
        requirePositive: true,
      );
      if (parsed.error case final error?) {
        return error;
      }
      final matcher = WidgetMatcher.fromJson(params);
      await gestureDispatcher.doubleTap(
        matcher,
        widgetFinder,
        configuration,
        delay: parsed.duration!,
      );
      return PinocchioExtensionResult.success({
        'message': 'Double tapped element matching: ${matcher.toJson()}',
      });
    },
  );

  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.longPress,
    callback: (params) async {
      final parsed = parseDurationMs(
        params,
        'duration',
        defaultValue: const Duration(milliseconds: 600),
      );
      if (parsed.error case final error?) {
        return error;
      }
      final matcher = WidgetMatcher.fromJson(params);
      await gestureDispatcher.longPress(
        matcher,
        widgetFinder,
        configuration,
        duration: parsed.duration!,
      );
      return PinocchioExtensionResult.success({
        'message': 'Long pressed element matching: ${matcher.toJson()}',
      });
    },
  );

  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.swipe,
    callback: (params) async {
      if (params.containsKey('startX')) {
        final startXStr = params['startX'];
        final startYStr = params['startY'];
        final endXStr = params['endX'];
        final endYStr = params['endY'];

        if (startXStr == null ||
            startYStr == null ||
            endXStr == null ||
            endYStr == null) {
          return PinocchioExtensionResult.invalidParams(
            'Coordinate-based swipe requires all of: '
            'startX, startY, endX, endY',
          );
        }

        final startX = double.tryParse(startXStr);
        final startY = double.tryParse(startYStr);
        final endX = double.tryParse(endXStr);
        final endY = double.tryParse(endYStr);

        if (startX == null || startY == null || endX == null || endY == null) {
          return PinocchioExtensionResult.invalidParams(
            'Invalid coordinate values. '
            'startX, startY, endX, endY must be valid numbers.',
          );
        }

        await gestureDispatcher.drag(
          Offset(startX, startY),
          Offset(endX, endY),
        );

        return PinocchioExtensionResult.success({
          'message': 'Swiped from ($startX, $startY) to ($endX, $endY)',
        });
      }

      final matcher = WidgetMatcher.fromJson(params);
      final direction = params['direction'];
      if (direction == null) {
        return PinocchioExtensionResult.invalidParams(
          'Missing required parameter: direction '
          '(must be one of: left, right, up, down)',
        );
      }

      final distanceStr = params['distance'];
      final double distance;
      if (distanceStr != null) {
        final parsed = double.tryParse(distanceStr);
        if (parsed == null) {
          return PinocchioExtensionResult.invalidParams(
            'Invalid distance value: "$distanceStr". '
            'Must be a valid number.',
          );
        }
        distance = parsed;
      } else {
        distance = 200.0;
      }

      await gestureDispatcher.swipe(
        matcher,
        widgetFinder,
        configuration,
        direction: direction,
        distance: distance,
      );

      return PinocchioExtensionResult.success({
        'message': 'Swiped $direction on element matching: ${matcher.toJson()}',
      });
    },
  );

  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.pinchZoom,
    callback: (params) async {
      // `scale` is required, so handle it inline rather than via the
      // optional-with-default helper.
      final rawScale = params['scale'];
      if (rawScale == null) {
        return PinocchioExtensionResult.invalidParams(
          'Missing required parameter: scale',
        );
      }
      final scale = double.tryParse(rawScale);
      if (scale == null || scale <= 0) {
        return PinocchioExtensionResult.invalidParams(
          'Parameter "scale" must be a positive number, got "$rawScale"',
        );
      }

      final distanceParse = parsePositiveDouble(
        params,
        'startDistance',
        defaultValue: 200.0,
      );
      if (distanceParse.error case final error?) {
        return error;
      }

      final WidgetMatcher matcher;
      try {
        matcher = WidgetMatcher.fromJson(params);
      } on ArgumentError {
        return PinocchioExtensionResult.invalidParams(
          'Missing required selector: provide "key", "text", "type", '
          'or "x" & "y" coordinates.',
        );
      }

      await gestureDispatcher.pinchZoom(
        matcher,
        widgetFinder,
        configuration,
        scale: scale,
        startDistance: distanceParse.value!,
      );

      return PinocchioExtensionResult.success({
        'message':
            'Pinch zoomed (scale: $scale) on element matching: '
            '${matcher.toJson()}',
      });
    },
  );

  registerInternalPinocchioExtension(
    name: PinocchioExtensionNames.scrollTo,
    callback: (params) async {
      final matcher = WidgetMatcher.fromJson(params);
      await scrollSimulator.scrollUntilVisible(matcher, configuration);
      return PinocchioExtensionResult.success({
        'message': 'Scrolled to element matching: ${matcher.toJson()}',
      });
    },
  );
}
