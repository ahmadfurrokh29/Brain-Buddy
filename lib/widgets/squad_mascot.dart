import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'brain_buddy.dart';

enum MascotFace { happy, grin, wink, determined, zen, starEyes, heartEyes }

enum MascotGear { sunglasses, glasses, crown, headband, partyHat, headphones, halo, gradCap, cap, ninja, bow }

/// A squad's mascot: the Brain Bean brain in its own colour, with a face and something to wear.
class SquadMascot {
  final String id;
  final String name;
  final Color top, body, outline;
  final MascotFace face;
  final List<MascotGear> gear;
  const SquadMascot(this.id, this.name, this.top, this.body, this.outline, this.face, [this.gear = const []]);
}

/// Every mascot a squad can pick. The ids are saved on the squad, so never rename one.
const kSquadMascots = [
  SquadMascot('classic', 'Classic', Color(0xFFFFC4D9), Color(0xFFFF9EC0), Color(0xFFE0608F), MascotFace.happy),
  SquadMascot('cool', 'Cool', Color(0xFFBFE3FF), Color(0xFF7CC4FF), Color(0xFF3C8FD6), MascotFace.happy, [MascotGear.sunglasses]),
  SquadMascot('champ', 'Champ', Color(0xFFFFE9A8), Color(0xFFFFD166), Color(0xFFC9963F), MascotFace.grin, [MascotGear.crown]),
  SquadMascot('sporty', 'Sporty', Color(0xFFFFB3A8), Color(0xFFFF7F6E), Color(0xFFD0503F), MascotFace.determined, [MascotGear.headband]),
  SquadMascot('zen', 'Zen', Color(0xFFE3D9FF), Color(0xFFB9A4F5), Color(0xFF7E64C9), MascotFace.zen, [MascotGear.halo]),
  SquadMascot('party', 'Party', Color(0xFFFFD9BF), Color(0xFFFFB38A), Color(0xFFD37B48), MascotFace.grin, [MascotGear.partyHat]),
  SquadMascot('vibes', 'Vibes', Color(0xFFBFF2E4), Color(0xFF6FDCC0), Color(0xFF2A9E83), MascotFace.zen, [MascotGear.headphones]),
  SquadMascot('scholar', 'Scholar', Color(0xFFB8EDEE), Color(0xFF5CCCD0), Color(0xFF2C8C90), MascotFace.happy, [MascotGear.glasses, MascotGear.gradCap]),
  SquadMascot('sweet', 'Sweet', Color(0xFFFFD6E6), Color(0xFFFFB0CE), Color(0xFFD96A98), MascotFace.heartEyes, [MascotGear.bow]),
  SquadMascot('star', 'Star', Color(0xFFE2F7B0), Color(0xFFB8E466), Color(0xFF7FA832), MascotFace.starEyes),
  SquadMascot('cheeky', 'Cheeky', Color(0xFFCDEBFF), Color(0xFF9AD3FF), Color(0xFF4C9AD6), MascotFace.wink, [MascotGear.cap]),
  SquadMascot('ninja', 'Ninja', Color(0xFFB9C1D0), Color(0xFF8D97AB), Color(0xFF555F75), MascotFace.determined, [MascotGear.ninja]),
];

SquadMascot? mascotById(String? id) {
  for (final m in kSquadMascots) {
    if (m.id == id) return m;
  }
  return null;
}

/// A squad mascot, drawn in code at any size.
class MascotIcon extends StatelessWidget {
  final SquadMascot mascot;
  final double size;
  const MascotIcon({super.key, required this.mascot, this.size = 48});

  @override
  Widget build(BuildContext context) => Semantics(
        label: '${mascot.name} mascot',
        child: SizedBox.square(dimension: size, child: CustomPaint(painter: _MascotPainter(mascot))),
      );
}

class _MascotPainter extends CustomPainter {
  final SquadMascot m;
  _MascotPainter(this.m);

