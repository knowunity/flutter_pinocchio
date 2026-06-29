import 'package:flutter/foundation.dart';

/// A layout error the framework reported, captured for later harvesting by
/// `pinocchio.layoutHealth`.
///
/// The canonical case is RenderFlex overflow ("A RenderFlex overflowed by 8.0
/// pixels on the right."), where [pixels] and [direction] are parsed out; for
/// any other captured layout error they are null and only [message] is kept.
@immutable
class CapturedLayoutError {
  const CapturedLayoutError({
    required this.message,
    this.pixels,
    this.direction,
  });

  /// The first line of the framework's error message.
  final String message;

  /// Overflow amount in logical pixels, when the message was a parsable
  /// overflow report; null otherwise.
  final double? pixels;

  /// The overflowing edge phrase ("right", "bottom", "bottom and right"), when
  /// parsable; null otherwise.
  final String? direction;

  /// Whether this was a parsable overflow report (carries [pixels]/[direction]).
  bool get isOverflow => pixels != null;
}

/// Captures Flutter's own layout errors by chaining [FlutterError.onError], so
/// `pinocchio.layoutHealth` can **harvest** overflow the framework already
/// detected rather than re-running layout math (the overflow amount lives in a
/// private `RenderFlex._overflow` field — the engine computed it and announced
/// it via `FlutterError`; we capture the announcement).
///
/// The previous handler is always invoked afterwards — errors are never
/// swallowed. Only overflow reports are retained; other rendering errors that
/// produce a visible `ErrorWidget` are caught separately by the render-tree
/// walk (the `crashed` detector), so the sink stays focused and false-positive
/// free.
class LayoutErrorSink {
  LayoutErrorSink({int maxErrors = 100}) : _maxErrors = maxErrors;

  final int _maxErrors;
  final _errors = <CapturedLayoutError>[];
  FlutterExceptionHandler? _previous;
  bool _installed = false;

  // "A RenderFlex overflowed by 1234.0 pixels on the bottom." — group 1 is the
  // amount, group 2 the edge phrase (up to the sentence-ending period).
  static final _overflowPattern = RegExp(
    r'overflowed by ([\d.]+) pixels on the ([a-z ]+?)\.',
  );

  /// Parses a framework error message into a [CapturedLayoutError] if it is an
  /// overflow report, else null. Exposed for unit testing the regex without a
  /// live `FlutterError.onError`.
  @visibleForTesting
  static CapturedLayoutError? parseOverflow(String message) {
    final m = _overflowPattern.firstMatch(message);
    if (m == null) return null;
    return CapturedLayoutError(
      message: message.split('\n').first,
      pixels: double.tryParse(m.group(1)!),
      direction: m.group(2),
    );
  }

  /// Installs the chaining error handler. Idempotent.
  void install() {
    if (_installed) return;
    _previous = FlutterError.onError;
    FlutterError.onError = _handle;
    _installed = true;
  }

  void _handle(FlutterErrorDetails details) {
    final captured = parseOverflow(details.exceptionAsString());
    if (captured != null) _add(captured);
    _previous?.call(details);
  }

  void _add(CapturedLayoutError error) {
    _errors.add(error);
    if (_errors.length > _maxErrors) _errors.removeAt(0);
  }

  /// Returns the captured errors and clears the buffer, so each `layoutHealth`
  /// call reports overflow seen since the previous call (≈ since the screen
  /// settled). A persistent overflow that does not re-fire between two
  /// consecutive checks therefore only appears on the first — acceptable for
  /// the navigate→check flow this serves.
  List<CapturedLayoutError> drain() {
    final out = List<CapturedLayoutError>.unmodifiable(_errors);
    _errors.clear();
    return out;
  }

  /// Clears captured errors without returning them (used on hot reload, where
  /// the previous frame's defects no longer describe the screen).
  void clear() => _errors.clear();
}
