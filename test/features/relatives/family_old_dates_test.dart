// Эски «Саналар» (relatives/{uid}/events) — бир марта рўйхат (эга 12-24 «ок», S5 Q12): автоматик кўчирилмайди,
// ўчирилмайди; одам кераклисини белгилаб қўшади. Қўшиш нишони (оилавий хабар, S5 `sendFamilyMessage`) ҳали йўқ —
// `onAdd` берилмаса рўйхат умуман очилмайди ва «кўрсатилди» белгиси қўйилмайди.

import 'package:ava_gurlan/features/relatives/widgets/family_old_dates_sheet.dart';
import 'package:ava_gurlan/models/relative_event.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'family_network_test_support.dart';

Finder _k(String k) => find.byKey(ValueKey(k));

const _uid = '998901234567';

final _events = [
  RelativeEvent(id: 'e1', title: 'Никоҳ тўйи', date: DateTime(2010, 6, 12), repeatYearly: true, type: RelativeEventType.anniversary),
  RelativeEvent(id: 'e2', title: 'Бобомнинг йил оши', date: DateTime(2027, 3, 1), type: RelativeEventType.memorial),
];

class _Host extends StatelessWidget {
  const _Host({required this.run});
  final Future<void> Function(BuildContext) run;

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: ElevatedButton(key: const ValueKey('go'), onPressed: () => run(context), child: const Text('go')),
        ),
      );
}

void main() {
  late int loads;
  late List<List<RelativeEvent>> added;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    loads = 0;
    added = [];
  });

  Future<List<RelativeEvent>> load() async {
    loads++;
    return _events;
  }

  Future<void> pumpHost(WidgetTester t, {bool withAdd = true, Future<List<RelativeEvent>> Function()? loader}) async {
    await t.pumpWidget(famApp(_Host(
      run: (ctx) => FamilyOldDates.maybeShow(ctx,
          uid: _uid, load: loader ?? load, onAdd: withAdd ? (list) async => added.add(list) : null),
    )));
    await t.tap(_k('go'));
    await t.pumpAndSettle();
  }

  testWidgets('нишон йўқ (onAdd null) — рўйхат очилмайди, ўқилмайди, белги қўйилмайди', (t) async {
    await pumpHost(t, withAdd: false);
    expect(_k('famn_old_dates'), findsNothing);
    expect(loads, 0);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(FamilyOldDates.prefsKey(_uid)), isNull);
  });

  testWidgets('рўйхат: ҳеч бири сукут белгиланмаган; белгиланган — onAdd; кейин қайта очилмайди', (t) async {
    await pumpHost(t);
    expect(_k('famn_old_dates'), findsOneWidget);
    expect(find.text('Никоҳ тўйи'), findsOneWidget);
    expect(find.text('Бобомнинг йил оши'), findsOneWidget);
    expect(find.textContaining(tr('famn_old_dates_yearly')), findsOneWidget);
    final addBtn = t.widget<FilledButton>(find.descendant(of: _k('famn_old_dates_add'), matching: find.byType(FilledButton)));
    expect(addBtn.onPressed, isNull, reason: 'ҳеч нарса белгиланмаган');
    await t.tap(_k('famn_old_date_e2'));
    await t.pumpAndSettle();
    await t.tap(_k('famn_old_dates_add'));
    await t.pumpAndSettle();
    expect(added.single.map((e) => e.id), ['e2']);
    expect(_k('famn_old_dates'), findsNothing);

    await t.tap(_k('go'));
    await t.pumpAndSettle();
    expect(_k('famn_old_dates'), findsNothing, reason: 'бир марта');
    expect(loads, 1);
  });

  testWidgets('«Ёпиш» — onAdd чақирилмайди, белги қўйилади (бир марта)', (t) async {
    await pumpHost(t);
    await t.tap(_k('famn_old_dates_close'));
    await t.pumpAndSettle();
    expect(added, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(FamilyOldDates.prefsKey(_uid)), isTrue);
  });

  testWidgets('эски сана йўқ — рўйхат очилмайди, белги қўйилади; ўқиш хатоси — белги қўйилмайди', (t) async {
    await pumpHost(t, loader: () async => const []);
    expect(_k('famn_old_dates'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(FamilyOldDates.prefsKey(_uid)), isTrue);

    SharedPreferences.setMockInitialValues({});
    await pumpHost(t, loader: () async => throw StateError('offline'));
    expect(_k('famn_old_dates'), findsNothing);
    final p2 = await SharedPreferences.getInstance();
    expect(p2.getBool(FamilyOldDates.prefsKey(_uid)), isNull, reason: 'кейинги очилишда яна уринилади');
  });
}
