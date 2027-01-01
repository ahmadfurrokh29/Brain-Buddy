import 'dart:math' as math;
import 'dart:ui';

import 'game_rules.dart';

enum GameScreenState { title, playing, melting, over }

enum ItemKind { reel, drop, shoe, sun }

class FallingItem {
  final ItemKind kind;
  double x, y;
  final double baseX, w, h;
  double vy, phase, wobbleAmp, wobbleFreq;

  /// Its own small difference from the feed's speed (1 = exactly the feed's speed). The speed itself is
  /// the world's, shared by everything falling, so it rises smoothly for all of them at once.
  final double pace;
  final ReelTheme theme;
  bool tempting;

  /// How far into its tempting look a reel is, 0 → 1. A reel already falling when the feed surges eases
  /// into the wobble, tilt and glow instead of jumping into them in one frame.
  double tempt;

  /// The calm wobble it was spawned with, the starting point of that easing.
  final double calmAmp, calmFreq;
  FallingItem({
    required this.kind,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    required this.vy,
    required this.phase,
    required this.wobbleAmp,
    required this.wobbleFreq,
    this.pace = 1,
    this.theme = const ReelTheme(Color(0xFFFF8FAB), Color(0xFFFFB8CA), Color(0xFFFF4D7D)),
    this.tempting = false,
  }) : baseX = x,
       tempt = tempting ? 1 : 0,
       calmAmp = wobbleAmp,
       calmFreq = wobbleFreq;

  bool get isReel => kind == ItemKind.reel;
}

enum ParticleShape { circle, heart, star }

class Particle {
  double x, y, vx, vy, rot;
  final double size, decay, vrot;
  final Color color;
  final ParticleShape shape;
  double life = 1;
  Particle(this.x, this.y, this.vx, this.vy, this.size, this.color, this.shape, this.decay, this.rot, this.vrot);
}

class Popup {
  double y, life = 1;
  final double x, vy;
  final String text;
  final Color color;
  Popup(this.x, this.y, this.text, this.color, this.vy);
}

/// An eaten reel knocked off screen: it spins away and fades out.
class FlungReel {
  double x, y, vx, vy, rot, life = 1;
  final double w, h, vrot;
  final ReelTheme theme;
  FlungReel(this.x, this.y, this.w, this.h, this.theme, this.vx, this.vy, this.vrot) : rot = 0;
}

class Cloud {
  double x;
  final double y, r, speed, alpha;
  Cloud(this.x, this.y, this.r, this.speed, this.alpha);
}

class Brain {
  double x = 0, targetX = 0, y = 0, vx = 0;
  double scaleX = 1, scaleY = 1, bounceY = 0, bounceVy = 0;
  double chompTimer = 0, happyTimer = 0, blinkTimer = 2.5;
  bool blinking = false;
}

/// Sounds, vibration and the end of a run, reported by the simulation.
abstract interface class GameEvents {
  void onReelEaten(int stage);
  void onHealthyCaught();
  void onMelt();
  void onRunOver(RunResult result);
  void onRush(bool rush);
}

/// Scroll Stopper's simulation: the original game's step(), in logical pixels.
class GameWorld {
  final GameEvents events;
  final math.Random _rng;
  GameWorld(this.events, {math.Random? random}) : _rng = random ?? math.Random();

  double w = 390, h = 720, s = 1;
  GameScreenState screen = GameScreenState.title;
  double elapsed = 0, survivalTime = 0, tiredness = 0, meltTimer = 0;
  double spawnTimer = 0.35, healthyTimer = 1.6, shakeTime = 0, shakeMag = 0, receiptPop = 0;
  int reelsEaten = 0, healthyCaught = 0;
  int? reelsBy90;
  bool melted = false, _rush = false;

  /// How fast reels and healthy items fall right now (px/s). They glide toward the speed the run calls for
  /// instead of each new reel arriving at its own, faster speed; the rush's extra 5% also eases in.
  double reelSpeed = 0, healthySpeed = 0, _rushBoost = 1;

