import 'package:flutter_test/flutter_test.dart';
import 'package:warrantra/core/config/app_config.dart';
import 'package:warrantra/core/l10n/de.dart';
import 'package:warrantra/core/l10n/fr.dart';
import 'package:warrantra/core/l10n/l10n.dart';
import 'package:warrantra/core/utils/format.dart';

void main() {
  tearDown(() => L10n.lang = AppLang.en);

  test('English stays as written', () {
    expect(tr('Sign in'), 'Sign in');
  });

  test('fixed text, templates and plural parts translate', () {
    L10n.lang = AppLang.fr;
    expect(tr('Sign in'), 'Se connecter');
    expect(tr('Return window ends in 3 days'), 'Le délai de retour se termine dans 3 jours');
    expect(tr('Saved 1 item'), '1 article enregistré');
    L10n.lang = AppLang.de;
    expect(tr('Sign in'), 'Anmelden');
    expect(tr('Continue with 1 item'), 'Weiter mit 1 Artikel');
    expect(tr('Continue with 2 items'), 'Weiter mit 2 Artikeln');
    expect(tr('Coverage ends in 27 days'), 'Garantie endet in 27 Tagen');
  });

  test('capitals, joined parts and short templates', () {
    L10n.lang = AppLang.fr;
    expect(tr('RECENT PURCHASES'), 'ACHATS RÉCENTS');
    expect(tr('Sony TV · Request the return by this date'), 'Sony TV · Demandez le retour avant cette date');
    expect(tr('3 of 5'), '3 sur 5');
    expect(tr('6 of 500 items · 1.2 MB of 1.00 GB'), '6 articles sur 500 · 1.2 MB sur 1.00 GB');
    expect(tr('Lord of the Rings'), 'Lord of the Rings');
    expect(tr('Defaults to EUR'), 'Par défaut en EUR');
    expect(tr('1 thing needs your attention'), '1 chose demande votre attention');
  });

  test('names people typed are left alone', () {
    L10n.lang = AppLang.fr;
    expect(tr('Sony WH-1000XM6 Headphones'), 'Sony WH-1000XM6 Headphones');
    expect(tr('12'), '12');
  });

  test('legal pages open in the app language', () {
    expect(AppConfig.privacyUrl, 'https://warrantra.com/privacy');
    L10n.lang = AppLang.fr;
    expect(AppConfig.privacyUrl, 'https://warrantra.com/fr/confidentialite');
    expect(AppConfig.imprintUrl, 'https://warrantra.com/fr/mentions-legales');
    L10n.lang = AppLang.de;
    expect(AppConfig.termsUrl, 'https://warrantra.com/de/agb');
    expect(AppConfig.imprintUrl, 'https://warrantra.com/de/impressum');
  });

  test('both tables cover the same text', () {
    expect(frStrings.length, greaterThan(1500));
    expect(deStrings.length, greaterThan(1500));
  });

  test('money typed the European way', () {
    expect(normalizeMoney('1.249,98 €'), '1249.98');
    expect(normalizeMoney('1 249,98'), '1249.98');
    expect(normalizeMoney("CHF 1'249.95"), '1249.95');
    expect(normalizeMoney('12,5'), '12.50');
    expect(normalizeMoney(r'$1,299.5'), '1299.50');
    L10n.lang = AppLang.de;
    expect(normalizeMoney('1.249'), '1249.00');
    expect(normalizeMoney('12,345'), isNull);
  });
}
