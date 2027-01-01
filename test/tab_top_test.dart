import 'package:brain_buddy/widgets/tab_top.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('leaving a tab puts the page and its side-scrolling rows back at the start', (tester) async {
    currentTab.value = 0;
    final row = ScrollController();
    final page = ScrollController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TabTop(
          index: 0,
          child: ListView(controller: page, children: [
            SizedBox(
              height: 80,
              child: ListView(
                controller: row,
                scrollDirection: Axis.horizontal,
                children: [for (var i = 0; i < 20; i++) SizedBox(width: 100, child: Text('badge $i'))],
              ),
            ),
            for (var i = 0; i < 40; i++) SizedBox(height: 60, child: Text('row $i')),
          ]),
        ),
      ),
    ));
    row.jumpTo(600);
    page.jumpTo(900);
    await tester.pump();

    // Scrolled so far down that the badges row left the screen (and was let go).
    expect(row.hasClients, isFalse);

    currentTab.value = 1; // switched to another tab
    await tester.pump();
    expect(page.offset, 0);
    // Back at the top the row is built again: it starts at the beginning, not where it was left.
    expect(row.offset, 0);
    currentTab.value = 0;
  });
}
