import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/game/game_store.dart';
import 'app_data.dart';
import 'avatars.dart';
import 'squad_plant_state.dart';
import 'native_bridge.dart';
import 'nudges.dart';
import 'providers.dart';

/// Max people per Squad (also enforced by the Firestore rules).
const kMaxSquadSize = 8;

/// How many squads one person can be in. Each squad is synced in the background, so it's kept small.
const kMaxSquadsPerUser = 10;
const _tooManySquads = SquadException('You can be in up to $kMaxSquadsPerUser squads. Leave one to join or start another.');

/// Avatars to choose from. No photos are uploaded.
/// A new profile's picture: the first free Brain Bean mascot (see avatars.dart).
const kDefaultAvatar = 'classic';

class Squad {
  final String id;
  final String name;
  final String code;
  final String ownerUid;
  final List<String> memberUids;

  /// The squad's Brain Bean mascot id (see kSquadMascots), or null for squads made before mascots.
  final String? icon;

  /// The squad's plant, grown by the server each week (a seed until the first weekly check).
  final SquadPlantState plant;

  const Squad({
    required this.id,
    required this.name,
    required this.code,
    required this.ownerUid,
    required this.memberUids,
    this.icon,
    this.plant = const SquadPlantState(),
  });

  factory Squad.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? const {};
    return Squad(
      id: d.id,
      name: m['name'] as String? ?? 'Squad',
      code: m['code'] as String? ?? '',
      ownerUid: m['ownerUid'] as String? ?? '',
      memberUids: ((m['memberUids'] as List?) ?? const []).cast<String>(),
      icon: m['icon'] as String?,
      plant: SquadPlantState.fromMap(m['plant']),
    );
  }
}

class SquadMember {
  final String uid;
  final String name;
  final String avatar;
  final String weekKey;
  final int weekWatched;
  final int todayWatched;
  final String prevWeekKey;
  final int prevWeekWatched;
  final DateTime? updatedAt;

  /// Best Scroll Stopper time (whole seconds) in the week [gameWeekKey].
  final String gameWeekKey;
  final int gameWeekBest;

  const SquadMember({
    required this.uid,
    required this.name,
    required this.avatar,
    required this.weekKey,
    required this.weekWatched,
    required this.todayWatched,
    required this.prevWeekKey,
    required this.prevWeekWatched,
    required this.updatedAt,
    this.gameWeekKey = '',
    this.gameWeekBest = 0,
  });

  /// This member's best game time in [week], or null if they haven't played that week.
  int? gameBestIn(String week) => gameWeekKey == week && gameWeekBest > 0 ? gameWeekBest : null;

  factory SquadMember.fromDoc(DocumentSnapshot<Map<String, dynamic>> d) {
    final m = d.data() ?? const {};
    int n(String k) => (m[k] as num?)?.toInt() ?? 0;
    return SquadMember(
      uid: d.id,
      name: m['name'] as String? ?? 'Friend',
      avatar: m['avatar'] as String? ?? '🙂',
      weekKey: m['weekKey'] as String? ?? '',
      weekWatched: n('weekWatched'),
      todayWatched: n('todayWatched'),
      prevWeekKey: m['prevWeekKey'] as String? ?? '',
      prevWeekWatched: n('prevWeekWatched'),
      updatedAt: (m['updatedAt'] as Timestamp?)?.toDate(),
      gameWeekKey: m['gameWeekKey'] as String? ?? '',
      gameWeekBest: n('gameWeekBest'),
    );
  }
}

class Profile {
  final String name;
  final String avatar;
  const Profile(this.name, this.avatar);
}

/// Monday of the week containing [day], as "yyyy-MM-dd" (same rule as the native SquadSync).
String weekKeyOf(DateTime day) {
  final monday = DateTime(day.year, day.month, day.day).subtract(Duration(days: day.weekday - 1));
  return '${monday.year}-${monday.month.toString().padLeft(2, '0')}-${monday.day.toString().padLeft(2, '0')}';
}

/// Sorts a leaderboard: fewest reels this week first. Members who haven't synced this week go last.
List<SquadMember> rankForWeek(List<SquadMember> members, String weekKey) {
  int score(SquadMember m) => m.weekKey == weekKey ? m.weekWatched : 1 << 30;
  return [...members]..sort((a, b) => score(a).compareTo(score(b)));
}

/// Last week's winner: the fewest reels among members who reported that week.
SquadMember? lastWeekWinner(List<SquadMember> members, String lastWeekKey) {
  final reported = members.where((m) => m.prevWeekKey == lastWeekKey).toList()
    ..sort((a, b) => a.prevWeekWatched.compareTo(b.prevWeekWatched));
  return reported.isEmpty ? null : reported.first;
}

