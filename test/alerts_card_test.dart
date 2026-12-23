import 'package:brain_buddy/core/native_bridge.dart';
import 'package:brain_buddy/core/parent_control.dart';
import 'package:brain_buddy/core/providers.dart';
import 'package:brain_buddy/features/parent/managed_device_screen.dart';
import 'package:brain_buddy/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

class _FakeRepo implements ParentControlRepo {
  int seen = 0;
  @override
  Future<void> markAlertsSeen(LinkedDevice d) async => seen++;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeBridge implements NativeBridge {
  final cleared = <String>[];
  @override
  Future<void> clearAlertNotification(String childUid) async => cleared.add(childUid);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  setUp(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('alerts stack: newest on top, the rest open with a tap; opening marks them seen', (tester) async {
    final now = DateTime.now();
    final device = LinkedDevice(
      childUid: 'c', parentUid: 'p', parentName: 'Irwa', childName: 'Ahmad', deviceName: "Ahmad's phone",
      config: const {'budget': 30}, today: 3, todayDay: dayKeyOf(now), seenAt: now, alertCount: 3, alertsSeen: 0,
    );
    final alerts = [
      ParentAlert(id: 'a', type: 'settings', page: 'appInfo', at: now.subtract(const Duration(minutes: 5))),
      ParentAlert(id: 'b', type: 'settings', page: 'accessibility', at: now.subtract(const Duration(minutes: 12))),
      ParentAlert(id: 'c', type: 'clock', byMs: 72000000, zone: true, at: now.subtract(const Duration(days: 3))),
    ];
    final repo = _FakeRepo();
    final bridge = _FakeBridge();
    await tester.binding.setSurfaceSize(const Size(800, 2400));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        linkedDeviceProvider('c').overrideWith((ref) => Stream.value(device)),
        parentAlertsProvider('c').overrideWith((ref) => Stream.value(alerts)),
        parentControlRepoProvider.overrideWithValue(repo),
        bridgeProvider.overrideWithValue(bridge),
      ],
      child: MaterialApp(theme: AppTheme.light(), home: const ManagedDeviceScreen(childUid: 'c')),
    ));
    await tester.pumpAndSettle();

    // Closed: only the newest alert, with the count of the others.
    expect(find.text('App info blocked'), findsOneWidget);
    expect(find.text('Accessibility switch blocked'), findsNothing);
    expect(find.text('Tap to see 2 more'), findsOneWidget);
    expect(find.text('3 new'), findsOneWidget);
    expect(repo.seen, 1);
    expect(bridge.cleared, ['c']);

    // Open: everything, under Today and Earlier.
    await tester.tap(find.text('App info blocked'));
    await tester.pumpAndSettle();
    expect(find.text('Accessibility switch blocked'), findsOneWidget);
    expect(find.text('Time zone changed'), findsOneWidget);
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('EARLIER'), findsOneWidget);
    expect(find.text('Show less'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Show less'));
    await tester.pumpAndSettle();
    expect(find.text('Tap to see 2 more'), findsOneWidget);
  });
}