  static const _ink = BB.ink;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    // A little smaller and lower than the box, so hats and halos fit above the brain.
    canvas.save();
    canvas.translate(s * 0.08, s * 0.12);
    canvas.scale(0.84);
    final body = brainBodyPath(s);
    canvas.drawShadow(body, Colors.black26, 3, false);
    canvas.drawPath(
      body,
      Paint()
        ..shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [m.top, m.body])
            .createShader(Rect.fromLTWH(0, 0, s, s)),
    );
    canvas.drawPath(body, Paint()
      ..color = m.outline
      ..style = PaintingStyle.stroke
      ..strokeWidth = s * 0.02);
    drawBrainFolds(canvas, s, m.outline);

    if (m.gear.contains(MascotGear.headphones)) _headphonesBand(canvas, s);
    if (m.gear.contains(MascotGear.ninja)) _ninjaBand(canvas, s);
    _face(canvas, s);
    for (final g in m.gear) {
      switch (g) {
        case MascotGear.sunglasses:
          _sunglasses(canvas, s);
        case MascotGear.glasses:
          _glasses(canvas, s);
        case MascotGear.crown:
          _crown(canvas, s);
        case MascotGear.headband:
          _headband(canvas, s);
        case MascotGear.partyHat:
          _partyHat(canvas, s);
        case MascotGear.headphones:
          _headphoneCups(canvas, s);
        case MascotGear.halo:
          _halo(canvas, s);
        case MascotGear.gradCap:
          _gradCap(canvas, s);
        case MascotGear.cap:
          _cap(canvas, s);
        case MascotGear.bow:
          _bow(canvas, s);
        case MascotGear.ninja:
          break; // drawn under the face
      }
    }
    canvas.restore();
  }

  Paint _stroke(double s, [double w = 0.024, Color c = _ink]) => Paint()
    ..color = c
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = s * w;

  Paint _fill(Color c) => Paint()..color = c;

  // ---------------------------------------------------------------- face

  void _face(Canvas canvas, double s) {
    final left = Offset(s * 0.40, s * 0.50), right = Offset(s * 0.60, s * 0.50);
    final eyeR = s * 0.048;
    final hidden = m.gear.contains(MascotGear.sunglasses);

    // Cheeks.
    final blush = _fill(const Color(0xFFFF6F91).withValues(alpha: 0.35));
    canvas.drawOval(Rect.fromCenter(center: Offset(s * 0.30, s * 0.59), width: s * 0.09, height: s * 0.05), blush);
    canvas.drawOval(Rect.fromCenter(center: Offset(s * 0.70, s * 0.59), width: s * 0.09, height: s * 0.05), blush);

    if (!hidden) {
      switch (m.face) {
        case MascotFace.happy:
        case MascotFace.grin:
          _eye(canvas, left, eyeR);
          _eye(canvas, right, eyeR);
        case MascotFace.wink:
          _eye(canvas, left, eyeR);
          canvas.drawArc(Rect.fromCircle(center: right, radius: eyeR), math.pi + 0.3, math.pi - 0.6, false, _stroke(s));
        case MascotFace.determined:
          _eye(canvas, left, eyeR * 0.9);
          _eye(canvas, right, eyeR * 0.9);
          // Brows angled down toward the middle.
          final brow = _stroke(s, 0.028, m.gear.contains(MascotGear.ninja) ? Colors.white : _ink);
          canvas.drawLine(left.translate(-eyeR * 1.2, -eyeR * 1.7), left.translate(eyeR * 1.0, -eyeR * 1.1), brow);
          canvas.drawLine(right.translate(eyeR * 1.2, -eyeR * 1.7), right.translate(-eyeR * 1.0, -eyeR * 1.1), brow);
        case MascotFace.zen:
          for (final c in [left, right]) {
            canvas.drawArc(Rect.fromCircle(center: c.translate(0, -eyeR * 0.3), radius: eyeR), 0.2, math.pi - 0.4, false, _stroke(s));
          }
        case MascotFace.starEyes:
          for (final c in [left, right]) {
            _star(canvas, c, eyeR * 1.5, const Color(0xFFFFC233));
          }
        case MascotFace.heartEyes:
          for (final c in [left, right]) {
            _heart(canvas, c, eyeR * 1.4, const Color(0xFFFF4D7D));
          }
      }
    }

    // Mouth.
    final mouth = Offset(s * 0.50, s * 0.62);
    switch (m.face) {
      case MascotFace.grin:
      case MascotFace.starEyes:
      case MascotFace.heartEyes:
        final p = Path()
          ..moveTo(mouth.dx - s * 0.075, mouth.dy - s * 0.012)
          ..quadraticBezierTo(mouth.dx, mouth.dy + s * 0.09, mouth.dx + s * 0.075, mouth.dy - s * 0.012)
          ..close();
        canvas.drawPath(p, _fill(_ink));
        canvas.drawCircle(mouth.translate(0, s * 0.032), s * 0.022, _fill(const Color(0xFFFF6F91)));
      case MascotFace.determined:
        canvas.drawLine(mouth.translate(-s * 0.045, s * 0.005), mouth.translate(s * 0.05, -s * 0.01), _stroke(s));
      case MascotFace.happy:
      case MascotFace.wink:
      case MascotFace.zen:
        canvas.drawArc(Rect.fromCenter(center: mouth, width: s * 0.12, height: s * 0.07), 0.2, math.pi - 0.4, false, _stroke(s));
    }
  }

  void _eye(Canvas canvas, Offset c, double r) {
    if (m.gear.contains(MascotGear.ninja)) {
      // White eyes, so they show on the dark mask.
      canvas.drawOval(Rect.fromCenter(center: c, width: r * 2.4, height: r * 1.6), _fill(Colors.white));
      canvas.drawCircle(c.translate(r * 0.2, 0), r * 0.6, _fill(_ink));
      return;
    }
    canvas.drawCircle(c, r, _fill(_ink));
    canvas.drawCircle(c.translate(r * 0.35, -r * 0.35), r * 0.34, _fill(Colors.white));
  }

  void _star(Canvas canvas, Offset c, double r, Color color) {
    final p = Path();
    for (var i = 0; i < 10; i++) {
      final a = -math.pi / 2 + i * math.pi / 5;
      final rr = i.isEven ? r : r * 0.45;
      final pt = c + Offset(math.cos(a) * rr, math.sin(a) * rr);
      i == 0 ? p.moveTo(pt.dx, pt.dy) : p.lineTo(pt.dx, pt.dy);
    }
    p.close();
    canvas.drawPath(p, _fill(color));
    canvas.drawPath(p, Paint()
      ..color = const Color(0xFFC98A00)
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.12);
  }

  void _heart(Canvas canvas, Offset c, double r, Color color) {
    final p = Path()
      ..moveTo(c.dx, c.dy + r * 0.75)
      ..cubicTo(c.dx - r * 1.2, c.dy, c.dx - r * 0.6, c.dy - r * 0.9, c.dx, c.dy - r * 0.35)
      ..cubicTo(c.dx + r * 0.6, c.dy - r * 0.9, c.dx + r * 1.2, c.dy, c.dx, c.dy + r * 0.75)
      ..close();
    canvas.drawPath(p, _fill(color));
  }

  // ---------------------------------------------------------------- gear

  void _sunglasses(Canvas canvas, double s) {
    final black = _fill(const Color(0xFF1B2430));
    for (final x in [0.40, 0.60]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(s * x, s * 0.50), width: s * 0.17, height: s * 0.11), Radius.circular(s * 0.04)),
        black,
      );
      canvas.drawLine(Offset(s * (x - 0.05), s * 0.475), Offset(s * (x - 0.01), s * 0.465), _stroke(s, 0.014, Colors.white70));
    }
    canvas.drawLine(Offset(s * 0.48, s * 0.49), Offset(s * 0.52, s * 0.49), _stroke(s, 0.02, const Color(0xFF1B2430)));
    canvas.drawLine(Offset(s * 0.315, s * 0.48), Offset(s * 0.2, s * 0.46), _stroke(s, 0.02, const Color(0xFF1B2430)));
    canvas.drawLine(Offset(s * 0.685, s * 0.48), Offset(s * 0.8, s * 0.46), _stroke(s, 0.02, const Color(0xFF1B2430)));
  }

  void _glasses(Canvas canvas, double s) {
    final frame = _stroke(s, 0.018);
    canvas.drawCircle(Offset(s * 0.40, s * 0.50), s * 0.075, frame);
    canvas.drawCircle(Offset(s * 0.60, s * 0.50), s * 0.075, frame);
    canvas.drawLine(Offset(s * 0.475, s * 0.495), Offset(s * 0.525, s * 0.495), frame);
  }

  void _crown(Canvas canvas, double s) {
    final base = s * 0.15, top = s * -0.02;
    final p = Path()
      ..moveTo(s * 0.32, base)
      ..lineTo(s * 0.30, top + s * 0.06)
      ..lineTo(s * 0.40, top + s * 0.11)
      ..lineTo(s * 0.50, top)
      ..lineTo(s * 0.60, top + s * 0.11)
      ..lineTo(s * 0.70, top + s * 0.06)
      ..lineTo(s * 0.68, base)
      ..close();
    canvas.drawPath(p, _fill(const Color(0xFFFFC233)));
    canvas.drawPath(p, _stroke(s, 0.016, const Color(0xFFC98A00)));
    canvas.drawCircle(Offset(s * 0.50, s * 0.105), s * 0.025, _fill(const Color(0xFFFF4D7D)));
    canvas.drawCircle(Offset(s * 0.38, s * 0.125), s * 0.017, _fill(const Color(0xFF5BC0FF)));
    canvas.drawCircle(Offset(s * 0.62, s * 0.125), s * 0.017, _fill(const Color(0xFF5BC0FF)));
  }

  void _headband(Canvas canvas, double s) {
    final red = const Color(0xFFFF4D5E);
    final band = Path()
      ..moveTo(s * 0.13, s * 0.33)
      ..quadraticBezierTo(s * 0.5, s * 0.20, s * 0.87, s * 0.33)
      ..lineTo(s * 0.87, s * 0.40)
      ..quadraticBezierTo(s * 0.5, s * 0.27, s * 0.13, s * 0.40)
      ..close();
    canvas.drawPath(band, _fill(red));
    canvas.drawPath(
      Path()
        ..moveTo(s * 0.15, s * 0.365)
        ..quadraticBezierTo(s * 0.5, s * 0.24, s * 0.85, s * 0.365),
      _stroke(s, 0.012, Colors.white),
    );
    // Knot tails on the right.
    canvas.drawLine(Offset(s * 0.86, s * 0.36), Offset(s * 0.98, s * 0.30), _stroke(s, 0.035, red));
    canvas.drawLine(Offset(s * 0.86, s * 0.37), Offset(s * 0.97, s * 0.44), _stroke(s, 0.035, red));
  }

  void _partyHat(Canvas canvas, double s) {
    final hat = Path()
      ..moveTo(s * 0.36, s * 0.16)
      ..lineTo(s * 0.62, s * 0.16)
      ..lineTo(s * 0.53, s * -0.10)
      ..close();
    canvas.drawPath(hat, _fill(const Color(0xFF8E7CFF)));
    canvas.save();
    canvas.clipPath(hat);
    for (var i = 0; i < 4; i++) {
      final y = s * (0.12 - i * 0.07);
      canvas.drawLine(Offset(s * 0.3, y + s * 0.03), Offset(s * 0.7, y - s * 0.03), _stroke(s, 0.025, const Color(0xFFFFD166)));
    }
    canvas.restore();
    canvas.drawCircle(Offset(s * 0.53, s * -0.10), s * 0.035, _fill(const Color(0xFFFF6F91)));
  }

  void _headphonesBand(Canvas canvas, double s) {
    canvas.drawArc(Rect.fromCenter(center: Offset(s * 0.5, s * 0.42), width: s * 0.86, height: s * 0.74), math.pi * 1.02, math.pi * 0.96, false,
        _stroke(s, 0.05, const Color(0xFF3A4254)));
  }

  void _headphoneCups(Canvas canvas, double s) {
    for (final x in [0.08, 0.92]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(s * x, s * 0.46), width: s * 0.12, height: s * 0.22), Radius.circular(s * 0.05)),
        _fill(const Color(0xFF3A4254)),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(s * x, s * 0.46), width: s * 0.06, height: s * 0.15), Radius.circular(s * 0.03)),
        _fill(const Color(0xFF6FDCC0)),
      );
    }
  }

  void _halo(Canvas canvas, double s) {
    final r = Rect.fromCenter(center: Offset(s * 0.5, s * 0.01), width: s * 0.42, height: s * 0.10);
    canvas.drawOval(r, _stroke(s, 0.035, const Color(0xFFFFD166)));
    canvas.drawOval(r, _stroke(s, 0.012, const Color(0xFFFFF3C4)));
  }

  void _gradCap(Canvas canvas, double s) {
    final black = const Color(0xFF1B2430);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(s * 0.38, s * 0.08, s * 0.24, s * 0.09), Radius.circular(s * 0.02)),
      _fill(black),
    );
    final board = Path()
      ..moveTo(s * 0.50, s * -0.03)
      ..lineTo(s * 0.80, s * 0.05)
      ..lineTo(s * 0.50, s * 0.13)
      ..lineTo(s * 0.20, s * 0.05)
      ..close();
    canvas.drawPath(board, _fill(black));
    canvas.drawLine(Offset(s * 0.50, s * 0.05), Offset(s * 0.74, s * 0.07), _stroke(s, 0.012, const Color(0xFFFFD166)));
    canvas.drawLine(Offset(s * 0.74, s * 0.07), Offset(s * 0.75, s * 0.18), _stroke(s, 0.012, const Color(0xFFFFD166)));
    canvas.drawCircle(Offset(s * 0.75, s * 0.19), s * 0.02, _fill(const Color(0xFFFFD166)));
  }

  void _cap(Canvas canvas, double s) {
    final blue = const Color(0xFFFF7F6E);
    final dome = Path()
      ..addArc(Rect.fromCenter(center: Offset(s * 0.48, s * 0.20), width: s * 0.44, height: s * 0.30), math.pi, math.pi)
      ..close();
    canvas.drawPath(dome, _fill(blue));
    // Brim to the side.
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(s * 0.50, s * 0.17, s * 0.34, s * 0.055), Radius.circular(s * 0.03)),
      _fill(const Color(0xFFD0503F)),
    );
    canvas.drawCircle(Offset(s * 0.48, s * 0.05), s * 0.02, _fill(const Color(0xFFD0503F)));
  }

  void _ninjaBand(Canvas canvas, double s) {
    final band = const Color(0xFF2B3040);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTRB(s * 0.11, s * 0.43, s * 0.89, s * 0.57), Radius.circular(s * 0.05)),
      _fill(band),
    );
    // Tails on the left.
    canvas.drawLine(Offset(s * 0.13, s * 0.48), Offset(s * 0.01, s * 0.42), _stroke(s, 0.04, band));
    canvas.drawLine(Offset(s * 0.13, s * 0.52), Offset(s * 0.02, s * 0.60), _stroke(s, 0.04, band));
  }

  void _bow(Canvas canvas, double s) {
    final pink = const Color(0xFFFF4D7D);
    final c = Offset(s * 0.70, s * 0.16);
    final left = Path()
      ..moveTo(c.dx, c.dy)
      ..lineTo(c.dx - s * 0.13, c.dy - s * 0.07)
      ..lineTo(c.dx - s * 0.13, c.dy + s * 0.07)
      ..close();
    final right = Path()
      ..moveTo(c.dx, c.dy)
      ..lineTo(c.dx + s * 0.13, c.dy - s * 0.07)
      ..lineTo(c.dx + s * 0.13, c.dy + s * 0.07)
      ..close();
    canvas.drawPath(left, _fill(pink));
    canvas.drawPath(right, _fill(pink));
    canvas.drawCircle(c, s * 0.035, _fill(const Color(0xFFD92E5E)));
  }

  @override
  bool shouldRepaint(_MascotPainter old) => old.m != m;
}

