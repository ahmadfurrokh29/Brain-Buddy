import 'package:brain_buddy/core/avatars.dart';
import 'package:brain_buddy/core/badges.dart';
import 'package:brain_buddy/features/squads/squads_screen.dart';
import 'package:brain_buddy/widgets/squad_mascot.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('16 profile mascots: 4 free, 8 from badges, 4 Pro; ids fit what Firestore accepts', () {
    expect(kAvatarMascots.length, 16);
    expect(kAvatarMascots.map((m) => m.id).toSet().length, 16);
    for (final m in kAvatarMascots) {
      expect(RegExp(r'^[a-z]{1,16}$').hasMatch(m.id), isTrue, reason: m.id);
    }
    expect(kAvatarMascots.where((m) => m.pro).length, 4);
    for (final badge in kMascotBadge.values) {
      expect(badgeById(badge).id, badge); // every linked badge exists
    }
  });

  test('what is unlocked', () {
    final star = mascotById('star')!, classic = mascotById('classic')!, astro = mascotById('astro')!;
    expect(mascotUnlocked(classic, {}, isPro: false), isTrue);
    expect(mascotUnlocked(star, {}, isPro: false), isFalse);
    expect(mascotUnlocked(star, {'streak_7'}, isPro: false), isTrue);
    expect(mascotUnlocked(astro, {'streak_7'}, isPro: false), isFalse);
    expect(mascotUnlocked(astro, {}, isPro: true), isTrue);
    expect(unlockHint(star), 'Earn the 7-day streak badge to unlock Star.');
    expect(unlockHint(astro), 'Astro is for Brain Bean Pro members.');
    expect(unlockHint(classic), isNull);
    expect(mascotsUnlockedBy(['streak_7', 'day_one']).map((m) => m.id), ['star']);
  });

  test('old emoji avatars become a free mascot, always the same one', () {
    expect(isOldAvatar('🐼'), isTrue);
    expect(isOldAvatar('ninja'), isFalse);
    expect(avatarMascot('🦊').id, 'classic');
    expect(avatarMascot('🐼').id, 'cool');
    expect(avatarMascot('🐼').id, avatarMascot('🐼').id);
    expect(avatarMascot('🙂').id, 'classic');
    expect(avatarMascot(null).id, 'classic');
    expect(avatarMascot('ninja').id, 'ninja');
    for (final e in ['🦊', '🐼', '🐯', '🐸', '🐙', '🦄', '🐧', '🐨', '🦁', '🐵', '🐳', '🦉']) {
      expect(kFreeMascotIds, contains(avatarMascot(e).id));
    }
  });

  testWidgets('the picker: a free mascot can be picked, a locked one says how to get it', (tester) async {
    String picked = 'classic';
    await tester.pumpWidget(ProviderScope(
      overrides: [badgesProvider.overrideWith((ref) async => const BadgeState({'streak_7': '2026-12-01'}, []))],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, setState) => AvatarPicker(selected: picked, onPicked: (id) => setState(() => picked = id)),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(MascotIcon), findsNWidgets(16));
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.text('Star'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Star')); // earned the 7-day streak
    await tester.pump();
    expect(picked, 'star');

    await tester.ensureVisible(find.text('Ninja'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ninja')); // night owl not earned
    await tester.pumpAndSettle();
    expect(picked, 'star');
    expect(find.text('Earn the Night owl tamed badge to unlock Ninja.'), findsOneWidget);

    await tester.ensureVisible(find.text('Hero'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hero'));
    await tester.pumpAndSettle();
    expect(picked, 'star');
    expect(find.text('Hero is for Brain Bean Pro members.'), findsOneWidget);
  });
}
