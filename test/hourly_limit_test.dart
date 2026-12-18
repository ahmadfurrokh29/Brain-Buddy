import 'package:brain_buddy/core/models.dart';
import 'package:brain_buddy/features/limits/hourly_limit.dart';
import 'package:brain_buddy/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

AppConfig _config({bool on = false, int limit = 0, int budget = 500}) => AppConfig.fromMap({
      'budget': budget,
      'hourlyEnabled': on,
      'hourlyLimit': limit,
      'lockMode': 'gentle',
    });

Future<void> _show(WidgetTester tester, AppConfig c) async {
  await tester.pumpWidget(ProviderScope(
    child: MaterialApp(theme: AppTheme.light(), home: Scaffold(body: ListView(children: [HourlyLimitCard(c: c)]))),
  ));
  await tester.pump();
  expect(tester.takeException(), isNull);
}

void main() {
  setUp(() => GoogleFonts.config.allowRuntimeFetching = false);

  test('the automatic hourly limit spreads the budget over 16 waking hours', () {
    expect(_config(budget: 500).hourlyPerHour, 32);
    expect(_config(budget: 30).hourlyPerHour, 2);
    expect(_config(budget: 10).hourlyPerHour, 1);
    expect(_config(budget: 500, limit: 25).hourlyPerHour, 25);
  });

  testWidgets('the hourly card lays out, off and on', (tester) async {
    await _show(tester, _config());
    expect(find.text('Hourly limit'), findsOneWidget);
    expect(find.textContaining('Automatic'), findsNothing);

    await _show(tester, _config(on: true));
    expect(find.text('Automatic: 500 a day over 16 waking hours'), findsOneWidget);
    expect(find.text('32'), findsOneWidget);
    expect(find.text('Save unused reels'), findsNothing);
  });
}
