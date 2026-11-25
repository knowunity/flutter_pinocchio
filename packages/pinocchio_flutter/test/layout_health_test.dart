import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pinocchio_flutter/src/binding/extensions/layout_health_extension.dart';
import 'package:pinocchio_flutter/src/binding/extensions/semantics_extensions.dart';
import 'package:pinocchio_flutter/src/services/layout_error_sink.dart';

/// Runs the layout-health collector against the currently-pumped tree, wiring
/// the render root + described semantics + view size exactly as the extension
/// does in production.
List<LayoutIssue> collectFor(
  WidgetTester tester, {
  List<CapturedLayoutError> overflowErrors = const [],
  bool includeOverlap = false,
}) {
  final dpr = tester.view.devicePixelRatio;
  return collectLayoutIssues(
    root: tester.binding.renderViews.first,
    semantics: describeCurrentSemanticsTree(dpr: dpr),
    viewSize: tester.view.physicalSize / dpr,
    overflowErrors: overflowErrors,
    includeOverlap: includeOverlap,
  ).issues;
}

void main() {
  group('LayoutErrorSink.parseOverflow', () {
    test('parses a RenderFlex overflow report', () {
      final e = LayoutErrorSink.parseOverflow(
        'A RenderFlex overflowed by 42.0 pixels on the right.\nmore text',
      );
      expect(e, isNotNull);
      expect(e!.isOverflow, isTrue);
      expect(e.pixels, 42.0);
      expect(e.direction, 'right');
      expect(e.message, 'A RenderFlex overflowed by 42.0 pixels on the right.');
    });

    test('parses a multi-edge overflow direction', () {
      final e = LayoutErrorSink.parseOverflow(
        'A RenderFlex overflowed by 8.0 pixels on the bottom and right.',
      );
      expect(e?.direction, 'bottom and right');
    });

    test('returns null for non-overflow messages', () {
      expect(LayoutErrorSink.parseOverflow('Some other error'), isNull);
    });
  });

  group('collectLayoutIssues', () {
    testWidgets('clean screen reports no issues', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ElevatedButton(onPressed: () {}, child: const Text('OK')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(collectFor(tester), isEmpty);
      handle.dispose();
    });

    testWidgets('overflow is harvested from the error sink (no recompute)', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );
      await tester.pumpAndSettle();

      final issues = collectFor(
        tester,
        overflowErrors: const [
          CapturedLayoutError(
            message: 'A RenderFlex overflowed by 8.0 pixels on the right.',
            pixels: 8,
            direction: 'right',
          ),
        ],
      );
      final overflow = issues.singleWhere((i) => i.type == 'overflow');
      expect(overflow.severity, 'high');
      expect(overflow.detail, 'overflowed 8px right');
      handle.dispose();
    });

    testWidgets('off-screen tappable element is flagged with its uid', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Transform.translate(
              // Push entirely past the bottom-right of the 800x600 test view.
              offset: const Offset(2000, 2000),
              child: ElevatedButton(
                onPressed: () {},
                child: const Text('Hidden CTA'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final issue = collectFor(
        tester,
      ).singleWhere((i) => i.type == 'offscreen');
      expect(issue.severity, 'high');
      expect(issue.label, 'Hidden CTA');
      expect(issue.uid, isNotNull);
      expect(issue.detail, contains('viewport'));
      handle.dispose();
    });

    testWidgets('on-screen tappable element is NOT flagged off-screen', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ElevatedButton(onPressed: () {}, child: const Text('Go')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(collectFor(tester).where((i) => i.type == 'offscreen'), isEmpty);
      handle.dispose();
    });

    testWidgets('opacity-0 content is flagged invisible (zerosize)', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: Opacity(
                opacity: 0,
                // Keep semantics so the hidden control is still a tap target —
                // a present-but-invisible button is the genuine bug we flag
                // (plain opacity-0 strips semantics and is treated as absent).
                alwaysIncludeSemantics: true,
                child: ElevatedButton(
                  onPressed: () {},
                  child: const Text('Secret'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final issue = collectFor(tester).firstWhere((i) => i.type == 'zerosize');
      expect(issue.detail, contains('opacity'));
      handle.dispose();
    });

    testWidgets('truncated text is detected via didExceedMaxLines', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 40,
                child: Text(
                  'A very long heading that cannot possibly fit on one line',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final issue = collectFor(tester).firstWhere((i) => i.type == 'truncated');
      expect(issue.severity, 'medium');
      expect(issue.method, 'didExceedMaxLines');
      handle.dispose();
    });

    testWidgets('crashed: a RenderErrorBox is reported first, high severity', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ErrorWidget.withDetails(message: 'boom'),
        ),
      );
      await tester.pumpAndSettle();

      final issues = collectFor(tester);
      expect(issues.first.type, 'crashed');
      expect(issues.first.severity, 'high');
      handle.dispose();
    });

    testWidgets('a tap target cut by a non-scroll clip is flagged clipped', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              // A 240px-wide button laid out inside a 100px-wide ClipRect:
              // its right half is cut off by a fixed (non-scroll) clip.
              child: ClipRect(
                child: SizedBox(
                  width: 100,
                  height: 60,
                  child: OverflowBox(
                    maxWidth: 240,
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                      width: 240,
                      child: ElevatedButton(
                        onPressed: () {},
                        child: const Text('CTA'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final issue = collectFor(tester).singleWhere((i) => i.type == 'clipped');
      expect(issue.uid, isNotNull);
      expect(issue.severity, 'high');
      expect(issue.detail, contains('clipped'));
      handle.dispose();
    });

    testWidgets('a tap target that fits inside a rounded clip is NOT clipped', (
      tester,
    ) async {
      // ClipRRect (rounded card) whose child fits — the common case; must not
      // false-positive on corner rounding.
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 200,
                  height: 80,
                  child: Center(
                    child: ElevatedButton(
                      onPressed: () {},
                      child: const Text('Inside'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(collectFor(tester).where((i) => i.type == 'clipped'), isEmpty);
      handle.dispose();
    });

    testWidgets('a clipped IMAGE is NOT flagged (cover-crop is by design)', (
      tester,
    ) async {
      // Same geometry as the clipped-button test, but the cut element is an
      // Image (a tap target via GestureDetector). Images are routinely clipped
      // by design, so this must not be flagged. Reproduces the Gate-5
      // background-image false positive.
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ClipRect(
                child: SizedBox(
                  width: 100,
                  height: 60,
                  child: OverflowBox(
                    maxWidth: 240,
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                      width: 240,
                      child: GestureDetector(
                        onTap: () {},
                        child: Semantics(
                          image: true,
                          label: 'Banner',
                          child: const ColoredBox(color: Color(0xFF888888)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(collectFor(tester).where((i) => i.type == 'clipped'), isEmpty);
      handle.dispose();
    });

    testWidgets('a carousel item clipped along the scroll axis is NOT clipped', (
      tester,
    ) async {
      // A horizontal ListView inside a ClipRect narrower than its content: the
      // item straddling the right edge is cut on the SCROLL axis — expected, the
      // user scrolls to it. Reproduces the Gate-5 horizontal-pill false positive.
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ClipRect(
                child: SizedBox(
                  width: 150,
                  height: 60,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (var i = 0; i < 4; i++)
                        SizedBox(
                          width: 100,
                          child: ElevatedButton(
                            onPressed: () {},
                            child: Text('B$i'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(collectFor(tester).where((i) => i.type == 'clipped'), isEmpty);
      handle.dispose();
    });

    testWidgets('an opacity-0 layer with no tap target is NOT flagged', (
      tester,
    ) async {
      // A purely decorative opacity-0 wrapper (an animation/transition layer) —
      // common on every screen; must not be flagged. Only a hidden TAP TARGET
      // counts (covered by the opacity-0 button test above).
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: Opacity(
                opacity: 0,
                child: Container(width: 100, height: 100, color: Colors.red),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(collectFor(tester).where((i) => i.type == 'zerosize'), isEmpty);
      handle.dispose();
    });

    testWidgets(
      'overlapping tap targets are flagged only with include_overlap',
      (tester) async {
        final handle = tester.ensureSemantics();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Stack(
                children: [
                  Positioned(
                    left: 0,
                    top: 0,
                    child: SizedBox(
                      width: 100,
                      height: 60,
                      child: ElevatedButton(
                        onPressed: () {},
                        child: const Text('A'),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 50,
                    top: 0,
                    child: SizedBox(
                      width: 100,
                      height: 60,
                      child: ElevatedButton(
                        onPressed: () {},
                        child: const Text('B'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Default report stays free of the noisy detector.
        expect(collectFor(tester).where((i) => i.type == 'overlap'), isEmpty);

        final issue = collectFor(
          tester,
          includeOverlap: true,
        ).singleWhere((i) => i.type == 'overlap');
        expect(issue.severity, 'medium');
        expect(issue.uid, isNotNull);
        expect(issue.detail, contains('overlaps'));
        handle.dispose();
      },
    );

    testWidgets('a tap target nested in a tappable parent is NOT overlap', (
      tester,
    ) async {
      // A button inside a tappable card legitimately overlaps it — the
      // ancestor/descendant exclusion must suppress this.
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: GestureDetector(
                onTap: () {},
                child: Container(
                  width: 200,
                  height: 100,
                  color: const Color(0xFF2196F3),
                  child: Center(
                    child: ElevatedButton(
                      onPressed: () {},
                      child: const Text('Buy'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        collectFor(
          tester,
          includeOverlap: true,
        ).where((i) => i.type == 'overlap'),
        isEmpty,
      );
      handle.dispose();
    });

    testWidgets('scrolled-away list items are NOT flagged off-screen', (
      tester,
    ) async {
      // The framework marks below-the-fold list items hidden; they are
      // scrolled away (expected), not positioned off-screen (a bug).
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                for (var i = 0; i < 40; i++)
                  ListTile(title: Text('Item $i'), onTap: () {}),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(collectFor(tester), isEmpty);
      handle.dispose();
    });

    // Gate 5 — defect harness: a single screen with known defects must report
    // exactly those, and known-good content must add no false positives.
    testWidgets('defect harness reports exactly the planted defects', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                // known-good controls (must NOT be flagged)
                ElevatedButton(onPressed: () {}, child: const Text('Save')),
                const Text('A perfectly fine subtitle'),
                // truncated title
                const SizedBox(
                  width: 40,
                  child: Text(
                    'A very long heading that cannot fit on one line',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                // invisible (opacity 0) price — semantics kept, so it stays a
                // tap target (a present-but-invisible control = real bug)
                Opacity(
                  opacity: 0,
                  alwaysIncludeSemantics: true,
                  child: ElevatedButton(
                    onPressed: () {},
                    child: const Text(r'$9.99'),
                  ),
                ),
                // off-screen CTA
                Transform.translate(
                  offset: const Offset(3000, 0),
                  child: ElevatedButton(
                    onPressed: () {},
                    child: const Text('Buy now'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final counts = countByType(
        collectLayoutIssues(
          root: tester.binding.renderViews.first,
          semantics: describeCurrentSemanticsTree(
            dpr: tester.view.devicePixelRatio,
          ),
          viewSize: tester.view.physicalSize / tester.view.devicePixelRatio,
          overflowErrors: const [
            CapturedLayoutError(
              message: 'A RenderFlex overflowed by 12.0 pixels on the right.',
              pixels: 12,
              direction: 'right',
            ),
          ],
        ).issues,
      );

      expect(counts['overflow'], 1);
      expect(counts['offscreen'], 1);
      expect(counts['truncated'], 1);
      expect(counts['zerosize'], 1);
      expect(counts['crashed'], 0);
      handle.dispose();
    });

    testWidgets('countByType always carries the full stable shape', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SizedBox.shrink())),
      );
      await tester.pumpAndSettle();

      final counts = countByType(collectFor(tester));
      expect(
        counts.keys,
        containsAll(<String>[
          'crashed',
          'overflow',
          'offscreen',
          'clipped',
          'zerosize',
          'truncated',
          'overlap',
        ]),
      );
      expect(counts.values.every((v) => v == 0), isTrue);
      handle.dispose();
    });
  });
}
