import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/haptics.dart';
import 'core/providers.dart';
import 'core/startup.dart';

Future<void> main() async {
  // Android's start-up screen stays up until the splash picture is ready to draw (see SplashScreen).
  WidgetsFlutterBinding.ensureInitialized().deferFirstFrame();
  // Release builds keep quiet: debug messages are for development (crashes still go to Crashlytics).
  if (kReleaseMode) debugPrint = (String? message, {int? wrapWidth}) {};
  final prefs = await SharedPreferences.getInstance();
  Haptics.enabled = prefs.getBool(VibrationNotifier.key) ?? true;
  // Draw the splash straight away; Firebase starts behind it (see SplashScreen).
  startFirebase(prefs);

  runApp(ProviderScope(
    overrides: [prefsProvider.overrideWithValue(prefs)],
    child: const BrainBuddyApp(),
  ));
}