  /// Seconds for the fall speed to close most of the gap to a new target.
  static const _speedEase = 0.8;
  final brain = Brain();
  final items = <FallingItem>[];
  final particles = <Particle>[];
  final popups = <Popup>[];
  final flung = <FlungReel>[];
  final clouds = <Cloud>[];

  double get brainRadius => 38 * s;
  double get brainMinX => brainRadius + 14 * s;
  double get brainMaxX => w - brainRadius - 14 * s;
  double get brainHomeY => h - (92 * s).roundToDouble();
  int get stage => melted ? 4 : GameRules.stage(tiredness);
  bool get highIntensity =>
      screen == GameScreenState.playing &&
      (survivalTime >= GameRules.highIntensityTime || tiredness >= GameRules.highIntensityTiredness);

  double _rand(double lo, double hi) => lo + _rng.nextDouble() * (hi - lo);
  T _pick<T>(List<T> list) => list[_rng.nextInt(list.length)];
  static double _lerp(double a, double b, double t) => a + (b - a) * t;

  /// The fall speeds the run calls for at [t] seconds (the rush's extra 5% is added on top, eased).
  double _reelTarget(double t) => _lerp(148, 305, GameRules.ramp(t)) * s * GameRules.surge(t);
  double _healthyTarget(double t) => _lerp(145, 245, GameRules.ramp(t)) * s;

  /// Seconds a falling reel takes to ease into its tempting look.
  static const _temptIn = 0.8;

  void resize(Size size) {
    final first = clouds.isEmpty;
    w = math.max(280, size.width);
    h = math.max(460, size.height);
    s = (math.min(w / 390, h / 720)).clamp(0.78, 1.25);
    brain.y = brainHomeY;
    if (first) {
      brain.x = brain.targetX = w / 2;
      for (var i = 0; i < 7; i++) {
        clouds.add(Cloud(_rand(0, w), _rand(60, h - 140), _rand(26, 54), _rand(7, 16), _rand(0.28, 0.5)));
      }
    } else {
      brain.x = brain.x.clamp(brainMinX, brainMaxX);
      brain.targetX = brain.targetX.clamp(brainMinX, brainMaxX);
    }
  }

  void start() {
    screen = GameScreenState.playing;
    survivalTime = 0;
    reelsEaten = 0;
    healthyCaught = 0;
    reelsBy90 = null;
    tiredness = 0;
    melted = false;
    meltTimer = 0;
    spawnTimer = 0.35;
    healthyTimer = 1.6;
    shakeTime = 0;
    receiptPop = 0;
    items.clear();
    reelSpeed = _reelTarget(0);
    healthySpeed = _healthyTarget(0);
    _rushBoost = 1;
    particles.clear();
    popups.clear();
    flung.clear();
    brain
      ..x = w / 2
      ..targetX = w / 2
      ..y = brainHomeY
      ..vx = 0
      ..scaleX = 1
      ..scaleY = 1
      ..bounceY = 0
      ..bounceVy = 0
      ..chompTimer = 0
      ..happyTimer = 0;
    _setRush(false);
  }

  /// Relative drag: the brain moves as far as the finger did, wherever the finger is.
  void dragBy(double dx) {
    if (screen != GameScreenState.playing) return;
    brain.targetX = (brain.targetX + dx).clamp(brainMinX, brainMaxX);
  }

  void _setRush(bool rush) {
    if (rush == _rush) return;
    _rush = rush;
    events.onRush(rush);
  }

