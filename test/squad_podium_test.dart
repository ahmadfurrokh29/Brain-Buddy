import 'package:brain_buddy/core/squads.dart';
import 'package:brain_buddy/features/squads/squad_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:brain_buddy/core/providers.dart';

SquadMember _m(String uid, String name, int week, {bool synced = true}) => SquadMember(
      uid: uid,
      name: name,
      avatar: '🐼',
      weekKey: synced ? weekKeyOf(DateTime.now()) : '2020-01-06',
      weekWatched: week,
      todayWatched: 5,
      prevWeekKey: '',
      prevWeekWatched: 0,
      updatedAt: DateTime.now(),
      gameWeekKey: weekKeyOf(DateTime.now()),
      gameWeekBest: 32,
    );

Future<void> _open(WidgetTester tester, List<SquadMember> members, double textScale) async {
  tester.view.physicalSize = const Size(360, 740);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // The screen asks the native side to sync when it opens; there's none in a test.
  tester.binding.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('brain_buddy/native'), (_) async => null);
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final squad = Squad(id: 's', name: 'Hgg', code: 'XFW72U', ownerUid: 'a', memberUids: [for (final m in members) m.uid]);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      prefsProvider.overrideWithValue(prefs),
      authUserProvider.overrideWith((ref) => Stream.value(null)),
      squadProvider('s').overrideWith((ref) => Stream.value(squad)),
      squadMembersProvider('s').overrideWith((ref) => Stream.value(members)),
    ],
    child: MediaQuery(
      data: MediaQueryData(size: const Size(360, 740), textScaler: TextScaler.linear(textScale), disableAnimations: true),
      child: const MaterialApp(home: SquadDetailScreen(squadId: 's')),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  for (final scale in [1.0, 1.6]) {
    testWidgets('two members: both on the podium, nothing overflows (text $scale)', (tester) async {
      await _open(tester, [_m('a', 'Ahmad', 1716), _m('b', 'Sara', 116)], scale);
      expect(tester.takeException(), isNull);
      expect(find.text('🥇'), findsOneWidget);
      expect(find.text('🥈'), findsOneWidget);
      expect(find.text('🥉'), findsNothing);
      expect(find.text('116 reels'), findsOneWidget);
    });

    testWidgets('five members and one not synced: 3 on the podium, the rest listed (text $scale)', (tester) async {
      await _open(tester, [
        _m('a', 'Ahmad', 1716),
        _m('b', 'Sara', 116),
        _m('c', 'A very long nickname here', 2100),
        _m('d', 'Ali', 2400),
        _m('e', 'Zara', 3050),
        _m('f', 'New', 0, synced: false),
      ], scale);
      expect(tester.takeException(), isNull);
      expect(find.text('🥉'), findsOneWidget);
      expect(find.text('2400 reels'), findsOneWidget);
      expect(find.text('No reels yet this week'), findsOneWidget);
      // Tapping someone on the podium shows their details.
      await tester.tap(find.text('116 reels'));
      await tester.pumpAndSettle();
      expect(find.text('116 reels this week'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
