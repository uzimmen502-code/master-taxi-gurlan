/**
 * Шаҳарлараро ёш оралиғи — соф функциялар (эга 2026-12-19). Emulator керак эмас.
 *
 *   node functions/test/intercity_age_range_pure.test.js
 *
 * Чегаралар илова `test/core/utils/ride_age_range_test.dart` билан БИР ХИЛ (ягона рўйхат).
 */
'use strict';
const assert = require('assert');
const m = require('../intercity_age_range');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};

// 2026-12-19 12:00 Тошкент (= 07:00 UTC).
const NOW = Date.UTC(2026, 11, 19, 7, 0, 0);
/** Бугун (Тошкент) айнан [age] ёшга тўладиган сана. */
const bornAge = (age) => `${2026 - age}-12-19`;
/** Эртага [age] га тўлади — бугун ҳали age-1. */
const bornTomorrow = (age) => `${2026 - age}-12-20`;

check('рўйхат: 5 та оралиқ, тартиб ўзгармас', () => {
  assert.deepStrictEqual([...m.AGE_RANGES], ['18-24', '25-34', '35-44', '45-54', '55+']);
  assert.ok(Object.isFrozen(m.AGE_RANGES));
});

check('ageRangeOf: чегаралар 17/18/24/25/34/35/44/45/54/55/120/121', () => {
  const cases = [[17, null], [18, '18-24'], [24, '18-24'], [25, '25-34'], [34, '25-34'], [35, '35-44'],
    [44, '35-44'], [45, '45-54'], [54, '45-54'], [55, '55+'], [90, '55+'], [120, '55+'], [121, null],
    [0, null], [-1, null]];
  for (const [age, want] of cases) assert.strictEqual(m.ageRangeOf(age), want, `age ${age}`);
});

check('ageRangeOf: бутун сон бўлмаса null', () => {
  for (const v of [24.5, '25', null, undefined, NaN, Infinity]) assert.strictEqual(m.ageRangeOf(v), null, String(v));
});

check('ageRangeFromBirthDate: туғилган кун бугун/эртага — чегара аниқ', () => {
  const pairs = [[17, null], [18, '18-24'], [24, '18-24'], [25, '25-34'], [34, '25-34'], [35, '35-44'],
    [44, '35-44'], [45, '45-54'], [54, '45-54'], [55, '55+']];
  for (const [age, want] of pairs) {
    assert.strictEqual(m.ageRangeFromBirthDate(bornAge(age), NOW), want, `bugun ${age}`);
  }
  // Эртага 18 — бугун 17: кўрсатилмайди. Эртага 25 — бугун 24: 18-24.
  assert.strictEqual(m.ageRangeFromBirthDate(bornTomorrow(18), NOW), null);
  assert.strictEqual(m.ageRangeFromBirthDate(bornTomorrow(25), NOW), '18-24');
  assert.strictEqual(m.ageRangeFromBirthDate(bornTomorrow(55), NOW), '45-54');
});

check('ageRangeFromBirthDate: D.M.YYYY шакли ҳам (илова форматлари)', () => {
  assert.strictEqual(m.ageRangeFromBirthDate('19.12.2001', NOW), '25-34');
  assert.strictEqual(m.ageRangeFromBirthDate('5.3.1990', NOW), '35-44');
});

check('ageRangeFromBirthDate: йўқ/нотўғри сана → null', () => {
  for (const v of ['', '   ', null, undefined, '1990-13-01', '1990-02-30', '31.02.1990', 'abc', '1990/05/05',
    '90-05-05', 19900505, '2030-01-01']) {
    assert.strictEqual(m.ageRangeFromBirthDate(v, NOW), null, String(v));
  }
});

check('ageRangeFromBirthDate: ёш Тошкент куни бўйича (UTC кечаси 19:30 = Тошкентда эртанги кун)', () => {
  const lateUtc = Date.UTC(2026, 11, 19, 19, 30, 0); // Тошкент 2026-12-20 00:30
  assert.strictEqual(m.ageRangeFromBirthDate('2008-12-20', lateUtc), '18-24');
  assert.strictEqual(m.ageRangeFromBirthDate('2008-12-20', NOW), null);
});

check('consentedAgeRange: фақат showAgeRange === true', () => {
  const bd = bornAge(30);
  assert.strictEqual(m.consentedAgeRange({ showAgeRange: true, birthDate: bd }, NOW), '25-34');
  for (const v of [false, undefined, null, 'true', 1]) {
    assert.strictEqual(m.consentedAgeRange({ showAgeRange: v, birthDate: bd }, NOW), null, String(v));
  }
  assert.strictEqual(m.consentedAgeRange({ showAgeRange: true }, NOW), null, 'сана йўқ');
  assert.strictEqual(m.consentedAgeRange({ showAgeRange: true, birthDate: bornAge(17) }, NOW), null, '17 ёш');
  assert.strictEqual(m.consentedAgeRange(null, NOW), null);
});

check('aggregatePassengerAgeRanges: ҳар бронь = 1 киши, номаълум/йўқ санамайди', () => {
  const out = m.aggregatePassengerAgeRanges([
    { userAgeRange: '25-34', passengers: 3 },
    { userAgeRange: '25-34', passengers: 1 },
    { userAgeRange: '45-54' },
    { userAgeRange: '26-30' },
    { userAgeRange: 25 },
    { passengers: 2 },
    null,
  ]);
  assert.deepStrictEqual(out, { '25-34': 2, '45-54': 1 });
});

check('aggregatePassengerAgeRanges: бронь йўқ → бўш объект', () => {
  assert.deepStrictEqual(m.aggregatePassengerAgeRanges([]), {});
  assert.deepStrictEqual(m.aggregatePassengerAgeRanges(undefined), {});
});

const passed = results.filter(Boolean).length;
console.log(`\n${passed}/${results.length} passed`);
process.exit(passed === results.length ? 0 : 1);