/// A short, plain message for a failed sign-in (the technical details only go to the log).
String signInErrorMessage(Object e) {
  if (e is SquadException) return e.message;
  if (e is GoogleSignInException && e.code == GoogleSignInExceptionCode.canceled) return 'Sign-in cancelled.';
  if (e is FirebaseAuthException && e.code == 'network-request-failed') return 'No internet connection. Please try again.';
  // Google's sign-in is checked against the real time: a phone whose clock is off gets refused.
  if (e is FirebaseAuthException && (e.code == 'invalid-credential' || e.code == 'user-token-expired')) {
    return "Sign-in didn't work. Check that this phone's date and time are set automatically, then try again. "
        '(${e.code})';
  }
  // The reason in brackets, so a problem that keeps happening can be told apart.
  final reason = switch (e) {
    GoogleSignInException(:final code) => 'Google: ${code.name}',
    FirebaseAuthException(:final code) => code,
    _ => e.runtimeType.toString(),
  };
  return "Sign-in didn't work. Please try again. ($reason)";
}

/// Sign-in and Squads, backed by Firebase Auth and Firestore.
/// When the cloud history was last brought to this phone (a late hand-over from an old phone brings more).
const kImportedAtKey = 'session.importedAt';

class SquadsRepo {
  final FirebaseAuth auth;
  final FirebaseFirestore db;
  final NativeBridge bridge;
  final SharedPreferences? prefs;
  SquadsRepo(this.auth, this.db, this.bridge, [this.prefs]);

  static bool _googleReady = false;

  /// Set while Brain Bean signs out on purpose (Sign out, Delete account, backing out of a sign-in): that flow
  /// takes the user to the sign-in page itself, once it has finished clearing the phone.
  static bool leavingOnPurpose = false;

  User? get user => auth.currentUser;

  /// Google is the only way to sign in. Signing in is optional: the app works fully without it, and it
  /// is needed only for Squads and cloud backup.
  Future<void> signInWithGoogle() async {
    leavingOnPurpose = false;
    final idToken = await _googleIdToken();
    await auth.signInWithCredential(GoogleAuthProvider.credential(idToken: idToken));
  }

  /// First name from the Google account, to suggest as the nickname (max 24 characters, like the rules).
  String suggestedNickname() {
    final first = (user?.displayName ?? '').trim().split(RegExp(r'\s+')).first;
    return first.length > 24 ? first.substring(0, 24) : first;
  }

  /// Guest accounts are gone. A tester still signed in as a guest from an older version has their guest
  /// account deleted (it could never be signed into again), which also takes them out of their squads.
  /// If that fails (e.g. offline) they are just signed out; the daily clean-up removes the stale member later.
  Future<void> removeGuestAccount() async {
    final u = user;
    if (u == null || !u.isAnonymous) return;
    try {
      await deleteAccount();
    } catch (e) {
      await signOut();
    }
  }

  Future<String?> _googleIdToken() async {
    final google = GoogleSignIn.instance;
    if (!_googleReady) {
      await google.initialize();
      _googleReady = true;
    }
    return (await google.authenticate()).authentication.idToken;
  }

  Future<Profile?> profile() async {
    final uid = user?.uid;
    if (uid == null) return null;
    final d = await db.collection('users').doc(uid).get();
    final m = d.data();
    if (m == null || (m['name'] as String?)?.isNotEmpty != true) return null;
    final saved = m['avatar'] as String?;
    final p = Profile(m['name'] as String, avatarMascot(saved).id);
    // An emoji from before mascots: save the mascot it became, so friends see it too.
    if (isOldAvatar(saved)) {
      saveProfile(p).catchError((Object e) => debugPrint('BrainBuddy profile: could not move to a mascot: $e'));
    }
    return p;
  }

  /// Saves the nickname/avatar and updates it in every Squad.
  Future<void> saveProfile(Profile p) async {
    final uid = user!.uid;
    await db.collection('users').doc(uid).set({'name': p.name, 'avatar': p.avatar}, SetOptions(merge: true));
    final squads = await db.collection('squads').where('memberUids', arrayContains: uid).get();
    for (final s in squads.docs) {
      await s.reference.collection('members').doc(uid).set({'name': p.name, 'avatar': p.avatar}, SetOptions(merge: true));
    }
  }

