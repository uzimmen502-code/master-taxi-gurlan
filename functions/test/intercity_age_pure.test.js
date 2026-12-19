/**
 * Шаҳарлараро аниқ ёш — соф функциялар (эга 2026-12-19). Emulator керак эмас.
 *
 *   node functions/test/intercity_age_pure.test.js
 *
 * Чегаралар илова `test/core/utils/ride_age_test.dart` ва rules `rideAgeOk()` (18..99) билан БИР ХИЛ.
 */
'use strict';
const assert = require('assert');
const m = require('../intercity_age');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};

// 2026-12-19 12:00 Тошкент (= 07:00 UTC).
const NOW = Date.UTC(2026, 11, 19, 7, 0, 0);
/** Бугун (Тошкент) айнан [age] ёшга тўлади. */
const bornAge = (age) => `${2026 - age}-12-19`;
/** Эртага [age] га тўлади — бугун ҳали age-1. */
const bornTomorrow = (age) => `${2026 - age}-12-20`;

check('чегаралар ва розилик майдони', () => {
  assert.strictEqual(m.MIN_AGE, 18); assert.strictEqual(m.MAX_AGE, 99); assert.strictEqual(m.CONSENT_FIELD, 'showAge');
});

check('isShownAge: 17/18/99/100, бутун эмас → йўқ', () => {
  const cases = [[17, false], [18, true], [38, true], [99, true], [100, false], [0, false], [-1, false],
    [24.5, false], ['25', false], [null, false], [undefined, false], [NaN, false]];
  for (const [v, want] of cases) assert.strictEqual(m.isShownAge(v), want, String(v));
});

check('shownAgeFromBirthDate: туғилган кун бугун / эртага (17↔18 чегараси)', () => {
  assert.strictEqual(m.shownAgeFromBirthDate(bornAge(18), NOW), 18);
  assert.strictEqual(m.shownAgeFromBirthDate(bornTomorrow(18), NOW), null, 'эртага 18 — бугун 17');
  assert.strictEqual(m.shownAgeFromBirthDate(bornAge(17), NOW), null);
  assert.strictEqual(m.shownAgeFromBirthDate(bornAge(38), NOW), 38);
  assert.strictEqual(m.shownAgeFromBirthDate(bornTomorrow(38), NOW), 37);
  assert.strictEqual(m.shownAgeFromBirthDate(bornAge(99), NOW), 99);
  assert.strictEqual(m.shownAgeFromBirthDate(bornAge(100), NOW), null);
});

check('shownAgeFromBirthDate: D.M.YYYY шакли ҳам', () => {
  assert.strictEqual(m.shownAgeFromBirthDate('19.12.2001', NOW), 25);
  assert.strictEqual(m.shownAgeFromBirthDate('5.3.1990', NOW), 36);
});

check('shownAgeFromBirthDate: йўқ/нотўғри сана → null', () => {
  for (const v of ['', '   ', null, undefined, '1990-13-01', '1990-02-30', '31.02.1990', 'abc', '1990/05/05',
    '90-05-05', 19900505, '2030-01-01']) {
    assert.strictEqual(m.shownAgeFromBirthDate(v, NOW), null, String(v));
  }
});

check('shownAgeFromBirthDate: ёш Тошкент куни бўйича (UTC 19:30 = Тошкентда эртанги кун)', () => {
  const lateUtc = Date.UTC(2026, 11, 19, 19, 30, 0); // Тошкент 2026-12-20 00:30
  assert.strictEqual(m.shownAgeFromBirthDate('2008-12-20', lateUtc), 18);
  assert.strictEqual(m.shownAgeFromBirthDate('2008-12-20', NOW), null);
});

check('consentedAge: фақат showAge === true (эски showAgeRange ҳисобга олинмайди)', () => {
  const bd = bornAge(30);
  assert.strictEqual(m.consentedAge({ showAge: true, birthDate: bd }, NOW), 30);
  for (const v of [false, undefined, null, 'true', 1]) {
    assert.strictEqual(m.consentedAge({ showAge: v, birthDate: bd }, NOW), null, String(v));
  }
  assert.strictEqual(m.consentedAge({ showAgeRange: true, birthDate: bd }, NOW), null);
  assert.strictEqual(m.consentedAge({ showAge: true }, NOW), null, 'сана йўқ');
  assert.strictEqual(m.consentedAge({ showAge: true, birthDate: bornAge(17) }, NOW), null, '17 ёш');
  assert.strictEqual(m.consentedAge(null, NOW), null);
});

check('aggregatePassengerAges: ҳар бронь = 1 киши, ўсиш тартиби, нотўғри/йўқ санамайди', () => {
  const out = m.aggregatePassengerAges([
    { userAge: 41, passengers: 3 },
    { userAge: 25 },
    { userAge: 25 },
    { userAge: 17 },
    { userAge: 100 },
    { userAge: '30' },
    { userAge: 30.5 },
    { userAgeRange: '25-34' },
    { passengers: 2 },
    null,
  ]);
  assert.deepStrictEqual(out, [25, 25, 41]);
});

check('aggregatePassengerAges: бронь йўқ → бўш рўйхат', () => {
  assert.deepStrictEqual(m.aggregatePassengerAges([]), []);
  assert.deepStrictEqual(m.aggregatePassengerAges(undefined), []);
});

const passed = results.filter(Boolean).length;
console.log(`\n${passed}/${results.length} passed`);
process.exit(passed === results.length ? 0 : 1);
