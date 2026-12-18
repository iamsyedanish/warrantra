// The rating card comes after a saved purchase, never on the first one (that
// moment asks for notifications), a day or more after the first save, and at
// most every 120 days.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:warrantra/app/review_prompt.dart';

class FakeReview implements ReviewSource {
  FakeReview({this.available = true});
  final bool available;
  int requests = 0;
  @override
  Future<bool> isAvailable() async => available;
  @override
  Future<void> request() async => requests++;
}

void main() {
  late SharedPreferences prefs;
  var now = DateTime(2026, 12, 18, 10);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime(2026, 12, 18, 10);
  });
  ReviewPrompt prompt(FakeReview f) => ReviewPrompt(prefs, f, clock: () => now);
  Future<void> save(ReviewPrompt p) => p.purchaseSaved(delay: Duration.zero);

  test('not on the first save, nor on a second save the same day', () async {
    final f = FakeReview(), p = prompt(f);
    await save(p);
    now = now.add(const Duration(hours: 3));
    await save(p);
    expect(f.requests, 0);
  });

  test('asks on a later save a day after the first, then not again for 120 days', () async {
    final f = FakeReview(), p = prompt(f);
    await save(p);
    now = now.add(const Duration(days: 1));
    await save(p);
    expect(f.requests, 1);
    now = now.add(const Duration(days: 30));
    await save(p);
    expect(f.requests, 1);
    now = now.add(const Duration(days: 90));
    await save(p);
    expect(f.requests, 2);
  });

  test('no card where the store has none, and it can ask later', () async {
    await save(prompt(FakeReview(available: false)));
    now = now.add(const Duration(days: 2));
    await save(prompt(FakeReview(available: false)));
    expect(prefs.getString(ReviewPrompt.askedKey), isNull);
    final f = FakeReview();
    await save(prompt(f));
    expect(f.requests, 1);
  });
}