  void step(double dt) {
    elapsed += dt;
    for (final c in clouds) {
      c.x += c.speed * dt;
      if (c.x - c.r * 2 > w) c.x = -c.r * 2;
    }
    final b = brain;
    b.blinkTimer -= dt;
    if (b.blinkTimer <= 0) {
      b.blinking = !b.blinking;
      b.blinkTimer = b.blinking ? 0.12 : _rand(2.2, 4.4);
    }
    for (final p in particles) {
      p.x += p.vx * dt;
      p.y += p.vy * dt;
      p.vy += 320 * s * dt;
      p.rot += p.vrot * dt;
      p.life -= p.decay * dt;
    }
    particles.removeWhere((p) => p.life <= 0);
    for (final p in popups) {
      p.y += p.vy * dt;
      p.life -= 1.35 * dt;
    }
    popups.removeWhere((p) => p.life <= 0);
    for (final f in flung) {
      f.x += f.vx * dt;
      f.y += f.vy * dt;
      f.vy += 900 * s * dt;
      f.rot += f.vrot * dt;
      f.life -= 1.7 * dt;
    }
    flung.removeWhere((f) => f.life <= 0);
    if (shakeTime > 0) shakeTime = math.max(0, shakeTime - dt);

    switch (screen) {
      case GameScreenState.over:
        receiptPop = math.min(1, receiptPop + dt * 3.8);
        return;
      case GameScreenState.title:
        b.x = w / 2 + math.sin(elapsed * 1.4) * 28 * s;
        b.y = brainHomeY;
        b.scaleX = 1 + math.sin(elapsed * 3.2) * 0.03;
        b.scaleY = 1 - math.sin(elapsed * 3.2) * 0.03;
        return;
      case GameScreenState.melting:
        meltTimer += dt;
        final t = (meltTimer / GameRules.meltDuration).clamp(0.0, 1.0);
        b.scaleX = _lerp(1, 1.42, t);
        b.scaleY = _lerp(1, 0.56, t);
        if (_rng.nextDouble() < 0.35) _spawnParticles(b.x + _rand(-24, 24) * s, b.y, healthy: false, count: 1);
        if (meltTimer >= GameRules.meltDuration) {
          screen = GameScreenState.over;
          receiptPop = 0;
          events.onRunOver(RunResult(seconds: survivalTime, reels: reelsEaten, healthy: healthyCaught, reelsBy90: reelsBy90));
        }
        return;
      case GameScreenState.playing:
        break;
    }

    final prevX = b.x;
    b.x = _lerp(b.x, b.targetX, 1 - math.exp(-22 * dt));
    b.vx = (b.x - prevX) / math.max(dt, 0.001);
    if (b.bounceY < 0 || b.bounceVy != 0) {
      b.bounceVy += 1150 * s * dt;
      b.bounceY += b.bounceVy * dt;
      if (b.bounceY >= 0) {
        b.bounceY = 0;
        b.bounceVy = 0;
        b.scaleX = 1.16;
        b.scaleY = 0.86;
      }
    }
    final settle = 1 - math.exp(-12 * dt);
    b.scaleX = _lerp(b.scaleX, 1, settle);
    b.scaleY = _lerp(b.scaleY, 1, settle);
    b.chompTimer = math.max(0, b.chompTimer - dt);
    b.happyTimer = math.max(0, b.happyTimer - dt);

    final before = survivalTime;
    survivalTime += dt;
    if (before < 90 && survivalTime >= 90) reelsBy90 = reelsEaten;
    final high = highIntensity;
    // Once the rush starts it lasts the run: dropping back under the tiredness line for a moment
    // would switch the music back and forth.
    if (high) _setRush(true);

    final ramp = GameRules.ramp(survivalTime);
    final surge = GameRules.surge(survivalTime);
    final ease = 1 - math.exp(-dt / _speedEase);
    _rushBoost = _lerp(_rushBoost, high ? 1.05 : 1, ease);
    reelSpeed = _lerp(reelSpeed, _reelTarget(survivalTime) * _rushBoost, ease);
    healthySpeed = _lerp(healthySpeed, _healthyTarget(survivalTime), ease);
    spawnTimer -= dt;
    if (spawnTimer <= 0) {
      _spawnReelGroup();
      spawnTimer = _rand(_lerp(1.38, 0.72, ramp), _lerp(1.78, 1.05, ramp)) / surge;
    }
    healthyTimer -= dt;
    if (healthyTimer <= 0) {
      _spawnHealthy();
      // Healthy items get a little rarer during the surge too.
      healthyTimer = _rand(_lerp(1.85, 1.40, ramp), _lerp(2.60, 2.00, ramp)) * math.sqrt(surge);
    }

    final r = brainRadius;
    final bx = b.x, by = b.y + b.bounceY;
    for (var i = items.length - 1; i >= 0; i--) {
      final it = items[i];
      it.vy = (it.isReel ? reelSpeed : healthySpeed) * it.pace;
      it.y += it.vy * dt;
      if (it.isReel && high) it.tempting = true;
      if (it.tempting && it.tempt < 1) {
        it.tempt = math.min(1, it.tempt + dt / _temptIn);
        final e = it.tempt * it.tempt * (3 - 2 * it.tempt);
        it.wobbleAmp = _lerp(it.calmAmp, math.max(it.calmAmp, 15 * s), e);
        it.wobbleFreq = _lerp(it.calmFreq, math.max(it.calmFreq, 4.8), e);
      }
      it.phase += it.wobbleFreq * dt;
      it.x = (it.baseX + math.sin(it.phase) * it.wobbleAmp).clamp(it.w * 0.55, w - it.w * 0.55);

      final hitX = it.isReel ? r * 0.72 + it.w * 0.36 : r * 0.92 + it.w * 0.48;
      final hitY = it.isReel ? r * 0.70 + it.h * 0.36 : r * 0.88 + it.h * 0.48;
      if ((bx - it.x).abs() < hitX && (by - it.y).abs() < hitY) {
        items.removeAt(i);
        if (it.isReel) {
          reelsEaten++;
          tiredness = (tiredness + GameRules.reelTiredness).clamp(0, GameRules.maxTiredness);
          b.chompTimer = 0.24;
          b.scaleX = 1.24;
          b.scaleY = 0.80;
          // A light bump: the play area shakes, the HUD stays put (see GamePainter).
          shakeTime = 0.12;
          shakeMag = 2.5 * s;
          events.onReelEaten(GameRules.stage(tiredness));
          if (_rng.nextBool()) {
            // Knocked away: flies off to its side, spinning and fading.
            final side = it.x == bx ? (_rng.nextBool() ? 1 : -1) : (it.x - bx).sign;
            flung.add(FlungReel(it.x, it.y, it.w, it.h, it.theme, side * _rand(220, 380) * s, -_rand(260, 420) * s, side * _rand(6, 10)));
            _spawnParticles(it.x, it.y, healthy: false, count: 6);
          } else {
            _spawnParticles(it.x, it.y, healthy: false, count: 12);
          }
          popups.add(Popup(bx, by - r - 8 * s, '+1 REEL', const Color(0xFFFF5484), -58 * s));
          if (tiredness >= GameRules.maxTiredness) {
            melted = true;
            screen = GameScreenState.melting;
            meltTimer = 0;
            shakeTime = 0.35;
            shakeMag = 7 * s;
            _setRush(false);
            events.onMelt();
            _spawnParticles(bx, by, healthy: false, count: 22);
            return;
          }
        } else {
          healthyCaught++;
          tiredness = (tiredness - GameRules.healthyRelief).clamp(0, GameRules.maxTiredness);
          b.happyTimer = 0.45;
          b.bounceVy = -265 * s;
          b.scaleX = 0.84;
          b.scaleY = 1.24;
          events.onHealthyCaught();
          _spawnParticles(it.x, it.y, healthy: true, count: 16);
          final label = switch (it.kind) {
            ItemKind.drop => 'HYDRATED!',
            ItemKind.shoe => 'FRESH AIR!',
            _ => 'SUNSHINE!',
          };
          popups.add(Popup(bx, by - r - 10 * s, label, const Color(0xFF239E68), -58 * s));
        }
        continue;
      }
      if (it.y - it.h > h + 40) items.removeAt(i);
    }
  }

