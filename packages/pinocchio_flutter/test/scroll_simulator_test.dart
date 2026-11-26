import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pinocchio_flutter/pinocchio_flutter.dart';
import 'package:pinocchio_flutter/src/services/gesture_dispatcher.dart';
import 'package:pinocchio_flutter/src/services/scroll_simulator.dart';
import 'package:pinocchio_flutter/src/services/widget_finder.dart';

const _timeout = Timeout(Duration(seconds: 30));
const _configuration = PinocchioConfiguration();

void main() {
  group('ScrollSimulator.scrollUntilVisible', () {
    testWidgets(
      'scrolls down then finds a target above by reversing direction',
      timeout: _timeout,
      (WidgetTester tester) async {
        final controller = ScrollController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildItemsApp(controller: controller, itemCount: 20, itemExtent: 80),
        );

        final simulator = ScrollSimulator(
          _WidgetTesterGestureDispatcher(tester, find.byType(Scrollable).first),
          WidgetFinder(),
        );

        await simulator.scrollUntilVisible(
          const KeyMatcher('item_10'),
          _configuration,
        );
        await tester.pump();

        final offsetAfterScrollingDown = controller.offset;
        expect(find.byKey(const ValueKey('item_10')), findsOneWidget);
        expect(offsetAfterScrollingDown, greaterThan(0));

        await simulator.scrollUntilVisible(
          const KeyMatcher('item_2'),
          _configuration,
        );
        await tester.pump();

        expect(find.byKey(const ValueKey('item_2')), findsOneWidget);
        expect(controller.offset, lessThan(offsetAfterScrollingDown));
      },
    );

    testWidgets(
      'uses adaptive attempts and reaches targets beyond 50 when needed',
      timeout: _timeout,
      (WidgetTester tester) async {
        final controller = ScrollController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildItemsApp(
            controller: controller,
            itemCount: 140,
            itemExtent: 80,
          ),
        );

        final simulator = ScrollSimulator(
          _WidgetTesterGestureDispatcher(tester, find.byType(Scrollable).first),
          WidgetFinder(),
        );

        await simulator.scrollUntilVisible(
          const KeyMatcher('item_90'),
          _configuration,
        );
        await tester.pump();

        expect(find.byKey(const ValueKey('item_90')), findsOneWidget);
        expect(controller.offset, greaterThan(50 * 64.0));
      },
    );

    testWidgets(
      'applies a hard default cap for very large scroll extents',
      timeout: _timeout,
      (WidgetTester tester) async {
        final controller = ScrollController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          _buildItemsApp(
            controller: controller,
            itemCount: 10000,
            itemExtent: 80,
          ),
        );

        final dispatcher = _WidgetTesterGestureDispatcher(
          tester,
          find.byType(Scrollable).first,
        );
        final simulator = ScrollSimulator(dispatcher, WidgetFinder());

        await expectLater(
          () => simulator.scrollUntilVisible(
            const KeyMatcher('missing_item'),
            _configuration,
          ),
          throwsA(isA<StateError>()),
        );
        await tester.pump();

        expect(dispatcher.dragCount, 200);
      },
    );
  });

  // A paginated list keeps growing as it scrolls, so its end may never come
  // within the attempt budget. A card scrolled away above must be searched
  // for toward the start first.
  group('ScrollSimulator.scrollUntilVisible in an endless list', () {
    testWidgets(
      'scrolls back to a card that was scrolled away and disposed',
      timeout: _timeout,
      (WidgetTester tester) async {
        final controller = ScrollController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: _cardList(itemCount: null, controller: controller),
            ),
          ),
        );
        controller.jumpTo(2000);
        await tester.pump();
        expect(find.byKey(const ValueKey('card_2')), findsNothing);

        final simulator = ScrollSimulator(
          _CoordinateGestureDispatcher(tester),
          WidgetFinder(),
        );
        await simulator.scrollUntilVisible(
          const KeyMatcher('card_2'),
          _configuration,
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey('card_2')).hitTestable(),
          findsWidgets,
        );
      },
    );

    testWidgets(
      'scrolls toward a card built just above the viewport',
      timeout: _timeout,
      (WidgetTester tester) async {
        final controller = ScrollController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: _cardList(itemCount: null, controller: controller),
            ),
          ),
        );
        controller.jumpTo(2000);
        await tester.pump();
        // Built in the cache extent above the viewport, but not on screen.
        expect(
          find.byKey(const ValueKey('card_14'), skipOffstage: false),
          findsWidgets,
        );
        expect(
          find.byKey(const ValueKey('card_14')).hitTestable(),
          findsNothing,
        );

        final dispatcher = _CoordinateGestureDispatcher(tester);
        final simulator = ScrollSimulator(dispatcher, WidgetFinder());
        await simulator.scrollUntilVisible(
          const KeyMatcher('card_14'),
          _configuration,
        );

        expect(controller.offset, lessThan(2000));
        expect(dispatcher.dragCount, lessThan(5));
      },
    );
  });

  // A keyed card can exist more than once in the element tree: in an
  // IndexedStack child that isn't shown, a kept-alive tab, or a route below
  // the current one. Only the copy on screen can become visible.
  group('ScrollSimulator.scrollUntilVisible with an offstage duplicate', () {
    testWidgets(
      'finds a key-forwarding card on screen without a duplicate',
      timeout: _timeout,
      (WidgetTester tester) async {
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: _cardList(itemCount: 40))),
        );
        final dispatcher = _CoordinateGestureDispatcher(tester);
        final simulator = ScrollSimulator(dispatcher, WidgetFinder());

        await simulator.scrollUntilVisible(
          const KeyMatcher('card_1'),
          _configuration,
        );

        expect(dispatcher.dragCount, 0);
      },
    );

    testWidgets(
      'finds a card on screen when a hidden IndexedStack child has the same key',
      timeout: _timeout,
      (WidgetTester tester) async {
        await tester.pumpWidget(_buildIndexedStackApp());
        final dispatcher = _CoordinateGestureDispatcher(tester);
        final simulator = ScrollSimulator(dispatcher, WidgetFinder());

        await simulator.scrollUntilVisible(
          const KeyMatcher('card_1'),
          _configuration,
        );

        expect(dispatcher.dragCount, 0);
      },
    );

    testWidgets(
      'scrolls the list on screen, not the hidden copy, to reach a card',
      timeout: _timeout,
      (WidgetTester tester) async {
        final controller = ScrollController();
        addTearDown(controller.dispose);
        await tester.pumpWidget(
          _buildIndexedStackApp(visibleController: controller),
        );
        final dispatcher = _CoordinateGestureDispatcher(tester);
        final simulator = ScrollSimulator(dispatcher, WidgetFinder());

        await simulator.scrollUntilVisible(
          const KeyMatcher('card_25'),
          _configuration,
        );
        await tester.pump();

        expect(controller.offset, greaterThan(0));
        expect(
          find.byKey(const ValueKey('card_25')).hitTestable(),
          findsWidgets,
        );
      },
    );

    testWidgets(
      'finds a card on screen when the route below has the same key',
      timeout: _timeout,
      (WidgetTester tester) async {
        final navigatorKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigatorKey,
            home: Scaffold(body: _cardList(itemCount: 40)),
          ),
        );
        unawaited(
          navigatorKey.currentState!.push(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                appBar: AppBar(title: const Text('Results')),
                body: _cardList(itemCount: 40),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final dispatcher = _CoordinateGestureDispatcher(tester);
        final simulator = ScrollSimulator(dispatcher, WidgetFinder());

        await simulator.scrollUntilVisible(
          const KeyMatcher('card_1'),
          _configuration,
        );
        expect(dispatcher.dragCount, 0);

        await simulator.scrollUntilVisible(
          const KeyMatcher('card_30'),
          _configuration,
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey('card_30')).hitTestable(),
          findsWidgets,
        );
      },
    );
  });
}

