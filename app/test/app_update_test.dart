// The "update available" prompt: when it shows, what each button does, the
// snooze, the manual check in Settings, and its layout at every size the app
// supports in English, French and German.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:warrantra/app/app_shell.dart';
import 'package:warrantra/app/app_update.dart';
import 'package:warrantra/core/l10n/l10n.dart';
import 'package:warrantra/core/widgets/buttons.dart';
import 'package:warrantra/features/guide/guide_sheet.dart' show guideIntroSeenKey;

import 'screens_smoke_test.dart' show loadFont, openRoute;

class FakeUpdates implements UpdateSource {
  FakeUpdates(this.info);
  UpdateCheck? info;
  final calls = <String>[];
  final _downloaded = StreamController<void>.broadcast();

  void finishDownload() => _downloaded.add(null);

  @override
  Future<UpdateCheck?> check() async {
    calls.add('check');
    return info;
  }
  @override
  Future<bool> startFlexible() async {
    calls.add('flexible');
    return true;
  }
  @override
  Future<bool> startImmediate() async {
    calls.add('immediate');
    return true;
  }
  @override
  Stream<void> get downloaded => _downloaded.stream;
  @override
  Future<void> install() async => calls.add('install');
  @override
  Future<void> openStore() async => calls.add('store');
}

const _available = UpdateCheck(available: true, versionCode: 34, flexibleAllowed: true, immediateAllowed: true);
const _important = UpdateCheck(available: true, versionCode: 34, priority: 5, flexibleAllowed: true, immediateAllowed: true);
const _upToDate = UpdateCheck(available: false);

