import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'game_rules.dart';
import 'game_world.dart';

/// Scroll Stopper's drawings: the original canvas code, shape for shape.

Paint _fill(Color c) => Paint()..color = c;
Paint _stroke(Color c, double width) => Paint()
  ..color = c
  ..style = PaintingStyle.stroke
  ..strokeWidth = width
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round;

RRect _rrect(double x, double y, double w, double h, double r) =>
    RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(math.min(r, math.min(w / 2, h / 2))));

void _oval(Canvas c, double x, double y, double rx, double ry, Paint p, {double rotation = 0}) {
  if (rotation == 0) {
    c.drawOval(Rect.fromCenter(center: Offset(x, y), width: rx * 2, height: ry * 2), p);
    return;
  }
  c.save();
  c.translate(x, y);
  c.rotate(rotation);
  c.drawOval(Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2), p);
  c.restore();
}

Path _arc(double x, double y, double r, double from, double to) =>
    Path()..addArc(Rect.fromCircle(center: Offset(x, y), radius: r), from, to - from);

/// Rounded game text. [align] -1 left, 0 centre, 1 right of [x]; [y] is the middle of the line.
void drawGameText(
  Canvas c,
  String text,
  double x,
  double y, {
  required double size,
  required Color color,
  FontWeight weight = FontWeight.w800,
  int align = 0,
  Color? outline,
  double outlineWidth = 0,
  bool mono = false,
  double? maxWidth,
}) {
  TextStyle style(Paint? fg) => mono
      ? TextStyle(fontFamily: 'monospace', fontSize: size, fontWeight: weight, color: fg == null ? color : null, foreground: fg, height: 1)
      : GoogleFonts.fredoka(fontSize: size, fontWeight: weight, color: fg == null ? color : null, foreground: fg, height: 1);
  void draw(TextStyle st) {
    final tp = TextPainter(text: TextSpan(text: text, style: st), textDirection: TextDirection.ltr, maxLines: 1)..layout();
    var scale = 1.0;
    if (maxWidth != null && tp.width > maxWidth) scale = maxWidth / tp.width;
    final w = tp.width * scale;
    final left = align == 0 ? x - w / 2 : (align < 0 ? x : x - w);
    c.save();
    c.translate(left, y - tp.height * scale / 2);
    c.scale(scale);
    tp.paint(c, Offset.zero);
    c.restore();
  }

  if (outline != null) draw(style(_stroke(outline, outlineWidth)));
  draw(style(null));
}

// ------------------------------------------------------------------ brain

