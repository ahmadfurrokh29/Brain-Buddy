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

  test('alert titles and details match the notifications', () {
    ParentAlert a(Map<String, dynamic> m) => ParentAlert.fromMap('x', {'atMs': 0, ...m});
    String both(ParentAlert x) => '${x.title} | ${x.detail}';
    expect(both(a({'type': 'clock', 'byMs': 86400000, 'zone': false})),
        'Clock changed | Moved 1 day forward. Limits still follow the real time.');
    expect(both(a({'type': 'clock', 'byMs': -18000000, 'zone': true})),
        'Time zone changed | Moved 5 hours back. Limits still follow the real time.');
    expect(both(a({'type': 'countingOff', 'reason': 'switchedOff'})),
        "Counting turned off | Brain Bean's accessibility switch was turned off.");
    expect(both(a({'type': 'settings', 'page': 'appInfo'})), "App info blocked | Tried to open Brain Bean's App info.");
    expect(both(a({'type': 'settings', 'page': 'accessibility'})), 'Accessibility switch blocked | Tried to turn reel counting off.');
    expect(both(a({'type': 'switch', 'phone': 'Samsung A52'})), 'Sign-in on another phone | Tried to sign in on Samsung A52.');
    expect(durationText(25 * 60000), '25 minutes');
    expect(durationText(3 * 3600000 + 600000), '3 hours');
  });

  test('alert times', () {
    final n = DateTime(2026, 12, 23, 15, 0);
    String plain(String s) => s.replaceAll('\u202f', ' ');
    expect(agoText(n.subtract(const Duration(seconds: 20)), now: n), 'just now');
    expect(agoText(n.subtract(const Duration(minutes: 5)), now: n), '5 min ago');
    expect(agoText(n.subtract(const Duration(hours: 2)), now: n), '2 hr ago');
    expect(plain(agoText(DateTime(2026, 12, 22, 16, 10), now: n)), 'Yesterday 4:10 PM');
    expect(plain(agoText(DateTime(2026, 12, 21, 16, 10), now: n)), 'Mon 4:10 PM');
    expect(isToday(DateTime(2026, 12, 23, 0, 5), now: n), isTrue);
    expect(isToday(DateTime(2026, 12, 22, 23, 55), now: n), isFalse);
  });

  test('unread alerts never go below zero', () {
    LinkedDevice d(int count, int seen) => LinkedDevice(
        childUid: 'c', parentUid: 'p', parentName: 'P', childName: 'C', deviceName: 'Phone', config: const {},
        today: 0, todayDay: '', seenAt: null, alertCount: count, alertsSeen: seen);
    expect(d(5, 3).unreadAlerts, 2);
    expect(d(3, 3).unreadAlerts, 0);
    expect(d(2, 3).unreadAlerts, 0);
  });
}
