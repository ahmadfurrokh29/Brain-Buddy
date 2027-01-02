import 'dart:math' as math;

import 'package:flutter/material.dart';

/// A squad's plant grows one stage each good week: seed, sprout, young plant, bush, blooming tree.
enum PlantStage { seed, sprout, young, bush, tree }

extension PlantStageName on PlantStage {
  String get label => switch (this) {
        PlantStage.seed => 'Seed',
        PlantStage.sprout => 'Sprout',
        PlantStage.young => 'Young plant',
        PlantStage.bush => 'Bush',
        PlantStage.tree => 'Blooming tree',
      };
}

/// The squad's plant, drawn in code: soil and grass, then the plant, swaying in a light wind with its
/// leaves rustling. A blooming tree has blossoms and drifting petals. [grewFrom] plays the growing
/// animation from that stage (once, when the squad page opens after a change).
class SquadPlantView extends StatefulWidget {
  final PlantStage stage;
  final bool droopy;
  final PlantStage? grewFrom;
  final double size;

  /// Off for the little trees in the forest row and in lists: they're drawn once and stay still.
  final bool animate;

  const SquadPlantView({
    super.key,
    required this.stage,
    this.droopy = false,
    this.grewFrom,
    this.size = 200,
    this.animate = true,
  });

  @override
  State<SquadPlantView> createState() => _SquadPlantViewState();
}

class _SquadPlantViewState extends State<SquadPlantView> with TickerProviderStateMixin {
  AnimationController? _wind;
  AnimationController? _grow;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reduce motion (or a still plant): no wind and no growing, and nothing ticking in the background.
    final moving = widget.animate && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (moving && _wind == null) {
      _wind = AnimationController(vsync: this, duration: const Duration(seconds: 12))..repeat();
      if (widget.grewFrom != null && widget.grewFrom != widget.stage) {
        _grow = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..forward();
      }
    } else if (!moving && _wind != null) {
      _wind!.dispose();
      _grow?.dispose();
      _wind = null;
      _grow = null;
    }
  }

  @override
  void didUpdateWidget(SquadPlantView old) {
    super.didUpdateWidget(old);
    // The plant changed while on screen (Monday's check came in): grow into it.
    if (_wind != null && old.stage != widget.stage && widget.grewFrom != null) {
      _grow?.dispose();
      _grow = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..forward();
    }
  }

  @override
  void dispose() {
    _wind?.dispose();
    _grow?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Reduce motion: the plant stands still (and a growth shows straight away).
    final still = _wind == null;
    final listenable = still ? null : Listenable.merge([_wind, _grow]);
    return RepaintBoundary(
      child: SizedBox.square(
        dimension: widget.size,
        child: CustomPaint(
          painter: _PlantPainter(
            stage: widget.stage,
            droopy: widget.droopy,
            from: still ? null : (_grow == null ? null : widget.grewFrom),
            wind: still ? null : _wind,
            grow: still ? null : _grow,
            repaint: listenable,
          ),
        ),
      ),
    );
  }
}

class _Tones {
  final Color dark, mid, light, shine;
  const _Tones(this.dark, this.mid, this.light, this.shine);
}

const _healthy = _Tones(Color(0xFF2F6B2A), Color(0xFF4E9A3A), Color(0xFF7FBF4A), Color(0xFFB7E07A));
const _tired = _Tones(Color(0xFF6E6A2C), Color(0xFF9C9440), Color(0xFFC4B45C), Color(0xFFE2D38C));

class _PlantPainter extends CustomPainter {
  final PlantStage stage;
  final bool droopy;
  final PlantStage? from;
  final Animation<double>? wind;
  final Animation<double>? grow;

  _PlantPainter({required this.stage, required this.droopy, this.from, this.wind, this.grow, super.repaint});

  late double u; // one unit: the box's height
  late double time; // seconds, for the wind