void drawBrain(
  Canvas c,
  double x,
  double y,
  double radius,
  int stageIdx, {
  double elapsed = 0,
  double scaleX = 1,
  double scaleY = 1,
  double tilt = 0,
  bool chomp = false,
  bool happy = false,
  bool blinking = false,
  double meltProgress = 0,
  bool shadow = true,
}) {
  final stage = stageIdx.clamp(0, 4);
  final st = BrainStage.all[stage];
  final r = radius;
  final k = r / 38;
  c.save();
  c.translate(x, y);
  if (shadow) _oval(c, 0, r * 0.96, r * 0.88 * scaleX, r * 0.22, _fill(const Color(0x2E367056)));
  c.rotate(tilt);
  c.scale(scaleX, scaleY);
  if (stage == 3) c.translate(math.sin(elapsed * 24) * 1.4 * k, 0);

  if (stage == 4) {
    final drip = (0.35 + meltProgress * 0.65) * r * 0.45;
    final puddle = Rect.fromCenter(center: Offset(0, r * 0.72), width: r * (1.05 + meltProgress * 0.25) * 2, height: r * 0.68);
    c.drawOval(puddle, _fill(st.body));
    c.drawOval(puddle, _stroke(kInk, 2.6 * k));
    const drips = [-0.62, -0.22, 0.28, 0.66];
    for (var i = 0; i < drips.length; i++) {
      final len = drip * (0.65 + 0.35 * math.sin(elapsed * 4 + i * 1.7));
      c.drawRRect(_rrect(drips[i] * r - r * 0.12, r * 0.45, r * 0.24, len + r * 0.22, r * 0.12), _fill(st.body));
    }
  }

  final lw = 2.8 * k;
  final lobes = [
    (-r * 0.46, -r * 0.26, r * 0.52),
    (r * 0.46, -r * 0.26, r * 0.52),
    (0.0, -r * 0.44, r * 0.50),
    (-r * 0.58, r * 0.16, r * 0.46),
    (r * 0.58, r * 0.16, r * 0.46),
    (-r * 0.26, r * 0.38, r * 0.44),
    (r * 0.26, r * 0.38, r * 0.44),
    (0.0, r * 0.08, r * 0.64),
  ];
  final ink = _fill(kInk);
  for (final (lx, ly, lr) in lobes) {
    c.drawCircle(Offset(lx, ly), lr + lw, ink);
  }
  final body = _fill(st.body);
  for (final (lx, ly, lr) in lobes) {
    c.drawCircle(Offset(lx, ly), lr, body);
  }
  c.drawPath(_arc(0, r * 0.12, r * 0.85, 0.15 * math.pi, 0.85 * math.pi)..close(), _fill(st.shadow.withValues(alpha: 0.28)));
  _oval(c, -r * 0.34, -r * 0.50, r * 0.22, r * 0.11, _fill(st.highlight), rotation: -0.35);

  final fold = _stroke(st.shadow, math.max(1.8, 2.3 * k));
  c.drawPath(Path()
    ..moveTo(0, -r * 0.88)
    ..quadraticBezierTo(r * 0.06, -r * 0.62, 0, -r * 0.42), fold);
  c.drawPath(_arc(-r * 0.48, -r * 0.30, r * 0.18, 0.5, 2.4), fold);
  c.drawPath(_arc(r * 0.48, -r * 0.30, r * 0.18, 0.7, 2.6), fold);

  final cheek = _fill(st.cheek.withValues(alpha: happy ? 0.82 : 0.56));
  _oval(c, -r * 0.44, r * 0.17, r * 0.17, r * 0.10, cheek);
  _oval(c, r * 0.44, r * 0.17, r * 0.17, r * 0.10, cheek);

  // Eyes
  final eyeY = -r * 0.02, eyeX = r * 0.28, eyeR = r * 0.155;
  final white = _fill(Colors.white);
  if (happy && stage < 4) {
    for (final ex in [-eyeX, eyeX]) {
      c.drawPath(_arc(ex, eyeY + eyeR * 0.3, eyeR * 0.95, math.pi * 1.15, math.pi * 1.85), _stroke(kInk, 2.8 * k));
    }
  } else if (stage == 3) {
    for (var idx = 0; idx < 2; idx++) {
      final ex = idx == 0 ? -eyeX : eyeX;
      final dir = idx == 0 ? 1 : -1;
      final spin = elapsed * 7 * dir;
      final path = Path();
      for (var a = 0.0; a <= math.pi * 4.4; a += 0.28) {
        final sr = a / (math.pi * 4.4) * eyeR * 1.25;
        final px = ex + math.cos(a * dir + spin) * sr, py = eyeY + math.sin(a * dir + spin) * sr;
        a == 0 ? path.moveTo(px, py) : path.lineTo(px, py);
      }
      c.drawPath(path, _stroke(kInk, 2.2 * k));
    }
  } else if (stage == 2) {
    for (final ex in [-eyeX, eyeX]) {
      c.drawPath(_arc(ex, eyeY + eyeR * 0.12, eyeR * 0.85, 0, math.pi)..close(), ink);
      c.drawLine(Offset(ex - eyeR * 1.08, eyeY + eyeR * 0.08), Offset(ex + eyeR * 1.08, eyeY + eyeR * 0.08), _stroke(kInk, 2.6 * k));
      c.drawCircle(Offset(ex - eyeR * 0.25, eyeY + eyeR * 0.36), eyeR * 0.24, white);
    }
  } else if (stage == 4) {
    for (var idx = 0; idx < 2; idx++) {
      final ex = idx == 0 ? -eyeX : eyeX;
      _oval(c, ex, eyeY + eyeR * 0.22, eyeR * 0.85, eyeR * 0.95, ink, rotation: idx == 0 ? -0.2 : 0.2);
      c.drawCircle(Offset(ex - eyeR * 0.22, eyeY - eyeR * 0.05), eyeR * 0.34, white);
      c.drawLine(
        Offset(ex - eyeR * 0.9, eyeY - eyeR * (idx == 0 ? 0.85 : 1.25)),
        Offset(ex + eyeR * 0.9, eyeY - eyeR * (idx == 0 ? 1.25 : 0.85)),
        _stroke(kInk, 2.4 * k),
      );
    }
    c.drawCircle(Offset(eyeX + eyeR * 0.65, eyeY + eyeR * 1.35), eyeR * 0.35, _fill(const Color(0xFF7CD4FF)));
  } else {
    for (final ex in [-eyeX, eyeX]) {
      if (blinking) {
        c.drawLine(Offset(ex - eyeR * 0.9, eyeY), Offset(ex + eyeR * 0.9, eyeY), _stroke(kInk, 2.6 * k));
      } else {
        c.drawCircle(Offset(ex, eyeY), eyeR * (stage == 0 ? 1.08 : 0.96), ink);
        c.drawCircle(Offset(ex - eyeR * 0.32, eyeY - eyeR * 0.34), eyeR * 0.38, white);
        c.drawCircle(Offset(ex + eyeR * 0.32, eyeY + eyeR * 0.26), eyeR * 0.16, white);
      }
    }
  }

  // Mouth
  final my = r * 0.23;
  final line = _stroke(kInk, 2.6 * k);
  if (chomp && stage < 4) {
    _oval(c, 0, my + r * 0.04, r * 0.16, r * 0.14, _fill(const Color(0xFFFF6B93)));
    _oval(c, 0, my + r * 0.04, r * 0.16, r * 0.14, line);
  } else if (stage == 0 || happy) {
    final smile = _arc(0, my - r * 0.02, r * 0.18, 0.08 * math.pi, 0.92 * math.pi)..close();
    c.drawPath(smile, _fill(const Color(0xFFFF6B93)));
    c.drawPath(smile, line);
  } else if (stage == 1) {
    c.drawPath(_arc(0, my - r * 0.04, r * 0.15, 0.18 * math.pi, 0.82 * math.pi), line);
  } else if (stage == 2) {
    _oval(c, 0, my + r * 0.04, r * 0.09, r * 0.11, _fill(const Color(0xFFD98A5B)));
    _oval(c, 0, my + r * 0.04, r * 0.09, r * 0.11, line);
  } else if (stage == 3) {
    c.drawPath(
      Path()
        ..moveTo(-r * 0.18, my + r * 0.04)
        ..quadraticBezierTo(-r * 0.09, my - r * 0.06, 0, my + r * 0.04)
        ..quadraticBezierTo(r * 0.09, my + r * 0.14, r * 0.18, my + r * 0.04),
      line,
    );
  } else {
    c.drawPath(_arc(0, my + r * 0.16, r * 0.15, math.pi * 1.15, math.pi * 1.85), line);
  }
  c.restore();
}

