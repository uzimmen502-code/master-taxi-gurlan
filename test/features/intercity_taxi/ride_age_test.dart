// ignore_for_file: subtype_of_sealed_class
import 'package:ava_gurlan/features/intercity_taxi/passenger/widgets/intercity_ride_card.dart';
import 'package:ava_gurlan/features/profile/widgets/ride_age_range_toggle.dart';
import 'package:ava_gurlan/models/intercity_ride.dart';
import 'package:ava_gurlan/repositories/ride_age_repository.dart';
import 'package:ava_gurlan/shared/widgets/ride_age_consent_sheet.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../restaurants/restaurants_l10n_harness.dart';

/// Шаҳарлараро ёш оралиғи (эга 2026-12-19): модел, карточка, розилик варағи, профил ўчиргичи.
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

IntercityRide _ride({String? driverAge, Map<String, int> passengers = const {}, int female = 0}) => IntercityRide(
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
      driverAgeRange: driverAge,
      passengerAgeRanges: passengers,
    );

class _FakeRepo extends Fake implements RideAgeRepository {
  _FakeRepo({this.profile, this.loadError = false});

  ({Object? consent, String birthDate})? profile;
  final bool loadError;
  final saved = <bool>[];
  int loads = 0;
  int syncs = 0;

  @override
  Future<({Object? consent, String birthDate})?> loadProfile(String uid) async {
    loads++;
    if (loadError) throw StateError('offline');
    return profile;
  }

  @override
  Future<void> saveConsent(String uid, bool on) async => saved.add(on);

  @override
  Future<void> syncDriverRide(String uid, {DateTime? now}) async => syncs++;
}

const _uid = '998901234567';
String _born(int age) => '${DateTime.now().year - age - 1}-01-01'; // ёш ≥ [age]

