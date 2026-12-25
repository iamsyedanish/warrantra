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
  final out = _lookup(english, lang) ?? english;
  if (L10n._cache.length > 4000) L10n._cache.clear();
  return L10n._cache[english] = out;
}

/// [template] in the current language with {0}, {1}… replaced by [values].
/// For lines built around a name ("Dyson registration"), which [tr] can't tell
/// apart from text people typed. Pass values that are app text through [tr] first.
String trf(String template, List<Object> values) =>
    tr(template).replaceAllMapped(RegExp(r'\{(\d+)\}'), (m) => '${values[int.parse(m[1]!)]}');

String? _lookup(String s, AppLang lang) {
  final table = L10n._table(lang);
  final exact = table[s] ?? _trimmed(s, table);
  if (exact != null) return exact;
  // Joined lines are translated part by part before any template sees the whole line.
  if (s.contains(' · ')) {
    final parts = _segments(s, lang);
    if (parts != null) return parts;
  }
  return L10n._templates(lang).match(s, table) ?? _upper(s, lang);
}

/// Labels the app shows in capitals ("RECENT PURCHASES") from sentence-case text.
String? _upper(String s, AppLang lang) {
  if (!RegExp('[A-Z]{2}').hasMatch(s) || s != s.toUpperCase()) return null;
  final t = L10n._templates(lang);
  final hit = t.upper[s] ?? t.upperMatch(s);
  return hit?.toUpperCase();
}

/// "Sony TV · Mon, Nov 30 · Request the return by this date": each part on its own.
String? _segments(String s, AppLang lang) {
  if (!s.contains(' · ')) return null;
  var changed = false;
  final parts = s.split(' · ').map((p) {
    final t = p.contains(' · ') ? null : _lookup(p, lang);
    if (t != null && t != p) changed = true;
    return t ?? p;
  }).toList();
  return changed ? parts.join(' · ') : null;
}

/// Keeps leading/trailing spaces and a final full stop that the table doesn't have.
String? _trimmed(String s, Map<String, String> table) {
  final core = s.trim();
  if (core != s && table[core] != null) return s.replaceFirst(core, table[core]!);
  return null;
}

class _Templates {
  _Templates(this._table) {
    final table = _table;
    for (final e in table.entries) {
      upper.putIfAbsent(e.key.toUpperCase(), () => e.value);
      if (!e.key.contains('{')) continue;
      // Needs real words around the placeholders, or it would match anything.
      final literal = e.key.replaceAll(RegExp(r'\{\d+\}'), '');
      if (!RegExp(r'[A-Za-z]{2}').hasMatch(literal)) continue;
      final pattern = RegExp('^${e.key.split(RegExp(r'\{\d+\}')).map(RegExp.escape).join('(.*?)')}\$', dotAll: true);
      final order = RegExp(r'\{(\d+)\}').allMatches(e.key).map((m) => int.parse(m.group(1)!)).toList();
      // Short templates ("{0} of {1}") only apply to counts and dates, never to names like "Lord of the Rings".
      final short = literal.trim().split(RegExp(r'\s+')).length <= 2 && literal == literal.toLowerCase();
      _list.add((pattern, order, e.value, literal.length, short));
    }
    // Most specific first.
    _list.sort((a, b) => b.$4.compareTo(a.$4));
  }

  final Map<String, String> _table;
  final _list = <(RegExp, List<int>, String, int, bool)>[];

  /// Upper-cased keys, for labels drawn in capitals.
  final upper = <String, String>{};

  String? upperMatch(String s) {
    for (final (re, order, target, _, short) in _list) {
      final m = RegExp(re.pattern.toUpperCase().replaceAll('(.*?)', '(.*?)'), dotAll: true).firstMatch(s);
      if (m == null) continue;
      return _fill(m, order, target, short);
    }
    return null;
  }

  String? _fill(RegExpMatch m, List<int> order, String target, bool short) {
    final values = <int, String>{};
    var digits = false;
    for (var i = 0; i < order.length; i++) {
      final v = m.group(i + 1)!;
      if (RegExp(r'\d').hasMatch(v)) digits = true;
      values[order[i]] = _table[v] ?? v;
    }
    if (short && !digits) return null;
    return target.replaceAllMapped(RegExp(r'\{(\d+)\}'), (x) => values[int.parse(x.group(1)!)] ?? x.group(0)!);
  }

  String? match(String s, Map<String, String> table) {
    for (final (re, order, target, _, short) in _list) {
      final m = re.firstMatch(s);
      if (m == null) continue;
      // A part that is itself app text ("Most urgent") is translated too (see _fill).
      final out = _fill(m, order, target, short);
      if (out != null) return out;
    }
    return null;
  }
}
