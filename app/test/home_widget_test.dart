// The home-screen widget's snapshot: what it lists, in which order and words,
// and which screens a tapped row may open.
import 'package:flutter_test/flutter_test.dart';
import 'package:warrantra/core/l10n/l10n.dart';
import 'package:warrantra/core/widget/home_widget.dart';
import 'package:warrantra/features/home/domain/action_center.dart';

ActionItem _a(String kind, {int? days, String? item = 'i1', String? source = 's1', String name = 'Thing'}) => ActionItem(
      kind: kind, priority: 1, itemId: item, itemName: name, sourceId: source, title: kind,
      daysLeft: days, dueDate: days == null ? null : DateTime.utc(2026, 12, 6).add(Duration(days: days)).toIso8601String().substring(0, 10),
    );

ActionCenter _center(List<ActionItem> actions, {List<ActionItem> missing = const []}) =>
    ActionCenter(title: 'Today', empty: false, actions: actions, missing: missing);

void main() {
  tearDown(() => L10n.lang = AppLang.en);

  test('recalls first, then the soonest deadline; to-dos without a date stay in the app', () {
    final s = HomeWidget.snapshot(_center([
      _a('coverage_ending', days: 40, name: 'Dishwasher'),
      _a('return_deadline', days: 1, name: 'AirPods'),
      _a('missing_receipt', name: 'Chair'),
      _a('recall', item: 'i9', source: 'm1', name: 'Toy car'),
      _a('registration_deadline', days: 12, name: 'Drill'),
    ]));
    final items = (s['items']! as List).cast<Map<String, Object?>>();
    expect(items.map((i) => i['name']), ['Toy car', 'AirPods', 'Drill', 'Dishwasher']);
    expect(items.first, containsPair('recall', true));
    expect(items.first['due'], isNull);
    expect(items[1]['due'], '2026-12-07');
  });

  test('each row opens its own screen', () {
    final items = (HomeWidget.snapshot(_center([
      _a('recall', source: 'm1'),
      _a('return_deadline', days: 2, item: 'i2', source: 'r2'),
      _a('registration_deadline', days: 3, item: 'i3', source: 'g3'),
      _a('coverage_ending', days: 4, item: 'i4'),
      _a('claim_follow_up', days: 5, source: 'c5'),
    ]))['items']! as List).cast<Map<String, Object?>>();
    expect(items.map((i) => i['route']), ['/recalls/m1', '/items/i2/return/r2', '/items/i3/registration/g3', '/items/i4', '/claims/c5']);
  });

  test('something overdue on the app’s list stays on the widget; a deadline that passes later drops off', () {
    final items = (HomeWidget.snapshot(_center([_a('claim_follow_up', days: -2, source: 'c1'), _a('return_deadline', days: 3)]))['items']! as List)
        .cast<Map<String, Object?>>();
    expect(items.first['overdue_ok'], true);
    expect(items.last['overdue_ok'], false);
  });

  test('words in the app’s language', () {
    L10n.lang = AppLang.de;
    final s = HomeWidget.snapshot(_center([_a('return_deadline', days: 3)]));
    final labels = s['labels']! as Map<String, Object?>;
    expect(labels['title'], 'Als Nächstes');
    expect(labels['in_days'], 'In {0} Tagen');
    expect(((s['items']! as List).first as Map)['kind'], 'Rückgabe');
  });

  test('nothing due: an empty list, with the caught-up words', () {
    final s = HomeWidget.snapshot(_center(const []));
    expect(s['items'], isEmpty);
    expect((s['labels']! as Map)['empty'], 'Nothing due soon. You’re all caught up.');
  });

  test('a tapped row opens only Warrantra’s own screens', () {
    expect(HomeWidget.safeRoute('/items/abc-123'), '/items/abc-123');
    expect(HomeWidget.safeRoute('/items/a1/return/r1'), '/items/a1/return/r1');
    expect(HomeWidget.safeRoute('/recalls/m1'), '/recalls/m1');
    expect(HomeWidget.safeRoute('/settings/account/delete'), '/home');
    expect(HomeWidget.safeRoute('https://evil.example'), '/home');
    expect(HomeWidget.safeRoute('/items/../settings'), '/home');
    expect(HomeWidget.safeRoute(null), '/home');
  });
}
