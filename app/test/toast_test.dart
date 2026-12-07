// Toasts close by themselves, also those with a button ("Undo", "View"), so
// they never stay over the buttons at the bottom of a screen.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:warrantra/core/widgets/scaffold.dart';

void main() {
  for (final withButton in [false, true]) {
    testWidgets('a toast ${withButton ? 'with' : 'without'} a button goes away by itself', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showToast(context, 'Item deleted', actionLabel: withButton ? 'Undo' : null, onAction: withButton ? () {} : null),
              child: const Text('go'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Item deleted'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
      expect(find.text('Item deleted'), findsNothing);
    });
  }
}
