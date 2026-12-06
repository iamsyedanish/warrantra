import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;

/// Firebase Cloud Messaging on Android (reads android/app/google-services.json).
/// iOS push is not set up yet, so everything here is a no-op there.
class PushService {
  PushService._();
  static final instance = PushService._();

  bool _ready = false;
  final _opened = StreamController<Map<String, dynamic>>.broadcast();
  final _foreground = StreamController<RemoteMessage>.broadcast();

  /// Data of a notification the user tapped while the app was running in the
  /// background (reminder_id, reminder_type, item_id).
  Stream<Map<String, dynamic>> get opened => _opened.stream;

  Map<String, dynamic>? _launchTap;

  /// The notification tapped to launch the app from closed, once.
  Map<String, dynamic>? takeLaunchTap() {
    final t = _launchTap;
    _launchTap = null;
    return t;
  }

  /// Messages that arrive while the app is open (Android shows nothing by itself).
  Stream<RemoteMessage> get foreground => _foreground.stream;

  bool get supported => !kIsWeb && Platform.isAndroid;

  static const _notifications = MethodChannel('warrantra/notifications');

  /// Shows [message] in the notification bar even though the app is open
  /// (Android only does that for apps in the background). Used for the test
  /// notification, so it looks exactly like a real reminder.
  Future<bool> showInBar(RemoteMessage message) async {
    final n = message.notification;
    if (!supported || n == null) return false;
    try {
      await _notifications.invokeMethod<void>('show', {'title': n.title ?? '', 'body': n.body ?? '', 'channel': n.android?.channelId ?? 'deadlines'});
      return true;
    } catch (e) {
      debugPrint('notification not shown: $e');
      return false;
    }
  }

  Future<void> init() async {
    if (_ready || !supported) return;
    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onMessageOpenedApp.listen((m) => _opened.add(m.data));
      FirebaseMessaging.onMessage.listen(_foreground.add);
      // A tap that launched the app from closed. Kept until the signed-in shell
      // takes it: the broadcast stream has no listener yet at this point.
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) _launchTap = initial.data;
      _ready = true;
    } catch (e) {
      debugPrint('push init skipped: $e');
    }
  }

  /// The server's permission states: unknown | granted | denied | provisional.
  Future<String> permission({bool ask = false}) async {
    if (!_ready) return 'unknown';
    final m = FirebaseMessaging.instance;
    final settings = ask ? await m.requestPermission() : await m.getNotificationSettings();
    return switch (settings.authorizationStatus) {
      AuthorizationStatus.authorized => 'granted',
      AuthorizationStatus.provisional => 'provisional',
      AuthorizationStatus.denied => 'denied',
      _ => 'unknown',
    };
  }

  Future<String?> token() async {
    if (!_ready) return null;
    try {
      return await FirebaseMessaging.instance.getToken();
    } catch (e) {
      debugPrint('push token unavailable: $e');
      return null;
    }
  }

  Stream<String> get tokenRefresh => _ready ? FirebaseMessaging.instance.onTokenRefresh : const Stream.empty();

  /// Stops pushes to this phone for the account that is signing out.
  Future<void> deleteToken() async {
    if (_ready) await FirebaseMessaging.instance.deleteToken().catchError((_) {});
  }
}
