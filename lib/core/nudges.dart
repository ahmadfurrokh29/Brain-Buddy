import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

/// Address of the nudge Worker on Cloudflare (worker/). Empty until it is deployed; the 👋 button then hides.
const kNudgeWorkerUrl = 'https://brain-buddy-nudge.brainbuddy-app.workers.dev';

bool get nudgesAvailable => kNudgeWorkerUrl.isNotEmpty;

/// Saves this phone's push address so squad friends can nudge us. Only we can write it; only the Worker reads it.
/// [pushId] reads the address straight from the phone (NativeBridge.pushId).
Future<void> registerPushToken(Future<String?> Function() pushId) async {
  final uid = FirebaseAuth.instance.currentUser?.uid;
  if (uid == null) return;
  final messaging = FirebaseMessaging.instance;
  await messaging.requestPermission();
  // The push address (and later refreshes) arrives on onRegistered after register().
  // This needs firebase_messaging_installation_id_enabled in the Android manifest.
  _registrations ??= messaging.onRegistered.listen((t) async {
    final u = FirebaseAuth.instance.currentUser?.uid;
    if (u == null) return;
    try {
      await _save(u, t);
      debugPrint('BrainBuddy push: address saved');
    } catch (e) {
      debugPrint('BrainBuddy push: could not save address: $e');
    }
  });
  await messaging.register();
  // onRegistered only fires when the phone first registers or its address changes. After signing out (which
  // removes the saved address) and back in, it stays quiet: read the address and save it again ourselves.
  final id = await pushId();
  final u = FirebaseAuth.instance.currentUser?.uid;
  if (id != null && id.isNotEmpty && u != null) {
    await _save(u, id);
    debugPrint('BrainBuddy push: address saved');
  }
}

StreamSubscription<String>? _registrations;

Future<void> _save(String uid, String token) => FirebaseFirestore.instance
    .collection('fcmTokens')
    .doc(uid)
    .set({'token': token, 'updatedAt': FieldValue.serverTimestamp()});

/// Stops nudges reaching this phone (on sign-out and account deletion).
Future<void> forgetPushToken(String uid) async {
  try {
    await FirebaseFirestore.instance.collection('fcmTokens').doc(uid).delete();
  } catch (_) {}
}

/// A tapped notification's page (a parent alert opens the child's phone), kept while Brain Bean is still
/// starting: the splash screen opens it once Home is up.
String? pendingPushRoute;

/// The page a notification should open, if it's one Brain Bean knows.
String? pushRoute(RemoteMessage? m) {
  final route = m?.data['route'];
  return route is String && route.startsWith('/parent/device/') ? route : null;
}

enum NudgeResult { sent, tooSoon, friendHasNoNotifications, failed }

/// Sends a 👋 to a squad friend through the Worker.
Future<(NudgeResult, int)> sendNudge(String squadId, String toUid) async {
  final idToken = await FirebaseAuth.instance.currentUser?.getIdToken();
  if (idToken == null || !nudgesAvailable) return (NudgeResult.failed, 0);
  final client = HttpClient();
  try {
    final req = await client.postUrl(Uri.parse('$kNudgeWorkerUrl/nudge'));
    req.headers
      ..set(HttpHeaders.authorizationHeader, 'Bearer $idToken')
      ..contentType = ContentType.json;
    req.write(jsonEncode({'squadId': squadId, 'toUid': toUid}));
    final res = await req.close();
    final body = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
    return switch (res.statusCode) {
      200 => (NudgeResult.sent, 0),
      429 => (NudgeResult.tooSoon, (body['retryInMinutes'] as num?)?.toInt() ?? 0),
      404 => (NudgeResult.friendHasNoNotifications, 0),
      _ => (NudgeResult.failed, 0),
    };
  } catch (_) {
    return (NudgeResult.failed, 0);
  } finally {
    client.close();
  }
}
