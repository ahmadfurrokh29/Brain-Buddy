import 'package:brain_buddy/widgets/skeleton.dart';
import 'package:brain_buddy/widgets/sliding_pill.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the spring overshoots a little and ends where it should', () {
    const c = SpringCurve();
    final values = [for (var i = 1; i < 100; i++) c.transform(i / 100)];
    final peak = values.reduce((a, b) => a > b ? a : b);
    expect(peak, greaterThan(1.0));
    expect(peak, lessThan(1.1));
    // No visible jump on the last frame.
    expect((values.last - 1).abs(), lessThan(0.02));
    expect(c.transform(1), 1);
  });

  testWidgets('the nav bar reports taps and its pill slides to the chosen tab', (tester) async {
    var selected = 0;
    late StateSetter set;
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(builder: (context, s) {
        set = s;
        return Scaffold(
          bottomNavigationBar: SlidingNavBar(
            selectedIndex: selected,
            onSelected: (i) => set(() => selected = i),
            items: const [
              NavItem(Icons.home_outlined, Icons.home, 'Home'),
              NavItem(Icons.insights_outlined, Icons.insights, 'Insights'),
              NavItem(Icons.settings_outlined, Icons.settings, 'Settings'),
            ],
          ),
        );
      }),
    ));
    double pillLeft() => tester.widget<AnimatedPositioned>(find.byType(AnimatedPositioned)).left!;
    final start = pillLeft();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(selected, 2);
    expect(pillLeft(), greaterThan(start));
    expect(find.byIcon(Icons.settings), findsOneWidget);
  });

  testWidgets('Day / Week / Month segments report the choice', (tester) async {
    String? chosen;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SlidingSegments<String>(values: const ['Day', 'Week', 'Month'], label: (v) => v, selected: 'Week', onChanged: (v) => chosen = v),
      ),
    ));
    await tester.tap(find.text('Month'));
    expect(chosen, 'Month');
  });

  testWidgets('a skeleton crossfades to the content in 200 ms', (tester) async {
    Widget at(bool loading) => MaterialApp(
          home: Scaffold(body: LoadFade(stateKey: loading, child: loading ? const SkeletonList() : const Text('Loaded'))),
        );
    await tester.pumpWidget(at(true));
    expect(find.byType(SkeletonCard), findsWidgets);
    await tester.pumpWidget(at(false));
    await tester.pump(const Duration(milliseconds: 100));
    // Halfway: both are on screen.
    expect(find.text('Loaded'), findsOneWidget);
    expect(find.byType(SkeletonCard), findsWidgets);
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.byType(SkeletonCard), findsNothing);
  });

  testWidgets('the nav bar fits a small phone with very large text', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(size: Size(320, 568), textScaler: TextScaler.linear(2)),
        child: Scaffold(
          bottomNavigationBar: SlidingNavBar(
            selectedIndex: 0,
            onSelected: (_) {},
            items: const [
              NavItem(Icons.home_outlined, Icons.home, 'Home'),
              NavItem(Icons.insights_outlined, Icons.insights, 'Insights'),
              NavItem(Icons.lock_clock_outlined, Icons.lock_clock, 'Limits'),
              NavItem(Icons.groups_outlined, Icons.groups, 'Squads'),
              NavItem(Icons.settings_outlined, Icons.settings, 'Settings'),
            ],
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
  });
}