void main() {
  final cyrl = JsonL10nDelegate('uz_Cyrl');

  group('IntercityRide.fromDoc — орқага мослик', () {
    test('эски рейс (майдонлар йўқ) → ҳеч нарса', () {
      final r = _fromDoc({'name': 'A', 'maleCount': 1});
      expect(r.driverAgeRange, isNull);
      expect(r.passengerAgeRanges, isEmpty);
    });
    test('янги майдонлар ўқилади, бузилган қийматлар ташланади', () {
      final r = _fromDoc({
        'driverAgeRange': '35-44',
        'passengerAgeRanges': {'25-34': 1, '45-54': 1, '30-40': 3},
      });
      expect(r.driverAgeRange, '35-44');
      expect(r.passengerAgeRanges, {'25-34': 1, '45-54': 1});
      final bad = _fromDoc({'driverAgeRange': 40, 'passengerAgeRanges': 'x'});
      expect(bad.driverAgeRange, isNull);
      expect(bad.passengerAgeRanges, isEmpty);
    });
    test('copyWith (жойни маҳаллий синхронлаш) оралиқларни йўқотмайди', () {
      final r = _ride(driverAge: '18-24', passengers: {'55+': 2}).copyWith(availableSeats: 1, femaleCount: 1);
      expect(r.driverAgeRange, '18-24');
      expect(r.passengerAgeRanges, {'55+': 2});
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

    testWidgets('ҳайдовчи ва йўловчилар оралиғи — ихчам қатор', (tester) async {
      await pump(tester, _ride(driverAge: '35-44', passengers: {'25-34': 1, '45-54': 1}, female: 1));
      expect(find.text('Ҳайдовчи: 35–44 ёш'), findsOneWidget);
      expect(find.text('Йўловчилар: 25–34 (1), 45–54 (1)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('фақат ҳайдовчи — йўловчилар матни йўқ', (tester) async {
      await pump(tester, _ride(driverAge: '55+'));
      expect(find.text('Ҳайдовчи: 55+ ёш'), findsOneWidget);
      expect(find.textContaining('Йўловчилар'), findsNothing);
    });

    testWidgets('майдон йўқ (эски рейс / розиликсиз) — қатор умуман чиқмайди', (tester) async {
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
              ride: _ride(driverAge: '35-44', passengers: {'18-24': 1, '25-34': 1, '45-54': 1, '55+': 1}),
              onCall: () {},
              onBook: () {},
            ),
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
    });
  });

  group('maybeAskRideAgeConsent — бир марта сўраш', () {
    Future<void> run(WidgetTester tester, _FakeRepo repo, {bool driver = false, bool Function()? onDone}) async {
      await tester.pumpWidget(l10nApp(
        delegate: cyrl,
        home: Builder(
          builder: (ctx) => Scaffold(
            body: ElevatedButton(
              onPressed: () => maybeAskRideAgeConsent(ctx, repo: repo, syncDriverRide: driver),
              child: const Text('go'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
    }

    setUp(() => SharedPreferences.setMockInitialValues({'user_phone': '+998 90 123 45 67'}));

    testWidgets('жавоб йўқ, сана тўғри → варақ; «Ҳа» → true сақланади, prefs, ҳайдовчи рейси синхрон',
        (tester) async {
      final repo = _FakeRepo(profile: (consent: null, birthDate: _born(30)));
      await run(tester, repo, driver: true);
      expect(find.text(cyrl.tr('ride_age_ask_body')), findsOneWidget);
      expect(cyrl.tr('ride_age_ask_body'), contains('Аниқ туғилган санангиз кўринмайди'));
      await tester.tap(find.byKey(const ValueKey('ride_age_ask_yes')));
      await tester.pumpAndSettle();
      expect(repo.saved, [true]);
      expect(repo.syncs, 1);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(RideAgeRepository.prefsKey(_uid)), 'yes');
    });

    testWidgets('«Йўқ» → false сақланади; йўловчи йўлида рейс синхрони йўқ', (tester) async {
      final repo = _FakeRepo(profile: (consent: null, birthDate: _born(40)));
      await run(tester, repo);
      await tester.tap(find.byKey(const ValueKey('ride_age_ask_no')));
      await tester.pumpAndSettle();
      expect(repo.saved, [false]);
      expect(repo.syncs, 0);
    });

    testWidgets('варақ ёпилди → серверга ҳеч нарса, шу қурилмада қайта сўралмайди', (tester) async {
      final repo = _FakeRepo(profile: (consent: null, birthDate: _born(30)));
      await run(tester, repo);
      await tester.tapAt(const Offset(10, 10)); // тўсиқ (barrier) — ёпиш
      await tester.pumpAndSettle();
      expect(repo.saved, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(RideAgeRepository.prefsKey(_uid)), 'dismissed');
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.byType(RideAgeConsentSheet), findsNothing);
      expect(repo.loads, 1, reason: 'кешдан — серверни ҳам ўқимайди');
    });

    testWidgets('аллақачон жавоб берилган (бошқа қурилма) → варақ йўқ, кешланади', (tester) async {
      final repo = _FakeRepo(profile: (consent: false, birthDate: _born(30)));
      await run(tester, repo);
      expect(find.byType(RideAgeConsentSheet), findsNothing);
      expect(repo.saved, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(RideAgeRepository.prefsKey(_uid)), 'no');
    });

    testWidgets('туғилган сана йўқ / нотўғри / 18 дан кичик → варақ чиқмайди', (tester) async {
      for (final bd in ['', '1990-02-30', '${DateTime.now().year - 10}-01-01']) {
        SharedPreferences.setMockInitialValues({'user_phone': '998901234567'});
        final repo = _FakeRepo(profile: (consent: null, birthDate: bd));
        await run(tester, repo);
        expect(find.byType(RideAgeConsentSheet), findsNothing, reason: bd);
        expect(repo.saved, isEmpty);
      }
    });

    testWidgets('сервер ўқилмади (офлайн) ёки телефон йўқ → жимгина ўтади', (tester) async {
      final repo = _FakeRepo(loadError: true);
      await run(tester, repo);
      expect(find.byType(RideAgeConsentSheet), findsNothing);
      SharedPreferences.setMockInitialValues({});
      final repo2 = _FakeRepo(profile: (consent: null, birthDate: _born(30)));
      await run(tester, repo2);
      expect(repo2.loads, 0);
      expect(find.byType(RideAgeConsentSheet), findsNothing);
    });
  });

  group('RideAgeRangeToggle — профил', () {
    testWidgets('майдон йўқ → ўчиқ; ёқилса save(true)', (tester) async {
      final saved = <bool>[];
      await tester.pumpWidget(l10nApp(
        delegate: cyrl,
        home: Scaffold(
          body: RideAgeRangeToggle(load: () async => false, save: (v) async => saved.add(v)),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text(cyrl.tr('ride_age_toggle_title')), findsOneWidget);
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(saved, [true]);
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
    });

    testWidgets('сақлаш хатоси → аввалги ҳолатга қайтади, тушунарли хабар', (tester) async {
      await tester.pumpWidget(l10nApp(
        delegate: cyrl,
        home: Scaffold(
          body: RideAgeRangeToggle(load: () async => true, save: (v) async => throw StateError('denied')),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
      expect(find.text(cyrl.tr('ride_age_save_failed')), findsOneWidget);
    });
  });
}
