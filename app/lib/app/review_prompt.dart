import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/storage/secure_store.dart' show sharedPrefsProvider;

/// Google Play's (or the App Store's) own rating card. Tests swap it for a fake.
abstract class ReviewSource {
  Future<bool> isAvailable();
  Future<void> request();
}

class StoreReviewSource implements ReviewSource {
  @override
  Future<bool> isAvailable() => InAppReview.instance.isAvailable();
  @override
  Future<void> request() => InAppReview.instance.requestReview();
}

final reviewSourceProvider = Provider<ReviewSource>((_) => StoreReviewSource());

final reviewPromptProvider = Provider<ReviewPrompt>((ref) => ReviewPrompt(ref.read(sharedPrefsProvider), ref.read(reviewSourceProvider)));

/// Asks for a rating at a good moment: right after a purchase is saved, from
/// the second saved purchase on (the first one already asks for notifications),
/// a day or more after the first, and at most every 120 days. The store decides
/// whether its card really shows and never says whether a rating was left.
class ReviewPrompt {
  ReviewPrompt(this.prefs, this.source, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;
  final SharedPreferences prefs;
  final ReviewSource source;
  final DateTime Function() _now;

  static const savesKey = 'review.saves', firstSaveKey = 'review.firstSaveAt', askedKey = 'review.askedAt';
  static const minSaves = 2, minDays = 1, againAfterDays = 120;

  static bool shouldAsk({required int saves, DateTime? firstSave, DateTime? askedAt, required DateTime now}) =>
      saves >= minSaves &&
      firstSave != null &&
      now.difference(firstSave).inDays >= minDays &&
      (askedAt == null || now.difference(askedAt).inDays >= againAfterDays);

  DateTime? _date(String key) {
    final v = prefs.getString(key);
    return v == null ? null : DateTime.tryParse(v);
  }

  /// Call after a purchase is saved. Never throws.
  Future<void> purchaseSaved({Duration delay = const Duration(milliseconds: 1500)}) async {
    try {
      final now = _now();
      final saves = (prefs.getInt(savesKey) ?? 0) + 1;
      await prefs.setInt(savesKey, saves);
      if (_date(firstSaveKey) == null) await prefs.setString(firstSaveKey, now.toIso8601String());
      if (!shouldAsk(saves: saves, firstSave: _date(firstSaveKey), askedAt: _date(askedKey), now: now)) return;
      if (!await source.isAvailable()) return;
      await prefs.setString(askedKey, now.toIso8601String());
      // Let the "Saved" toast and the item page settle before the card slides up.
      await Future<void>.delayed(delay);
      await source.request();
    } catch (_) {
      // A rating card is never worth an error.
    }
  }
}
