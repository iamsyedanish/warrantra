import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../features/home/domain/action_center.dart';
import '../l10n/l10n.dart';

/// The Android home-screen widget ("Next up"): the next deadlines, kept in step
/// with Home. The widget counts the days left itself from each due date, so it
/// stays right between app opens; the words come from here, in the app's language.
class HomeWidget {
  HomeWidget._();

  static const _channel = MethodChannel('warrantra/widget');
  static final _taps = StreamController<String>.broadcast();
  static bool _listening = false;
  static String? _last;

  static bool get supported => !kIsWeb && Platform.isAndroid;

  /// Screens a widget row may open. Anything else opens Home.
  static String safeRoute(String? route) {
    final r = route ?? '';
    final ok = RegExp(r'^/(home|items/[A-Za-z0-9-]+(/(return|registration)/[A-Za-z0-9-]+)?|recalls/[A-Za-z0-9-]+|claims/[A-Za-z0-9-]+)$');
    return ok.hasMatch(r) ? r : '/home';
  }

  /// Rows tapped while the app is already open.
  static Stream<String> get taps {
    if (supported && !_listening) {
      _listening = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'open') _taps.add(safeRoute(call.arguments as String?));
      });
    }
    return _taps.stream;
  }

  /// The row that opened the app from closed, if any.
  static Future<String?> takeLaunchRoute() async {
    if (!supported) return null;
    try {
      final r = await _channel.invokeMethod<String>('takeLaunchRoute');
      return r == null ? null : safeRoute(r);
    } catch (_) {
      return null;
    }
  }

  static const _kinds = {
    'recall': 'Safety recall',
    'return_deadline': 'Return',
    'registration_deadline': 'Registration',
    'coverage_ending': 'Coverage',
    'claim_follow_up': 'Claim',
    'maintenance_due': 'Maintenance',
  };

  static String _route(ActionItem a) {
    if (a.kind == 'recall' && a.sourceId != null) return '/recalls/${a.sourceId}';
    if (a.kind == 'claim_follow_up' && a.sourceId != null) return '/claims/${a.sourceId}';
    if (a.itemId == null) return '/home';
    return switch (a.kind) {
      'return_deadline' when a.sourceId != null => '/items/${a.itemId}/return/${a.sourceId}',
      'registration_deadline' when a.sourceId != null => '/items/${a.itemId}/registration/${a.sourceId}',
      _ => '/items/${a.itemId}',
    };
  }

  /// What the widget shows: recalls first, then what's due soonest. Missing
  /// receipts and other to-dos without a date stay in the app.
  @visibleForTesting
  static Map<String, Object?> snapshot(ActionCenter center) {
    final rows = center.actions.where((a) => _kinds.containsKey(a.kind) && (a.kind == 'recall' || a.dueDate != null)).toList()
      ..sort((a, b) {
        if ((a.kind == 'recall') != (b.kind == 'recall')) return a.kind == 'recall' ? -1 : 1;
        return (a.daysLeft ?? 9999).compareTo(b.daysLeft ?? 9999);
      });
    return {
      'labels': {
        'title': tr('Next up'),
        'today': tr('Today'),
        'tomorrow': tr('Tomorrow'),
        'in_days': tr('In {0} days'),
        'overdue': tr('Overdue'),
        'check': tr('Check now'),
        'empty': tr('Nothing due soon. You’re all caught up.'),
      },
      'items': [
        for (final a in rows.take(6))
          {
            'kind': tr(_kinds[a.kind]!),
            'name': a.itemName,
            'due': a.kind == 'recall' ? null : a.dueDate,
            'recall': a.kind == 'recall',
            'overdue_ok': a.overdue,
            'route': _route(a),
          },
      ],
    };
  }

  /// Sends the latest list to the widget (only when it changed).
  static Future<void> show(ActionCenter center) => _send(jsonEncode(snapshot(center)));

  /// Signed out: the widget asks to sign in and shows nothing of the last account.
  static Future<void> signedOut() => _send('');

  static Future<void> _send(String json) async {
    if (!supported || json == _last) return;
    _last = json;
    try {
      await _channel.invokeMethod<void>('update', {'json': json});
    } catch (e) {
      debugPrint('widget not updated: $e');
    }
  }
}