// ------------------------------------------------------------------ items

void drawHeart(Canvas c, double x, double y, double size, Color fill, [Color? stroke]) {
  final p = Path()
    ..moveTo(x, y + size * 0.45)
    ..cubicTo(x - size * 1.1, y - size * 0.2, x - size * 0.85, y - size * 1.15, x, y - size * 0.42)
    ..cubicTo(x + size * 0.85, y - size * 1.15, x + size * 1.1, y - size * 0.2, x, y + size * 0.45)
    ..close();
  c.drawPath(p, _fill(fill));
  if (stroke != null) c.drawPath(p, _stroke(stroke, math.max(1, size * 0.2)));
}

/// [tempt] 0 is a calm reel, 1 a tempting one (tilting, pulsing, glowing); in between while it eases in.
void drawReelCard(Canvas c, {required double x, required double y, required double w, required double h, required double phase, required ReelTheme theme, required double tempt, required double s}) {
  c.save();
  c.translate(x, y);
  final calmTilt = math.sin(phase) * 0.06, temptTilt = math.sin(phase * 1.25) * 0.18;
  c.rotate(calmTilt + (temptTilt - calmTilt) * tempt);
  c.scale(1 + math.sin(phase * 2.2) * 0.06 * tempt);
  final hw = w / 2, hh = h / 2, rad = 11 * s;
  if (tempt > 0) {
    c.drawRRect(
      _rrect(-hw - 3 * s, -hh - 3 * s, w + 6 * s, h + 6 * s, rad + 3 * s),
      Paint()
        ..color = theme.accent.withValues(alpha: 0.75 * tempt)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 9 * s),
    );
    c.drawRRect(_rrect(-hw - 3 * s, -hh - 3 * s, w + 6 * s, h + 6 * s, rad + 3 * s), _fill(const Color(0x8CFFFFFF).withValues(alpha: 0.55 * tempt)));
  }
  c.drawRRect(_rrect(-hw + 2 * s, -hh + 4 * s, w, h, rad), _fill(const Color(0x294A3B52)));
  final card = _rrect(-hw, -hh, w, h, rad);
  c.drawRRect(
    card,
    Paint()..shader = LinearGradient(colors: [theme.top, theme.bottom]).createShader(Rect.fromLTWH(-hw, -hh, w, h)),
  );
  c.drawRRect(card, _stroke(kInk, 2.2 * s));
  c.drawRRect(_rrect(-hw + 4 * s, -hh + 4 * s, w - 8 * s, h * 0.34, rad * 0.6), _fill(const Color(0x40FFFFFF)));
  c.drawCircle(Offset(0, -hh * 0.14), 11.5 * s, _fill(const Color(0xE0FFFFFF)));
  c.drawPath(
    Path()
      ..moveTo(-3.5 * s, -hh * 0.14 - 5.5 * s)
      ..lineTo(6.5 * s, -hh * 0.14)
      ..lineTo(-3.5 * s, -hh * 0.14 + 5.5 * s)
      ..close(),
    _fill(theme.accent),
  );
  drawHeart(c, hw - 11.5 * s, hh - 16 * s, 5.2 * s, const Color(0xFFFF3D71), Colors.white);
  final caption = _fill(const Color(0xD1FFFFFF));
  c.drawRRect(_rrect(-hw + 6 * s, hh - 16 * s, w * 0.44, 3.2 * s, 2 * s), caption);
  c.drawRRect(_rrect(-hw + 6 * s, hh - 10 * s, w * 0.30, 2.8 * s, 2 * s), caption);
  c.restore();
}

