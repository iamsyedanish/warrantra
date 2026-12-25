// The item, return, review, vault, household and claim screens in French and
// German: opens the real screens with demo data and checks that lines built
// from parts ("24-month manufacturer coverage") come out fully translated.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:warrantra/core/l10n/l10n.dart';
import 'package:warrantra/core/utils/format.dart';
import 'package:warrantra/features/account/presentation/account_providers.dart';
import 'package:warrantra/features/guide/guide_sheet.dart' show guideIntroSeenKey;
import 'package:warrantra/features/items/domain/items.dart';
import 'package:warrantra/features/items/presentation/item_ui.dart';
import 'package:warrantra/features/offline/offline_screen.dart';
import 'package:warrantra/main.dart';

import 'screens_smoke_test.dart' show openRoute;

/// English words that only appear when a line, or part of one, was missed.
/// Item names, stores and file names in the demo data are not in this list.
final _english = RegExp(
  r'\b(manufacturer|retailer|coverage|purchase|purchased|delivery|counted from|start the return|window open|inclusive|'
  r'items?|shared items?|pages?|pp|added|joined|you|days?|months?|years?|\d+-(year|month|day)|left|of \d+|this month|'
  r'step|search|amount|item name|starts|ends|added|appliances|electronics|kitchen|KB of|\d\.\d+ (MB|GB))\b',
  caseSensitive: false,
);

/// Demo content that is English in every language (names, files, notes).
final _demoContent = RegExp(r'\.(pdf|jpe?g|png)|Rivera|“|Drum clean|line down|LG |Best Buy|Dyson', caseSensitive: false);

Iterable<String> _shown(WidgetTester t) sync* {
  for (final e in find.byType(RichText).evaluate()) {
    yield (e.widget as RichText).text.toPlainText();
  }
  for (final e in find.byType(TextField).evaluate()) {
    final hint = (e.widget as TextField).decoration?.hintText;
    if (hint != null) yield hint;
  }
}

/// The account also writes the offline plan to a file, which needs real time.
Future<void> _loadAccount(WidgetTester t) async {
  final container = ProviderScope.containerOf(t.element(find.byType(WarrantraApp)));
  for (var i = 0; i < 40 && !container.read(meProvider).hasValue; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await t.pump(const Duration(milliseconds: 25));
  }
  expect(container.read(meProvider).hasValue, isTrue, reason: 'the demo account did not load');
  await t.pump(const Duration(seconds: 1)); // also lets the demo account save the language
}

