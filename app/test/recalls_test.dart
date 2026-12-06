// Safety recalls in the app: the Home card, the item banner, the recall
// screen and the person's answer ("mine", "not my model", "sorted").
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warrantra/core/l10n/l10n.dart';
import 'package:warrantra/features/guide/guide_sheet.dart' show guideIntroSeenKey;
import 'package:warrantra/features/recalls/domain/recalls.dart';
import 'package:warrantra/features/recalls/presentation/recall_screen.dart';
import 'package:warrantra/features/recalls/presentation/recalls_providers.dart';

import 'screens_smoke_test.dart' show loadFont, openRoute;

RecallMatch _match({String strength = 'model', String state = 'open', List<String> models = const ['SV22', 'SV47']}) => RecallMatch(
      id: 'rc1',
      itemId: 'dyson',
      itemName: 'Dyson V15 Detect',
      itemBrand: 'Dyson',
      itemModel: 'SV22',
      strength: strength,
      state: state,
      recall: Recall(
        source: 'cpsc',
        region: 'US',
        title: 'Dyson Recalls V15 Detect Cordless Vacuum Battery Packs Due to Fire and Burn Hazards; Sold Exclusively Online',
        publishedOn: '2026-11-30',
        models: models,
        hazard: 'The battery pack can overheat while charging, posing fire and burn hazards.',
        remedy: 'Stop charging the vacuum and contact Dyson for a free replacement battery pack.',
        url: 'https://www.cpsc.gov/Recalls',
      ),
    );

class _FakeRecalls implements RecallsRepository {
  _FakeRecalls(this.match);
  RecallMatch match;
  final decisions = <String>[];

  @override
  Future<List<RecallMatch>> list({String? itemId}) async =>
      (itemId == null || itemId == match.itemId) && (match.open || match.confirmed) ? [match] : const [];
  @override
  Future<RecallMatch> get(String id) async => match;
  @override
  Future<void> decide(String id, String state) async {
    decisions.add(state);
    match = RecallMatch(id: match.id, itemId: match.itemId, itemName: match.itemName, itemBrand: match.itemBrand,
        itemModel: match.itemModel, strength: match.strength, state: state, recall: match.recall);
  }
}

Future<void> _settle(WidgetTester tester, [int n = 15]) async {
  for (var i = 0; i < n; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<_FakeRecalls> _open(WidgetTester tester, String route, {RecallMatch? match, Size size = const Size(1206, 2622), double textScale = 1}) async {
  final fake = _FakeRecalls(match ?? _match());
  await openRoute(tester, route, Brightness.light,
      size: size, textScale: textScale, overrides: [recallsRepositoryProvider.overrideWithValue(fake)], prefs: {guideIntroSeenKey: true});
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

  testWidgets('Home puts the recall first and opens it', (tester) async {
    await _open(tester, '/home');
    final recall = find.text('Safety recall may affect this');
    expect(recall, findsOneWidget);
    // Above every deadline.
    expect(tester.getTopLeft(recall).dy, lessThan(tester.getTopLeft(find.text('Return window ends tomorrow')).dy));
    await tester.tap(recall);
    await _settle(tester);
    expect(find.byType(RecallScreen), findsOneWidget);
  });

  testWidgets('the recall screen shows the notice: models, hazard, what to do, who issued it', (tester) async {
    await _open(tester, '/recalls/rc1');
    expect(find.textContaining('Dyson Recalls V15 Detect'), findsOneWidget);
    expect(find.text('SV22\nSV47'), findsOneWidget);
    expect(find.textContaining('overheat while charging'), findsOneWidget);
    expect(find.textContaining('free replacement battery pack'), findsOneWidget);
    expect(find.textContaining('US Consumer Product Safety Commission'), findsOneWidget);
    expect(find.text('The model number on your item matches this notice. Check that yours is affected.'), findsOneWidget);
    expect(find.text('Open the official notice'), findsOneWidget);
  });

  testWidgets('"Yes, this is mine" keeps it, with the next step offered', (tester) async {
    final fake = await _open(tester, '/recalls/rc1');
    await tester.ensureVisible(find.text('Yes, this is mine'));
    await tester.tap(find.text('Yes, this is mine'));
    await _settle(tester);
    expect(fake.decisions, ['mine']);
    expect(find.text('Sorted: repaired, replaced or refunded'), findsOneWidget);
    expect(find.text('Not mine after all'), findsOneWidget);
  });

  testWidgets('"Not my model" dismisses it, and Home no longer shows it', (tester) async {
    final fake = await _open(tester, '/home');
    await tester.tap(find.text('Safety recall may affect this'));
    await _settle(tester);
    await tester.ensureVisible(find.text('Not my model'));
    await tester.tap(find.text('Not my model'));
    await _settle(tester);
    expect(fake.decisions, ['not_mine']);
    expect(find.byType(RecallScreen), findsNothing);
    expect(find.text('Got it. This recall won’t show for this item again.'), findsOneWidget);
  });

  testWidgets('a recall answered earlier says so, and can be shown again', (tester) async {
    final fake = await _open(tester, '/recalls/rc1', match: _match(state: 'not_mine'));
    expect(find.textContaining('isn’t your model'), findsOneWidget);
    expect(find.text('Yes, this is mine'), findsNothing);
    await tester.ensureVisible(find.text('Show it again'));
    await tester.tap(find.text('Show it again'));
    await _settle(tester);
    expect(fake.decisions, ['open']);
    expect(find.text('Yes, this is mine'), findsOneWidget);
  });

  testWidgets('a brand-only match asks to compare the model', (tester) async {
    await _open(tester, '/recalls/rc1', match: _match(strength: 'name', models: const []));
    expect(find.textContaining('the model isn’t confirmed'), findsOneWidget);
    expect(find.textContaining('doesn’t list model numbers'), findsOneWidget);
  });

  testWidgets('the item shows a recall banner that opens the notice', (tester) async {
    await _open(tester, '/items/dyson');
    expect(find.text('Safety recall may affect this'), findsOneWidget);
    await tester.tap(find.text('See the hazard and what to do'));
    await _settle(tester);
    expect(find.byType(RecallScreen), findsOneWidget);
  });

  testWidgets('items no recall matches show no banner', (tester) async {
    await _open(tester, '/items/airpods');
    expect(find.text('Safety recall may affect this'), findsNothing);
  });

  // Every language, phone to tablet, normal and large text: nothing overflows.
  const sizes = {'small phone': Size(960, 2000), 'phone': Size(1206, 2622), 'tablet landscape': Size(3840, 2400)};
  for (final lang in AppLang.values) {
    for (final (scale, scaleLabel) in [(1.0, ''), (1.35, ' large-text')]) {
      for (final s in sizes.entries) {
        for (final route in ['/recalls/rc1', '/recalls/sorted', '/items/dyson', '/home']) {
          testWidgets('$route · ${s.key}$scaleLabel · ${lang.code}', (tester) async {
            final errors = <String>[];
            final previous = FlutterError.onError;
            FlutterError.onError = (d) => errors.add(d.toString().split('\n').take(8).join('\n'));
            L10n.lang = lang;
            await _open(tester, route == '/recalls/sorted' ? '/recalls/rc1' : route,
                match: route == '/recalls/sorted' ? _match(state: 'resolved') : null, size: s.value, textScale: scale);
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