void drawHealthyItem(Canvas c, ItemKind kind, double x, double y, double w, double phase) {
  c.save();
  c.translate(x, y);
  c.rotate(math.sin(phase * 1.3) * 0.1);
  final r = w * 0.5;
  c.drawCircle(Offset.zero, r * 1.14, _fill(const Color(0x9EFFFFFF)));
  switch (kind) {
    case ItemKind.drop:
      _drop(c, r * 0.86);
    case ItemKind.shoe:
      _shoe(c, r * 0.88);
    default:
      _sun(c, r * 0.88, phase);
  }
  c.restore();
}

void _drop(Canvas c, double r) {
  final p = Path()
    ..moveTo(0, -r * 1.05)
    ..cubicTo(r * 0.92, -r * 0.1, r * 0.88, r * 0.95, 0, r * 0.95)
    ..cubicTo(-r * 0.88, r * 0.95, -r * 0.92, -r * 0.1, 0, -r * 1.05)
    ..close();
  c.drawPath(
    p,
    Paint()
      ..shader = const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF8CE0FF), Color(0xFF3DB8FF)])
          .createShader(Rect.fromLTRB(-r, -r, r, r)),
  );
  c.drawPath(p, _stroke(kInk, 2.2 * r / 20));
  _oval(c, -r * 0.28, r * 0.08, r * 0.14, r * 0.30, _fill(const Color(0xCCFFFFFF)), rotation: 0.25);
}

void _shoe(Canvas c, double r) {
  final lw = 2.1 * r / 20;
  final upper = Path()
    ..moveTo(-r * 0.85, r * 0.35)
    ..lineTo(-r * 0.82, -r * 0.38)
    ..quadraticBezierTo(-r * 0.55, -r * 0.52, -r * 0.25, -r * 0.28)
    ..lineTo(r * 0.12, -r * 0.36)
    ..quadraticBezierTo(r * 0.45, -r * 0.10, r * 0.88, r * 0.02)
    ..quadraticBezierTo(r * 1.02, r * 0.18, r * 0.92, r * 0.38)
    ..close();
  c.drawPath(upper, _fill(const Color(0xFF5BD39D)));
  c.drawPath(upper, _stroke(kInk, lw));
  final sole = _rrect(-r * 0.88, r * 0.26, r * 1.84, r * 0.34, r * 0.16);
  c.drawRRect(sole, _fill(Colors.white));
  c.drawRRect(sole, _stroke(kInk, lw));
  final lace = _stroke(Colors.white, 2 * r / 20);
  c.drawLine(Offset(-r * 0.05, -r * 0.20), Offset(r * 0.16, -r * 0.08), lace);
  c.drawLine(Offset(r * 0.12, -r * 0.10), Offset(r * 0.34, r * 0.02), lace);
}

