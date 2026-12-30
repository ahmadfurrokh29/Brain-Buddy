import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/game/game_rules.dart' show Diagnosis;
import '../features/game/game_store.dart';
import 'models.dart';
import 'providers.dart';

/// A small achievement. Earned once and kept, even after the days that earned it scroll out of view.
class BadgeDef {
  final String id;
  final String emoji;
  final String name;
  final String description;
  final Color color;

  /// Earned in Scroll Stopper (shown in the Badges page's Game section).
  final bool game;
  const BadgeDef(this.id, this.emoji, this.name, this.description, this.color, {this.game = false});
}

const kBadges = [
  BadgeDef('day_one', '🌱', 'Day one', 'Started counting with Brain Bean', Color(0xFF2EC4A6)),
  BadgeDef('clean_day', '🌿', 'First clean day', 'Finished a day under your limit', Color(0xFF6BCB77)),
  BadgeDef('zero_day', '🧘', 'Zero day', 'A whole day without a single reel', Color(0xFF4D96FF)),
  BadgeDef('streak_3', '🔥', '3-day streak', 'Under your limit 3 days in a row', Color(0xFFFF9F59)),
  BadgeDef('streak_7', '⚡', '7-day streak', 'Under your limit 7 days in a row', Color(0xFFFFB400)),
  BadgeDef('streak_30', '🏆', '30-day streak', 'Under your limit 30 days in a row', Color(0xFFE0A800)),
  BadgeDef('night_owl', '🦉', 'Night owl tamed', 'No reels after 11pm for 7 nights in a row', Color(0xFF7B61FF)),
  BadgeDef('morning_win', '☀️', 'Morning win', 'No reels before 10am for 5 days in a row', Color(0xFFFFD166)),
  BadgeDef('halved', '📉', 'Halved it', 'A week with half the reels of your first week', Color(0xFFFF6B6B)),
  // Scroll Stopper. Kept few and hard on purpose.
  BadgeDef('game_first', '🎮', 'First run', 'Played a round of Scroll Stopper', Color(0xFFFF80AB), game: true),
  BadgeDef('game_survivor', '⏱️', 'Survivor', 'Lasted 2 minutes in Scroll Stopper', Color(0xFFFFAA6B), game: true),
  BadgeDef('game_free_brain', '🧠', 'Free Brain', 'Got the Free Brain diagnosis: 3 minutes in Scroll Stopper', Color(0xFF5BD39D), game: true),
  BadgeDef('game_zen', '🧘', 'Zen master', 'Lasted 4 minutes in Scroll Stopper', Color(0xFFA78BFA), game: true),
  BadgeDef('game_clean', '🛡️', 'Clean run', 'Reached 90 seconds in Scroll Stopper with 3 reels or fewer', Color(0xFF64B5F6), game: true),
  BadgeDef('game_healthy', '💧', 'Healthy habit', 'Caught 50 healthy things in one round of Scroll Stopper', Color(0xFF3DB8FF), game: true),
];

/// Which game badges Scroll Stopper's stats have earned.
Set<String> evaluateGameBadges(GameStats g) => {
  if (g.runs > 0) 'game_first',
  if (g.bestSeconds >= 120) 'game_survivor',
  if (g.bestSeconds >= Diagnosis.freeBrainSeconds) 'game_free_brain',
  if (g.bestSeconds >= 240) 'game_zen',
  if (g.cleanRun) 'game_clean',
  if (g.mostHealthy >= 50) 'game_healthy',
};

BadgeDef badgeById(String id) => kBadges.firstWhere((b) => b.id == id);

/// Which badges [days] (oldest first, the last one is today) have earned.
/// Finished days only, except streaks, which match the streak shown on Home.
Set<String> evaluateBadges(List<DaySummary> days, int budget, int streak) {
  final earned = <String>{};
  final first = days.indexWhere((d) => d.watched > 0 || d.skimmed > 0 || d.ms > 0);
  if (first < 0) return earned;
  earned.add('day_one');
  // Days since the first one with data, today left out (it isn't over yet).
  final done = days.sublist(first, days.length - 1);

  if (done.any((d) => d.watched <= budget)) earned.add('clean_day');
  if (done.any((d) => d.watched == 0)) earned.add('zero_day');
  for (final (n, id) in [(3, 'streak_3'), (7, 'streak_7'), (30, 'streak_30')]) {
    if (streak >= n || _longestRun(done, (d) => d.watched <= budget) >= n) earned.add(id);
  }
  int at(DaySummary d, Iterable<int> hours) => hours.fold(0, (s, h) => s + d.hours[h]);
  if (_longestRun(done, (d) => at(d, [23, 0, 1, 2, 3]) == 0) >= 7) earned.add('night_owl');
  if (_longestRun(done, (d) => at(d, [5, 6, 7, 8, 9]) == 0) >= 5) earned.add('morning_win');
  if (done.length >= 14) {
    final firstWeek = done.take(7).fold(0, (s, d) => s + d.watched);
    final lastWeek = done.skip(done.length - 7).fold(0, (s, d) => s + d.watched);
    if (firstWeek > 0 && lastWeek * 2 <= firstWeek) earned.add('halved');
  }
  return earned;
}

