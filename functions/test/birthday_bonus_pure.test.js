/**
 * Birthday bonus — тоза функциялар (эга 2026-12-07). Emulator керак эмас:
 *   node test/birthday_bonus_pure.test.js
 */
'use strict';
const assert = require('assert');
const b = require('../birthday_bonus');

const results = [];
const check = (name, fn) => {
  try { fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.message}`); }
};
// Тошкент вақти: UTC+5. tk('2026-12-07', 12) — шу кун 12:00 Тошкент.
const tk = (ymd, hh = 12) => Date.parse(`${ymd}T00:00:00Z`) - 5 * 3600000 + hh * 3600000;

check('P1 tashkentYmd: UTC 19:00+ — Toshkentda ertangi kun', () => {
  assert.deepStrictEqual(b.tashkentYmd(Date.parse('2026-12-06T19:30:00Z')), { y: 2026, m: 12, d: 7 });
  assert.deepStrictEqual(b.tashkentYmd(Date.parse('2026-12-06T18:59:00Z')), { y: 2026, m: 12, d: 6 });
});

check('P2 oyna D0: bugun — ha; kecha / ertaga — yo\'q (admin ekrani «Бугун» ustuni bilan bir xil)', () => {
  const now = tk('2026-12-07');
  assert.strictEqual(b.birthdayWindowCheck('1990-12-07', now).ok, true);
  assert.strictEqual(b.birthdayWindowCheck('7.12.1990', now).ok, true);
  const y = b.birthdayWindowCheck('1990-12-06', now);
  assert.deepStrictEqual([y.ok, y.reason, y.offsetDays], [false, 'OUT_OF_WINDOW', 1]);
  const t = b.birthdayWindowCheck('1990-12-08', now);
  assert.deepStrictEqual([t.ok, t.offsetDays], [false, -1]);
  assert.deepStrictEqual(b.GRANT_WINDOW, { daysBefore: 0, daysAfter: 0 });
});

check('P3 Toshkent yarim tuni chegarasi: 23:59 — bugun, 00:01 — yo\'q', () => {
  assert.strictEqual(b.birthdayWindowCheck('2000-12-07', tk('2026-12-07', 23) + 59 * 60000).ok, true);
  assert.strictEqual(b.birthdayWindowCheck('2000-12-07', tk('2026-12-08', 0) + 60000).ok, false);
});

check('P4 yil chegarasi: 31.12 tug\'ilgan — 01.01 da yo\'q (offset 1); 01.01 — 31.12 da yo\'q', () => {
  const a = b.birthdayWindowCheck('1990-12-31', tk('2027-01-01'));
  assert.deepStrictEqual([a.ok, a.offsetDays], [false, 1]);
  const c = b.birthdayWindowCheck('1990-01-01', tk('2026-12-31'));
  assert.deepStrictEqual([c.ok, c.offsetDays], [false, -1]);
});

check('P5 29.02: kabisa yilda — ha; kabisa bo\'lmagan yilda sana o\'ylab topilmaydi (yo\'q)', () => {
  assert.strictEqual(b.birthdayWindowCheck('2000-02-29', tk('2028-02-29')).ok, true);
  assert.strictEqual(b.birthdayWindowCheck('2000-02-29', tk('2027-02-28')).ok, false);
  assert.strictEqual(b.birthdayWindowCheck('2000-02-29', tk('2027-03-01')).ok, false);
});

check('P6 sana yo\'q / noto\'g\'ri — BIRTHDATE_MISSING', () => {
  for (const v of [undefined, null, '', '   ', 'abc', '1990-13-40', 12345]) {
    assert.strictEqual(b.birthdayWindowCheck(v, tk('2026-12-07')).reason, 'BIRTHDATE_MISSING', String(v));
  }
});

check('P7 resolveBonusAmount: settings → eski settings/app → 10 000', () => {
  assert.deepStrictEqual(b.resolveBonusAmount({ amount: 7000, version: 3 }, { birthdayBonusAmount: 9000 }),
    { amount: 7000, version: 3, source: 'settings' });
  assert.deepStrictEqual(b.resolveBonusAmount(null, { birthdayBonusAmount: 9000 }),
    { amount: 9000, version: 0, source: 'legacy' });
  assert.deepStrictEqual(b.resolveBonusAmount(null, { birthdayBonusAmount: '8000.9' }),
    { amount: 8000, version: 0, source: 'legacy' });
  assert.deepStrictEqual(b.resolveBonusAmount(null, {}), { amount: 10000, version: 0, source: 'default' });
  assert.deepStrictEqual(b.resolveBonusAmount(null, null), { amount: 10000, version: 0, source: 'default' });
  assert.strictEqual(b.resolveBonusAmount(null, { birthdayBonusAmount: 'x' }).amount, null);
});

check('P8 amountErrorOf: 0 / manfiy / null — DISABLED; chekdan katta — OVER_CAP; chek — ha', () => {
  assert.strictEqual(b.amountErrorOf(0), 'BIRTHDAY_BONUS_DISABLED');
  assert.strictEqual(b.amountErrorOf(-5), 'BIRTHDAY_BONUS_DISABLED');
  assert.strictEqual(b.amountErrorOf(null), 'BIRTHDAY_BONUS_DISABLED');
  assert.strictEqual(b.amountErrorOf(b.AMOUNT_CAP_UZS + 1), 'BIRTHDAY_BONUS_OVER_CAP');
  assert.strictEqual(b.amountErrorOf(b.AMOUNT_CAP_UZS), null);
  assert.strictEqual(b.amountErrorOf(1), null);
});

check('P9 validAmountInput: faqat butun so\'m 0…chek (float, satr, manfiy, chekdan katta — yo\'q)', () => {
  for (const ok of [0, 1, 5000, b.AMOUNT_CAP_UZS]) assert.strictEqual(b.validAmountInput(ok), true, String(ok));
  for (const bad of [-1, 5000.5, '5000', null, undefined, NaN, Infinity, b.AMOUNT_CAP_UZS + 1]) {
    assert.strictEqual(b.validAmountInput(bad), false, String(bad));
  }
});

const failed = results.filter((x) => !x).length;
console.log(`\n${results.length - failed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