void _sun(Canvas c, double r, double phase) {
  c.save();
  c.rotate(phase * 0.45);
  final ray = _stroke(const Color(0xFFFFBC3B), 3.2 * r / 20);
  for (var i = 0; i < 8; i++) {
    final a = math.pi * 2 * i / 8;
    c.drawLine(Offset(math.cos(a) * r * 0.72, math.sin(a) * r * 0.72), Offset(math.cos(a) * r * 1.06, math.sin(a) * r * 1.06), ray);
  }
  c.restore();
  c.drawCircle(Offset.zero, r * 0.62, _fill(const Color(0xFFFFE05D)));
  c.drawCircle(Offset.zero, r * 0.62, _stroke(kInk, 2.0 * r / 20));
  c.drawCircle(Offset(-r * 0.18, -r * 0.06), r * 0.075, _fill(kInk));
  c.drawCircle(Offset(r * 0.18, -r * 0.06), r * 0.075, _fill(kInk));
  c.drawPath(_arc(0, r * 0.04, r * 0.14, 0.15 * math.pi, 0.85 * math.pi), _stroke(kInk, 2.0 * r / 20));
}

// ------------------------------------------------------------------ the whole scene

class GamePainter extends CustomPainter {
  final GameWorld world;
  GamePainter(this.world, Listenable repaint) : super(repaint: repaint);

  static final _shake = math.Random();

  @override
  void paint(Canvas c, Size size) {
    final g = world;
    final s = g.s;
    // The shake moves the play area only; the HUD and buttons stay still so they stay readable.
    c.save();
    if (g.shakeTime > 0) {
      c.translate((_shake.nextDouble() * 2 - 1) * g.shakeMag, (_shake.nextDouble() * 2 - 1) * g.shakeMag);
    }
    _background(c, g);
    if (g.screen == GameScreenState.title) {
      _title(c, g);
    } else {
      for (final it in g.items) {
        if (it.isReel) {
          drawReelCard(c, x: it.x, y: it.y, w: it.w, h: it.h, phase: it.phase, theme: it.theme, tempt: it.tempt, s: s);
        } else {
          drawHealthyItem(c, it.kind, it.x, it.y, it.w, it.phase);
        }
      }
      for (final f in g.flung) {
        final a = f.life.clamp(0.0, 1.0);
        c.saveLayer(null, Paint()..color = Color.fromRGBO(0, 0, 0, a));
        c.translate(f.x, f.y);
        c.rotate(f.rot);
        c.scale(0.7 + 0.3 * a);
        drawReelCard(c, x: 0, y: 0, w: f.w, h: f.h, phase: 0, theme: f.theme, tempt: 0, s: s);
        c.restore();
      }
      final b = g.brain;
      drawBrain(
        c,
        b.x,
        b.y + b.bounceY,
        g.brainRadius,
        g.stage,
        elapsed: g.elapsed,
        scaleX: b.scaleX,
        scaleY: b.scaleY,
        tilt: (b.vx / (900 * s)).clamp(-0.18, 0.18),
        chomp: b.chompTimer > 0,
        happy: b.happyTimer > 0,
        blinking: b.blinking,
        meltProgress: g.screen == GameScreenState.melting ? (g.meltTimer / GameRules.meltDuration).clamp(0.0, 1.0) : 0,
      );
      _particles(c, g);
    }
    c.restore();
    if (g.screen != GameScreenState.title) {
      _hud(c, g);
      if (g.screen == GameScreenState.over) c.drawRect(Offset.zero & size, _fill(const Color(0x572A4A3E)));
    }
  }