Future<void> _settle(WidgetTester tester, [int n = 20]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<FakeUpdates> _open(WidgetTester tester, UpdateCheck? info, {Map<String, Object> prefs = const {}, Size size = const Size(1206, 2622), double textScale = 1, String route = '/home'}) async {
  final fake = FakeUpdates(info);
  await openRoute(tester, route, Brightness.light,
      size: size, textScale: textScale, overrides: [updateSourceProvider.overrideWithValue(fake)], prefs: {guideIntroSeenKey: true, ...prefs});
  await _settle(tester);
  return fake;
}

void main() {
  setUpAll(() async {
    await loadFont('Inter', 'assets/fonts/Inter.ttf');
    for (final (f, a) in [('Regular', 'Phosphor.ttf'), ('Fill', 'Phosphor-Fill.ttf'), ('Bold', 'Phosphor-Bold.ttf')]) {
      await loadFont('packages/phosphor_flutter/Phosphor$f', 'packages/phosphor_flutter/lib/fonts/$a');
    }
  });
  setUp(() {
    SharedPreferences.resetStatic();
    resetAppUpdateState();
  });
  tearDown(() => L10n.lang = AppLang.en);

  testWidgets('opening the app offers a new version; Update downloads it, then Restart installs it', (tester) async {
    final fake = await _open(tester, _available);
    expect(find.text('Update available'), findsOneWidget);
    await tester.tap(find.text('Update now'));
    await _settle(tester);
    expect(fake.calls, ['check', 'flexible']);
    expect(find.text('Update available'), findsNothing);
    expect(find.text('Downloading the update. You can keep using Warrantra.'), findsOneWidget);

    fake.finishDownload();
    await _settle(tester);
    expect(find.text('The update is ready. Restart Warrantra to finish.'), findsOneWidget);
    await tester.tap(find.text('Restart'));
    await _settle(tester, 5);
    expect(fake.calls.last, 'install');
  });

  testWidgets('nothing shows when the app is up to date, or when Play is unavailable', (tester) async {
    for (final info in [_upToDate, null]) {
      final fake = await _open(tester, info);
      expect(fake.calls, ['check']);
      expect(find.text('Update available'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('Later hides that version for a day; a newer version still shows', (tester) async {
    await _open(tester, _available);
    await tester.tap(find.text('Later'));
    await _settle(tester);
    expect(find.text('Update available'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    SharedPreferences.resetStatic();

    final snoozed = {'update.snoozed.34': DateTime.now().millisecondsSinceEpoch};
    await _open(tester, _available, prefs: snoozed);
    expect(find.text('Update available'), findsNothing, reason: 'snoozed today');
    await tester.pumpWidget(const SizedBox());

    await _open(tester, const UpdateCheck(available: true, versionCode: 35, flexibleAllowed: true), prefs: snoozed);
    expect(find.text('Update available'), findsOneWidget, reason: 'a newer version than the one put off');
    await tester.pumpWidget(const SizedBox());
    SharedPreferences.resetStatic();
    resetAppUpdateState();

    final old = {'update.snoozed.34': DateTime.now().subtract(const Duration(days: 2)).millisecondsSinceEpoch};
    await _open(tester, _available, prefs: old);
    expect(find.text('Update available'), findsOneWidget, reason: 'the snooze ran out');
  });

  testWidgets('an important update ignores the snooze and uses Play’s full-screen update', (tester) async {
    final fake = await _open(tester, _important, prefs: {'update.snoozed.34': DateTime.now().millisecondsSinceEpoch});
    expect(find.text('Important update'), findsOneWidget);
    await tester.tap(find.text('Update now'));
    await _settle(tester);
    expect(fake.calls, ['check', 'immediate']);
  });

  testWidgets('a download finished earlier just offers Restart', (tester) async {
    final fake = await _open(tester, const UpdateCheck(available: false, downloaded: true));
    expect(find.text('Update available'), findsNothing);
    expect(find.text('The update is ready. Restart Warrantra to finish.'), findsOneWidget);
    await tester.tap(find.text('Restart'));
    await _settle(tester, 5);
    expect(fake.calls.last, 'install');
  });

  testWidgets('Check for updates (Settings) says when the app is up to date, and offers one that was put off', (tester) async {
    Future<void> manualCheck() async {
      final shell = tester.element(find.byType(AppShell));
      unawaited(checkForAppUpdate(shell, shell as WidgetRef, manual: true));
      await _settle(tester, 5);
    }

    await _open(tester, _upToDate);
    await manualCheck();
    expect(find.text('You have the latest version.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    SharedPreferences.resetStatic();

    final fake = await _open(tester, _available, prefs: {'update.snoozed.34': DateTime.now().millisecondsSinceEpoch});
    expect(find.text('Update available'), findsNothing);
    await manualCheck();
    expect(find.text('Update available'), findsOneWidget, reason: 'asking yourself skips the snooze');
    expect(fake.calls, ['check', 'check']);
    await tester.tap(find.text('Later'));
    await _settle(tester, 5);
    await tester.pumpWidget(const SizedBox());
    SharedPreferences.resetStatic();

    await _open(tester, null);
    await manualCheck();
    expect(find.text('Updates come through Google Play. Open the Play Store to check.'), findsOneWidget);
  });

  const sizes = <String, Size>{
    'phone': Size(1206, 2622),
    'small phone': Size(960, 2000),
    'phone landscape': Size(2622, 1206),
    'tablet portrait': Size(2400, 3840),
    'tablet landscape': Size(3840, 2400),
  };
  for (final lang in AppLang.values) {
    for (final (scale, scaleLabel) in [(1.0, ''), (1.35, ' large-text')]) {
      for (final s in sizes.entries) {
        for (final info in [_available, _important]) {
          testWidgets('prompt${info.important ? ' (important)' : ''} · ${s.key}$scaleLabel · ${lang.code}', (tester) async {
            final errors = <String>[];
            final previous = FlutterError.onError;
            FlutterError.onError = (d) => errors.add(d.toString().split('\n').take(8).join('\n'));
            L10n.lang = lang;
            await _open(tester, info, size: s.value, textScale: scale);
            FlutterError.onError = previous;
            expect(errors, isEmpty, reason: errors.join('\n---\n'));
            expect(tester.takeException(), isNull);
            expect(find.byType(BottomSheet), findsOneWidget);
            if (s.key.startsWith('tablet')) {
              expect(tester.getSize(find.widgetWithText(WButton, 'Update now')).width, lessThanOrEqualTo(640));
            }
            await tester.pumpWidget(const SizedBox());
            await tester.pump(const Duration(seconds: 1));
          });
        }
      }
    }
  }
}
