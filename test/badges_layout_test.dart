import 'package:brain_buddy/core/badges.dart';
import 'package:brain_buddy/features/badges/badges_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final scale in [1.0, 1.3, 1.6, 2.0]) {
    testWidgets('badge names fit their tiles on a small phone at text size $scale', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          badgesProvider.overrideWith((ref) async => BadgeState({for (final b in kBadges.take(6)) b.id: '2027-01-01'}, const [])),
        ],
        child: MediaQuery(
          data: MediaQueryData(size: const Size(360, 740), textScaler: TextScaler.linear(scale)),
          child: const MaterialApp(home: BadgesScreen()),
        ),
      ));
      await tester.pumpAndSettle();
      // A "RenderFlex overflowed" (the striped TOM OVERFLOWED bar) fails the test here.
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
