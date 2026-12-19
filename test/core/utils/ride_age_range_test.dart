import 'package:ava_gurlan/core/utils/ride_age_range.dart';
import 'package:ava_gurlan/repositories/ride_age_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// Шаҳарлараро ёш оралиғи (эга 2026-12-19). Чегаралар сервер
/// `functions/test/intercity_age_range_pure.test.js` ва rules `rideAgeRanges()` билан БИР ХИЛ.
void main() {
  final now = DateTime(2026, 12, 19, 12);
  String bornAge(int age) => '${2026 - age}-12-19'; // бугун айнан [age] га тўлади
  String bornTomorrow(int age) => '${2026 - age}-12-20'; // эртага тўлади — бугун age-1

  group('RideAgeRange — ягона рўйхат', () {
    test('5 та калит, тартиб сервер/rules билан бир хил', () {
      expect(RideAgeRange.keys, ['18-24', '25-34', '35-44', '45-54', '55+']);
    });

    test('ofAge: чегаралар 17/18/24/25/34/35/44/45/54/55/120/121', () {
      const cases = {
        17: null, 18: '18-24', 24: '18-24', 25: '25-34', 34: '25-34', 35: '35-44', 44: '35-44',
        45: '45-54', 54: '45-54', 55: '55+', 90: '55+', 120: '55+', 121: null, 0: null, -1: null,
      };
      cases.forEach((age, want) => expect(RideAgeRange.ofAge(age), want, reason: 'age $age'));
      expect(RideAgeRange.ofAge(null), isNull);
    });

    test('fromBirthDate: туғилган кун бугун / эртага — чегара аниқ', () {
      const pairs = {
        17: null, 18: '18-24', 24: '18-24', 25: '25-34', 34: '25-34', 35: '35-44', 44: '35-44',
        45: '45-54', 54: '45-54', 55: '55+',
      };
      pairs.forEach((age, want) =>
          expect(RideAgeRange.fromBirthDate(bornAge(age), now: now), want, reason: 'bugun $age'));
      expect(RideAgeRange.fromBirthDate(bornTomorrow(18), now: now), isNull);
      expect(RideAgeRange.fromBirthDate(bornTomorrow(25), now: now), '18-24');
      expect(RideAgeRange.fromBirthDate(bornTomorrow(55), now: now), '45-54');
    });

    test('fromBirthDate: D.M.YYYY шакли ҳам', () {
      expect(RideAgeRange.fromBirthDate('19.12.2001', now: now), '25-34');
      expect(RideAgeRange.fromBirthDate('5.3.1990', now: now), '35-44');
    });

    test('fromBirthDate: йўқ / нотўғри сана → null', () {
      for (final v in ['', '   ', '1990-13-01', '1990-02-30', '31.02.1990', 'abc', '1990/05/05', '2030-01-01']) {
        expect(RideAgeRange.fromBirthDate(v, now: now), isNull, reason: v);
      }
    });

    test('consented: фақат розилик === true', () {
      final bd = bornAge(30);
      expect(RideAgeRange.consented(consent: true, birthDate: bd, now: now), '25-34');
      for (final c in <Object?>[false, null, 'true', 1]) {
        expect(RideAgeRange.consented(consent: c, birthDate: bd, now: now), isNull, reason: '$c');
      }
      expect(RideAgeRange.consented(consent: true, birthDate: '', now: now), isNull);
      expect(RideAgeRange.consented(consent: true, birthDate: bornAge(17), now: now), isNull);
    });

    test('parseKey: фақат ҳақиқий калит (эски/бузилган қиймат кўрсатилмайди)', () {
      expect(RideAgeRange.parseKey('35-44'), '35-44');
      for (final v in <Object?>[null, '', '30-40', '35–44', 35, {}]) {
        expect(RideAgeRange.parseKey(v), isNull, reason: '$v');
      }
    });

    test('parseCounts: калит тартибида, фақат мусбат бутун сон; эски ҳужжат → бўш', () {
      expect(RideAgeRange.parseCounts(null), isEmpty);
      expect(RideAgeRange.parseCounts('x'), isEmpty);
      expect(RideAgeRange.parseCounts(<String, dynamic>{}), isEmpty);
      final m = RideAgeRange.parseCounts(<String, dynamic>{
        '45-54': 1, '25-34': 2, '30-40': 5, '18-24': 0, '35-44': -1, '55+': 1.5,
      });
      expect(m, {'25-34': 2, '45-54': 1});
      expect(m.keys.toList(), ['25-34', '45-54']);
      expect(RideAgeRange.parseCounts(<String, dynamic>{'55+': 2.0}), {'55+': 2});
    });

    test('label / countsLabel: en dash, «25–34 (1), 45–54 (1)»', () {
      expect(RideAgeRange.label('35-44'), '35–44');
      expect(RideAgeRange.label('55+'), '55+');
      expect(RideAgeRange.countsLabel({'25-34': 1, '45-54': 1}), '25–34 (1), 45–54 (1)');
      expect(RideAgeRange.countsLabel(const {}), '');
    });

    test('shouldAsk: жавоб йўқ ва сана тўғри ≥18 бўлсагина', () {
      expect(RideAgeRange.shouldAsk(storedConsent: null, birthDate: bornAge(30), now: now), isTrue);
      expect(RideAgeRange.shouldAsk(storedConsent: true, birthDate: bornAge(30), now: now), isFalse);
      expect(RideAgeRange.shouldAsk(storedConsent: false, birthDate: bornAge(30), now: now), isFalse);
      expect(RideAgeRange.shouldAsk(storedConsent: null, birthDate: '', now: now), isFalse);
      expect(RideAgeRange.shouldAsk(storedConsent: null, birthDate: 'xx', now: now), isFalse);
      expect(RideAgeRange.shouldAsk(storedConsent: null, birthDate: bornAge(17), now: now), isFalse);
    });
  });

  group('driverAgeRangeWrite — ҳайдовчи рейсига ёзув', () {
    test('розилик бор, майдон йўқ → ёзилади', () {
      final w = driverAgeRangeWrite(current: null, desired: '35-44');
      expect((w.write, w.value), (true, '35-44'));
    });
    test('ўзгариш йўқ → ёзилмайди (такрор чақирув)', () {
      expect(driverAgeRangeWrite(current: '35-44', desired: '35-44').write, isFalse);
      expect(driverAgeRangeWrite(current: null, desired: null).write, isFalse);
    });
    test('оралиқ алмашди (туғилган кун ўтди) → янги қиймат', () {
      final w = driverAgeRangeWrite(current: '25-34', desired: '35-44');
      expect((w.write, w.value), (true, '35-44'));
    });
    test('розилик олинди / сана йўқ → майдон ЎЧАДИ (бузилган эски қиймат ҳам)', () {
      final w = driverAgeRangeWrite(current: '35-44', desired: null);
      expect((w.write, w.value), (true, null));
      expect(driverAgeRangeWrite(current: '30-40', desired: null).write, isTrue);
    });
  });
}
