/**
 * Профил машинаси бонуси вақтинча тўхтатилган (эга 2026-12-06, «буни чекла»).
 * Ёқилган ҳисобланади ФАҚАТ `carProfileBonusEnabled === true` бўлса; сумма аввалгидек 1…100 000, акс ҳолда 5 000.
 *   node functions/test/car_profile_bonus.test.js
 */
'use strict';

const assert = require('assert');
const fs = require('fs');
const path = require('path');
const { carProfileBonusSettings, CAR_PROFILE_BONUS_DEFAULT } = require('../car_profile_bonus');

let pass = 0;
let fail = 0;
function check(name, fn) {
  try { fn(); pass++; console.log(`  ok  ${name}`); } catch (e) { fail++; console.log(`  FAIL ${name}: ${e.message}`); }
}

check('P1 ҳужжат йўқ (null) — ўчиқ, сумма 5 000', () => {
  assert.deepStrictEqual(carProfileBonusSettings(null), { enabled: false, amount: CAR_PROFILE_BONUS_DEFAULT });
});
check('P2 майдон йўқ — ўчиқ (эски production ҳолати)', () => {
  assert.strictEqual(carProfileBonusSettings({ carProfileBonusAmount: 5000 }).enabled, false);
});
check('P3 truthy, лекин true эмас — ўчиқ', () => {
  for (const v of ['true', 1, 'yes', {}, [true]]) {
    assert.strictEqual(carProfileBonusSettings({ carProfileBonusEnabled: v }).enabled, false, JSON.stringify(v));
  }
});
check('P4 false — ўчиқ', () => {
  assert.strictEqual(carProfileBonusSettings({ carProfileBonusEnabled: false }).enabled, false);
});
check('P5 true — ёқилган, сумма созламадан', () => {
  assert.deepStrictEqual(carProfileBonusSettings({ carProfileBonusEnabled: true, carProfileBonusAmount: 7000 }),
    { enabled: true, amount: 7000 });
});
check('B1 сумма чегаралари: 1 ва 100 000 — қабул; 0, манфий, 100 001, матн — 5 000', () => {
  assert.strictEqual(carProfileBonusSettings({ carProfileBonusAmount: 1 }).amount, 1);
  assert.strictEqual(carProfileBonusSettings({ carProfileBonusAmount: 100000 }).amount, 100000);
  for (const v of [0, -5, 100001, 'abc', null]) {
    assert.strictEqual(carProfileBonusSettings({ carProfileBonusAmount: v }).amount, CAR_PROFILE_BONUS_DEFAULT, String(v));
  }
});
check('S1 claimCarProfileBonus ёқилмаган бўлса пул ёзишдан ОЛДИН рад этади (манба текшируви)', () => {
  const src = fs.readFileSync(path.join(__dirname, '..', 'index.js'), 'utf8');
  const start = src.indexOf('exports.claimCarProfileBonus');
  assert.ok(start > 0, 'claimCarProfileBonus топилмади');
  const body = src.slice(start, src.indexOf('\nexports.', start + 10));
  const guard = body.indexOf("if (!bonusCfg.enabled)");
  const firstWrite = body.indexOf('runTransaction');
  assert.ok(guard > 0, 'enabled текшируви йўқ');
  assert.ok(firstWrite > guard, 'текширув транзакциядан кейин турибди');
  assert.ok(/'failed-precondition', 'car_bonus_paused'/.test(body), 'рад жавоби йўқ');
});

console.log(`\ncar_profile_bonus: ${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
