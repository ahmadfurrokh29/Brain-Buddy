import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart' show Color, IconData, Icons;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'models.dart';
import 'native_bridge.dart';
import 'nudges.dart' show kWorkerTimeout, workerClient, workerPost;
import 'providers.dart';
import 'squads.dart';

/// Alerts are deleted automatically 60 days after they happen (Firestore TTL on "expireAt").
const kAlertKeepMs = 60 * 24 * 60 * 60 * 1000;

/// How long a pairing code shown on the child's phone works.
const kPairCodeMinutes = 10;

/// "Paused until I turn it back on": a time far away (the year 3000).
const kPausedForever = 32503680000000;

/// The ways a parent can pause parent control.
enum PauseChoice {
  min30('30 minutes'),
  hour1('1 hour'),
  hours2('2 hours'),
  today('Rest of today'),
  forever('Until I turn it back on');

  final String label;
  const PauseChoice(this.label);

  /// When this pause ends, starting [now]. "Rest of today" ends when the child's day ends ([dayStartHour]).
  int untilMs(DateTime now, {int dayStartHour = 0}) {
    switch (this) {
      case PauseChoice.min30:
        return now.add(const Duration(minutes: 30)).millisecondsSinceEpoch;
      case PauseChoice.hour1:
        return now.add(const Duration(hours: 1)).millisecondsSinceEpoch;
      case PauseChoice.hours2:
        return now.add(const Duration(hours: 2)).millisecondsSinceEpoch;
      case PauseChoice.today:
        var end = DateTime(now.year, now.month, now.day, dayStartHour);
        if (!end.isAfter(now)) end = DateTime(now.year, now.month, now.day + 1, dayStartHour);
        return end.millisecondsSinceEpoch;
      case PauseChoice.forever:
        return kPausedForever;
    }
  }
}

/// "until 6:00 PM", "until 6:00 PM tomorrow" or "until you turn it back on" / "until [parent] turns it back on".
String pausedUntilText(int untilMs, {String? parent, DateTime? now}) {
  if (untilMs >= kPausedForever) return parent == null ? 'until you turn it back on' : 'until $parent turns it back on';
  final until = DateTime.fromMillisecondsSinceEpoch(untilMs);
  final n = now ?? DateTime.now();
  final time = DateFormat.jm().format(until);
  final days = DateTime(until.year, until.month, until.day).difference(DateTime(n.year, n.month, n.day)).inDays;
  if (days <= 0) return 'until $time';
  if (days == 1) return 'until $time tomorrow';
  return 'until ${DateFormat('EEE').format(until)} $time';
}

/// A pairing code: the child's phone shows it, a parent's phone claims it, the child approves.
/// Stored at pairCodes/{code}. It works for [kPairCodeMinutes] by the server's clock (the rules check it), so a
/// phone whose clock is wrong can still pair.
class PairCode {
  final String code;
  final String childUid;
  final String childName;
  final String? parentUid;
  final String? parentName;

  /// null while waiting, then "approved" or "declined".
  final String? status;

  const PairCode({
    required this.code,
    required this.childUid,
    required this.childName,
    this.parentUid,
    this.parentName,
    this.status,
  });

  factory PairCode.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data()!;
    return PairCode(
      code: d.id,
      childUid: m['childUid'] as String,
      childName: m['childName'] as String? ?? 'Child',
      parentUid: m['parentUid'] as String?,
      parentName: m['parentName'] as String?,
      status: m['status'] as String?,
    );
  }
}

/// A phone managed by a parent. Stored at links/{childUid}: the parent writes [config] and [deviceName],
/// the child's phone writes [today] (its reel total, nothing else).
class LinkedDevice {
  final String childUid;
  final String parentUid;
  final String parentName;
  final String childName;
  final String deviceName;
  final Map<String, Object?> config;
  final int today;
  final String todayDay;
  final DateTime? seenAt;

  /// The child signed in on a new phone and asks to move there: that phone's name (null when not asking).
  final String? switchTo;
  final String? switchToId;

