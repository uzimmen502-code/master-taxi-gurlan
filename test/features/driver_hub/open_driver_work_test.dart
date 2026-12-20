// Батч 153, 5-банд (эга 2026-12-20): Шаҳарлараро / Маҳаллий такси / Маршрут йўловчи экранлари тепасида қизил «+»
// = «Ҳайдовчи бўлиш» — «＋» менюсидаги айнан ўша оқим ([openDriverWork]; бош экран ҳам шуни чақиради).
//
//   flutter test test/features/driver_hub/open_driver_work_test.dart

import 'dart:io';

import 'package:ava_gurlan/features/driver_hub/open_driver_work.dart';
import 'package:ava_gurlan/features/home/widgets/work_roles_sheet.dart';
import 'package:ava_gurlan/shared/widgets/market_add_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Иш панели турлари — модул дарвозаси бўйича («＋» менюсидагидек)', () {
    expect(driverWorkChoices((_) => true), [WorkChoice.intercity, WorkChoice.local, WorkChoice.marshrut]);
    expect(driverWorkChoices((m) => m == 'marshrut'), [WorkChoice.marshrut]);
    expect(driverWorkChoices((_) => false), isEmpty);
  });

  group('DriverPlusButton', () {
    Future<List<String>> tapWith(WidgetTester t, String phone) async {
      final log = <String>[];
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          appBar: AppBar(actions: [
            DriverPlusButton(
              loadPhone: () async => phone,
              onGuest: (_) => log.add('guest'),
              onOpen: (_, p) async => log.add('open:$p'),
            ),
          ]),
        ),
      ));
      final btn = find.byKey(const ValueKey('driver-plus'));
      expect(t.widget(btn), isA<MarketAddButton>());
      final box = t.widget<Container>(find.descendant(of: btn, matching: find.byType(Container)));
      expect((box.decoration! as BoxDecoration).color, MarketAddButton.red, reason: 'анъанавий қизил');
      await t.tap(btn);
      await t.pumpAndSettle();
      return log;
    }

    testWidgets('телефон бор — Иш панели (openDriverWork) телефон билан', (t) async {
      expect(await tapWith(t, '901234567'), ['open:901234567']);
    });

    testWidgets('меҳмон (телефон йўқ ёки қисқа) — телефон сўрови, панел очилмайди', (t) async {
      expect(await tapWith(t, ''), ['guest']);
      expect(await tapWith(t, '12345678'), ['guest']);
    });
  });

  test('уч йўловчи экрани AppBar\'ида DriverPlusButton; бош экран «＋» ҳам умумий openDriverWork (такрор йўқ)', () {
    for (final f in [
      'lib/features/intercity_taxi/passenger/screens/intercity_taxi_screen.dart',
      'lib/features/local_taxi/passenger/screens/local_taxi_screen.dart',
      'lib/features/marshrut/passenger/screens/marshrut_taxi_screen.dart',
    ]) {
      expect(File(f).readAsStringSync(), contains('actions: const [DriverPlusButton()]'), reason: f);
    }
    final home = File('lib/features/home/home_screen.dart').readAsStringSync();
    expect(home, contains('openDriverWork('));
    expect(home, isNot(contains('DriverHubScreen(')), reason: 'Иш панели фақат open_driver_work.dart да қурилади');
  });
}
