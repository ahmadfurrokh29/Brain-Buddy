import 'package:flutter/services.dart';

/// Small vibrations that make taps feel physical. Off when the user turns off Settings → Vibration.
class Haptics {
  Haptics._();

  /// Mirrors the Vibration setting (loaded at start-up, changed by [VibrationNotifier]).
  static bool enabled = true;

  /// A light tick: switches, tabs, segments, arrows.
  static void tick() {
    if (enabled) HapticFeedback.selectionClick();
  }

  /// A firmer tap: main buttons.
  static void tap() {
    if (enabled) HapticFeedback.lightImpact();
  }

  /// Something good happened: a badge, a goal reached.
  static Future<void> success() async {
    if (!enabled) return;
    await HapticFeedback.mediumImpact();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await HapticFeedback.lightImpact();
  }
}