/// The mascot picker: a grid of all mascots. Returns the chosen id, or null if closed.
Future<String?> pickMascot(BuildContext context, {String? current, required String action}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _MascotPicker(current: current ?? kSquadMascots.first.id, action: action),
  );
}

class _MascotPicker extends StatefulWidget {
  final String current;
  final String action;
  const _MascotPicker({required this.current, required this.action});

  @override
  State<_MascotPicker> createState() => _MascotPickerState();
}

class _MascotPickerState extends State<_MascotPicker> {
  late String _picked = widget.current;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Pick a mascot', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('Everyone in the squad sees it.', textAlign: TextAlign.center, style: TextStyle(color: context.muted)),
          const SizedBox(height: 16),
          Flexible(
            child: GridView.count(
              shrinkWrap: true,
              crossAxisCount: 4,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 0.78,
              children: [
                for (final m in kSquadMascots)
                  InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => setState(() => _picked = m.id),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        color: _picked == m.id ? BB.mint.withValues(alpha: 0.15) : null,
                        border: Border.all(color: _picked == m.id ? BB.mint : Colors.transparent, width: 2),
                      ),
                      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Flexible(child: FittedBox(child: MascotIcon(mascot: m, size: 56))),
                        const SizedBox(height: 4),
                        Text(m.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      ]),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: () => Navigator.pop(context, _picked), child: Text(widget.action)),
        ]),
      ),
    );
  }
}
