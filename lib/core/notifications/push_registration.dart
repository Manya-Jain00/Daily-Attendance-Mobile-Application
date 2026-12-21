import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'chat_opener.dart';
import 'pay_period_opener.dart';

/// Lets director access get Alerts as phone notifications, even when the
/// app is closed (Phase 10), and everyone the machinery chat's (Phase 21).
///
/// Each phone's notification address (an FCM token) is saved once, as
/// `devices/{token}` with the number of the person logged in on it. Whoever
/// logs in last owns it, so a phone passed on to someone else never gets the
/// last person's alerts. The Cloud Function in `functions/` sends to the
/// devices of the company's active director access when an alert is
/// written. Logging out removes the phone.
class PushRegistration {
  PushRegistration({FirebaseMessaging? messaging, FirebaseFirestore? firestore})
    : _messaging = messaging ?? FirebaseMessaging.instance,
      _db = firestore ?? FirebaseFirestore.instance;

  final FirebaseMessaging _messaging;
  final FirebaseFirestore _db;

  String? _phone;
  String? _token;
  StreamSubscription<String>? _refreshSub;

  DocumentReference<Map<String, dynamic>> _device(String token) =>
      _db.collection('devices').doc(token);

  /// Asks to show notifications (Android 13 and later ask once) and saves
  /// this phone under [phone]. Does nothing if already done for [phone].
  /// Errors (offline, refused) are left out: it runs again at the next
  /// login or app start.
  ///
  /// Not in the browser version yet: there it would need a service worker
  /// and a web key (Phase 14, later), so it does nothing.
  Future<void> register(String phone) async {
    if (kIsWeb) return;
    if (_phone == phone) return;
    _phone = phone;
    try {
      final settings = await _messaging.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) return;
      // The FCM token, which the Admin SDK sends to. The newer Installation
      // ID (register / onRegistered) isn't a send target there yet.
      // ignore: deprecated_member_use
      final token = await _messaging.getToken();
      _listenForTaps();
      if (token == null || _phone != phone) return;
      await _save(phone, token);
      // ignore: deprecated_member_use
      _refreshSub ??= _messaging.onTokenRefresh.listen((token) {
        final current = _phone;
        if (current != null) _save(current, token).ignore();
      });
    } catch (_) {
      if (_phone == phone) _phone = null;
    }
  }

  bool _listening = false;

  /// Tapping a chat notification (Phase 21) opens the chat, and a reminder
  /// to lock a pay period (Phase 25) that period, whether the app was in the
  /// background or closed.
  void _listenForTaps() {
    if (_listening) return;
    _listening = true;
    void opened(RemoteMessage? message) {
      final data = message?.data ?? const {};
      if (data['type'] == 'chat') ChatOpener.open();
      if (data['type'] == 'payPeriod') {
        PayPeriodOpener.open('${data['period']}');
      }
    }

    FirebaseMessaging.onMessageOpenedApp.listen(opened);
    _messaging.getInitialMessage().then(opened).ignore();
  }

  Future<void> _save(String phone, String token) async {
    final old = _token;
    _token = token;
    await _device(token)
        .set({'phone': phone, 'updatedAt': FieldValue.serverTimestamp()});
    if (old != null && old != token) {
      await _device(old).delete();
    }
  }

  /// Removes this phone, before logging out (the rules need the login).
  /// Offline, it stays saved until the next login on this phone takes it
  /// over.
  Future<void> unregister() async {
    final token = _token;
    _phone = null;
    _token = null;
    await _refreshSub?.cancel();
    _refreshSub = null;
    if (token == null) return;
    try {
      await _device(token).delete().timeout(const Duration(seconds: 5));
    } catch (_) {}
  }
}
