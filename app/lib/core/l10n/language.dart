import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart' show WidgetsBinding, WidgetsBindingObserver;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../storage/secure_store.dart';
import 'l10n.dart';

/// "system" follows the phone; otherwise the person's choice.
class LanguageChoice {
  const LanguageChoice(this.choice);
  final String choice; // system | en | fr | de

  AppLang get lang => choice == 'system' ? phoneLang() : appLangFromCode(choice);

  /// Like Android: the first language in the phone's list that the app has.
  static AppLang phoneLang() {
    for (final l in PlatformDispatcher.instance.locales) {
      if (const {'en', 'fr', 'de'}.contains(l.languageCode)) return appLangFromCode(l.languageCode);
    }
    return AppLang.en;
  }
}

class LanguageController extends Notifier<LanguageChoice> {
  static const _key = 'app_language';

  @override
  LanguageChoice build() {
    // Follow the phone when its language changes while the app is open, on every screen.
    final watcher = _PhoneLanguageWatcher(refreshSystem);
    WidgetsBinding.instance.addObserver(watcher);
    ref.onDispose(() => WidgetsBinding.instance.removeObserver(watcher));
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

class _PhoneLanguageWatcher with WidgetsBindingObserver {
  _PhoneLanguageWatcher(this.onChange);
  final void Function() onChange;
  @override
  void didChangeLocales(List<dynamic>? locales) => onChange();
}

final languageProvider = NotifierProvider<LanguageController, LanguageChoice>(LanguageController.new);

/// The language in effect (what the app shows).
final appLangProvider = Provider<AppLang>((ref) => ref.watch(languageProvider).lang);