  /// The new phone the parent allowed (its install id).
  final String? switchApproved;

  /// Until when the parent paused parent control on this phone (ms; 0 = not paused).
  final int pausedUntil;

  /// Alerts the child's phone has sent, and how many of them the parent has seen.
  final int alertCount;
  final int alertsSeen;

  const LinkedDevice({
    this.switchTo,
    this.switchToId,
    this.switchApproved,
    this.pausedUntil = 0,
    this.alertCount = 0,
    this.alertsSeen = 0,
    required this.childUid,
    required this.parentUid,
    required this.parentName,
    required this.childName,
    required this.deviceName,
    required this.config,
    required this.today,
    required this.todayDay,
    required this.seenAt,
  });

  factory LinkedDevice.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data()!;
    return LinkedDevice(
      childUid: d.id,
      parentUid: m['parentUid'] as String? ?? '',
      parentName: m['parentName'] as String? ?? 'Parent',
      childName: m['childName'] as String? ?? 'Child',
      deviceName: m['deviceName'] as String? ?? 'Phone',
      config: Map<String, Object?>.from(m['config'] as Map? ?? const {}),
      today: (m['today'] as num?)?.toInt() ?? 0,
      todayDay: m['todayDay'] as String? ?? '',
      seenAt: (m['seenAt'] as Timestamp?)?.toDate(),
      switchTo: (m['switchRequest'] as Map?)?['deviceName'] as String?,
      switchToId: (m['switchRequest'] as Map?)?['deviceId'] as String?,
      switchApproved: m['switchApproved'] as String?,
      pausedUntil: (m['pausedUntil'] as num?)?.toInt() ?? 0,
      alertCount: (m['alertCount'] as num?)?.toInt() ?? 0,
      alertsSeen: (m['alertsSeen'] as num?)?.toInt() ?? 0,
    );
  }

  /// The child's limits, as the parent's Limits screen shows them.
  AppConfig get limits => AppConfig.fromMap(config);

  bool get isPaused => DateTime.now().millisecondsSinceEpoch < pausedUntil;

  /// Alerts the parent hasn't looked at yet.
  int get unreadAlerts => max(0, alertCount - alertsSeen);

  /// Where the child's day starts (sent when the phones were linked; midnight for older links).
  int get dayStartHour => (config['dayStartHour'] as num?)?.toInt() ?? 0;

  /// Reels watched today on the child's phone (0 if it hasn't reported yet today).
  int get todayWatched => todayDay == dayKeyOf(DateTime.now()) ? today : 0;
}

