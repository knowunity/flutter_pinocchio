// Reading semanticsOwner via pipelineOwner mirrors the production extension.
// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pinocchio_flutter/src/binding/extensions/semantics_extensions.dart';
import 'package:pinocchio_flutter/src/services/semantics_keys.dart';

/// Depth-first list of described nodes.
List<Map<String, dynamic>> _flatten(Map<String, dynamic> node) => [
  node,
  for (final child in (node['children'] as List? ?? const []))
    ..._flatten(child as Map<String, dynamic>),
];

/// Pumps [body] and returns the described tree, keys attached.
Future<List<Map<String, dynamic>>> _describe(
  WidgetTester tester,
  Widget body,
) async {
  final handle = tester.ensureSemantics();
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: body)));
  await tester.pumpAndSettle();
  final keys = collectSemanticsKeys(tester.binding.rootElement);
  final root = tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!;
  final nodes = _flatten(describeSemanticsNodeForTest(root, keys: keys));
  handle.dispose();
  return nodes;
}

Map<String, dynamic> _withLabel(List<Map<String, dynamic>> nodes, String l) =>
    nodes.singleWhere((n) => n['label'] == l);

List<String> _keys(List<Map<String, dynamic>> nodes) => [
  for (final n in nodes)
    if (n['key'] case final String k) k,
];

void main() {
  testWidgets('key on a button lands on the button node', (tester) async {
    final nodes = await _describe(
      tester,
      Center(
        child: ElevatedButton(
          key: const ValueKey('save'),
          onPressed: () {},
          child: const Text('Save'),
        ),
      ),
    );
    final button = _withLabel(nodes, 'Save');
    expect(button['role'], 'button');
    expect(button['key'], 'save');
  });

  testWidgets('key on a TextField lands on the text-field node', (
    tester,
  ) async {
    final nodes = await _describe(
      tester,
      const Center(
        child: SizedBox(
          width: 200,
          child: TextField(
            key: ValueKey('email'),
            decoration: InputDecoration(labelText: 'Email'),
          ),
        ),
      ),
    );
    final field = nodes.singleWhere((n) => n['role'] == 'textField');
    expect(field['key'], 'email');
  });

  testWidgets('key on a field with helper text lands on the text field', (
    tester,
  ) async {
    final nodes = await _describe(
      tester,
      Center(
        child: SizedBox(
          width: 300,
          child: TextFormField(
            key: const ValueKey('bio'),
            decoration: const InputDecoration(
              labelText: 'Bio',
              helperText: 'Max 20 chars',
            ),
          ),
        ),
      ),
    );
    final field = nodes.singleWhere((n) => n['role'] == 'textField');
    expect(field['key'], 'bio');
    expect(_keys(nodes), ['bio']);
  });

  testWidgets(
    'key on a list-item field lands on the item node it merged into',
    (tester) async {
      final nodes = await _describe(
        tester,
        Form(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TextFormField(
                key: const ValueKey('bio'),
                decoration: const InputDecoration(
                  labelText: 'Bio',
                  border: OutlineInputBorder(),
                  helperText: 'Max 20 chars',
                ),
              ),
            ],
          ),
        ),
      );
      final field = nodes.singleWhere((n) => n['role'] == 'textField');
      expect(field['key'], 'bio');
      expect(_keys(nodes), ['bio']);
    },
  );

  testWidgets('key on Text inside a button is merged up to the button', (
    tester,
  ) async {
    final nodes = await _describe(
      tester,
      Center(
        child: TextButton(
          onPressed: () {},
          child: const Text('Next', key: ValueKey('next-label')),
        ),
      ),
    );
    expect(_withLabel(nodes, 'Next')['key'], 'next-label');
  });

  testWidgets('key on Padding around a button descends to the button', (
    tester,
  ) async {
    final nodes = await _describe(
      tester,
      Center(
        child: Padding(
          key: const ValueKey('ok-wrapper'),
          padding: const EdgeInsets.all(8),
          child: ElevatedButton(onPressed: () {}, child: const Text('OK')),
        ),
      ),
    );
    expect(_withLabel(nodes, 'OK')['key'], 'ok-wrapper');
  });

  testWidgets('key on a Column of two buttons is dropped (ambiguous)', (
    tester,
  ) async {
    final nodes = await _describe(
      tester,
      Center(
        child: Column(
          key: const ValueKey('actions'),
          mainAxisSize: MainAxisSize.min,
          children: [
            ElevatedButton(onPressed: () {}, child: const Text('A')),
            ElevatedButton(onPressed: () {}, child: const Text('B')),
          ],
        ),
      ),
    );
    expect(_keys(nodes), isNot(contains('actions')));
  });

  testWidgets('key on a decorative box is dropped', (tester) async {
    final nodes = await _describe(
      tester,
      const Column(
        children: [
          Text('Title'),
          SizedBox(key: ValueKey('spacer'), height: 8, width: 8),
          Text('Body'),
        ],
      ),
    );
    expect(_keys(nodes), isNot(contains('spacer')));
  });

  testWidgets('nested keys on one node: the innermost wins', (tester) async {
    final nodes = await _describe(
      tester,
      Center(
        child: Padding(
          key: const ValueKey('outer'),
          padding: const EdgeInsets.all(4),
          child: ElevatedButton(
            key: const ValueKey('inner'),
            onPressed: () {},
            child: const Text('Go'),
          ),
        ),
      ),
    );
    expect(_withLabel(nodes, 'Go')['key'], 'inner');
  });

  testWidgets('non-String ValueKeys are ignored', (tester) async {
    final nodes = await _describe(
      tester,
      Center(
        child: ElevatedButton(
          key: const ValueKey(42),
          onPressed: () {},
          child: const Text('Num'),
        ),
      ),
    );
    expect(_withLabel(nodes, 'Num').containsKey('key'), isFalse);
  });
}
