import 'package:ava_gurlan/core/utils/ride_age.dart';
import 'package:ava_gurlan/repositories/ride_age_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Шаҳарлараро аниқ ёш (эга 2026-12-19). Чегаралар сервер `functions/test/intercity_age_pure.test.js`
/// ва rules `rideAgeOk()` (18..99) билан БИР ХИЛ.
void main() {
  final now = DateTime(2026, 12, 19, 12);
  String bornAge(int age) => '${2026 - age}-12-19'; // бугун айнан [age] га тўлади
  String bornTomorrow(int age) => '${2026 - age}-12-20'; // эртага тўлади — бугун age-1

  group('RideAge — ягона чегара', () {
    test('18..99 (сервер/rules билан бир хил)', () {
      expect(RideAge.minAge, 18);
      expect(RideAge.maxAge, 99);
    });

    test('isShown: 17 / 18 / 99 / 100', () {
      expect(RideAge.isShown(17), isFalse);
      expect(RideAge.isShown(18), isTrue);
      expect(RideAge.isShown(99), isTrue);
      expect(RideAge.isShown(100), isFalse);
      expect(RideAge.isShown(null), isFalse);
    });

    test('fromBirthDate: туғилган кун бугун / эртага (17↔18 чегараси)', () {
      expect(RideAge.fromBirthDate(bornAge(18), now: now), 18);
      expect(RideAge.fromBirthDate(bornTomorrow(18), now: now), isNull, reason: 'эртага 18 — бугун 17');
      expect(RideAge.fromBirthDate(bornAge(17), now: now), isNull);
      expect(RideAge.fromBirthDate(bornAge(38), now: now), 38);
      expect(RideAge.fromBirthDate(bornTomorrow(38), now: now), 37);
      expect(RideAge.fromBirthDate(bornAge(99), now: now), 99);
      expect(RideAge.fromBirthDate(bornAge(100), now: now), isNull);
    });

    test('fromBirthDate: D.M.YYYY шакли ҳам', () {
      expect(RideAge.fromBirthDate('19.12.2001', now: now), 25);
      expect(RideAge.fromBirthDate('5.3.1990', now: now), 36);
    });

    test('fromBirthDate: йўқ / нотўғри сана → null', () {
      for (final v in ['', '   ', '1990-13-01', '1990-02-30', '31.02.1990', 'abc', '1990/05/05', '2030-01-01']) {
        expect(RideAge.fromBirthDate(v, now: now), isNull, reason: v);
      }
    });

    test('parse: фақат 18..99 бутун сон (эски/бузилган қиймат кўрсатилмайди)', () {
      expect(RideAge.parse(38), 38);
      expect(RideAge.parse(38.0), 38);
      for (final v in <Object?>[null, 17, 100, 38.5, '38', '35-44', {}, <int>[38]]) {
        expect(RideAge.parse(v), isNull, reason: '$v');
      }
    });

    test('parseList: ўсиш тартибида, нотўғрилари ташланади; эски ҳужжат → бўш', () {
      expect(RideAge.parseList(null), isEmpty);
      expect(RideAge.parseList('x'), isEmpty);
      expect(RideAge.parseList(<String, dynamic>{'25-34': 1}), isEmpty);
      expect(RideAge.parseList(<dynamic>[41, 25, 17, 100, '30', 30.5, null, 25.0]), [25, 25, 41]);
    });

    test('listLabel: «25, 41»', () {
      expect(RideAge.listLabel([25, 41]), '25, 41');
      expect(RideAge.listLabel([38]), '38');
      expect(RideAge.listLabel(const []), '');
    });
  });

  group('driverAgeWrite — ҳайдовчи рейсига ёзув', () {
    test('сана тўғри, майдон йўқ → ёзилади', () {
      final w = driverAgeWrite(current: null, desired: 38);
      expect((w.write, w.value), (true, 38));
    });
    test('ўзгариш йўқ → ёзилмайди (такрор чақирув)', () {
      expect(driverAgeWrite(current: 38, desired: 38).write, isFalse);
      expect(driverAgeWrite(current: null, desired: null).write, isFalse);
    });
    test('туғилган кун ўтди → янги ёш', () {
      final w = driverAgeWrite(current: 38, desired: 39);
      expect((w.write, w.value), (true, 39));
    });
    test('сана йўқ / нотўғри / 18 дан кичик → майдон ЎЧАДИ (бузилган эски қиймат ҳам)', () {
      final w = driverAgeWrite(current: 38, desired: null);
      expect((w.write, w.value), (true, null));
      expect(driverAgeWrite(current: '35-44', desired: null).write, isTrue);
    });
  });
}