  @override
  void paint(Canvas canvas, Size size) {
    u = size.height;
    time = (wind?.value ?? 0) * 12;
    final base = Offset(size.width / 2, size.height * 0.90);

    _groundShadow(canvas, base);
    _soil(canvas, base);

    final t = grow?.value ?? 1.0;
    if (from != null && t < 1) {
      // Growing: the old stage shrinks away while the new one springs up from the soil, with a sparkle.
      final out = (1 - t * 2).clamp(0.0, 1.0);
      if (out > 0) _layer(canvas, base, from!, scale: 1, opacity: out);
      final inT = ((t - 0.25) / 0.75).clamp(0.0, 1.0);
      if (inT > 0) _layer(canvas, base, stage, scale: 0.2 + 0.8 * Curves.easeOutBack.transform(inT), opacity: inT.clamp(0.0, 1.0));
      _sparkleBurst(canvas, base, t);
    } else {
      _layer(canvas, base, stage, scale: 1, opacity: 1);
    }
    _grass(canvas, base);
  }

  void _layer(Canvas canvas, Offset base, PlantStage s, {required double scale, required double opacity}) {
    final faded = opacity < 1;
    if (faded) {
      canvas.saveLayer(null, Paint()..color = Colors.white.withValues(alpha: opacity));
    } else {
      canvas.save();
    }
    canvas.translate(base.dx, base.dy);
    canvas.scale(scale);
    // Wind: the plant leans a little, more at the top (a skew around the base). A tired plant bends more.
    final gust = math.sin(time * 2 * math.pi / 4) * 0.6 + math.sin(time * 2 * math.pi / 2.4) * 0.4;
    final lean = (droopy ? 0.10 : 0.0) + gust * (droopy ? 0.015 : 0.035);
    canvas.skew(-lean, 0);
    switch (s) {
      case PlantStage.seed:
        _seed(canvas);
      case PlantStage.sprout:
        _sprout(canvas);
      case PlantStage.young:
        _young(canvas);
      case PlantStage.bush:
        _bush(canvas);
      case PlantStage.tree:
        _tree(canvas);
    }
    canvas.restore();
  }

  _Tones get _tones => droopy ? _tired : _healthy;

  // ---------------------------------------------------------------- ground