int _longestRun(List<DaySummary> days, bool Function(DaySummary) ok) {
  var best = 0, run = 0;
  for (final d in days) {
    run = ok(d) ? run + 1 : 0;
    if (run > best) best = run;
  }
  return best;
}

/// Earned badges (id → date) and which ones the user has already celebrated. Kept on this phone;
/// cleared on sign-out with the rest of the phone's data, and worked out again from the restored history.
class BadgeStore {
  static const _earnedKey = 'badges.earned';
  static const _seenKey = 'badges.seen';
  static const _initKey = 'badges.init';

  final SharedPreferences prefs;
  BadgeStore(this.prefs);

  Map<String, String> get earned =>
      (jsonDecode(prefs.getString(_earnedKey) ?? '{}') as Map).map((k, v) => MapEntry(k as String, v as String));

  Set<String> get seen => (prefs.getStringList(_seenKey) ?? const []).toSet();

  void markSeen(Iterable<String> ids) => prefs.setStringList(_seenKey, {...seen, ...ids}.toList());

  /// Saves newly earned badges. The very first time, everything already earned (restored history, or an
  /// update from a version without badges) is saved as seen, so the app doesn't throw a pile of confetti.
  void record(Set<String> ids) {
    final all = earned;
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
    for (final id in ids) {
      all.putIfAbsent(id, () => today);
    }
    prefs.setString(_earnedKey, jsonEncode(all));
    if (prefs.getBool(_initKey) != true) {
      markSeen(all.keys);
      prefs.setBool(_initKey, true);
    }
  }

  /// Saved online with the settings, so a new phone doesn't celebrate old badges again.
  static Map<String, Object?> export(SharedPreferences prefs) => {
        'earned': prefs.getString(_earnedKey),
        'seen': prefs.getStringList(_seenKey),
        'init': prefs.getBool(_initKey),
      };

  /// Adds badges from the cloud to this phone's (earned dates and "seen" are merged, never removed).
  static Future<void> import(SharedPreferences prefs, Map<String, Object?> m) async {
    final store = BadgeStore(prefs);
    final cloudEarned = m['earned'] is String ? (jsonDecode(m['earned'] as String) as Map).cast<String, String>() : const <String, String>{};
    final earned = {...cloudEarned, ...store.earned};
    await prefs.setString(_earnedKey, jsonEncode(earned));
    final seen = (m['seen'] as List?)?.map((e) => e.toString()) ?? const <String>[];
    await prefs.setStringList(_seenKey, {...store.seen, ...seen}.toList());
    if (m['init'] == true) await prefs.setBool(_initKey, true);
  }

  /// All three keys go in the same instant. Removed one after another, the badges could be worked out
  /// in between with "seen" gone but "init" still set, and every earned badge popped up again as new.
  static Future<void> clear(SharedPreferences prefs) =>
      Future.wait([prefs.remove(_earnedKey), prefs.remove(_seenKey), prefs.remove(_initKey)]);
}

class BadgeState {
  /// Earned badge id → the day it was earned (yyyy-MM-dd).
  final Map<String, String> earned;

  /// Earned but not celebrated yet.
  final List<String> unseen;
  const BadgeState(this.earned, this.unseen);
}

final badgesProvider = FutureProvider<BadgeState>((ref) async {
  final days = await ref.watch(daysProvider(60).future);
  final config = await ref.watch(configProvider.future);
  final streak = await ref.watch(streakProvider.future);
  final game = ref.watch(gameStatsProvider);
  final store = BadgeStore(ref.read(prefsProvider));
  store.record({...evaluateBadges(days, config.budget, streak), ...evaluateGameBadges(game)});
  final earned = store.earned;
  final seen = store.seen;
  return BadgeState(earned, [for (final b in kBadges) if (earned.containsKey(b.id) && !seen.contains(b.id)) b.id]);
});
