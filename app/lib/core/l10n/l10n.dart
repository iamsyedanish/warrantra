/// App language: English (source), French and German.
///
/// Text is written in English in the code and translated where it is drawn
/// (see `text.dart`), so the same string works in code, tests and logs. Fixed
/// strings are looked up directly; strings with changing parts ("3 items",
/// "Return window ends in 5 days") match a template such as "{0} items".
library;

import 'package:flutter/widgets.dart';

import 'de.dart';
import 'fr.dart';

enum AppLang { en, fr, de }

extension AppLangX on AppLang {
  String get code => name;
  Locale get locale => Locale(name);

  /// Shown in the language picker, in its own language.
  String get label => switch (this) { AppLang.en => 'English', AppLang.fr => 'Français', AppLang.de => 'Deutsch' };
}

AppLang appLangFromCode(String? code) => switch ((code ?? '').toLowerCase().split(RegExp('[-_]')).first) {
      'fr' => AppLang.fr,
      'de' => AppLang.de,
      _ => AppLang.en,
    };

/// The language currently shown. Set by the app's language provider; read by [tr].
abstract final class L10n {
  static AppLang _lang = AppLang.en;
  static AppLang get lang => _lang;
  static set lang(AppLang v) {
    if (v == _lang) return;
    _lang = v;
    _cache.clear();
  }

  static final _cache = <String, String>{};
  static _Templates? _fr, _de;

  static Map<String, String> _table(AppLang l) => switch (l) { AppLang.fr => frStrings, AppLang.de => deStrings, AppLang.en => const {} };

  static _Templates _templates(AppLang l) => l == AppLang.fr ? (_fr ??= _Templates(frStrings)) : (_de ??= _Templates(deStrings));
}

/// [english] in the current language. Unknown text (names people typed,
/// numbers) comes back unchanged.
String tr(String english) {
  final lang = L10n._lang;
  if (lang == AppLang.en || english.isEmpty) return english;
  final hit = L10n._cache[english];
  if (hit != null) return hit;
  final table = L10n._table(lang);
  final out = table[english] ?? _trimmed(english, table) ?? L10n._templates(lang).match(english, table) ?? english;
  if (L10n._cache.length > 4000) L10n._cache.clear();
  return L10n._cache[english] = out;
}

/// Keeps leading/trailing spaces and a final full stop that the table doesn't have.
String? _trimmed(String s, Map<String, String> table) {
  final core = s.trim();
  if (core != s && table[core] != null) return s.replaceFirst(core, table[core]!);
  return null;
}

class _Templates {
  _Templates(Map<String, String> table) {
    for (final e in table.entries) {
      if (!e.key.contains('{')) continue;
      // Needs real words around the placeholders, or it would match anything.
      final literal = e.key.replaceAll(RegExp(r'\{\d+\}'), '');
      if (!RegExp(r'[A-Za-z]{2}').hasMatch(literal)) continue;
      final pattern = RegExp('^${e.key.split(RegExp(r'\{\d+\}')).map(RegExp.escape).join('(.*?)')}\$', dotAll: true);
      final order = RegExp(r'\{(\d+)\}').allMatches(e.key).map((m) => int.parse(m.group(1)!)).toList();
      _list.add((pattern, order, e.value, literal.length));
    }
    // Most specific first.
    _list.sort((a, b) => b.$4.compareTo(a.$4));
  }

  final _list = <(RegExp, List<int>, String, int)>[];

  String? match(String s, Map<String, String> table) {
    for (final (re, order, target, _) in _list) {
      final m = re.firstMatch(s);
      if (m == null) continue;
      final values = <int, String>{};
      for (var i = 0; i < order.length; i++) {
        final v = m.group(i + 1)!;
        // A part that is itself app text ("Most urgent") is translated too.
        values[order[i]] = table[v] ?? v;
      }
      return target.replaceAllMapped(RegExp(r'\{(\d+)\}'), (x) => values[int.parse(x.group(1)!)] ?? x.group(0)!);
    }
    return null;
  }
}
