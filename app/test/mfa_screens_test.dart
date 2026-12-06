// Two-factor screens at every size the app supports: phone, small phone,
// large text, tablet portrait, tablet landscape and phone landscape, in
// English and French. Fails on any overflow or layout error.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warrantra/core/l10n/l10n.dart';
import 'package:warrantra/core/router/app_router.dart';
import 'package:warrantra/core/widgets/buttons.dart';
import 'package:warrantra/features/auth/domain/auth_repository.dart';
import 'package:warrantra/features/auth/presentation/mfa_screens.dart';

import 'screens_smoke_test.dart' show loadFont, openRoute;

// A real-shaped QR (what Supabase sends): an SVG document with an XML prologue.
const _qr = '<?xml version="1.0"?>\n<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 29 29" width="196" height="196">'
    '<rect width="29" height="29" fill="#fff"/><path d="M0 0h7v7H0zM22 0h7v7h-7zM0 22h7v7H0z" fill="#000"/></svg>';
const _enrollment = MfaEnrollment(factorId: 'f1', qrSvg: _qr, secret: 'JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP', uri: 'otpauth://totp/Warrantra:a@example.com?secret=X&issuer=Warrantra');
const _codes = ['A2C4E-6G7H9', 'KMNPQ-RTUVW', 'XYZ23-4679A', 'CDEFG-HJKMN', 'PQRTU-VWXYZ', '23467-9ACDE', 'FGHJK-MNPQR', 'TUVWX-YZ234', '679AC-DEFGH', 'JKMNP-QRTUV'];

void main() {
  setUpAll(() async {
    await loadFont('Inter', 'assets/fonts/Inter.ttf');
    for (final (f, a) in [('Regular', 'Phosphor.ttf'), ('Fill', 'Phosphor-Fill.ttf'), ('Bold', 'Phosphor-Bold.ttf')]) {
      await loadFont('packages/phosphor_flutter/Phosphor$f', 'packages/phosphor_flutter/lib/fonts/$a');
    }
  });
  tearDown(() => L10n.lang = AppLang.en);

  const sizes = <String, Size>{
    'phone': Size(1206, 2622),
    'small phone': Size(960, 2000),
    'phone landscape': Size(2622, 1206),
    'tablet portrait': Size(2400, 3840),
    'tablet landscape': Size(3840, 2400),
  };
  final screens = <String, Widget Function()>{
    'code': () => const MfaCodeScreen(),
    'setup': () => const MfaSetupScreen(enrollment: _enrollment),
    'backup codes': () => const BackupCodesScreen(codes: _codes, afterSetup: true),
  };

  for (final lang in [AppLang.en, AppLang.fr]) {
    for (final (scale, scaleLabel) in [(1.0, ''), (1.35, ' large-text')]) {
      for (final s in sizes.entries) {
        for (final w in screens.entries) {
          testWidgets('${w.key} · ${s.key}$scaleLabel · ${lang.code}', (tester) async {
            final errors = <String>[];
            final previous = FlutterError.onError;
            FlutterError.onError = (d) => errors.add(d.toString().split('\n').take(8).join('\n'));
            await openRoute(tester, '/settings', Brightness.light, textScale: scale, size: s.value);
            L10n.lang = lang;
            rootNavigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => w.value()));
            for (var i = 0; i < 10; i++) {
              await tester.pump(const Duration(milliseconds: 100));
            }
            FlutterError.onError = previous;
            expect(errors, isEmpty, reason: errors.join('\n---\n'));
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox());
            await tester.pump(const Duration(seconds: 1));
          });
        }
      }
    }
  }

  testWidgets('setup shows the QR beside the steps on a tablet and above the code on a phone', (tester) async {
    Future<(Offset, Offset)> layout(Size size) async {
      await openRoute(tester, '/settings', Brightness.light, size: size);
      rootNavigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const MfaSetupScreen(enrollment: _enrollment)));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final qr = tester.getTopLeft(find.bySemanticsLabel('QR code for your authenticator app'));
      final step = tester.getTopLeft(find.text('Add Warrantra to your authenticator app'));
      await tester.pumpWidget(const SizedBox());
      return (qr, step);
    }

    final (tqr, tstep) = await layout(const Size(3840, 2400));
    expect(tqr.dx, lessThan(tstep.dx), reason: 'tablet: QR on the left of the steps');
    final (pqr, pstep) = await layout(const Size(1206, 2622));
    expect(pqr.dy, greaterThan(pstep.dy), reason: 'phone: QR below step 1');
  });

  testWidgets('backup codes need the tick before Done', (tester) async {
    await openRoute(tester, '/settings', Brightness.light);
    rootNavigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const BackupCodesScreen(codes: _codes, afterSetup: true)));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    for (final c in _codes) {
      expect(find.text(c), findsOneWidget);
    }
    WButton done() => tester.widget<WButton>(find.widgetWithText(WButton, 'Done'));
    expect(done().onPressed, isNull);
    await tester.tap(find.text('I saved these codes somewhere safe'));
    await tester.pump();
    expect(done().onPressed, isNotNull);
  });

  testWidgets('Settings → Two-factor shows Off and a setup button (demo)', (tester) async {
    await openRoute(tester, '/settings/two-factor', Brightness.light);
    expect(find.text('Set up two-factor authentication'), findsOneWidget);
    expect(find.text('Off'), findsWidgets);
  });

  test('ProviderScope import kept for analyzer', () => expect(ProviderScope, isNotNull));
}
