import 'dart:ui' show PlatformDispatcher;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../storage/secure_store.dart';
import 'l10n.dart';

/// "system" follows the phone; otherwise the person's choice.
class LanguageChoice {
  const LanguageChoice(this.choice);
  final String choice; // system | en | fr | de

  AppLang get lang => choice == 'system' ? appLangFromCode(PlatformDispatcher.instance.locale.languageCode) : appLangFromCode(choice);
}

class LanguageController extends Notifier<LanguageChoice> {
  static const _key = 'app_language';

  @override
  LanguageChoice build() {
    final saved = ref.read(sharedPrefsProvider).getString(_key) ?? 'system';
    final c = LanguageChoice(saved);
    _apply(c.lang);
    return c;
  }

  void set(String choice) {
    ref.read(sharedPrefsProvider).setString(_key, choice);
    final c = LanguageChoice(choice);
    _apply(c.lang);
    state = c;
  }

  /// The phone's language changed while the app was open.
  void refreshSystem() {
    if (state.choice != 'system') return;
    final c = LanguageChoice('system');
    if (c.lang == L10n.lang) return;
    _apply(c.lang);
    state = c;
  }

  static void _apply(AppLang l) {
    L10n.lang = l;
    Intl.defaultLocale = switch (l) { AppLang.fr => 'fr', AppLang.de => 'de', AppLang.en => 'en' };
  }
}

final languageProvider = NotifierProvider<LanguageController, LanguageChoice>(LanguageController.new);

/// The language in effect (what the app shows).
final appLangProvider = Provider<AppLang>((ref) => ref.watch(languageProvider).lang);
