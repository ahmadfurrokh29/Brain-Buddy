import 'dart:math' as math;

import 'package:brain_buddy/core/badges.dart';
import 'package:brain_buddy/features/game/game_rules.dart';
import 'package:brain_buddy/features/game/game_store.dart';
import 'package:brain_buddy/features/game/game_world.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Events implements GameEvents {
  RunResult? over;
  int eaten = 0, healthy = 0;
  @override
  void onReelEaten(int stage) => eaten++;
  @override
  void onHealthyCaught() => healthy++;
  @override
  void onMelt() {}
  @override
  void onRunOver(RunResult result) => over = result;
  @override
  void onRush(bool rush) {}
}

void main() {
  test('diagnosis goes by time survived, and every title can be reached', () {
    expect(Diagnosis.of(30), Diagnosis.doomscroller);
    expect(Diagnosis.of(90), Diagnosis.slightlyFried);
    expect(Diagnosis.of(179), Diagnosis.slightlyFried);
    expect(Diagnosis.of(180), Diagnosis.freeBrain);
  });

  test('difficulty keeps rising after 90 seconds', () {
    expect(GameRules.surge(60), 1);
    expect(GameRules.surge(150), greaterThan(1.4));
    expect(GameRules.surge(330), closeTo(3, 0.001));
    expect(GameRules.maxActiveReels(200), 8);
    expect(GameRules.formatTime(59.9), '59s');
    expect(GameRules.formatTime(125), '2:05');
  });

  test('a brain that never moves melts, and the run ends with a result', () {
    final events = _Events();
    final world = GameWorld(events, random: math.Random(7))..resize(const Size(390, 720));
    world.start();
    for (var i = 0; i < 60 * 60 * 5 && events.over == null; i++) {
      world.step(1 / 60);
    }
    expect(events.over, isNotNull);
    expect(events.over!.reels, greaterThanOrEqualTo(12));
    expect(world.screen, GameScreenState.over);
  });

  test('when the feed surges, a falling reel eases into the tempting look instead of jumping', () {
    final world = GameWorld(_Events(), random: math.Random(3))..resize(const Size(390, 720));
    world.start();
    world.survivalTime = 19.99;
    final reel = FallingItem(kind: ItemKind.reel, x: 200, y: 100, w: 46, h: 66, vy: 150, phase: 1, wobbleAmp: 4, wobbleFreq: 2.4);
    world.items.add(reel);
    // A new reel's first frame puts it on its wobble path.
    world.survivalTime -= 1 / 60;
    world.step(1 / 60);
    expect(reel.tempt, 0);
    var x = reel.x;
    for (var i = 0; i < 60; i++) {
      world.step(1 / 60);
      // Never more than a small sideways step per frame (the old switch jumped up to 15 px at once).
      expect((reel.x - x).abs(), lessThan(2.5));
      x = reel.x;
    }
    expect(reel.tempting, isTrue);
    expect(reel.tempt, 1);
    expect(reel.wobbleAmp, 15);
    expect(reel.wobbleFreq, 4.8);
  });

  test('the fall speed rises smoothly, for every reel at once', () {
    final world = GameWorld(_Events(), random: math.Random(5))..resize(const Size(390, 720));
    world.start();
    // Far into a run, so the feed wants to be much faster than at the start.
    world.survivalTime = 150;
    final before = world.reelSpeed;
    var last = before;
    for (var i = 0; i < 120; i++) {
      world.step(1 / 60);
      if (world.screen != GameScreenState.playing) break;
      // Even with the target three times higher, never more than a few px/s from one frame to the next.
      expect(world.reelSpeed - last, lessThan(8));
      expect(world.reelSpeed, greaterThanOrEqualTo(last));
      last = world.reelSpeed;
      for (final it in world.items.where((it) => it.isReel)) {
        expect(it.vy, closeTo(world.reelSpeed * it.pace, 0.001));
      }
    }
    expect(last, greaterThan(before * 1.5));
  });

  test('relative drag moves the brain by the finger distance, inside the walls', () {
    final world = GameWorld(_Events())..resize(const Size(390, 720));
    world.start();
    final x = world.brain.targetX;
    world.dragBy(40);
    expect(world.brain.targetX, x + 40);
    world.dragBy(-5000);
    expect(world.brain.targetX, world.brainMinX);
  });

  test('3 free plays a day, best times and game badges', () async {
    SharedPreferences.setMockInitialValues({});
    final store = GameStore(await SharedPreferences.getInstance());
    final day = DateTime(2026, 12, 16); // a Wednesday
    for (var i = 0; i < 3; i++) {
      await store.countPlay(day);
    }
    expect(store.read(day).playsToday, 3);
    expect(store.read(day.add(const Duration(days: 1))).playsToday, 0);

    expect(await store.recordRun(const RunResult(seconds: 130, reels: 14, healthy: 20, reelsBy90: 3), day), isTrue);
    expect(await store.recordRun(const RunResult(seconds: 40, reels: 12, healthy: 4), day), isFalse);
    final stats = store.read(day);
    expect(stats.bestSeconds, 130);
    expect(stats.weekBestSeconds, 130);
    // Next Monday is a new week.
    expect(store.read(DateTime(2026, 12, 21)).weekBestSeconds, 0);
    expect(evaluateGameBadges(stats), {'game_first', 'game_survivor', 'game_clean'});
  });
}