  Stream<List<Squad>> mySquads() {
    final uid = user?.uid;
    if (uid == null) return Stream.value(const []);
    return db
        .collection('squads')
        .where('memberUids', arrayContains: uid)
        .snapshots()
        .map((q) => q.docs.map(Squad.fromDoc).toList()..sort((a, b) => a.name.compareTo(b.name)));
  }

  Stream<List<SquadMember>> members(String squadId) =>
      db.collection('squads').doc(squadId).collection('members').snapshots().map((q) => q.docs.map(SquadMember.fromDoc).toList());

  Stream<Squad?> squad(String squadId) =>
      db.collection('squads').doc(squadId).snapshots().map((d) => d.exists ? Squad.fromDoc(d) : null);

  /// True when the user is already in [kMaxSquadsPerUser] squads.
  Future<bool> _atSquadLimit(String uid) async {
    final n = await db.collection('squads').where('memberUids', arrayContains: uid).count().get();
    return (n.count ?? 0) >= kMaxSquadsPerUser;
  }

  Future<Squad> create(String name, Profile me, {String? icon}) async {
    final uid = user!.uid;
    if (await _atSquadLimit(uid)) throw _tooManySquads;
    final ref = db.collection('squads').doc();
    final code = await _freeCode();
    final batch = db.batch()
      ..set(ref, {
        'name': name,
        'code': code,
        'ownerUid': uid,
        'memberUids': [uid],
        'createdAt': FieldValue.serverTimestamp(),
        'icon': ?icon,
      })
      ..set(db.collection('codes').doc(code), {'squadId': ref.id})
      ..set(ref.collection('members').doc(uid), {'name': me.name, 'avatar': me.avatar});
    await batch.commit();
    await _afterChange();
    return Squad(id: ref.id, name: name, code: code, ownerUid: uid, memberUids: [uid], icon: icon);
  }

  /// Joins with an invite code. Throws [SquadException] with a friendly message on problems.
  Future<Squad> join(String rawCode, Profile me) async {
    final uid = user!.uid;
    final code = rawCode.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    final codeDoc = await db.collection('codes').doc(code).get();
    final squadId = codeDoc.data()?['squadId'] as String?;
    if (squadId == null) throw const SquadException('No squad has that code. Check it and try again.');
    final ref = db.collection('squads').doc(squadId);
    final atLimit = await _atSquadLimit(uid);
    final squad = await db.runTransaction((tx) async {
      final snap = await tx.get(ref);
      if (!snap.exists) throw const SquadException('That squad no longer exists.');
      final s = Squad.fromDoc(snap);
      if (s.memberUids.contains(uid)) return s;
      if (atLimit) throw _tooManySquads;
      if (s.memberUids.length >= kMaxSquadSize) throw const SquadException('That squad is full ($kMaxSquadSize people).');
      tx.update(ref, {'memberUids': FieldValue.arrayUnion([uid])});
      return s;
    });
    await ref.collection('members').doc(uid).set({'name': me.name, 'avatar': me.avatar}, SetOptions(merge: true));
    await _afterChange();
    return squad;
  }

  /// Leaves a squad. The last person out deletes it; an owner leaving hands it to the next member.
  Future<void> leave(Squad s) async {
    final uid = user!.uid;
    final ref = db.collection('squads').doc(s.id);
    final others = s.memberUids.where((m) => m != uid).toList();
    await ref.collection('members').doc(uid).delete();
    if (others.isEmpty) {
      await db.collection('codes').doc(s.code).delete();
      await ref.delete();
    } else if (s.ownerUid == uid) {
      await ref.update({'memberUids': others, 'ownerUid': others.first});
    } else {
      await ref.update({'memberUids': FieldValue.arrayRemove([uid])});
    }
    await _afterChange();
  }

  /// Owner only: removes someone from the squad.
  Future<void> removeMember(Squad s, String memberUid) async {
    final ref = db.collection('squads').doc(s.id);
    await ref.update({'memberUids': FieldValue.arrayRemove([memberUid])});
    await ref.collection('members').doc(memberUid).delete();
  }

  /// Owner only: deletes the squad for everyone (all members' numbers, the invite code and the squad).
  Future<void> deleteSquad(Squad s) async {
    final ref = db.collection('squads').doc(s.id);
    final batch = db.batch();
    // One batch, so the rules still see the squad (and that we own it) while its parts are removed.
    for (final m in (await ref.collection('members').get()).docs) {
      batch.delete(m.reference);
    }
    batch.delete(db.collection('codes').doc(s.code));
    batch.delete(ref.collection('private').doc('plant')); // the plant's weekly counts
    batch.delete(ref);
    await batch.commit();
    await _afterChange();
  }

