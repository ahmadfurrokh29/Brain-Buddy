import 'package:brain_buddy/core/providers.dart';
import 'package:brain_buddy/features/game/game_card.dart';
import 'package:brain_buddy/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('the Home game card lays out in the app theme', (tester) async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(ProviderScope(
      overrides: [prefsProvider.overrideWithValue(prefs)],
      child: MaterialApp(theme: AppTheme.light(), home: Scaffold(body: ListView(children: const [GameCard()]))),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Play'), findsOneWidget);
  });
}
