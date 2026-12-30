import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_data.dart';
import '../../core/providers.dart';
import '../../core/squads.dart';
import '../../widgets/common.dart';
import 'game_rules.dart';

/// Scroll Stopper stats kept on this phone: plays today, best times and what the game badges need.
class GameStats {
  final int playsToday;
  final double bestSeconds;

  /// Best time this calendar week (Monday to Sunday), shown to the squad.
  final double weekBestSeconds;
  final int runs;
  final int mostHealthy;

  /// Lasted 90 seconds with 3 reels or fewer.
  final bool cleanRun;
  const GameStats({
    this.playsToday = 0,
    this.bestSeconds = 0,
    this.weekBestSeconds = 0,
    this.runs = 0,
    this.mostHealthy = 0,
    this.cleanRun = false,
  });

  /// Pro (and the beta) play as often as they like. Later this asks RevenueCat.
  static bool get unlimited => kBetaAllPro;

  int get playsLeft => unlimited ? GameRules.freePlaysPerDay : (GameRules.freePlaysPerDay - playsToday).clamp(0, GameRules.freePlaysPerDay);

  bool get canPlayFromHome => unlimited || playsToday < GameRules.freePlaysPerDay;
}

class GameStore {
  static const _day = 'game.day', _plays = 'game.plays', _best = 'game.best';
  static const _week = 'game.week', _weekBest = 'game.weekBest', _runs = 'game.runs';
  static const _healthy = 'game.mostHealthy', _clean = 'game.cleanRun', _muted = 'game.muted';
  static const keys = [_day, _plays, _best, _week, _weekBest, _runs, _healthy, _clean, _muted];

  final SharedPreferences prefs;
  GameStore(this.prefs);

  static String dayKey(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
  static String weekKey(DateTime d) => dayKey(DateTime(d.year, d.month, d.day - (d.weekday - DateTime.monday)));

  GameStats read([DateTime? now]) {
    now ??= DateTime.now();
    final sameDay = prefs.getString(_day) == dayKey(now);
    final sameWeek = prefs.getString(_week) == weekKey(now);
    return GameStats(
      playsToday: sameDay ? prefs.getInt(_plays) ?? 0 : 0,
      bestSeconds: prefs.getDouble(_best) ?? 0,
      weekBestSeconds: sameWeek ? prefs.getDouble(_weekBest) ?? 0 : 0,
      runs: prefs.getInt(_runs) ?? 0,
      mostHealthy: prefs.getInt(_healthy) ?? 0,
      cleanRun: prefs.getBool(_clean) ?? false,
    );
  }

  /// A run started from Home: one of today's free plays.
  Future<void> countPlay([DateTime? now]) async {
    now ??= DateTime.now();
    final plays = read(now).playsToday;
    await prefs.setString(_day, dayKey(now));
    await prefs.setInt(_plays, plays + 1);
  }

  /// Saves a finished run. Returns true when it's a new best time.
  Future<bool> recordRun(RunResult r, [DateTime? now]) async {
    now ??= DateTime.now();
    final old = read(now);
    final best = r.seconds > old.bestSeconds;
    await prefs.setInt(_runs, old.runs + 1);
    if (best) await prefs.setDouble(_best, r.seconds);
    if (r.seconds > old.weekBestSeconds) {
      await prefs.setString(_week, weekKey(now));
      await prefs.setDouble(_weekBest, r.seconds);
    }
    if (r.healthy > old.mostHealthy) await prefs.setInt(_healthy, r.healthy);
    if (r.reelsBy90 != null && r.reelsBy90! <= 3) await prefs.setBool(_clean, true);
    return best;
  }

  bool get muted => prefs.getBool(_muted) ?? false;
  Future<void> setMuted(bool v) => prefs.setBool(_muted, v);

  /// Records saved online with the settings, so a new phone gets them back (not today's plays or the mute switch).
  static Map<String, Object?> exportRecords(SharedPreferences prefs) => {
        for (final k in [_best, _week, _weekBest, _runs, _healthy, _clean]) k: prefs.get(k),
      };

  /// Brings records back from the cloud. Keeps whichever is better when this phone already has its own.
  static Future<void> importRecords(SharedPreferences prefs, Map<String, Object?> m) async {
    Future<void> better(String k) async {
      final v = m[k];
      if (v is! num) return;
      final mine = prefs.get(k);
      if (mine is num && mine >= v) return;
      // Times are decimals, counts are whole numbers, whatever shape the cloud sent them in.
      k == _best || k == _weekBest ? await prefs.setDouble(k, v.toDouble()) : await prefs.setInt(k, v.toInt());
    }

    for (final k in [_best, _runs, _healthy]) {
      await better(k);
    }
    if (m[_clean] == true) await prefs.setBool(_clean, true);
    // The week's best only counts in its own week.
    final week = m[_week];
    if (week is String && week == (prefs.getString(_week) ?? week)) {
      await prefs.setString(_week, week);
      await better(_weekBest);
    }
  }

  /// Sign-out and account deletion clear the phone.
  /// Every key goes in the same instant (the phone's copy changes at once; saving to disk follows).
  static Future<void> clear(SharedPreferences prefs) => Future.wait([for (final k in keys) prefs.remove(k)]);
}

class GameStatsNotifier extends Notifier<GameStats> {
  GameStore get _store => GameStore(ref.read(prefsProvider));

  @override
  GameStats build() => _store.read();

  void refresh() => state = _store.read();

  Future<void> countPlay() async {
    await _store.countPlay();
    refresh();
  }

  Future<bool> recordRun(RunResult r) async {
    final weekBefore = state.weekBestSeconds;
    final best = await _store.recordRun(r);
    refresh();
    // New records are saved online with the settings.
    pushAppData(ref.read(prefsProvider), ref.read(bridgeProvider)).catchError((Object e) => debugPrint('BrainBuddy app data: $e'));
    // A new best this week: the squads see it next to the reel counts.
    if (state.weekBestSeconds > weekBefore) {
      ref.read(squadsRepoProvider).reportGameBest(state.weekBestSeconds).catchError((Object e) => debugPrint('BrainBuddy game best: $e'));
    }
    return best;
  }
}

final gameStatsProvider = NotifierProvider<GameStatsNotifier, GameStats>(GameStatsNotifier.new);
