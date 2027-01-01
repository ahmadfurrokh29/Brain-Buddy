import 'package:brain_buddy/widgets/squad_mascot.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('mascot ids are unique and only lowercase letters (what the Firestore rules accept)', () {
    final ids = kSquadMascots.map((m) => m.id).toList();
    expect(ids.toSet().length, ids.length);
    for (final id in ids) {
      expect(RegExp(r'^[a-z]{1,16}$').hasMatch(id), isTrue, reason: id);
    }
    expect(mascotById('champ')?.name, 'Champ');
    expect(mascotById(null), isNull);
    expect(mascotById('gone'), isNull);
  });

  testWidgets('the picker shows every mascot and returns the one tapped', (tester) async {
    String? picked;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => picked = await pickMascot(context, action: 'Create squad'),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byType(MascotIcon), findsNWidgets(kSquadMascots.length));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Champ'));
    await tester.pump();
    await tester.tap(find.text('Create squad'));
    await tester.pumpAndSettle();
    expect(picked, 'champ');
  });
}