  Future<void> rename(Squad s, String name) => db.collection('squads').doc(s.id).update({'name': name});

  /// The owner picks the squad's mascot.
  Future<void> setIcon(Squad s, String icon) => db.collection('squads').doc(s.id).update({'icon': icon});

  /// Settings → Sign out: uploads the latest counts, signs out, then clears this phone so the next account
  /// starts empty (signing in again restores everything). Returns false, changing nothing, if the upload
  /// failed; [force] signs out anyway and loses what wasn't backed up.
  Future<bool> signOutAndClearPhone({bool force = false}) async {
    if (!force) {
      final ok = await bridge.backupAndWait().timeout(const Duration(seconds: 20), onTimeout: () => false);
      if (!ok) return false;
    }
    await signOut();
    await bridge.deleteAllData();
    return true;
  }

  Future<void> signOut() async {
    leavingOnPurpose = true;
    final uid = user?.uid;
    if (uid != null) await forgetPushToken(uid);
    await releaseSession();
    await bridge.setConfigRaw({'squadIds': <String>[]});
    await auth.signOut();
    try {
      await GoogleSignIn.instance.signOut();
    } catch (_) {}
  }

  /// Backs out of a sign-in this phone never finished (the move was cancelled, refused or abandoned). The
  /// account still belongs to its other phone, so that phone's push address and session are left alone.
  Future<void> abandonSignIn() async {
    leavingOnPurpose = true;
    await bridge.setSessionHeld(false);
    await bridge.setConfigRaw({'squadIds': <String>[]});
    await auth.signOut();
    try {
      await GoogleSignIn.instance.signOut();
    } catch (_) {}
  }

  /// Signing out on purpose frees the account, so the next phone signs in without being asked to take it over.
  Future<void> releaseSession() async {
    final uid = user?.uid;
    final me = await bridge.deviceInfo();
    await bridge.setSessionHeld(false);
    if (uid == null) return;
    try {
      final doc = db.collection('sessions').doc(uid);
      final d = await doc.get();
      if (d.data()?['deviceId'] == me.id) await doc.delete();
    } catch (e) {
      debugPrint('BrainBuddy release session: $e');
    }
  }

  // ---------------------------------------------------------------- cloud backup

  /// Right after signing in (and taking the account over): brings the account's cloud backup to this phone,
  /// then backs this phone up. History only fills days this phone has no reels for, so it is always safe.
  /// Only one phone holds the account, so the backed-up settings are the account's latest: always restored.
  /// Returns how many days came back (0 when there was no backup).
  Future<int> restoreAfterSignIn() async {
    final days = await restoreFromCloud();
    await bridge.backupNow();
    return days;
  }

  /// Brings back day summaries (and, if [withSettings], settings) from the Google account.
  Future<int> restoreFromCloud({bool withSettings = true}) async {
    final userDoc = db.collection('users').doc(user!.uid);
    final days = await userDoc.collection('days').get();
    final summaries = days.docs.map((d) => Map<String, dynamic>.of(d.data())..remove('updatedAt')).toList();
    final count = summaries.isEmpty ? 0 : await bridge.importSummaries(jsonEncode(summaries));
    await prefs?.setInt(kImportedAtKey, DateTime.now().millisecondsSinceEpoch);
    if (!withSettings) return count;
    final settings = (await userDoc.collection('backup').doc('settings').get()).data()?['config'] as Map?;
    if (settings != null) {
      // Running timers and today's extras belong to the old phone's day, not this one.
      const skip = {'pausedUntil', 'hardLockedUntil', 'focusUntil', 'today', 'extraToday', 'emergencyLeft', 'earnedToday', 'stepsToday', 'activeSchedule'};
      await bridge.restoreSettings({
        for (final e in settings.entries)
          if (!skip.contains(e.key)) e.key as String: e.value,
      });
      // Game records and badges travel with the settings.
      final p = prefs;
      if (p != null) await importAppData(p, settings['appData']);
    }
    // This phone now has the backed-up settings, so its later changes may update the cloud copy.
    await bridge.settingsRestored();
    return count;
  }

