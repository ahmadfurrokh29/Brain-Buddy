import 'package:brain_buddy/core/badges.dart';
import 'package:brain_buddy/core/models.dart';
import 'package:flutter_test/flutter_test.dart';

DaySummary day(int i, int watched, {List<int> lateHours = const [], List<int> earlyHours = const []}) {
  final hours = List.filled(24, 0);
  for (final h in [...lateHours, ...earlyHours]) {
    hours[h] = 1;
  }
  final d = DateTime(2026, 1, 1).add(Duration(days: i));
  final key = '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  return DaySummary(day: key, watched: watched, skimmed: 0, ads: 0, ms: watched * 1000, unlocks: 0, apps: const [], hours: hours, intents: const {});
}

void main() {
  test('no data earns nothing', () {
    expect(evaluateBadges([for (var i = 0; i < 5; i++) DaySummary.empty('2026-01-0${i + 1}')], 30, 0), isEmpty);
  });

  test('day one on the first day, nothing else until a day is finished', () {
    expect(evaluateBadges([day(0, 10)], 30, 1), {'day_one'});
  });

  test('clean day, zero day and streak from finished days', () {
    final days = [day(0, 50), day(1, 20), day(2, 0), day(3, 10), day(4, 999)];
    final got = evaluateBadges(days, 30, 0);
    expect(got, containsAll(['day_one', 'clean_day', 'zero_day', 'streak_3']));
    expect(got, isNot(contains('streak_7')));
  });

  test('today is not counted for finished-day badges', () {
    expect(evaluateBadges([day(0, 50), day(1, 0)], 30, 0), {'day_one'});
  });

  test('night owl needs 7 nights in a row without late reels', () {
    final nights = [for (var i = 0; i < 8; i++) day(i, 5, earlyHours: [12])];
    expect(evaluateBadges(nights, 30, 0), contains('night_owl'));
    nights[3] = day(3, 5, lateHours: [23]);
    expect(evaluateBadges(nights, 30, 0), isNot(contains('night_owl')));
  });

  test('halved compares the first and last finished weeks', () {
    final days = [for (var i = 0; i < 7; i++) day(i, 100), for (var i = 7; i < 14; i++) day(i, 40), day(14, 0)];
    expect(evaluateBadges(days, 30, 0), contains('halved'));
  });
}