  void _background(Canvas c, GameWorld g) {
    final rect = Rect.fromLTWH(-20, -20, g.w + 40, g.h + 40);
    c.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFDFF8EC), Color(0xFFCFF2E0), Color(0xFFBCE9D3)],
          stops: [0, 0.55, 1],
        ).createShader(rect),
    );
    for (final cl in g.clouds) {
      final p = _fill(Colors.white.withValues(alpha: cl.alpha));
      final path = Path()
        ..addOval(Rect.fromCircle(center: Offset(cl.x, cl.y), radius: cl.r))
        ..addOval(Rect.fromCircle(center: Offset(cl.x + cl.r * 0.72, cl.y + cl.r * 0.14), radius: cl.r * 0.72))
        ..addOval(Rect.fromCircle(center: Offset(cl.x - cl.r * 0.68, cl.y + cl.r * 0.18), radius: cl.r * 0.64));
      path.fillType = PathFillType.nonZero;
      c.drawPath(path, p);
    }
    if (g.highIntensity) {
      final pulse = 0.5 + 0.5 * math.sin(g.elapsed * 7.5);
      final center = Offset(g.w / 2, g.h / 2);
      final outer = g.h * 0.72, inner = g.w * 0.25;
      c.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [const Color(0x00FF82AF), Color.fromRGBO(255, 118, 168, 0.12 + pulse * 0.12)],
            stops: [inner / outer, 1],
          ).createShader(Rect.fromCircle(center: center, radius: outer)),
      );
    }
    final s = g.s;
    c.drawPath(
      Path()
        ..moveTo(-20, g.h + 20)
        ..lineTo(-20, g.h - 52 * s)
        ..quadraticBezierTo(g.w * 0.5, g.h - 78 * s, g.w + 20, g.h - 52 * s)
        ..lineTo(g.w + 20, g.h + 20)
        ..close(),
      _fill(const Color(0xFFA9E2C7)),
    );
  }

  static const _titleItems = [(ItemKind.reel, 0.13, 0.21, 0.2), (ItemKind.sun, 0.87, 0.21, 1.4), (ItemKind.drop, 0.15, 0.74, 2.5), (ItemKind.shoe, 0.85, 0.73, 3.7)];

  void _title(Canvas c, GameWorld g) {
    final s = g.s, w = g.w, h = g.h;
    for (final (kind, fx, fy, phase) in _titleItems) {
      final x = fx * w, y = fy * h + math.sin(g.elapsed * 2.1 + phase) * 10 * s;
      if (kind == ItemKind.reel) {
        drawReelCard(c, x: x, y: y, w: 38 * s, h: 54 * s, phase: g.elapsed + phase, theme: ReelTheme.all[0], tempt: 0, s: s);
      } else {
        drawHealthyItem(c, kind, x, y, 40 * s, g.elapsed + phase);
      }
    }
    final titleY = h * 0.21;
    drawGameText(c, 'Scroll', w / 2, titleY, size: 44 * s, weight: FontWeight.w900, color: const Color(0xFFFF8CB3), outline: kInk, outlineWidth: 8 * s);
    drawGameText(c, 'Stopper', w / 2, titleY + 46 * s, size: 44 * s, weight: FontWeight.w900, color: const Color(0xFFFFFDF7), outline: kInk, outlineWidth: 8 * s);
    drawGameText(c, 'Survive as long as you can before your brain melts!', w / 2, titleY + 90 * s,
        size: 13.5 * s, weight: FontWeight.w700, color: const Color(0xFF53435C), maxWidth: w - 28 * s);

    final cardW = math.min(308 * s, w - 36), cardH = 78 * s;
    final cardX = (w - cardW) / 2, cardY = h * 0.40;
    final card = _rrect(cardX, cardY, cardW, cardH, 20 * s);
    c.drawRRect(card, _fill(const Color(0xE6FFFDF7)));
    c.drawRRect(card, _stroke(kInk, 2.2 * s));
    drawGameText(c, 'Reels = +Tired (Dodge or doomscroll!)', w / 2, cardY + cardH * 0.34,
        size: 13.5 * s, color: const Color(0xFFE04877), maxWidth: cardW - 16);
    drawGameText(c, 'Water, Shoe & Sun = -Tired + Bounce!', w / 2, cardY + cardH * 0.69,
        size: 13.5 * s, color: const Color(0xFF239E68), maxWidth: cardW - 16);
    drawGameText(c, 'Slide your finger anywhere to move', w / 2, h * 0.56 + 62 * s + 26 * s,
        size: 13.5 * s, weight: FontWeight.w700, color: const Color(0xFF53435C));
    final b = g.brain;
    drawBrain(c, b.x, b.y, g.brainRadius, 0, elapsed: g.elapsed, scaleX: b.scaleX, scaleY: b.scaleY, blinking: b.blinking);
  }

  void _particles(Canvas c, GameWorld g) {
    for (final p in g.particles) {
      final a = p.life.clamp(0.0, 1.0);
      c.save();
      c.translate(p.x, p.y);
      c.rotate(p.rot);
      final color = p.color.withValues(alpha: a);
      switch (p.shape) {
        case ParticleShape.heart:
          drawHeart(c, 0, 0, p.size * 0.85, color);
        case ParticleShape.star:
          final path = Path();
          for (var j = 0; j < 8; j++) {
            final rad = j.isEven ? p.size : p.size * 0.42;
            final ang = math.pi * j / 4;
            j == 0 ? path.moveTo(math.cos(ang) * rad, math.sin(ang) * rad) : path.lineTo(math.cos(ang) * rad, math.sin(ang) * rad);
          }
          c.drawPath(path..close(), _fill(color));
        case ParticleShape.circle:
          c.drawCircle(Offset.zero, p.size * 0.6, _fill(color));
      }
      c.restore();
    }
    for (final p in g.popups) {
      final a = p.life.clamp(0.0, 1.0);
      drawGameText(c, p.text, p.x, p.y, size: 15 * g.s, color: p.color.withValues(alpha: a), outline: Colors.white.withValues(alpha: a), outlineWidth: 4 * g.s);
    }
  }

  /// Room on the right of the HUD for the sound button (a Flutter widget on top).
  static double soundButtonSize(double s) => math.max(44, 44 * s);

  void _hud(Canvas c, GameWorld g) {
    final s = g.s;
    final padX = 12 * s, topY = 14 * s, hudH = 56 * s;
    final hudW = g.w - soundButtonSize(s) - 12 * s - padX - 8 * s;
    final pill = _rrect(padX, topY, hudW, hudH, 20 * s);
    c.drawRRect(pill, _fill(const Color(0xF0FFFDF7)));
    c.drawRRect(pill, _stroke(kInk, 2.2 * s));
    final midY = topY + hudH / 2;
    final high = g.highIntensity;
    final danger = g.screen == GameScreenState.playing && g.tiredness >= 75;

    final label = GameRules.formatTime(g.survivalTime);
    final timerSize = (label.length >= 4 ? 16 : 18) * s * (danger ? 1 + math.sin(g.elapsed * 11) * 0.06 : 1);
    drawGameText(c, label, padX + 34 * s, midY + 1, size: timerSize,
        color: danger ? const Color(0xFFFF4678) : high ? const Color(0xFFD9487B) : kInk);

    final div = padX + 68 * s;
    c.drawLine(Offset(div, topY + 12 * s), Offset(div, topY + hudH - 12 * s), _stroke(const Color(0x294A3B52), 1.5));

    final ix = div + 16 * s;
    final icon = _rrect(ix - 7 * s, midY - 10 * s, 14 * s, 20 * s, 4 * s);
    c.drawRRect(icon, _fill(const Color(0xFFFF8FAB)));
    c.drawRRect(icon, _stroke(kInk, 1.6 * s));
    c.drawPath(
      Path()
        ..moveTo(ix - 2.5 * s, midY - 3.5 * s)
        ..lineTo(ix + 3.5 * s, midY)
        ..lineTo(ix - 2.5 * s, midY + 3.5 * s)
        ..close(),
      _fill(Colors.white),
    );
    drawGameText(c, '${g.reelsEaten}', ix + 12 * s, midY + 1, size: 18 * s, color: kInk, align: -1);

    final meterLeft = div + 58 * s;
    final meterW = math.max(62 * s, padX + hudW - meterLeft - 12 * s);
    final barH = 14 * s, barY = topY + 28 * s;
    drawGameText(c, 'TIREDNESS', meterLeft + 2, topY + 16 * s, size: 10.5 * s, color: const Color(0xFF756380), align: -1);
    final track = _rrect(meterLeft, barY, meterW, barH, barH / 2);
    c.drawRRect(track, _fill(const Color(0xFFEFE7F2)));
    final ratio = (g.tiredness / GameRules.maxTiredness).clamp(0.0, 1.0);
    if (ratio > 0.01) {
      c.drawRRect(_rrect(meterLeft, barY, math.min(meterW, math.max(barH, meterW * ratio)), barH, barH / 2), _fill(BrainStage.all[g.stage].meter));
    }
    c.drawRRect(track, _stroke(kInk, 1.8 * s));

    if (high) {
      final pulse = 0.72 + 0.28 * math.sin(g.elapsed * 9);
      drawGameText(c, danger ? 'BRAIN OVERHEATING — STAY FRESH!' : 'FEED SURGE — RESIST THE GLOW!', g.w / 2, topY + hudH + 18 * s,
          size: 13 * s, color: const Color(0xFFFF4678).withValues(alpha: pulse), maxWidth: g.w - 24);
    }
  }

  @override
  bool shouldRepaint(GamePainter old) => true;
}