String dayKeyOf(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// Something that happened on a managed phone, for its parent: links/{childUid}/alerts/{id}.
class ParentAlert {
  final String id;
  final String type;
  final DateTime at;
  final int byMs;
  final bool zone;
  final String? reason;
  final DateTime? from;
  final DateTime? to;
  final String? phone;

  /// For a blocked settings page: which one ("appInfo", "accessibility", "permissions", "uninstall", "store").
  final String? page;

  const ParentAlert({
    required this.id,
    required this.type,
    required this.at,
    this.byMs = 0,
    this.zone = false,
    this.reason,
    this.from,
    this.to,
    this.phone,
    this.page,
  });

  factory ParentAlert.fromMap(String id, Map<String, dynamic> m) {
    DateTime? time(Object? v) => v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;
    return ParentAlert(
      id: id,
      type: m['type'] as String? ?? '',
      at: time(m['atMs']) ?? DateTime.now(),
      byMs: (m['byMs'] as num?)?.toInt() ?? 0,
      zone: m['zone'] as bool? ?? false,
      reason: m['reason'] as String?,
      from: time(m['fromMs']),
      to: time(m['toMs']),
      phone: m['phone'] as String?,
      page: m['page'] as String?,
    );
  }

  /// A short title for what happened, as in the notification (worker/src/index.js alertParts).
  String get title => switch (type) {
        'clock' => zone ? 'Time zone changed' : 'Clock changed',
        'countingOff' => switch (reason) {
            'switchedOff' => 'Counting turned off',
            'missedRestart' => 'Counting was off',
            _ => 'Counting stopped',
          },
        'settings' => switch (page) {
            'appInfo' => 'App info blocked',
            'accessibility' => 'Accessibility switch blocked',
            'permissions' => 'Permissions blocked',
            'uninstall' || 'store' => 'Uninstall blocked',
            _ => 'Settings blocked',
          },
        'switch' => 'Sign-in on another phone',
        _ => 'New alert',
      };

  /// One line of detail, as in the notification, with times added where the app knows them.
  String get detail {
    switch (type) {
      case 'clock':
        return 'Moved ${durationText(byMs.abs())} ${byMs >= 0 ? 'forward' : 'back'}. Limits still follow the real time.';
      case 'countingOff':
        switch (reason) {
          case 'switchedOff':
            return "Brain Bean's accessibility switch was turned off.";
          case 'missedRestart':
            final span = from != null && to != null ? ' from ${_when(from!)} to ${_when(to!)}' : ' for a while';
            return "Brain Bean wasn't running$span (maybe safe mode).";
          default:
            return 'Reel counting has stopped running.';
        }
      case 'settings':
        return switch (page) {
          'appInfo' => "Tried to open Brain Bean's App info.",
          'accessibility' => 'Tried to turn reel counting off.',
          'permissions' => "Tried to change Brain Bean's permissions.",
          'uninstall' => 'Tried to uninstall Brain Bean.',
          'store' => 'Tried to uninstall Brain Bean from the Play Store.',
          _ => "Tried to open Brain Bean's settings.",
        };
      case 'switch':
        return 'Tried to sign in on ${phone ?? 'another phone'}.';
      default:
        return 'Open Brain Bean to see it.';
    }
  }

  AlertLook get look => alertLook(type);
}

/// An alert's icon and colour: blocked settings in coral, clock changes in sun, counting off in grey,
/// sign-ins in blue. Used by the alert list and the pop-up inside the app.
typedef AlertLook = ({IconData icon, Color color});

AlertLook alertLook(String? type) => switch (type) {
      'settings' => (icon: Icons.lock_rounded, color: const Color(0xFFFF6B6B)),
      'clock' => (icon: Icons.schedule_rounded, color: const Color(0xFFF2A900)),
      'countingOff' => (icon: Icons.visibility_off_rounded, color: const Color(0xFF5B6573)),
      'switch' => (icon: Icons.phonelink_lock_rounded, color: const Color(0xFF4D96FF)),
      _ => (icon: Icons.notifications_rounded, color: const Color(0xFF2EC4A6)),
    };

/// "just now", "5 min ago", "2 hr ago", then "Yesterday 4:10 PM" or "Mon 4:10 PM".
String agoText(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final d = n.difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  final today = DateTime(n.year, n.month, n.day);
  if (d.inHours < 6 || !t.isBefore(today)) return '${d.inHours} hr ago';
  if (!t.isBefore(today.subtract(const Duration(days: 1)))) return 'Yesterday ${DateFormat.jm().format(t)}';
  return _when(t, n);
}

/// Whether [t] is today (for the alert list's Today / Earlier).
bool isToday(DateTime t, {DateTime? now}) {
  final n = now ?? DateTime.now();
  return t.year == n.year && t.month == n.month && t.day == n.day;
}

/// "1 day", "3 hours", "25 minutes" (same as the Worker).
String durationText(int ms) {
  final minutes = (ms / 60000).round();
  String plural(int n, String w) => '$n $w${n == 1 ? '' : 's'}';
  if (minutes >= 24 * 60 && minutes % (24 * 60) < 60) return plural((minutes / (24 * 60)).round(), 'day');
  if (minutes >= 60) return plural((minutes / 60).round(), 'hour');
  return plural(minutes, 'minute');
}

/// "4:10 PM" today, otherwise "Mon 4:10 PM".
String _when(DateTime t, [DateTime? now]) {
  final n = now ?? DateTime.now();
  final sameDay = t.year == n.year && t.month == n.month && t.day == n.day;
  return sameDay ? DateFormat.jm().format(t) : DateFormat('EEE').add_jm().format(t);
}

/// A plain message for a failed parent-control request.
String problemText(Object e) {
  if (e is ParentControlException) return e.message;
  if (e is FirebaseException) {
    if (e.code == 'unavailable') return 'No internet connection. Please try again.';
    if (e.code == 'permission-denied') return "Parent control isn't available right now. Please try again later.";
  }
  return 'Something went wrong. Please try again.';
}

class ParentControlException implements Exception {
  final String message;
  const ParentControlException(this.message);
  @override
  String toString() => message;
}

class ParentControlRepo {
  final FirebaseAuth auth;
  final FirebaseFirestore db;
  final NativeBridge bridge;
  final SquadsRepo squads;
  ParentControlRepo(this.auth, this.db, this.bridge, this.squads);

  String get _uid => auth.currentUser!.uid;
  CollectionReference<Map<String, dynamic>> get _codes => db.collection('pairCodes');
  CollectionReference<Map<String, dynamic>> get _links => db.collection('links');

  /// The nickname, or the Google first name.
  Future<String> myName() async {
    final p = await squads.profile();
    final name = p?.name ?? squads.suggestedNickname();
    return name.isEmpty ? 'Someone' : name;
  }

  // ------------------------------------------------------------ child's phone

  /// Makes a new code for this phone. Codes are random; a taken one is tried again.
  Future<String> createCode() async {
    final name = await myName();
    final rnd = Random.secure();
    for (var i = 0; i < 6; i++) {
      final code = (100000 + rnd.nextInt(900000)).toString();
      try {
        await _codes.doc(code).set({
          'childUid': _uid,
          'childName': name,
          // The server's time: the code's 10 minutes are counted from it, whatever this phone's clock says.
          'createdAt': FieldValue.serverTimestamp(),
        });
        return code;
      } on FirebaseException catch (e) {
        if (e.code != 'permission-denied') throw ParentControlException(problemText(e));
        // Refused: either another phone is using this number (try another), or the server refuses codes at all.
        final taken = await _codes.doc(code).get().then((d) => d.exists, onError: (_) => false);
        if (!taken) throw ParentControlException(problemText(e));
      }
    }
    throw const ParentControlException('Could not make a code. Please try again.');
  }

  Stream<PairCode?> watchCode(String code) =>
      _codes.doc(code).snapshots().map((d) => d.exists ? PairCode.fromDoc(d) : null);

  /// The child says yes: the link starts with this phone's current settings, which the parent can then change.
  Future<void> approve(PairCode c) async {
    final settings = await bridge.parentSettings();
    final name = c.childName;
    final batch = db.batch()
      ..set(_links.doc(_uid), {
        'childUid': _uid,
        'parentUid': c.parentUid,
        'parentName': c.parentName ?? 'Parent',
        'childName': name,
        'deviceName': "$name's phone",
        'config': settings,
        'code': c.code,
        'createdAt': FieldValue.serverTimestamp(),
      })
      ..update(_codes.doc(c.code), {'status': 'approved'});
    await batch.commit();
    await bridge.applyManaged(c.parentUid, parentName: c.parentName, config: settings);
  }

  Future<void> decline(String code) => _codes.doc(code).update({'status': 'declined'});

  /// The child closed the code screen before anyone used it.
  Future<void> cancelCode(String code) async {
    try {
      await _codes.doc(code).delete();
    } catch (_) {}
  }

  /// This phone's link, if a parent manages it. A "not linked" answer only from the server counts, so an
  /// empty cache when offline never unmanages the phone.
  Stream<LinkedDevice?> myLink() {
    final u = auth.currentUser;
    if (u == null) return Stream.value(null);
    return _links
        .doc(u.uid)
        .snapshots()
        // Skips our own count reports (they change nothing here) and an empty offline cache.
        .where((d) => !d.metadata.hasPendingWrites && (d.exists || !d.metadata.isFromCache))
        .map((d) => d.exists ? LinkedDevice.fromDoc(d) : null);
  }

  // ------------------------------------------------------------ parent's phone

  /// Finds a code typed or scanned on the parent's phone.
  Future<PairCode> lookUp(String raw) async {
    final code = raw.replaceAll(RegExp(r'\D'), '');
    if (code.length != 6) throw const ParentControlException('The code has 6 digits.');
    final DocumentSnapshot<Map<String, dynamic>> d;
    try {
      d = await _codes.doc(code).get();
    } on FirebaseException {
      throw const ParentControlException('Could not check the code. Check your internet and try again.');
    }
    if (!d.exists) throw const ParentControlException('No phone is showing this code. Check the number and try again.');
    final c = PairCode.fromDoc(d);
    if (c.childUid == _uid) throw const ParentControlException("That's this phone's own code.");
    if (c.parentUid != null) throw const ParentControlException('This code was already used. Make a new one on the other phone.');
    return c;
  }

  /// The parent asks to manage the phone; the child's phone then asks for approval.
  /// Refused by the server once the code is older than [kPairCodeMinutes] (or was just used by someone else).
  Future<void> claim(PairCode c) async {
    final name = await myName();
    try {
      await _codes.doc(c.code).update({'parentUid': _uid, 'parentName': name});
    } on FirebaseException catch (e) {
      if (e.code == 'permission-denied') {
        throw const ParentControlException('This code has expired. Make a new one on the other phone.');
      }
      throw ParentControlException(problemText(e));
    }
  }

  Stream<List<LinkedDevice>> myDevices() {
    final u = auth.currentUser;
    if (u == null) return Stream.value(const []);
    return _links.where('parentUid', isEqualTo: u.uid).snapshots().map(
          (q) => q.docs.map(LinkedDevice.fromDoc).toList()..sort((a, b) => a.deviceName.compareTo(b.deviceName)),
        );
  }

  Stream<LinkedDevice?> device(String childUid) =>
      _links.doc(childUid).snapshots().map((d) => d.exists ? LinkedDevice.fromDoc(d) : null);

  /// Changes the child's limits; their phone applies them within seconds.
  Future<void> setChildConfig(String childUid, Map<String, Object?> values) => _links.doc(childUid).update({
        for (final e in values.entries) 'config.${e.key}': e.value,
        'configAt': FieldValue.serverTimestamp(),
      });

  /// Pauses parent control on the child's phone until [untilMs] (0 turns it back on).
  Future<void> setPause(String childUid, int untilMs) => _links.doc(childUid).update({'pausedUntil': untilMs});

  Future<void> rename(String childUid, String name) => _links.doc(childUid).update({'deviceName': name});

  /// The parent lets the child's account move to the phone that asked.
  Future<void> allowSwitch(LinkedDevice d) =>
      _links.doc(d.childUid).update({'switchApproved': d.switchToId, 'switchRequest': FieldValue.delete()});

  Future<void> denySwitch(String childUid) => _links.doc(childUid).update({'switchRequest': FieldValue.delete()});

  /// On the child's new phone: ask the parent to allow moving the account here. The parent also gets an
  /// alert, with a notification.
  Future<void> askToSwitch({required String deviceId, required String deviceName}) async {
    final link = _links.doc(_uid);
    final now = DateTime.now().millisecondsSinceEpoch;
    final alertId = 'switch-$now';
    final phone = deviceName.length > 40 ? deviceName.substring(0, 40) : deviceName;
    await (db.batch()
          ..update(link, {
            'switchRequest': {'deviceId': deviceId, 'deviceName': deviceName, 'at': FieldValue.serverTimestamp()},
            'alertCount': FieldValue.increment(1),
            'lastAlertAt': FieldValue.serverTimestamp(),
          })
          ..set(link.collection('alerts').doc(alertId), {
            'type': 'switch',
            'atMs': now,
            'phone': phone,
            'createdAt': FieldValue.serverTimestamp(),
            'expireAt': Timestamp.fromMillisecondsSinceEpoch(now + kAlertKeepMs),
          }))
        .commit();
    unawaited(_pushAlert(alertId));
  }

  /// Asks the Worker to send the parent a notification about a saved alert. Without it the parent still
  /// sees the alert in Brain Bean.
  Future<void> _pushAlert(String alertId) async {
    final client = workerClient();
    try {
      final idToken = await auth.currentUser?.getIdToken();
      if (idToken == null) return;
      final req = await workerPost(client, '/alert', idToken);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'alertId': alertId}));
      await (await req.close().timeout(kWorkerTimeout)).drain<void>().timeout(kWorkerTimeout);
    } catch (_) {
    } finally {
      client.close();
    }
  }

  /// The latest alerts from a child's phone, newest first.
  Stream<List<ParentAlert>> alerts(String childUid) => _links
      .doc(childUid)
      .collection('alerts')
      .orderBy('atMs', descending: true)
      .limit(30)
      .snapshots()
      .map((q) => [for (final d in q.docs) ParentAlert.fromMap(d.id, d.data())]);

  /// Deletes alerts from the parent's list.
  Future<void> clearAlerts(String childUid, List<ParentAlert> alerts) async {
    final batch = db.batch();
    for (final a in alerts) {
      batch.delete(_links.doc(childUid).collection('alerts').doc(a.id));
    }
    await batch.commit();
  }

  /// The parent has seen every alert so far.
  Future<void> markAlertsSeen(LinkedDevice d) => _links.doc(d.childUid).update({'alertsSeen': d.alertCount});

  Future<void> cancelSwitch() => _links.doc(_uid).update({'switchRequest': FieldValue.delete()});

  /// The child's link as this (new) phone sees it, including the parent's answer.
  Stream<LinkedDevice?> watchOwnLink() =>
      _links.doc(_uid).snapshots().where((d) => !d.metadata.hasPendingWrites).map((d) => d.exists ? LinkedDevice.fromDoc(d) : null);

  /// Is this account managed by a parent? (asked from a new phone before it takes the account)
  Future<LinkedDevice?> ownLink() async {
    final d = await _links.doc(_uid).get();
    return d.exists ? LinkedDevice.fromDoc(d) : null;
  }

  /// Stops managing the phone. Its rules stay, but the child can change them again.
  Future<void> unlink(String childUid) => _links.doc(childUid).delete();

  /// Before deleting the parent's account: free every phone it manages, so none stays locked to nobody.
  Future<void> unlinkAll() async {
    final u = auth.currentUser;
    if (u == null) return;
    final q = await _links.where('parentUid', isEqualTo: u.uid).get();
    for (final d in q.docs) {
      await d.reference.delete();
    }
  }
}

