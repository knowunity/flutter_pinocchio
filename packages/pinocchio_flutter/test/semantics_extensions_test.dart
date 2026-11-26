// Reading semanticsOwner via pipelineOwner mirrors the production extension
// (which suppresses the same deprecation); the replacement API isn't a clean
// fit for grabbing the root semantics node in a widget test.
// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pinocchio_flutter/src/binding/extensions/semantics_extensions.dart';

/// Flattens a described semantics subtree into a list of nodes for easy
/// searching, depth-first.
List<Map<String, dynamic>> _flatten(Map<String, dynamic> node) {
  return [
    node,
    for (final child in (node['children'] as List? ?? const []))
      ..._flatten(child as Map<String, dynamic>),
  ];
}

void main() {
  group('describeSemanticsNodeForTest', () {
    testWidgets('reports which way a scrolled list can still move', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final controller = ScrollController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView.builder(
              controller: controller,
              itemCount: 100,
              itemBuilder: (_, i) =>
                  SizedBox(height: 80, child: Text('Item $i')),
            ),
          ),
        ),
      );

      List<String> listActions() {
        final root =
            tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!;
        final nodes = _flatten(describeSemanticsNodeForTest(root));
        return nodes
            .map((n) => (n['actions'] as List?)?.cast<String>() ?? const [])
            .firstWhere((a) => a.contains('scrollV'));
      }

      expect(listActions(), containsAll(['scrollV', 'scrollUp']));
      expect(listActions(), isNot(contains('scrollDown')));

      controller.jumpTo(1000);
      await tester.pumpAndSettle();
      expect(listActions(), containsAll(['scrollUp', 'scrollDown']));

      handle.dispose();
    });

    testWidgets('maps roles, states, and actions for common controls', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      var checked = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                const Text('Heading', semanticsLabel: 'Heading'),
                ElevatedButton(onPressed: () {}, child: const Text('Submit')),
                const TextField(
                  decoration: InputDecoration(labelText: 'Email'),
                ),
                StatefulBuilder(
                  builder: (context, setState) => Checkbox(
                    value: checked,
                    onChanged: (v) => setState(() => checked = v ?? false),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final root =
          tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!;
      final nodes = _flatten(describeSemanticsNodeForTest(root));

      final button = nodes.firstWhere((n) => n['label'] == 'Submit');
      expect(button['role'], 'button');
      expect(button['actions'], contains('tap'));

      // isTextField flag maps to the textField role (the setText action only
      // appears once the field is focused, so it isn't asserted here).
      final textField = nodes.firstWhere((n) => n['role'] == 'textField');
      expect(textField['actions'], contains('tap'));

      final checkbox = nodes.firstWhere((n) => n['role'] == 'checkbox');
      expect(checkbox['actions'], contains('tap'));

      // Every node carries a numeric id and a 4-element logical-point rect.
      expect(button['id'], isA<int>());
      expect((button['rect'] as List), hasLength(4));

      handle.dispose();
    });

    testWidgets('disabled control surfaces the disabled state', (tester) async {
      final handle = tester.ensureSemantics();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: null, // disabled
                child: const Text('Off'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final root =
          tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!;
      final nodes = _flatten(describeSemanticsNodeForTest(root));
      final button = nodes.firstWhere((n) => n['label'] == 'Off');

      expect(button['role'], 'button');
      expect(button['state'], contains('disabled'));

      handle.dispose();
    });

    testWidgets('dpr pre-scale converts physical rects to logical points', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: Center(child: Text('x'))),
        ),
      );
      await tester.pumpAndSettle();

      final root =
          tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!;

      final unscaled = describeSemanticsNodeForTest(root)['rect'] as List;
      final scaled =
          describeSemanticsNodeForTest(root, dpr: 2.0)['rect'] as List;

      // The root rect spans the view; scaling by 1/2 halves its extent.
      expect((scaled[2] as int) * 2, closeTo(unscaled[2] as int, 2));
      expect((scaled[3] as int) * 2, closeTo(unscaled[3] as int, 2));

      handle.dispose();
    });
  });
}