  void _spawnReelGroup() {
    final t = survivalTime;
    final room = GameRules.maxActiveReels(t) - items.where((i) => i.isReel).length;
    if (room <= 0) return;
    var count = 1;
    if (t >= 60) {
      count = _rng.nextDouble() < 0.42 ? 3 : 2;
    } else if (t >= 40) {
      count = _rng.nextDouble() < 0.25 ? 3 : 2;
    } else if (t >= 20) {
      count = _rng.nextDouble() < 0.65 ? 2 : 1;
    } else if (t >= 8) {
      count = _rng.nextDouble() < 0.35 ? 2 : 1;
    }
    count = math.min(count, room);

    final cardW = 46 * s, cardH = 66 * s;
    final margin = cardW * 0.72 + 12 * s;
    final usable = math.max(40.0, w - margin * 2);
    final slots = <double>[];
    if (count == 1) {
      slots.add(margin + _rand(0.1, 0.9) * usable);
    } else {
      // Leave one lane free so there's always a way through.
      final lanes = count + 1;
      final safe = _rng.nextInt(lanes);
      for (var lane = 0; lane < lanes; lane++) {
        if (lane != safe) slots.add(margin + (lane + _rand(0.25, 0.75)) / lanes * usable);
      }
      slots.shuffle(_rng);
    }
    final high = highIntensity;
    for (var i = 0; i < slots.length; i++) {
      items.add(FallingItem(
        kind: ItemKind.reel,
        x: slots[i],
        y: -cardH * 0.6 - i * _rand(34, 62) * s,
        w: cardW,
        h: cardH,
        vy: reelSpeed,
        // Reels of one group fall almost together, so none of them catches up with another.
        pace: _rand(0.97, 1.03),
        phase: _rand(0, math.pi * 2),
        wobbleAmp: high ? _rand(12, 20) * s : _rand(3, 6) * s,
        wobbleFreq: high ? _rand(4.5, 6.2) : _rand(2.0, 2.8),
        theme: _pick(ReelTheme.all),
        tempting: high,
      ));
    }
  }