final parentControlRepoProvider = Provider<ParentControlRepo>(
  (ref) => ParentControlRepo(FirebaseAuth.instance, FirebaseFirestore.instance, ref.watch(bridgeProvider), ref.watch(squadsRepoProvider)),
);

/// This phone's link, if a parent manages it.
final myLinkProvider = StreamProvider<LinkedDevice?>((ref) {
  ref.watch(authUserProvider);
  return ref.watch(parentControlRepoProvider).myLink();
});

/// Phones this user manages.
final myDevicesProvider = StreamProvider<List<LinkedDevice>>((ref) {
  ref.watch(authUserProvider);
  return ref.watch(parentControlRepoProvider).myDevices();
});

/// The parent's managed phones that have alerts the parent hasn't seen (for Home and the red dot in Settings).
final unreadAlertDevicesProvider = Provider<List<LinkedDevice>>(
  (ref) => [for (final d in ref.watch(myDevicesProvider).value ?? const <LinkedDevice>[]) if (d.unreadAlerts > 0) d],
);

final parentAlertsProvider =
    StreamProvider.family<List<ParentAlert>, String>((ref, childUid) => ref.watch(parentControlRepoProvider).alerts(childUid));

final linkedDeviceProvider =
    StreamProvider.family<LinkedDevice?, String>((ref, childUid) => ref.watch(parentControlRepoProvider).device(childUid));
