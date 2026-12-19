// ignore_for_file: subtype_of_sealed_class
import 'package:ava_gurlan/features/intercity_taxi/passenger/widgets/intercity_ride_card.dart';
import 'package:ava_gurlan/models/intercity_ride.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../restaurants/restaurants_l10n_harness.dart';

/// Шаҳарлараро аниқ ёш (эга 2026-12-19, розиликсиз): модел ва карточка.
/// Матнлар — ҳақиқий `assets/lang/uz_Cyrl.json` дан (калит унутилса хом калит чиқади → тест йиқилади).

class _Snap extends Fake implements DocumentSnapshot<Map<String, dynamic>> {
  _Snap(this._data);
  final Map<String, dynamic>? _data;
  @override
  String get id => 'd1';
  @override
  Map<String, dynamic>? data() => _data;
}

IntercityRide _fromDoc(Map<String, dynamic> d) => IntercityRide.fromDoc(
      _Snap(d),
      fromCity: 'Гурлан',
      toCity: 'Тошкент',
      district: '',
      baseDate: DateTime(2026, 12, 20),
    );

IntercityRide _ride({int? driverAge, List<int> passengers = const [], int female = 0}) => IntercityRide(
      id: 'r1',
      driverName: 'Анвар',
      rating: 4.5,
      carModel: 'Cobalt',
      carNumber: '01A123BC',
      phoneNumber: '998901234567',
      price: 120000,
      availableSeats: 3,
      fromCity: 'Гурлан',
      toCity: 'Тошкент',
      district: '',
      departureTime: DateTime(2026, 12, 20, 8, 30),
      femaleCount: female,
      driverAge: driverAge,
      passengerAges: passengers,
    );

void main() {
  final cyrl = JsonL10nDelegate('uz_Cyrl');

  group('IntercityRide.fromDoc — орқага мослик', () {
    test('эски рейс (майдонлар йўқ) → ҳеч нарса', () {
      final r = _fromDoc({'name': 'A', 'maleCount': 1});
      expect(r.driverAge, isNull);
      expect(r.passengerAges, isEmpty);
    });
    test('янги майдонлар ўқилади (ўсиш тартиби), бузилган қийматлар ташланади', () {
      final r = _fromDoc({
        'driverAge': 38,
        'passengerAges': [41, 25, 17, '30'],
      });
      expect(r.driverAge, 38);
      expect(r.passengerAges, [25, 41]);
      final bad = _fromDoc({'driverAge': 17, 'passengerAges': 'x', 'driverAgeRange': '35-44'});
      expect(bad.driverAge, isNull);
      expect(bad.passengerAges, isEmpty);
    });
    test('copyWith (жойни маҳаллий синхронлаш) ёшларни йўқотмайди', () {
      final r = _ride(driverAge: 18, passengers: [60, 61]).copyWith(availableSeats: 1, femaleCount: 1);
      expect(r.driverAge, 18);
      expect(r.passengerAges, [60, 61]);
    });
  });

  group('IntercityRideCard — кўрсатиш', () {
    Future<void> pump(WidgetTester tester, IntercityRide ride) => tester.pumpWidget(l10nApp(
          delegate: cyrl,
          home: Scaffold(
            body: SingleChildScrollView(
              child: SizedBox(width: 380, child: IntercityRideCard(ride: ride, onCall: () {}, onBook: () {})),
            ),
          ),
        ));

    testWidgets('ҳайдовчи ва йўловчилар аниқ ёши — ихчам қатор', (tester) async {
      await pump(tester, _ride(driverAge: 38, passengers: [25, 41], female: 1));
      expect(find.text('Ҳайдовчи: 38 ёш'), findsOneWidget);
      expect(find.text('Йўловчилар: 25, 41 ёш'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('рус тилида: «Возраст водителя: 38», «Возраст пассажиров: 25, 41»', (tester) async {
      await tester.pumpWidget(l10nApp(
        delegate: JsonL10nDelegate('ru'),
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 380,
              child: IntercityRideCard(ride: _ride(driverAge: 38, passengers: [25, 41]), onCall: () {}, onBook: () {}),
            ),
          ),
        ),
      ));
      expect(find.text('Возраст водителя: 38'), findsOneWidget);
      expect(find.text('Возраст пассажиров: 25, 41'), findsOneWidget);
    });

    testWidgets('фақат ҳайдовчи — йўловчилар матни йўқ', (tester) async {
      await pump(tester, _ride(driverAge: 61));
      expect(find.text('Ҳайдовчи: 61 ёш'), findsOneWidget);
      expect(find.textContaining('Йўловчилар'), findsNothing);
    });

    testWidgets('майдон йўқ (эски рейс / сана йўқ) — қатор умуман чиқмайди', (tester) async {
      await pump(tester, _ride());
      expect(find.byKey(const ValueKey('ic_ride_age_row')), findsNothing);
      expect(find.textContaining('Ҳайдовчи:'), findsNothing);
    });

    testWidgets('тор экран (320) — тошиб кетмайди', (tester) async {
      await tester.pumpWidget(l10nApp(
        delegate: cyrl,
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: IntercityRideCard(
              ride: _ride(driverAge: 38, passengers: [19, 25, 33, 47, 58, 72]),
              onCall: () {},
              onBook: () {},
            ),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
    });
  });
}