void main() {
  setUpAll(() async => initializeDateFormatting());
  tearDown(() {
    L10n.lang = AppLang.en;
    Intl.defaultLocale = null;
  });

  // Text that must be on the screen, per language.
  const screens = <String, Map<String, List<String>>>{
    '/items': {
      'fr': ['Rechercher par nom, marque, modèle ou magasin'],
      'de': ['Nach Name, Marke, Modell oder Geschäft suchen'],
    },
    '/items/airpods': {
      'fr': ['Garantie fabricant de 12 mois', 'Durée · 12 mois à partir de l’achat', 'à compter de l’achat', 'retour à lancer au plus tard le'],
      'de': ['12 Monate Herstellergarantie', 'Dauer · 12 Monate ab Kauf', 'gerechnet ab Kauf', 'Rückgabe starten bis'],
    },
    '/items/airpods/return/r1': {
      'fr': ['Délai en cours', 'Retour à lancer au plus tard le', '1 jour restant · inclus', 'jours à partir de l’achat'],
      'de': ['Frist läuft', 'Rückgabe starten bis', 'Noch 1 Tag · inklusive', '-Tage-Frist ab Kauf'],
    },
    '/capture/review/scan1': {'fr': ['Date de livraison : date non vérifiable'], 'de': ['Lieferdatum: Datum nicht überprüfbar']},
    '/vault': {'fr': [' p.', ' Mo'], 'de': [' S.', ' MB']},
    '/vault/doc-airpods': {'fr': ['ajouté le'], 'de': ['hinzugefügt am']},
    '/household': {'fr': ['1 article partagé', '(vous)'], 'de': ['1 geteilter Artikel', '(Sie)']},
    '/claims/new?item=tv': {'fr': ['Étape 1 sur 4'], 'de': ['Schritt 1 von 4']},
    '/settings': {'fr': [' h '], 'de': [' Uhr']},
  };

  for (final MapEntry(key: route, value: expected) in screens.entries) {
    for (final lang in ['fr', 'de']) {
      testWidgets('$lang $route', (tester) async {
        await openRoute(tester, route, Brightness.light, size: const Size(1206, 9000), prefs: {'app_language': lang, guideIntroSeenKey: true});
        await _loadAccount(tester);
        final shown = _shown(tester).toList();
        for (final want in expected[lang]!) {
          expect(shown.any((s) => s.contains(want)), isTrue, reason: '"$want" not on $route:\n${shown.join('\n')}');
        }
        final missed = shown.where((s) => _english.hasMatch(s) && !_demoContent.hasMatch(s)).toList();
        // "1 page" and "3 pages" are the same words in French.
        if (lang == 'fr') missed.removeWhere((s) => !_english.hasMatch(s.replaceAll(RegExp(r'\d+ pages?'), '')));
        expect(missed, isEmpty);
      });
    }
  }

  Map<String, (String, String)> cases() => {
        '24-month extended coverage': ('Garantie étendue de 24 mois', '24 Monate Garantieverlängerung'),
        '1-month retailer coverage': ('Garantie vendeur de 1 mois', '1 Monat Händlergarantie'),
        'Manufacturer coverage · terms unknown': ('Garantie fabricant · conditions inconnues', 'Herstellergarantie · Bedingungen unbekannt'),
        '2-year coverage': ('Garantie 2 ans', '2 Jahre Garantie'),
        '1-year coverage + 2 more': ('Garantie 1 an + 2 de plus', '1 Jahr Garantie + 2 weitere'),
        '18-month coverage': ('Garantie 18 mois', '18 Monate Garantie'),
        '30-day window from delivery': ('Délai de 30 jours à partir de la livraison', '30-Tage-Frist ab Lieferung'),
        '1 page': ('1 page', '1 Seite'),
        '1 pp': ('1 p.', '1 S.'),
        '24 pp': ('24 p.', '24 S.'),
        '1 shared item': ('1 article partagé', '1 geteilter Artikel'),
        '3 shared items': ('3 articles partagés', '3 geteilte Artikel'),
        '4 of 5 items': ('4 articles sur 5', '4 von 5 Artikeln'),
        '4 of 5 items on Free': ('4 articles sur 5 avec l’offre gratuite', '4 von 5 Artikeln im kostenlosen Tarif'),
        'Registration due in 5 days': ('Enregistrement à faire dans 5 jours', 'Registrierung in 5 Tagen fällig'),
        'Registered with Dyson': ('Enregistré auprès de Dyson', 'Bei Dyson registriert'),
        'Every 3 months': ('Tous les 3 mois', 'Alle 3 Monate'),
        'Offline · 3 changes saved on this phone': ('Hors ligne · 3 modifications enregistrées sur ce téléphone', 'Offline · 3 Änderungen auf diesem Telefon gespeichert'),
        "3 changes couldn't be saved · Review": ('3 modifications non enregistrées · Vérifier', '3 Änderungen nicht gespeichert · Prüfen'),
      };

  test('lines built from parts', () {
    for (final MapEntry(key: en, value: (fr, de)) in cases().entries) {
      expect(tr(en), en);
      L10n.lang = AppLang.fr;
      expect(tr(en), fr);
      L10n.lang = AppLang.de;
      expect(tr(en), de);
      L10n.lang = AppLang.en;
    }
  });

  test('categories: the Home category is not the Home tab', () {
    expect(categoryLabel('Home'), 'Home');
    L10n.lang = AppLang.fr;
    expect((categoryLabel('Home'), tr('Home')), ('Maison', 'Accueil'));
    L10n.lang = AppLang.de;
    expect((categoryLabel('Home'), tr('Home')), ('Haus & Wohnen', 'Start'));
    expect(categoryLabel('Something new'), 'Something new');
  });

  test('timeline lines from the server', () {
    String line(String kind, String label) => timelineLabel(TimelineEvent(kind: kind, label: label));
    expect(line('purchased', 'Purchased at Best Buy'), 'Purchased at Best Buy');
    L10n.lang = AppLang.fr;
    expect(line('purchased', 'Purchased at Best Buy'), 'Acheté chez Best Buy');
    expect(line('coverage_start', 'Sony coverage starts'), 'Début de la garantie : Sony');
    L10n.lang = AppLang.de;
    expect(line('coverage_end', 'Manufacturer coverage ends'), 'Garantieende: Hersteller');
    expect(line('document_added', 'Receipt added'), 'Beleg hinzugefügt');
    expect(line('service', 'Repair — Bosch'), 'Reparatur — Bosch');
  });

  test('amounts, sizes and times follow the language', () {
    expect((moneyInput('349.00'), fmtBytes(6 * 1024 * 1024), fmtClock(21, 5)), ('349.00', '6.0 MB', '9:05 PM'));
    L10n.lang = AppLang.fr;
    expect((moneyInput('349.00'), fmtBytes(6 * 1024 * 1024), fmtClock(21, 5)), ('349,00', '6,0 Mo', '21 h 05'));
    L10n.lang = AppLang.de;
    expect((moneyInput('1249.98'), fmtBytes(6 * 1024 * 1024), fmtClock(21, 5)), ('1249,98', '6,0 MB', '21:05 Uhr'));
    // What the field shows is saved as the same amount.
    for (final a in ['349.00', '1249.98', '12', '0.50']) {
      expect(normalizeMoney(moneyInput(a)), normalizeMoney(a.contains('.') ? a : '$a.00'));
    }
    expect(moneyInput(null), '');
  });

  test('saved-at times read right after "Saved"', () {
    final old = DateTime(2025, 1, 3, 9);
    L10n.lang = AppLang.fr;
    Intl.defaultLocale = 'fr';
    expect(tr('Saved ${savedAtLabel(old)}'), 'Enregistré le 3 janv. à 9 h 00');
    L10n.lang = AppLang.de;
    Intl.defaultLocale = 'de';
    expect(tr('Offline · showing your copy saved ${savedAtLabel(old)}'), 'Offline · Ihre Kopie, gespeichert am 3. Jan. um 9:00 Uhr');
  });
}