  void _groundShadow(Canvas canvas, Offset base) {
    final wide = switch (stage) { PlantStage.tree => 0.62, PlantStage.bush => 0.5, _ => 0.36 };
    canvas.drawOval(
      Rect.fromCenter(center: base.translate(0, u * 0.03), width: u * wide, height: u * 0.07),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.16)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, u * 0.015),
    );
  }

  void _soil(Canvas canvas, Offset base) {
    final mound = Path()
      ..moveTo(base.dx - u * 0.40, base.dy + u * 0.04)
      ..quadraticBezierTo(base.dx - u * 0.2, base.dy - u * 0.05, base.dx, base.dy - u * 0.045)
      ..quadraticBezierTo(base.dx + u * 0.2, base.dy - u * 0.05, base.dx + u * 0.40, base.dy + u * 0.04)
      ..quadraticBezierTo(base.dx, base.dy + u * 0.09, base.dx - u * 0.40, base.dy + u * 0.04)
      ..close();
    canvas.drawPath(
      mound,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF8A6446), Color(0xFF5C3F2A)],
        ).createShader(Rect.fromCenter(center: base, width: u * 0.8, height: u * 0.14)),
    );
    // Little pebbles and crumbs.
    final r = math.Random(7);
    for (var i = 0; i < 14; i++) {
      final x = (r.nextDouble() - 0.5) * u * 0.62;
      final y = base.dy + (r.nextDouble() * 0.05 - 0.02) * u;
      canvas.drawCircle(Offset(base.dx + x, y), u * (0.004 + r.nextDouble() * 0.006),
          Paint()..color = (i.isEven ? const Color(0xFF4A3222) : const Color(0xFFA27D5C)).withValues(alpha: 0.8));
    }
  }

  void _grass(Canvas canvas, Offset base) {
    final r = math.Random(3);
    for (var i = 0; i < 26; i++) {
      final x = base.dx + (r.nextDouble() - 0.5) * u * 0.78;
      final edge = 1 - ((x - base.dx) / (u * 0.4)).abs().clamp(0.0, 1.0);
      final y = base.dy + u * (0.035 - 0.07 * edge * 0.75);
      final h = u * (0.025 + r.nextDouble() * 0.035);
      final sway = math.sin(time * 2 * math.pi / 3 + i) * u * 0.006;
      final blade = Path()
        ..moveTo(x - u * 0.005, y)
        ..quadraticBezierTo(x + sway * 0.5, y - h * 0.6, x + sway + (r.nextDouble() - 0.5) * u * 0.02, y - h)
        ..quadraticBezierTo(x + sway * 0.5 + u * 0.002, y - h * 0.5, x + u * 0.005, y)
        ..close();
      canvas.drawPath(blade, Paint()..color = i % 3 == 0 ? const Color(0xFF3F8A34) : const Color(0xFF64B044));
    }
  }

  // ---------------------------------------------------------------- stages (origin at the base, up is -y)

  void _seed(Canvas canvas) {
    // A glossy seed half in the soil, with a green tip just breaking out.
    final seed = Rect.fromCenter(center: Offset(0, -u * 0.045), width: u * 0.14, height: u * 0.10);
    canvas.drawOval(
      seed,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.4, -0.5),
          colors: [Color(0xFFC08A5A), Color(0xFF7A4A28), Color(0xFF4E2C16)],
          stops: [0, 0.6, 1],
        ).createShader(seed),
    );
    canvas.drawOval(Rect.fromCenter(center: Offset(-u * 0.025, -u * 0.068), width: u * 0.04, height: u * 0.018),
        Paint()..color = Colors.white.withValues(alpha: 0.45));
    // Soil lip in front, so it sits in the ground.
    canvas.drawOval(Rect.fromCenter(center: Offset(0, -u * 0.008), width: u * 0.21, height: u * 0.045), Paint()..color = const Color(0xFF6E4C33));
    final tip = Path()
      ..moveTo(u * 0.012, -u * 0.09)
      ..quadraticBezierTo(u * 0.025, -u * 0.135, u * 0.065, -u * 0.14)
      ..quadraticBezierTo(u * 0.04, -u * 0.11, u * 0.024, -u * 0.088)
      ..close();
    canvas.drawPath(tip, Paint()..color = _tones.light);
  }

  void _sprout(Canvas canvas) {
    final top = Offset(u * 0.01, -u * (droopy ? 0.18 : 0.22));
    _stem(canvas, Offset.zero, top, u * 0.016, bend: droopy ? 0.06 : 0.02);
    // Tired leaves hang down instead of reaching out.
    final droop = droopy ? 0.9 : 0.0;
    _leaf(canvas, top, -1.05 - droop, u * 0.12, u * 0.05, phase: 0);
    _leaf(canvas, top, 1.05 + droop, u * 0.12, u * 0.05, phase: 1.3);
    _leaf(canvas, top, 0.05 + droop * 0.6, u * 0.06, u * 0.025, phase: 2);
  }

  void _young(Canvas canvas) {
    final h = u * (droopy ? 0.40 : 0.46);
    final top = Offset(u * 0.015, -h);
    _stem(canvas, Offset.zero, top, u * 0.024, bend: droopy ? 0.08 : 0.03);
    final droop = droopy ? 0.8 : 0.0;
    const pairs = [(0.28, 0.15), (0.48, 0.135), (0.66, 0.115), (0.82, 0.09)];
    for (final (i, (at, len)) in pairs.indexed) {
      final p = Offset(top.dx * at, -h * at);
      final side = i.isEven ? 1.0 : -1.0;
      _leaf(canvas, p, side * (1.15 + droop), u * len, u * len * 0.42, phase: i * 0.9);
      _leaf(canvas, p.translate(0, -u * 0.02), -side * (0.9 + droop), u * len * 0.8, u * len * 0.34, phase: i * 0.9 + 2);
    }
    _leaf(canvas, top, -0.3 - droop * 0.8, u * 0.08, u * 0.035, phase: 4);
    _leaf(canvas, top, 0.35 + droop * 0.8, u * 0.08, u * 0.035, phase: 5);
  }

  void _bush(Canvas canvas) {
    // A short woody base with two stems, then a full round crown of leaves.
    _trunk(canvas, height: u * 0.16, baseWidth: u * 0.07, topWidth: u * 0.045);
    _branch(canvas, Offset(0, -u * 0.12), Offset(-u * 0.12, -u * 0.26), u * 0.022);
    _branch(canvas, Offset(0, -u * 0.13), Offset(u * 0.13, -u * 0.27), u * 0.022);
    final crown = Offset(0, -u * (droopy ? 0.28 : 0.31));
    _canopy(canvas, center: crown, rx: u * 0.27, ry: u * (droopy ? 0.17 : 0.20), count: 34, seed: 11);
    if (droopy) _falling(canvas, crown, dryLeaves: true, count: 3);
  }

  void _tree(Canvas canvas) {
    _trunk(canvas, height: u * 0.38, baseWidth: u * 0.13, topWidth: u * 0.055);
    _branch(canvas, Offset(0, -u * 0.28), Offset(-u * 0.20, -u * 0.46), u * 0.032);
    _branch(canvas, Offset(0, -u * 0.32), Offset(u * 0.21, -u * 0.48), u * 0.032);
    _branch(canvas, Offset(0, -u * 0.36), Offset(-u * 0.03, -u * 0.58), u * 0.03);
    final crown = Offset(0, -u * (droopy ? 0.52 : 0.56));
    _canopy(canvas, center: crown, rx: u * 0.36, ry: u * (droopy ? 0.18 : 0.21), count: 52, seed: 21);
    if (droopy) {
      _falling(canvas, crown, dryLeaves: true);
    } else {
      _blossoms(canvas, crown, u * 0.34, u * 0.19);
      _falling(canvas, crown, dryLeaves: false);
    }
  }

  // ---------------------------------------------------------------- parts

  void _stem(Canvas canvas, Offset from, Offset to, double width, {double bend = 0.03}) {
    final mid = Offset((from.dx + to.dx) / 2 + u * bend, (from.dy + to.dy) / 2);
    final path = Path()
      ..moveTo(from.dx, from.dy)
      ..quadraticBezierTo(mid.dx, mid.dy, to.dx, to.dy);
    final rect = Rect.fromPoints(from, to).inflate(width);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = width
        ..shader = LinearGradient(colors: [_tones.dark, _tones.mid]).createShader(rect),
    );
    // A thin light edge, as if the sun is on the left.
    canvas.drawPath(
      path.shift(Offset(-width * 0.22, 0)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = width * 0.25
        ..color = _tones.shine.withValues(alpha: 0.6),
    );
  }

  /// One leaf from [base], pointing along [angle] (0 = straight up), rustling a little.
  void _leaf(Canvas canvas, Offset base, double angle, double len, double wid, {double phase = 0}) {
    final rustle = math.sin(time * 2 * math.pi / 1.8 + phase) * 0.06;
    canvas.save();
    canvas.translate(base.dx, base.dy);
    canvas.rotate(angle + rustle);
    final curl = wid * 0.35;
    final leaf = Path()
      ..moveTo(0, 0)
      ..cubicTo(wid * 1.1, -len * 0.25, wid * 0.9, -len * 0.75, curl, -len)
      ..cubicTo(-wid * 0.7, -len * 0.75, -wid * 1.1, -len * 0.25, 0, 0)
      ..close();
    canvas.drawPath(
      leaf,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [_tones.light, _tones.mid, _tones.dark],
          stops: const [0, 0.5, 1],
        ).createShader(Rect.fromLTWH(-wid, -len, wid * 2, len)),
    );
    final rib = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.6, wid * 0.08)
      ..color = _tones.dark.withValues(alpha: 0.55);
    canvas.drawPath(Path()
      ..moveTo(0, 0)
      ..quadraticBezierTo(wid * 0.15, -len * 0.5, curl * 0.9, -len * 0.92), rib);
    for (var i = 1; i <= 3; i++) {
      final y = -len * (0.2 + i * 0.18);
      canvas.drawLine(Offset(wid * 0.05, y), Offset(wid * 0.55, y - len * 0.1), rib..strokeWidth = math.max(0.4, wid * 0.04));
      canvas.drawLine(Offset(wid * 0.05, y), Offset(-wid * 0.45, y - len * 0.1), rib);
    }
    canvas.restore();
  }

  void _trunk(Canvas canvas, {required double height, required double baseWidth, required double topWidth}) {
    final b = baseWidth / 2, t = topWidth / 2;
    final trunk = Path()
      ..moveTo(-b * 1.5, 0) // root flare
      ..quadraticBezierTo(-b, -height * 0.08, -b * 0.85, -height * 0.25)
      ..quadraticBezierTo(-t * 1.2, -height * 0.7, -t, -height)
      ..lineTo(t, -height)
      ..quadraticBezierTo(t * 1.3, -height * 0.65, b * 0.85, -height * 0.25)
      ..quadraticBezierTo(b, -height * 0.08, b * 1.6, 0)
      ..close();
    canvas.drawPath(
      trunk,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xFF9A7256), Color(0xFF6D4C36), Color(0xFF4A3121)],
          stops: [0, 0.45, 1],
        ).createShader(Rect.fromLTWH(-b * 1.5, -height, b * 3.1, height)),
    );
    // Bark lines.
    final bark = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = u * 0.004
      ..color = const Color(0xFF3B2618).withValues(alpha: 0.55);
    final r = math.Random(5);
    for (var i = 0; i < 6; i++) {
      final x = (r.nextDouble() - 0.5) * b * 1.2;
      final y0 = -height * (0.08 + r.nextDouble() * 0.5);
      final len = height * (0.15 + r.nextDouble() * 0.25);
      canvas.drawPath(Path()
        ..moveTo(x, y0)
        ..quadraticBezierTo(x + u * 0.006, y0 - len / 2, x * 0.7, y0 - len), bark);
    }
  }

  void _branch(Canvas canvas, Offset from, Offset to, double width) {
    final mid = Offset((from.dx + to.dx) / 2, (from.dy + to.dy) / 2 + u * 0.03);
    canvas.drawPath(
      Path()
        ..moveTo(from.dx, from.dy)
        ..quadraticBezierTo(mid.dx, mid.dy, to.dx, to.dy),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = width
        ..color = const Color(0xFF5E4130),
    );
  }

  /// A leafy crown: many overlapping clumps in three tones (shadow underneath and right, light on the
  /// upper left), each moving a little in the wind.
  void _canopy(Canvas canvas, {required Offset center, required double rx, required double ry, required int count, required int seed}) {
    final r = math.Random(seed);
    final clumps = <(Offset, double, double)>[];
    for (var i = 0; i < count; i++) {
      // Spread inside the ellipse, a bit flatter at the bottom.
      final a = r.nextDouble() * 2 * math.pi;
      final d = math.sqrt(r.nextDouble()) * 0.85;
      var p = Offset(math.cos(a) * rx * d, math.sin(a) * ry * d);
      if (p.dy > 0) p = Offset(p.dx, p.dy * 0.8);
      clumps.add((center + p, u * (0.045 + r.nextDouble() * 0.045), r.nextDouble() * 6));
    }
    Offset moved(Offset p, double phase, double amount) =>
        p + Offset(math.sin(time * 2 * math.pi / 2.2 + phase) * u * amount, math.cos(time * 2 * math.pi / 2.9 + phase) * u * amount * 0.5);

    final t = _tones;
    for (final (p, size, ph) in clumps) {
      canvas.drawCircle(moved(p, ph, 0.004).translate(u * 0.015, u * 0.02), size, Paint()..color = t.dark);
    }
    for (final (p, size, ph) in clumps) {
      canvas.drawCircle(moved(p, ph, 0.005), size * 0.86, Paint()..color = t.mid);
    }
    // Light falls from the upper left: the clumps on that side get a lighter top.
    for (final (p, size, ph) in clumps) {
      final rel = (p - center);
      final lit = (-rel.dx / rx - rel.dy / ry);
      if (lit < -0.2) continue;
      final c = moved(p, ph, 0.006).translate(-size * 0.25, -size * 0.3);
      canvas.drawCircle(c, size * 0.5, Paint()..color = t.light);
      if (lit > 0.5) canvas.drawCircle(c.translate(-size * 0.12, -size * 0.12), size * 0.22, Paint()..color = t.shine.withValues(alpha: 0.9));
    }
    // Leaf texture: small leaves around each clump's edge, so it reads as foliage rather than balls.
    final leafR = math.Random(seed + 100);
    for (final (p, size, ph) in clumps) {
      final at = moved(p, ph, 0.006);
      for (var k = 0; k < 4; k++) {
        final a = leafR.nextDouble() * 2 * math.pi;
        final q = at + Offset(math.cos(a), math.sin(a)) * size * (0.7 + leafR.nextDouble() * 0.3);
        final upper = math.sin(a) < 0;
        canvas.save();
        canvas.translate(q.dx, q.dy);
        canvas.rotate(a + math.pi / 2 + math.sin(time * 2 * math.pi / 1.6 + ph + k) * 0.25);
        canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: u * 0.018, height: u * 0.034),
            Paint()..color = (upper ? t.light : t.dark).withValues(alpha: 0.9));
        canvas.restore();
      }
    }
  }

  /// Soft pink flowers across the crown of a blooming tree.
  void _blossoms(Canvas canvas, Offset center, double rx, double ry) {
    final r = math.Random(31);
    for (var i = 0; i < 22; i++) {
      final a = r.nextDouble() * 2 * math.pi;
      final d = math.sqrt(r.nextDouble()) * 0.9;
      final p = center + Offset(math.cos(a) * rx * d, math.sin(a) * ry * d);
      final bob = math.sin(time * 2 * math.pi / 2.2 + i) * u * 0.004;
      _flower(canvas, p.translate(bob, 0), u * (0.014 + r.nextDouble() * 0.01), r.nextDouble() * math.pi);
    }
  }

  void _flower(Canvas canvas, Offset c, double r, double turn) {
    final petal = Paint()..color = const Color(0xFFFFC1D6);
    final edge = Paint()..color = const Color(0xFFF48FB1);
    for (var k = 0; k < 5; k++) {
      final a = turn + k * 2 * math.pi / 5;
      final p = c + Offset(math.cos(a), math.sin(a)) * r * 0.75;
      canvas.drawCircle(p, r * 0.62, edge);
      canvas.drawCircle(p.translate(-r * 0.08, -r * 0.08), r * 0.5, petal);
    }
    canvas.drawCircle(c, r * 0.38, Paint()..color = const Color(0xFFFFD54F));
  }

  /// Petals (or, on a tired plant, dry leaves) drifting down and sideways from the crown, fading near the ground.
  void _falling(Canvas canvas, Offset crown, {required bool dryLeaves, int count = 6}) {
    for (var i = 0; i < count; i++) {
      final cycle = ((time / 6) + i / count) % 1.0;
      final startX = (i - (count - 1) / 2) * u * 0.11;
      final y = crown.dy + u * 0.12 + cycle * (-crown.dy - u * 0.12);
      final x = startX + math.sin(cycle * math.pi * 3 + i) * u * 0.05 + cycle * u * 0.06;
      final fade = cycle < 0.15 ? cycle / 0.15 : (cycle > 0.8 ? (1 - cycle) / 0.2 : 1.0);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(cycle * math.pi * 4 + i);
      final color = dryLeaves ? (i.isEven ? const Color(0xFFB08A3C) : const Color(0xFF8D6A2E)) : const Color(0xFFFFB3CC);
      canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: u * (dryLeaves ? 0.03 : 0.022), height: u * (dryLeaves ? 0.014 : 0.013)),
          Paint()..color = color.withValues(alpha: fade.clamp(0.0, 1.0)));
      canvas.restore();
    }
  }

  /// While growing: little glints rising around the plant.
  void _sparkleBurst(Canvas canvas, Offset base, double t) {
    final r = math.Random(41);
    for (var i = 0; i < 12; i++) {
      final start = r.nextDouble() * 0.5;
      final life = ((t - start) / 0.5).clamp(0.0, 1.0);
      if (life <= 0 || life >= 1) continue;
      final x = base.dx + (r.nextDouble() - 0.5) * u * 0.6;
      final y = base.dy - u * (0.05 + life * (0.3 + r.nextDouble() * 0.4));
      final size = u * 0.02 * math.sin(life * math.pi);
      final p = Path()
        ..moveTo(x, y - size)
        ..quadraticBezierTo(x, y, x + size, y)
        ..quadraticBezierTo(x, y, x, y + size)
        ..quadraticBezierTo(x, y, x - size, y)
        ..quadraticBezierTo(x, y, x, y - size)
        ..close();
      canvas.drawPath(p, Paint()..color = const Color(0xFFFFE082).withValues(alpha: math.sin(life * math.pi)));
    }
  }

  @override
  bool shouldRepaint(_PlantPainter old) => old.stage != stage || old.droopy != droopy || old.from != from;
}
