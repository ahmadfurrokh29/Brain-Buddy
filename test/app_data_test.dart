import 'dart:convert';

import 'package:brain_buddy/core/badges.dart';
import 'package:brain_buddy/features/game/game_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What goes to the cloud comes back through JSON.
Map<String, Object?> viaJson(Map<String, Object?> m) => (jsonDecode(jsonEncode(m)) as Map).cast<String, Object?>();

void main() {
  test('game records survive a trip to the cloud and back on a fresh phone', () async {
    SharedPreferences.setMockInitialValues({
      'game.best': 150.5,
      'game.week': '2026-W51',
      'game.weekBest': 90.0,
      'game.runs': 12,
      'game.mostHealthy': 7,
      'game.cleanRun': true,
      'game.plays': 3,
    });
    final old = await SharedPreferences.getInstance();
    final cloud = viaJson(GameStore.exportRecords(old));
    expect(cloud.containsKey('game.plays'), isFalse);

    SharedPreferences.setMockInitialValues({'game.week': '2026-W51'});
    final fresh = await SharedPreferences.getInstance();
    await GameStore.importRecords(fresh, cloud);
    expect(fresh.getDouble('game.best'), 150.5);
    expect(fresh.getDouble('game.weekBest'), 90.0);
    expect(fresh.getInt('game.runs'), 12);
    expect(fresh.getInt('game.mostHealthy'), 7);
    expect(fresh.getBool('game.cleanRun'), isTrue);
  });

  test('a restore never makes a record worse, and whole-number times stay decimals', () async {
    SharedPreferences.setMockInitialValues({'game.best': 200.0, 'game.runs': 2});
    final prefs = await SharedPreferences.getInstance();
    await GameStore.importRecords(prefs, {'game.best': 120, 'game.runs': 9, 'game.mostHealthy': 4});
    expect(prefs.getDouble('game.best'), 200.0);
    expect(prefs.getInt('game.runs'), 9);

    SharedPreferences.setMockInitialValues({});
    final fresh = await SharedPreferences.getInstance();
    await GameStore.importRecords(fresh, {'game.best': 120});
    expect(fresh.getDouble('game.best'), 120.0);
  });

  test("last week's best doesn't come back as this week's", () async {
    SharedPreferences.setMockInitialValues({'game.week': '2026-W52'});
    final prefs = await SharedPreferences.getInstance();
    await GameStore.importRecords(prefs, {'game.week': '2026-W51', 'game.weekBest': 300.0});
    expect(prefs.getDouble('game.weekBest'), isNull);
    expect(prefs.getString('game.week'), '2026-W52');
  });

  test('badges merge: earned dates and seen badges are added, never lost', () async {
    SharedPreferences.setMockInitialValues({});
    final old = await SharedPreferences.getInstance();
    await BadgeStore.import(old, {
      'earned': jsonEncode({'day_one': '2026-01-01', 'streak_3': '2026-01-04'}),
      'seen': ['day_one'],
      'init': true,
    });
    final cloud = viaJson(BadgeStore.export(old));

    SharedPreferences.setMockInitialValues({});
    final fresh = await SharedPreferences.getInstance();
    await BadgeStore.import(fresh, {
      'earned': jsonEncode({'game_first': '2026-02-01'}),
      'seen': ['game_first'],
    });
    await BadgeStore.import(fresh, cloud);
    final back = viaJson(BadgeStore.export(fresh));
    final earned = (jsonDecode(back['earned'] as String) as Map).cast<String, String>();
    expect(earned, {'day_one': '2026-01-01', 'streak_3': '2026-01-04', 'game_first': '2026-02-01'});
    expect((back['seen'] as List).toSet(), {'day_one', 'game_first'});
    expect(back['init'], isTrue);
  });

  test('clearing badges removes every key at once, so nothing reads as new in between', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    BadgeStore(prefs).record({'day_one', 'game_first'});
    expect(BadgeStore(prefs).seen, {'day_one', 'game_first'});
    // Not awaited: the badges can be worked out again straight away.
    final cleared = BadgeStore.clear(prefs);
    expect(BadgeStore(prefs).earned, isEmpty);
    expect(BadgeStore(prefs).seen, isEmpty);
    // The first record after clearing counts as a fresh start: everything already earned is seen.
    BadgeStore(prefs).record({'game_first'});
    expect(BadgeStore(prefs).seen, {'game_first'});
    await cleared;
  });
}
