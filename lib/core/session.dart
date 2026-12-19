import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'native_bridge.dart';
import 'providers.dart';
import 'squads.dart';

/// How long a new phone waits for the old one to save and sign out before using the last backup.
const kHandOverWait = Duration(seconds: 15);

/// sessions/{uid}: the phone that holds the account (one phone at a time).
class AccountSession {
  final String deviceId;
  final String deviceName;
  final bool handedOff;
  final DateTime? handedOffAt;
  const AccountSession({required this.deviceId, required this.deviceName, required this.handedOff, this.handedOffAt});

  static AccountSession? fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data();
    if (m == null) return null;
    return AccountSession(
      deviceId: m['deviceId'] as String? ?? '',
      deviceName: m['deviceName'] as String? ?? 'another phone',
      handedOff: m['handedOff'] as bool? ?? false,
      handedOffAt: (m['handedOffAt'] as Timestamp?)?.toDate(),
    );
  }
}

class SessionRepo {
  final FirebaseAuth auth;
  final FirebaseFirestore db;
  final NativeBridge bridge;
  SessionRepo(this.auth, this.db, this.bridge);

  String get _uid => auth.currentUser!.uid;
  DocumentReference<Map<String, dynamic>> get _doc => db.collection('sessions').doc(_uid);

  /// Who holds the account now, straight from the server.
  Future<AccountSession?> current() async => AccountSession.fromDoc(await _doc.get(const GetOptions(source: Source.server)));

  Stream<AccountSession?> watch() {
    if (auth.currentUser == null) return Stream.value(null);
    return _doc.snapshots().where((d) => !d.metadata.hasPendingWrites).map(AccountSession.fromDoc);
  }

  /// This phone takes the account. The old phone (if any) sees it, saves, and signs out.
  Future<void> claim() async {
    final me = await bridge.deviceInfo();
    await bridge.setSessionHeld(true);
    // Never blocks sign-in: offline, the write goes out when the phone is back online.
    try {
      await _doc
          .set({'deviceId': me.id, 'deviceName': me.name, 'since': FieldValue.serverTimestamp(), 'handedOff': false})
          .timeout(const Duration(seconds: 8));
    } catch (_) {}
  }

  /// True once the old phone has saved its data and signed out; false after [timeout].
  Future<bool> waitForHandOver([Duration timeout = kHandOverWait]) async {
    try {
      await _doc.snapshots().firstWhere((d) => !d.metadata.hasPendingWrites && d.data()?['handedOff'] == true).timeout(timeout);
      return true;
    } on TimeoutException {
      return false;
    }
  }

  /// When the account's settings were last saved online (shown when the old phone didn't answer).
  Future<DateTime?> lastBackupTime() async {
    try {
      final d = await db.collection('users').doc(_uid).collection('backup').doc('settings').get();
      return (d.data()?['updatedAt'] as Timestamp?)?.toDate();
    } catch (_) {
      return null;
    }
  }

  /// Opening the app while signed in. Returns the other phone's name if that phone holds the account and this
  /// one must leave (it was signed in before phones were tracked, or the other phone took over while this
  /// one was closed and its counter hasn't noticed yet). Offline: null, try next time.
  Future<String?> checkOnStart() async {
    if (auth.currentUser == null) return null;
    final me = await bridge.deviceInfo();
    final AccountSession? s;
    try {
      s = await current();
    } catch (_) {
      return null;
    }
    if (s == null) {
      await claim();
      return null;
    }
    if (s.deviceId == me.id) {
      if (!me.held) await bridge.setSessionHeld(true);
      return null;
    }
    return s.deviceName;
  }
}

final sessionRepoProvider =
    Provider<SessionRepo>((ref) => SessionRepo(FirebaseAuth.instance, FirebaseFirestore.instance, ref.watch(bridgeProvider)));

/// The account's session, for noticing a late hand-over from a phone that was offline.
final sessionProvider = StreamProvider<AccountSession?>((ref) {
  ref.watch(authUserProvider);
  return ref.watch(sessionRepoProvider).watch();
});
