import 'package:brain_buddy/core/providers.dart';
import 'package:brain_buddy/core/squad_plant_state.dart';
import 'package:brain_buddy/core/squads.dart';
import 'package:brain_buddy/features/squads/plant_card.dart';
import 'package:brain_buddy/widgets/squad_plant.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

SquadMember _m(String uid, {required String week, required int watched, String prevWeek = '', int prev = 0}) => SquadMember(
      uid: uid, name: uid, avatar: 'classic', weekKey: week, weekWatched: watched, todayWatched: 0,
      prevWeekKey: prevWeek, prevWeekWatched: prev, updatedAt: null, gameWeekKey: '', gameWeekBest: 0,
    );

void main() {
  test('the saved plant is read safely, and knows what it grew from', () {
    expect(SquadPlantState.fromMap(null).plantStage, PlantStage.seed);
    final p = SquadPlantState.fromMap({'stage': 2, 'from': 1, 'change': 'grew', 'week': '2027-02-08', 'trees': ['2027-01-04'], 'droopy': false});
    expect(p.plantStage, PlantStage.young);
    expect(p.grewFrom, PlantStage.sprout);
    expect(p.weeksToBloom, 2);
    expect(SquadPlantState.fromMap({'stage': 1, 'from': 4, 'change': 'grew'}).grewFrom, PlantStage.seed);
    expect(SquadPlantState.fromMap({'stage': 1, 'from': 2, 'change': 'drooped'}).grewFrom, isNull);
    expect(SquadPlantState.fromMap({'stage': 9}).stage, 4); // never out of range
  });

  test('this week: on track by pace, against last week or the low line', () {
    final wed = DateTime(2027, 2, 10, 12); // Wednesday noon: 2.5 days into the week
    final week = weekKeyOf(wed), last = weekKeyOf(wed.subtract(const Duration(days: 7)));
    final r = plantThisWeek([
      _m('low', week: week, watched: 40), // pace 112 a week: under 140
      _m('better', week: week, watched: 100, prevWeek: last, prev: 400), // pace 280, last week 400
      _m('worse', week: week, watched: 100, prevWeek: last, prev: 200), // pace 280, last week 200
      _m('away', week: '2027-01-04', watched: 5), // hasn't synced this week
    ], wed);
    expect(r.counted, 3);
    expect(r.onTrack, 2);
  });

  Future<SharedPreferences> open(WidgetTester tester, SquadPlantState plant, {double text = 1.0, Map<String, Object> saved = const {}}) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(saved);
    final prefs = await SharedPreferences.getInstance();
    final squad = Squad(id: 's', name: 'Hgg', code: 'X', ownerUid: 'a', memberUids: const ['a'], plant: plant);
    await tester.pumpWidget(ProviderScope(
      overrides: [prefsProvider.overrideWithValue(prefs)],
      child: MediaQuery(
        data: MediaQueryData(size: const Size(360, 1400), textScaler: TextScaler.linear(text), disableAnimations: true),
        child: MaterialApp(
          home: Scaffold(body: SingleChildScrollView(child: PlantCard(squad: squad, members: [_m('a', week: weekKeyOf(DateTime.now()), watched: 3)]))),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return prefs;
  }

  for (final text in [1.0, 1.6]) {
    testWidgets('a bloom: the news once, the forest, nothing overflows (text $text)', (tester) async {
      final prefs = await open(tester, SquadPlantState.fromMap(
          {'stage': 4, 'from': 3, 'change': 'bloomed', 'week': '2027-02-08', 'trees': ['2027-01-04', '2027-02-08'], 'good': 3, 'counted': 4}), text: text);
      expect(tester.takeException(), isNull);
      expect(find.text('Full bloom! Tree #2 is saved in your forest.'), findsOneWidget);
      expect(find.text('Blooming tree'), findsOneWidget);
      expect(find.text('2 trees'), findsOneWidget);
      expect(prefs.getString('plantSeen.s'), '2027-02-08');

      await tester.ensureVisible(find.text('Our forest'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Our forest'));
      await tester.pumpAndSettle();
      expect(find.text('Tree #2'), findsOneWidget);
      expect(find.text('Bloomed the week of 8 Feb 2027'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('news already seen is not shown again; a droopy plant asks for care', (tester) async {
    await open(tester, SquadPlantState.fromMap({'stage': 1, 'from': 2, 'change': 'drooped', 'droopy': true, 'week': '2027-02-08'}),
        saved: {'plantSeen.s': '2027-02-08'});
    expect(find.textContaining('Your plant drooped'), findsNothing);
    expect(find.textContaining('Needs some care this week.'), findsOneWidget);
  });

  testWidgets('the moving plant grows and sways without errors', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Center(child: SquadPlantView(stage: PlantStage.tree, grewFrom: PlantStage.bush, size: 200)),
    ));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox()); // disposes its controllers
  });
}
