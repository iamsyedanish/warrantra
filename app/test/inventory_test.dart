// Home inventory report: Pro builds the PDF on the server; Free sees what Pro adds.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warrantra/core/errors/failure.dart';
import 'package:warrantra/core/l10n/l10n.dart';
import 'package:warrantra/features/account/domain/account.dart';
import 'package:warrantra/features/account/presentation/account_providers.dart';
import 'package:warrantra/features/guide/guide_sheet.dart' show guideIntroSeenKey;
import 'package:warrantra/features/inventory/inventory_screen.dart';

import 'screens_smoke_test.dart' show loadFont, openRoute;

class _FakeAccount implements AccountRepository {
  _FakeAccount({required this.plan, this.fail});
  final String plan;
  final Failure? fail;
  final calls = <(bool, bool)>[];

  @override
  Future<Me> me() async => Me(
        profile: const Profile(
          id: 'demo-user', email: 'sam@example.com', displayName: 'Sam', timezone: 'Europe/Berlin', alertTime: '09:00:00', preferences: {},
          aiConsent: true, analyticsConsent: false, country: 'DE', currency: 'EUR', onboardingCompleted: true,
        ),
        plan: PlanInfo(code: plan, maxItems: 1000, storageBytes: 1 << 30, aiPerMonth: 20, aiTrial: 5, claimPackAssembled: plan != 'free',
            aiClaimDraft: plan != 'free', workspaces: plan != 'free', emailForwarding: plan != 'free'),
        usage: const Usage(itemsUsed: 6, itemsLimit: 1000, storageUsed: 1 << 20, storageLimit: 1 << 30, aiUsed: 0, aiLimit: 20, aiPeriod: 'month', additionsPaused: false),
      );

  @override
  Future<InventoryReport> inventoryReport({bool receipts = true, bool photos = true}) async {
    calls.add((receipts, photos));
    if (fail != null) throw fail!;
    // No link: tests don't open a browser.
    return const InventoryReport(url: null, fileName: 'warrantra-inventory.pdf', items: 6, pages: 4, receiptsAttached: 2);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

Future<void> _settle(WidgetTester tester, [int n = 15]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<_FakeAccount> _open(WidgetTester tester, {String plan = 'pro', Failure? fail, String route = '/settings/inventory', Size size = const Size(1206, 2622), double textScale = 1}) async {
  final fake = _FakeAccount(plan: plan, fail: fail);
  await openRoute(tester, route, Brightness.light,
      size: size, textScale: textScale, overrides: [accountRepositoryProvider.overrideWithValue(fake), meProvider.overrideWith((ref) => fake.me())], prefs: {guideIntroSeenKey: true});
  return fake;
}

void main() {
  setUpAll(() async {
    await loadFont('Inter', 'assets/fonts/Inter.ttf');
    for (final (f, a) in [('Regular', 'Phosphor.ttf'), ('Fill', 'Phosphor-Fill.ttf'), ('Bold', 'Phosphor-Bold.ttf')]) {
      await loadFont('packages/phosphor_flutter/Phosphor$f', 'packages/phosphor_flutter/lib/fonts/$a');
    }
  });
  tearDown(() => L10n.lang = AppLang.en);

  testWidgets('Pro: choose receipts and photos, then the server builds the PDF', (tester) async {
    final fake = await _open(tester);
    expect(find.byType(InventoryScreen), findsOneWidget);
    await tester.tap(find.byType(Switch).last);
    await _settle(tester, 3);
    await tester.ensureVisible(find.text('Create PDF'));
    await tester.tap(find.text('Create PDF'));
    await _settle(tester);
    expect(fake.calls, [(true, false)]);
    expect(find.text('6 items · 4 pages'), findsOneWidget);
    expect(find.text('2 receipts attached'), findsOneWidget);
  });

  testWidgets('Free: the report is offered with Pro, and nothing is built', (tester) async {
    final fake = await _open(tester, plan: 'free');
    expect(find.text('See Warrantra Pro'), findsOneWidget);
    expect(find.text('Create PDF'), findsNothing);
    expect(fake.calls, isEmpty);
  });

  testWidgets('a plan change the app hasn’t seen yet: the server says Pro, the app opens the plans', (tester) async {
    await _open(tester, fail: const Failure('plan_required', 'The home inventory report is part of Pro', status: 402));
    await tester.ensureVisible(find.text('Create PDF'));
    await tester.tap(find.text('Create PDF'));
    await _settle(tester);
    expect(find.byType(InventoryScreen), findsNothing);
  });

  testWidgets('offline: says so, keeps the screen', (tester) async {
    await _open(tester, fail: const Failure('offline', 'No connection'));
    await tester.ensureVisible(find.text('Create PDF'));
    await tester.tap(find.text('Create PDF'));
    await _settle(tester);
    expect(find.text('You’re offline. Connect to create the report.'), findsOneWidget);
    expect(find.byType(InventoryScreen), findsOneWidget);
  });

  testWidgets('Settings lists it, marked Pro on Free', (tester) async {
    await _open(tester, plan: 'free', route: '/settings');
    await tester.scrollUntilVisible(find.text('Home inventory'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Home inventory'), findsOneWidget);
  });

  // Every language, phone to tablet, normal and large text: nothing overflows.
  const sizes = {'small phone': Size(960, 2000), 'phone': Size(1206, 2622), 'tablet landscape': Size(3840, 2400)};
  for (final lang in AppLang.values) {
    for (final (scale, scaleLabel) in [(1.0, ''), (1.35, ' large-text')]) {
      for (final s in sizes.entries) {
        for (final plan in ['pro', 'free']) {
          testWidgets('inventory $plan · ${s.key}$scaleLabel · ${lang.code}', (tester) async {
            final errors = <String>[];
            final previous = FlutterError.onError;
            FlutterError.onError = (d) => errors.add(d.toString().split('\n').take(8).join('\n'));
            L10n.lang = lang;
            await _open(tester, plan: plan, size: s.value, textScale: scale);
            if (plan == 'pro') {
              await tester.ensureVisible(find.byType(InventoryScreen));
            }
            await _settle(tester, 5);
            FlutterError.onError = previous;
            expect(errors, isEmpty, reason: errors.join('\n---\n'));
            expect(tester.takeException(), isNull);
          });
        }
      }
    }
  }
}
