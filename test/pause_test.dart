import 'package:brain_buddy/core/parent_control.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 22, 15, 10);
  DateTime at(PauseChoice c, {int dayStartHour = 0}) => DateTime.fromMillisecondsSinceEpoch(c.untilMs(now, dayStartHour: dayStartHour));

  test('pause lengths', () {
    expect(at(PauseChoice.min30), DateTime(2026, 12, 22, 15, 40));
    expect(at(PauseChoice.hour1), DateTime(2026, 12, 22, 16, 10));
    expect(at(PauseChoice.hours2), DateTime(2026, 12, 22, 17, 10));
    expect(PauseChoice.forever.untilMs(now), kPausedForever);
  });

  test("rest of today ends when the child's day ends", () {
    expect(at(PauseChoice.today), DateTime(2026, 12, 23));
    expect(at(PauseChoice.today, dayStartHour: 4), DateTime(2026, 12, 23, 4));
    // Just after midnight with a day that starts at 4: today ends at 4 this morning.
    final late = DateTime(2026, 12, 23, 1);
    expect(DateTime.fromMillisecondsSinceEpoch(PauseChoice.today.untilMs(late, dayStartHour: 4)), DateTime(2026, 12, 23, 4));
  });

  test('pause wording', () {
    // Times use a narrow no-break space before AM/PM.
    String plain(String s) => s.replaceAll('\u202f', ' ');
    expect(pausedUntilText(kPausedForever), 'until you turn it back on');
    expect(pausedUntilText(kPausedForever, parent: 'Mom'), 'until Mom turns it back on');
    expect(plain(pausedUntilText(DateTime(2026, 12, 22, 18).millisecondsSinceEpoch, now: now)), 'until 6:00 PM');
    expect(plain(pausedUntilText(DateTime(2026, 12, 23, 4).millisecondsSinceEpoch, now: now)), 'until 4:00 AM tomorrow');
  });
}