  /// Deletes the online account with one tap. The nudge Worker does it with admin rights (Firebase only
  /// lets an app delete a login that signed in minutes ago, which would mean signing in again):
  /// it leaves every squad, deletes the nickname, cloud backup, push address and nudge notes, then the login.
  Future<void> deleteAccount() async {
    leavingOnPurpose = true;
    await releaseSession();
    final idToken = await user!.getIdToken();
    final client = workerClient();
    try {
      if (idToken == null) throw const SquadException('Could not delete the account. Please try again.');
      final req = await workerPost(client, '/delete-account', idToken);
      // Deleting everything online can take a while for a long history.
      final res = await req.close().timeout(const Duration(seconds: 60));
      await res.drain<void>();
      if (res.statusCode != 200) throw const SquadException('Could not delete the account. Please try again.');
    } finally {
      client.close();
    }
    await bridge.setConfigRaw({'squadIds': <String>[]});
    // The login is gone on the server; drop it on this phone too.
    await auth.signOut();
    // The next Google sign-in shows the account picker instead of reusing the deleted account.
    try {
      await GoogleSignIn.instance.signOut();
    } catch (_) {}
  }

  /// Tells the background counter which squads to sync, and syncs now. Also shares this week's best
  /// game time, so a newly joined squad sees it straight away.
  Future<void> _afterChange() async {
    final uid = user?.uid;
    if (uid == null) return;
    final squads = await db.collection('squads').where('memberUids', arrayContains: uid).get();
    await bridge.setConfigRaw({'squadIds': squads.docs.map((d) => d.id).toList()});
    await bridge.syncSquads();
    // Never lets a game-time problem break joining or syncing a squad.
    try {
      final game = GameStore(await SharedPreferences.getInstance()).read();
      if (game.weekBestSeconds > 0) await _writeGameBest(squads.docs.map((d) => d.id), game.weekBestSeconds);
    } catch (e) {
      debugPrint('BrainBuddy game best: $e');
    }
  }

  /// Shares a new best Scroll Stopper time for this week with every squad the user is in.
  Future<void> reportGameBest(double seconds) async {
    final uid = user?.uid;
    if (uid == null || user!.isAnonymous) return;
    final squads = await db.collection('squads').where('memberUids', arrayContains: uid).get();
    await _writeGameBest(squads.docs.map((d) => d.id), seconds);
  }

  Future<void> _writeGameBest(Iterable<String> squadIds, double seconds) async {
    final uid = user!.uid;
    final data = {'gameWeekKey': weekKeyOf(DateTime.now()), 'gameWeekBest': seconds.floor().clamp(0, 1800)};
    for (final id in squadIds) {
      await db.collection('squads').doc(id).collection('members').doc(uid).set(data, SetOptions(merge: true));
    }
  }

  /// Keeps the background counter's squad list right after sign-in or on another phone.
  Future<void> refreshSync() => _afterChange();

  static const _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // no 0/O, 1/I

  Future<String> _freeCode() async {
    final rnd = Random.secure();
    for (var i = 0; i < 10; i++) {
      final code = List.generate(6, (_) => _alphabet[rnd.nextInt(_alphabet.length)]).join();
      if (!(await db.collection('codes').doc(code).get()).exists) return code;
    }
    throw const SquadException('Could not make an invite code. Try again.');
  }
}

/// A plain message for a failed squad action, instead of Firebase's technical text.
String squadProblem(Object e) {
  if (e is SquadException) return e.message;
  if (e is FirebaseException) {
    if (e.code == 'unavailable') return 'No internet connection. Please try again.';
    if (e.code == 'permission-denied') return "Squads couldn't save that right now. Please update Brain Bean or try again later.";
  }
  return 'Something went wrong. Please try again.';
}

class SquadException implements Exception {
  final String message;
  const SquadException(this.message);
  @override
  String toString() => message;
}

final squadsRepoProvider = Provider<SquadsRepo>(
  (ref) => SquadsRepo(FirebaseAuth.instance, FirebaseFirestore.instance, ref.watch(bridgeProvider), ref.watch(prefsProvider)),
);

/// The signed-in Google user, or null. An old guest login counts as signed out (it is removed at start-up).
final authUserProvider = StreamProvider<User?>(
  (ref) => FirebaseAuth.instance.authStateChanges().map((u) => u != null && u.isAnonymous ? null : u),
);

final profileProvider = FutureProvider<Profile?>((ref) {
  ref.watch(authUserProvider);
  return ref.watch(squadsRepoProvider).profile();
});

final mySquadsProvider = StreamProvider<List<Squad>>((ref) {
  ref.watch(authUserProvider);
  return ref.watch(squadsRepoProvider).mySquads();
});

final squadProvider = StreamProvider.family<Squad?, String>((ref, id) => ref.watch(squadsRepoProvider).squad(id));

final squadMembersProvider =
    StreamProvider.family<List<SquadMember>, String>((ref, id) => ref.watch(squadsRepoProvider).members(id));
