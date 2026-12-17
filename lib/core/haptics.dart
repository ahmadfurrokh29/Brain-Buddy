import 'package:flutter/services.dart';

/// Small vibrations that make taps feel physical. Off when the user turns off Settings → Vibration.
///
/// Uses the phone's vibrator directly (see NativeBridge.vibrate): Flutter's own haptics depend on
/// Android's "touch feedback" setting, which is off on many Samsung phones.
class Haptics {
  Haptics._();

  static const _channel = MethodChannel('brain_buddy/native');

  /// Mirrors the Vibration setting (loaded at start-up, changed by [VibrationNotifier]).
  static bool enabled = true;

  /// A light tick: switches, tabs, segments, arrows.
  static void tick() => _vibrate('tick');

  /// A firmer tap: main buttons.
  static void tap() => _vibrate('tap');

  /// Something good happened: a badge, a goal reached.
  static Future<void> success() => _vibrate('success');

  static Future<void> _vibrate(String kind) async {
    if (!enabled) return;
    try {
      await _channel.invokeMethod('vibrate', {'kind': kind});
    } catch (_) {
      // Tests and phones without a vibrator.
    }
  }
}
