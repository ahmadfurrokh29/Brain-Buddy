import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Address of the nudge Worker on Cloudflare (worker/). Empty until it is deployed; the 👋 button then hides.
const kNudgeWorkerUrl = 'https://brain-buddy-nudge.brainbuddy-app.workers.dev';

/// How long a call to the Worker may take before it counts as failed.
const kWorkerTimeout = Duration(seconds: 20);

/// An HTTP client for the Worker that gives up on a connection after 15 seconds.
HttpClient workerClient() => HttpClient()..connectionTimeout = const Duration(seconds: 15);

/// Starts a POST to the Worker with the sign-in and App Check headers. App Check proves the request
/// comes from the real Brain Bean app; without a token the Worker decides (it only logs it for now).
Future<HttpClientRequest> workerPost(HttpClient client, String path, String idToken) async {
  final req = await client.postUrl(Uri.parse('$kNudgeWorkerUrl$path'));
  req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $idToken');
  final appCheck = await _appCheckToken();
  if (appCheck != null) req.headers.set('X-Firebase-AppCheck', appCheck);
  return req;
}

Future<String?> _appCheckToken() async {
  try {
    return await const MethodChannel('brain_buddy/native').invokeMethod<String>('appCheckToken').timeout(const Duration(seconds: 10));
  } catch (e) {
    debugPrint('BrainBuddy App Check token: $e');
    return null;
  }
}

bool get nudgesAvailable => kNudgeWorkerUrl.isNotEmpty;

/// Saves this phone's push address so squad friends can nudge us. Only we can write it; only the Worker reads it.
Future<void> registerPushToken() async {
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
  // register() reports the address on onRegistered every time, also when the phone was registered before
  // (after signing out and in again). Save only what it reports: on phones with an older Google Play services
  // it's a classic push token, not the installation id.
  await messaging.register();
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
  final client = workerClient();
  try {
    final req = await workerPost(client, '/nudge', idToken);
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode({'squadId': squadId, 'toUid': toUid}));
    final res = await req.close().timeout(kWorkerTimeout);
    final body = jsonDecode(await res.transform(utf8.decoder).join().timeout(kWorkerTimeout)) as Map<String, dynamic>;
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
