// Screen readers read an item card as its text only. The coverage bar's bare
// value used to come first ("0, BOSCH Bosch Cordless Drill…").
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warrantra/core/theme/app_theme.dart';
import 'package:warrantra/features/items/domain/items.dart';
import 'package:warrantra/features/items/presentation/items_screen.dart';

void main() {
  testWidgets('the coverage bar adds no value to the card label', (tester) async {
    final handle = tester.ensureSemantics();
    final today = DateTime.now();
    String d(DateTime t) => t.toIso8601String().substring(0, 10);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(
        body: ItemCard(ItemSummary(
          id: 'i1',
          name: 'Bosch Cordless Drill',
          brand: 'Bosch',
          purchaseDate: d(today),
          nearestCoverageEnd: d(today.add(const Duration(days: 730))),
          coverageCount: 1,
        )),
      ),
    ));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^BOSCH')), findsOneWidget);
    final values = <String>[];
    void walk(SemanticsNode n) {
      final v = n.getSemanticsData().value;
      if (v.isNotEmpty) values.add(v);
      n.visitChildren((c) { walk(c); return true; });
    }
    walk(tester.getSemantics(find.byType(ItemCard)));
    expect(values, isEmpty);
    handle.dispose();
  });
}