/// A results screen like a search page: an app bar over an [IndexedStack]
/// whose hidden first child holds the same keyed cards as the shown one.
Widget _buildIndexedStackApp({ScrollController? visibleController}) {
  return MaterialApp(
    home: Scaffold(
      appBar: AppBar(title: const Text('Search')),
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: IndexedStack(
              index: 1,
              children: [
                _cardList(itemCount: 40),
                _cardList(itemCount: 40, controller: visibleController),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// A lazily built list of tappable cards. Each card's key sits on a
/// stateful wrapper that hands the same key to its child, as an impression
/// tracker wrapping a visibility detector does.
Widget _cardList({required int? itemCount, ScrollController? controller}) {
  return CustomScrollView(
    controller: controller,
    slivers: [
      SliverList(
        delegate: SliverChildBuilderDelegate(
          childCount: itemCount,
          (context, index) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: _KeyForwardingCard(
              key: ValueKey('card_$index'),
              child: Material(
                color: Colors.white,
                child: InkWell(
                  onTap: () {},
                  child: SizedBox(height: 120, child: Text('Card $index')),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
  );
}

class _KeyForwardingCard extends StatefulWidget {
  const _KeyForwardingCard({required Key key, required this.child})
    : super(key: key);

  final Widget child;

  @override
  State<_KeyForwardingCard> createState() => _KeyForwardingCardState();
}

class _KeyForwardingCardState extends State<_KeyForwardingCard> {
  @override
  Widget build(BuildContext context) =>
      KeyedSubtree(key: widget.key, child: widget.child);
}

/// Drags from the point the simulator asks for, so the drag lands on whatever
/// is on screen there (unlike [_WidgetTesterGestureDispatcher]).
class _CoordinateGestureDispatcher extends GestureDispatcher {
  _CoordinateGestureDispatcher(this._tester);

  final WidgetTester _tester;
  int dragCount = 0;

  @override
  Future<void> drag(Offset from, Offset to) async {
    dragCount++;
    await _tester.dragFrom(from, to - from);
    await _tester.pump();
  }
}

Widget _buildItemsApp({
  required ScrollController controller,
  required int itemCount,
  required double itemExtent,
}) {
  return MaterialApp(
    home: Scaffold(
      body: ListView.builder(
        controller: controller,
        physics: const ClampingScrollPhysics(),
        itemCount: itemCount,
        itemBuilder: (BuildContext context, int index) {
          return ListTile(
            key: ValueKey('item_$index'),
            leading: CircleAvatar(child: Text('${index + 1}')),
            title: Text('Item $index'),
            subtitle: const Text('Scroll target for pinocchio.scrollTo'),
            minTileHeight: itemExtent,
          );
        },
      ),
    ),
  );
}

class _WidgetTesterGestureDispatcher extends GestureDispatcher {
  _WidgetTesterGestureDispatcher(this._tester, this._scrollableFinder);

  final WidgetTester _tester;
  final Finder _scrollableFinder;
  int dragCount = 0;

  @override
  Future<void> drag(Offset from, Offset to) async {
    dragCount++;
    await _tester.drag(_scrollableFinder, to - from);
    await _tester.pump();
  }
}
