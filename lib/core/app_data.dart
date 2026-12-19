import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../features/game/game_store.dart';
import 'badges.dart';
import 'native_bridge.dart';

/// Game records and badges live in the app's own storage. They're handed to the native settings as one JSON
/// value ("appData"), so they're saved online with the settings and come back on a new phone.
String appDataJson(SharedPreferences prefs) =>
    jsonEncode({'game': GameStore.exportRecords(prefs), 'badges': BadgeStore.export(prefs)});

/// Hands the current records to the native settings. Unchanged values don't count as a change to save.
Future<void> pushAppData(SharedPreferences prefs, NativeBridge bridge) =>
    bridge.setConfigRaw({'appData': appDataJson(prefs)});

/// Restores records saved online (from the settings backup).
Future<void> importAppData(SharedPreferences prefs, Object? raw) async {
  if (raw is! String || raw.isEmpty) return;
  final m = jsonDecode(raw) as Map<String, dynamic>;
  if (m['game'] is Map) await GameStore.importRecords(prefs, Map<String, Object?>.from(m['game'] as Map));
  if (m['badges'] is Map) await BadgeStore.import(prefs, Map<String, Object?>.from(m['badges'] as Map));
}