  void _spawnHealthy() {
    final r = 24 * s;
    final margin = r + 18 * s;
    items.add(FallingItem(
      kind: _pick(const [ItemKind.drop, ItemKind.shoe, ItemKind.sun]),
      x: _rand(margin, math.max(margin + 10, w - margin)),
      y: -r * 1.4,
      w: r * 2,
      h: r * 2,
      vy: healthySpeed,
      pace: _rand(0.95, 1.05),
      phase: _rand(0, math.pi * 2),
      wobbleAmp: _rand(8, 16) * s,
      wobbleFreq: _rand(2.4, 3.6),
    ));
  }

  static const _healthyColors = [Color(0xFF5BD39D), Color(0xFFFFE066), Color(0xFF67D1FF), Color(0xFFFFFFFF), Color(0xFFFF9EC4)];
  static const _reelColors = [Color(0xFFFF7AA8), Color(0xFFB99AFF), Color(0xFFFFAD70), Color(0xFFFFFFFF), Color(0xFFFF5C8A)];

  void _spawnParticles(double x, double y, {required bool healthy, required int count}) {
    for (var i = 0; i < count; i++) {
      final ang = math.pi * 2 * i / count + _rand(-0.3, 0.3);
      final spd = _rand(65, 210) * s;
      particles.add(Particle(
        x,
        y,
        math.cos(ang) * spd,
        math.sin(ang) * spd - _rand(30, 80) * s,
        _rand(4, 9) * s,
        _pick(healthy ? _healthyColors : _reelColors),
        healthy ? (i.isEven ? ParticleShape.star : ParticleShape.circle) : (i % 3 == 0 ? ParticleShape.heart : ParticleShape.circle),
        _rand(1.4, 2.3),
        _rand(0, math.pi * 2),
        _rand(-6, 6),
      ));
    }
  }
}