// ------------------------------------------------------------------ the receipt

/// The paper receipt at the end of a run. Its own widget, so it can be saved as a picture and shared.
class ReceiptPainter extends CustomPainter {
  final RunResult result;
  final double s;
  final bool newBest;
  ReceiptPainter(this.result, this.s, {this.newBest = false});

  /// Width and height the receipt needs at scale [s].
  static Size sizeFor(double s, double maxWidth) => Size(math.min(324 * s, maxWidth), 420 * s);

  Path _paper(double x, double y, double w, double h, int teeth) {
    final tw = w / teeth, th = 7 * s;
    final p = Path()..moveTo(x, y + th);
    for (var i = 0; i < teeth; i++) {
      p
        ..lineTo(x + (i + 0.5) * tw, y)
        ..lineTo(x + (i + 1) * tw, y + th);
    }
    p.lineTo(x + w, y + h - th);
    for (var i = teeth - 1; i >= 0; i--) {
      p
        ..lineTo(x + (i + 0.5) * tw, y + h)
        ..lineTo(x + i * tw, y + h - th);
    }
    return p..close();
  }

  void _dashed(Canvas c, double x1, double x2, double y) {
    final p = _stroke(const Color(0xFFC5B8CF), 1.5)..strokeCap = StrokeCap.butt;
    for (var x = x1; x < x2; x += 9 * s) {
      c.drawLine(Offset(x, y), Offset(math.min(x + 5 * s, x2), y), p);
    }
  }

