import 'dart:math' as math;
import 'dart:ui';

/// Scroll Stopper's numbers, in one place so they're easy to tune and test.
/// Ported from the original web game; the two changes are marked "Brain Bean".
abstract final class GameRules {
  static const highIntensityTime = 20.0;
  static const highIntensityTiredness = 70.0;
  static const reelTiredness = 8.5;
  static const healthyRelief = 24.0;
  static const maxTiredness = 100.0;
  static const meltDuration = 0.75;

  /// Plays a day from Home on the free plan. From a lock screen, and on Pro, there's no limit.
  static const freePlaysPerDay = 3;

  /// 0 → 1 over the first couple of minutes (the original curve).
  static double ramp(double t) => 1 - math.exp(-t / 45);

  /// Brain Bean: the original levels off around 90 s, so a careful player could last forever.
  /// After 90 s everything keeps speeding up with no ceiling, so every run ends: most between 1 and 4 minutes.
  static double surge(double t) => 1 + math.max(0, t - 90) / 120;

  static int maxActiveReels(double t) => t >= 180 ? 8 : t >= 120 ? 7 : t >= 45 ? 6 : t >= 20 ? 5 : 4;

  static int stage(double tiredness) {
    if (tiredness >= maxTiredness) return 4;
    if (tiredness >= 75) return 3;
    if (tiredness >= 50) return 2;
    if (tiredness >= 25) return 1;
    return 0;
  }

  static String formatTime(double seconds) {
    final total = math.max(0, seconds.floor());
    if (total < 60) return '${total}s';
    return '${total ~/ 60}:${(total % 60).toString().padLeft(2, '0')}';
  }
}

/// The receipt's final diagnosis. Brain Bean: the original used reels eaten, but the brain only melts
/// after 12+ reels, so its best title ("5 reels or fewer") could never be reached. Now it's time survived.
enum Diagnosis {
  freeBrain('Free Brain', Color(0xFFD6F7E6), Color(0xFF1C8556)),
  slightlyFried('Slightly Fried', Color(0xFFFFF0CC), Color(0xFFB56A00)),
  doomscroller('Doomscroller', Color(0xFFFFDBE7), Color(0xFFCC2960));

  final String title;
  final Color background;
  final Color ink;
  const Diagnosis(this.title, this.background, this.ink);

  static const freeBrainSeconds = 180.0;
  static const slightlyFriedSeconds = 90.0;

  static Diagnosis of(double seconds) => seconds >= freeBrainSeconds
      ? freeBrain
      : seconds >= slightlyFriedSeconds
      ? slightlyFried
      : doomscroller;
}

/// What a finished run produced, for the receipt, the stats and the badges.
class RunResult {
  final double seconds;
  final int reels;
  final int healthy;

  /// Reels eaten in the first 90 seconds (for the Clean Run badge), or null if the run was shorter.
  final int? reelsBy90;
  const RunResult({required this.seconds, required this.reels, required this.healthy, this.reelsBy90});

  Diagnosis get diagnosis => Diagnosis.of(seconds);
}

/// One look of the brain, from fresh (0) to melted (4).
class BrainStage {
  final Color body, shadow, highlight, cheek, meter;
  const BrainStage(this.body, this.shadow, this.highlight, this.cheek, this.meter);

  static const all = [
    BrainStage(Color(0xFFFFA6C4), Color(0xFFF082A9), Color(0xFFFFD0E0), Color(0xFFFF6E9C), Color(0xFFFF8CB3)),
    BrainStage(Color(0xFFFFC099), Color(0xFFEB9D70), Color(0xFFFFE0C7), Color(0xFFFF8A6B), Color(0xFFFFAA75)),
    BrainStage(Color(0xFFFFE17D), Color(0xFFE8C151), Color(0xFFFFF3BE), Color(0xFFFFB56B), Color(0xFFF5C84C)),
    BrainStage(Color(0xFFFFA45C), Color(0xFFE0803A), Color(0xFFFFCCA1), Color(0xFFFF704D), Color(0xFFFF8547)),
    BrainStage(Color(0xFFB68AD9), Color(0xFF8E62B5), Color(0xFFD6BCF0), Color(0xFF9461BD), Color(0xFF9F6CD1)),
  ];
}

class ReelTheme {
  final Color top, bottom, accent;
  const ReelTheme(this.top, this.bottom, this.accent);

  static const all = [
    ReelTheme(Color(0xFFFF8FAB), Color(0xFFFFB8CA), Color(0xFFFF4D7D)),
    ReelTheme(Color(0xFFA78BFA), Color(0xFFCBB7FF), Color(0xFF7C5DFA)),
    ReelTheme(Color(0xFF64B5F6), Color(0xFFA5D8FF), Color(0xFF3388E6)),
    ReelTheme(Color(0xFFFFAA6B), Color(0xFFFFD0A6), Color(0xFFF07135)),
    ReelTheme(Color(0xFFF47CC2), Color(0xFFFBB8E0), Color(0xFFDB469C)),
  ];
}

const kInk = Color(0xFF4A3B52);
