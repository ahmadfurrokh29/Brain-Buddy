import 'package:flutter/services.dart';

import 'models.dart';

/// Talks to the Kotlin counting engine (see android/.../NativeBridge.kt).
class NativeBridge {
  static const _method = MethodChannel('brain_buddy/native');
  static const _events = EventChannel('brain_buddy/events');

  /// Fires whenever a reel is counted or data changes.
  Stream<void> get changes => _events.receiveBroadcastStream().map((_) {});

  Future<AppConfig> getConfig() async => AppConfig.fromMap((await _method.invokeMethod<Map>('getConfig'))!);

  Future<AppConfig> setConfig(Map<String, Object?> values) async =>
      AppConfig.fromMap((await _method.invokeMethod<Map>('setConfig', values))!);

  /// Parent control: this phone is managed by [parentUid] with these settings, or no longer managed (null).
  Future<AppConfig> applyManaged(String? parentUid, {String? parentName, Map<String, Object?>? config}) async =>
      AppConfig.fromMap((await _method.invokeMethod<Map>('applyManaged', {
        'parentUid': parentUid,
        'parentName': parentName,
        'config': config,
      }))!);

  /// This install's id and the phone's name, and whether this phone holds the signed-in account.
  Future<({String id, String name, bool held})> deviceInfo() async {
    final m = (await _method.invokeMethod<Map>('deviceInfo'))!;
    return (id: m['id'] as String, name: m['name'] as String, held: m['held'] as bool? ?? false);
  }

  Future<void> setSessionHeld(bool held) => _method.invokeMethod('setSessionHeld', held);

  /// This phone's push address (null if it can't be read right now).
  Future<String?> pushId() => _method.invokeMethod<String>('pushId');

  /// Removes the notification about a child's phone's alerts (once the parent has opened them).
  Future<void> clearAlertNotification(String childUid) =>
      _method.invokeMethod('clearAlertNotification', {'childUid': childUid});

  /// The phone that took the account, if this phone was signed out because of it (asked once).
  Future<String?> takeSignedOutBy() => _method.invokeMethod<String>('takeSignedOutBy');

  /// Saves this phone's data, then signs out and clears it: another phone holds the account.
  Future<void> handOverNow(String newPhone) => _method.invokeMethod('handOverNow', {'newPhone': newPhone});

  /// The settings a parent's phone starts from when it links this phone.
  Future<Map<String, Object?>> parentSettings() async =>
      Map<String, Object?>.from((await _method.invokeMethod<Map>('parentSettings'))!);

  /// Settings update without reading the result (used by the Squads code).
  Future<void> setConfigRaw(Map<String, Object?> values) => _method.invokeMethod('setConfig', values);

  /// Uploads day summaries and settings to the signed-in Google account now.
  Future<void> backupNow() => _method.invokeMethod('backupNow');
  /// Uploads now and waits; false if it didn't reach the cloud (offline, not signed in).
  Future<bool> backupAndWait() async => await _method.invokeMethod<bool>('backupAndWait') ?? false;
  /// After restoring settings from the cloud: this phone may now update the cloud copy of them.
  Future<void> settingsRestored() => _method.invokeMethod('settingsRestored');

  /// Saves day summaries restored from the cloud. Returns how many days.
  Future<int> importSummaries(String json) async => (await _method.invokeMethod<int>('importSummaries', {'json': json})) ?? 0;

  /// Applies settings restored from the cloud.
  Future<void> restoreSettings(Map<String, Object?> config) => _method.invokeMethod('restoreSettings', config);

  /// How many days have data on this phone.
  /// Milliseconds since Brain Bean's screen was opened (the user's tap), for timing the splash.
  Future<int> sinceLaunch() async => (await _method.invokeMethod<int>('sinceLaunch')) ?? 0;
  Future<int> localDays() async => (await _method.invokeMethod<int>('localDays')) ?? 0;

  /// Sends this week's counts to the user's Squads now.
  Future<void> syncSquads() => _method.invokeMethod('syncSquads');

  Future<List<TargetApp>> getTargets() async =>
      (await _method.invokeMethod<List>('getTargets'))!.map((e) => TargetApp.fromMap(e as Map)).toList();

  /// Launcher icons of installed reel apps (PNG bytes), keyed by package name.
  Future<Map<String, Uint8List>> getAppIcons() async {
    final raw = await _method.invokeMethod<Map>('getAppIcons') ?? const {};
    return raw.map((k, v) => MapEntry(k as String, v as Uint8List));
  }

  Future<DeviceStatus> getStatus() async => DeviceStatus.fromMap((await _method.invokeMethod<Map>('getStatus'))!);

  Future<DaySummary> getDay([String? day]) async =>
      DaySummary.fromMap((await _method.invokeMethod<Map>('getDay', {'day': day}))!);

  /// The last [count] days, oldest first, ending today.
  Future<List<DaySummary>> getDays(int count) async =>
      (await _method.invokeMethod<List>('getDays', {'count': count}))!.map((e) => DaySummary.fromMap(e as Map)).toList();

  /// Habits over the last [count] days.
  Future<Patterns> getPatterns(int count) async =>
      Patterns.fromMap((await _method.invokeMethod<Map>('getPatterns', {'count': count}))!);

  /// Pause counting for [minutes]. 0 resumes.
  Future<AppConfig> pause(int minutes) async =>
      AppConfig.fromMap((await _method.invokeMethod<Map>('pause', {'minutes': minutes}))!);

  /// Starts a focus session: reels are blocked until it ends, and finishing earns reels.
  Future<AppConfig> startFocus(int minutes) async =>
      AppConfig.fromMap((await _method.invokeMethod<Map>('startFocus', {'minutes': minutes}))!);

  /// Gives up the current focus session (no reward).
  Future<AppConfig> cancelFocus() async => AppConfig.fromMap((await _method.invokeMethod<Map>('cancelFocus'))!);

  Future<void> requestActivityRecognition() => _method.invokeMethod('requestActivityRecognition');

  /// Every day with something recorded (counted here or restored), oldest first, as yyyy-MM-dd.
  Future<List<String>> daysWithData() async =>
      ((await _method.invokeMethod<List>('daysWithData')) ?? const []).cast<String>();

  /// A screen Android asked to open (a lock screen's "Play Scroll Stopper instead"), once.
  Future<String?> takeRoute() => _method.invokeMethod<String>('takeRoute');

  Future<String> exportCsv() async => (await _method.invokeMethod<String>('exportCsv'))!;

  Future<void> deleteAllData() => _method.invokeMethod('deleteAllData');

  Future<void> openAccessibilitySettings() => _method.invokeMethod('openAccessibilitySettings');
  Future<void> openBatterySettings() => _method.invokeMethod('openBatterySettings');
  Future<void> openAutostartSettings() => _method.invokeMethod('openAutostartSettings');
  Future<void> openAppSettings() => _method.invokeMethod('openAppSettings');
  Future<void> openNotificationSettings() => _method.invokeMethod('openNotificationSettings');
  Future<void> requestNotifications() => _method.invokeMethod('requestNotifications');
}