  @override
  void paint(Canvas c, Size size) {
    final rw = size.width - 6 * s, rh = size.height - 9 * s;
    c.drawPath(_paper(4 * s, 7 * s, rw, rh, 18), _fill(const Color(0x382A2234)));
    final paper = _paper(0, 0, rw, rh, 18);
    c.drawPath(paper, _fill(const Color(0xFFFFFDF5)));
    c.drawPath(paper, _stroke(kInk, 2.2 * s));

    final cx = rw / 2, left = 22 * s, right = rw - 22 * s;
    var y = 34 * s;
    drawGameText(c, 'SCROLL STOPPER', cx, y, size: 18 * s, weight: FontWeight.w900, color: kInk, mono: true);
    y += 18 * s;
    drawGameText(c, '*** BRAIN ACTIVITY RECEIPT ***', cx, y, size: 11 * s, weight: FontWeight.w700, color: const Color(0xFF7B6C85), mono: true);
    y += 42 * s;
    drawBrain(c, cx, y, 26 * s, 4, meltProgress: 0.85, shadow: false);
    y += 40 * s;
    final callout = _rrect(left, y - 14 * s, rw - 44 * s, 28 * s, 8 * s);
    c.drawRRect(callout, _fill(newBest ? const Color(0xFFD6F7E6) : const Color(0xFFEFE2FF)));
    c.drawRRect(callout, _stroke(newBest ? const Color(0xFF1C8556) : const Color(0xFF925EC9), 1.8 * s));
    drawGameText(c, newBest ? 'New best time!' : 'Your brain melted!', cx, y, size: 14 * s, weight: FontWeight.w900,
        color: newBest ? const Color(0xFF1C8556) : const Color(0xFF7338B3), mono: true);
    y += 28 * s;
    _dashed(c, left, right, y);
    y += 26 * s;
    for (final (label, value) in [
      ('Reels eaten', '${result.reels}'),
      ('Healthy items caught', '${result.healthy}'),
      ('Time lasted', GameRules.formatTime(result.seconds)),
    ]) {
      drawGameText(c, label, left, y, size: 13.5 * s, weight: FontWeight.w700, color: kInk, align: -1, mono: true, maxWidth: rw * 0.62);
      drawGameText(c, value, right, y, size: 13.5 * s, weight: FontWeight.w700, color: kInk, align: 1, mono: true);
      y += 26 * s;
    }
    y -= 4 * s;
    _dashed(c, left, right, y);
    y += 24 * s;
    drawGameText(c, 'FINAL DIAGNOSIS', cx, y, size: 11 * s, weight: FontWeight.w700, color: const Color(0xFF7B6C85), mono: true);
    y += 28 * s;
    final d = result.diagnosis;
    final box = _rrect(left + 8 * s, y - 18 * s, rw - 60 * s, 36 * s, 10 * s);
    c.drawRRect(box, _fill(d.background));
    c.drawRRect(box, _stroke(d.ink, 2 * s));
    drawGameText(c, d.title, cx, y + 1, size: 20 * s, weight: FontWeight.w900, color: d.ink);
    final barTop = math.min(rh - 34 * s, y + 32 * s);
    final barW = rw * 0.62, barX = cx - barW / 2;
    for (var i = 0; i < 28; i++) {
      final bw = ((i * 7 + result.reels) % 3 == 0 ? 3 : 1.5) * s;
      c.drawRect(Rect.fromLTWH(barX + i / 28 * barW, barTop, bw, 14 * s), _fill(kInk));
    }
  }

  @override
  bool shouldRepaint(ReceiptPainter old) => old.result != result || old.s != s || old.newBest != newBest;
}
