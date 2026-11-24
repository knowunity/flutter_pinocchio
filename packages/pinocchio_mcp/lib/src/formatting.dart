/// Builds a widget matcher map from tool/CLI arguments.
///
/// Supports matching by key, text, type, and coordinates.
Map<String, dynamic> buildMatcher(Map<String, dynamic> args) {
  final matcher = <String, dynamic>{};
  if (args['focused_element'] == true) {
    matcher['focused'] = true;
  }
  // Flatten coordinates for VM service (which only supports string->string)
  if (args['coordinates'] case final Map<String, dynamic> coordinates) {
    matcher['x'] = coordinates['x'];
    matcher['y'] = coordinates['y'];
  }
  if (args.containsKey('key')) {
    matcher['key'] = args['key'];
  }
  if (args.containsKey('text')) {
    matcher['text'] = args['text'];
  }
  if (args.containsKey('type')) {
    matcher['type'] = args['type'];
  }
  if (args.containsKey('x')) {
    matcher['x'] = args['x'];
  }
  if (args.containsKey('y')) {
    matcher['y'] = args['y'];
  }
  return matcher;
}
