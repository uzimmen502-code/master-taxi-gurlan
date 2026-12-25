/**
 * «AVA оилавий бонус» — соф қоидалар (SPEC §10; эга 2026-12-24 D1–D7, §14а).
 *   node functions/test/family_bonus_pure.test.js
 */
'use strict';
const assert = require('assert');
const fb = require('../family_bonus');
const inc = require('../incentives');
const kin = require('../tree_kinship');
const fl = require('../family_links');

let pass = 0; let fail = 0;
const t = (name, fn) => {
  try { fn(); pass++; console.log(`PASS - ${name}`); } catch (e) { fail++; console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 4).join(' | ') : e}`); }
};
const NOW = Date.UTC(2026, 11, 24, 7, 0, 0); // 2026-12-24 12:00 Тошкент
const def = () => fb.defaultConfig(NOW);
const throwsCode = (fn, code) => assert.throws(fn, (e) => e.code === code, code);

// ── tierAmount ──
t('tierAmount: 1, 5 → 10 000; 6, 100 → 5 000 (сукут, чексиз)', () => {
  const r = def().relative;
  assert.deepStrictEqual([1, 5, 6, 100].map((n) => fb.tierAmount(n, r)), [10000, 10000, 5000, 5000]);
});
t('tierAmount: unlimited:false — maxCount ичида 5 000, maxCount+1 → 0', () => {
  const r = { ...def().relative, unlimited: false, maxCount: 8 };
  assert.deepStrictEqual([8, 9].map((n) => fb.tierAmount(n, r)), [5000, 0]);
});
t('tierAmount: кўп поғона (кумулятив count), restAmount 0, бўш tiers, нотўғри n', () => {
  const r = { tiers: [{ count: 2, amount: 15000 }, { count: 5, amount: 8000 }], restAmount: 0, unlimited: true };
  assert.deepStrictEqual([1, 2, 3, 5, 6].map((n) => fb.tierAmount(n, r)), [15000, 15000, 8000, 8000, 0]);
  assert.strictEqual(fb.tierAmount(1, { tiers: [], restAmount: 3000, unlimited: true }), 3000);
  assert.deepStrictEqual([0, -1, 1.5, '2'].map((n) => fb.tierAmount(n, def().relative)), [0, 0, 0, 0]);
});
t('калькулятор: 10 қариндош + машина + рўйхат = 145 000 (эга мисоли)', () => {
  const c = def();
  let sum = c.registration.amount + c.car.amount;
  for (let n = 1; n <= 10; n++) sum += fb.tierAmount(n, c.relative);
  assert.strictEqual(sum, 145000);
});

// ── ageCheck (Тошкент куни) ──
const at = (y, m, d) => Date.UTC(y, m - 1, d) - 5 * 3600000 + 3600000; // Тошкент 01:00
t('ageCheck: 17 ёш бугун ✔, 16 ёш 364 кун ✘, 58 ✔, 59 туғилган куни ✘', () => {
  const c = def();
  assert.strictEqual(fb.ageCheck('2009-12-24', at(2026, 12, 24), c).ok, true);
  assert.strictEqual(fb.ageCheck('2009-12-25', at(2026, 12, 24), c).code, 'AGE_OUT_OF_RANGE');
  assert.strictEqual(fb.ageCheck('1968-12-25', at(2026, 12, 24), c).ok, true); // 58 ёш 364 кун
  assert.strictEqual(fb.ageCheck('1967-12-24', at(2026, 12, 24), c).code, 'AGE_OUT_OF_RANGE'); // 59 бугун
});
t('ageCheck: Тошкент ярим туни (UTC 19:00 = Тошкент 00:00 — эртанги кун), D.M.YYYY шакли, йўқ сана', () => {
  const c = def();
  const midnight = Date.UTC(2026, 11, 23, 19, 0, 0); // Тошкент 2026-12-24 00:00
  assert.strictEqual(fb.ageCheck('24.12.2009', midnight, c).ok, true);
  assert.strictEqual(fb.ageCheck('24.12.2009', midnight - 1, c).code, 'AGE_OUT_OF_RANGE');
  assert.strictEqual(fb.ageCheck('', NOW, c).code, 'AGE_UNKNOWN');
  assert.strictEqual(fb.ageCheck('2009-02-30', NOW, c).code, 'AGE_UNKNOWN');
});

// ── validateFamilyBonusConfig ──
t('validate: сукут ўтади ва ўзгармайди', () => {
  assert.deepStrictEqual(fb.validateFamilyBonusConfig(def()), def());
});
t('validate: float, манфий, >10 000 000, ўсмайдиган count, номаълум калит, maxCount', () => {
  const bad = (mut, code) => { const c = JSON.parse(JSON.stringify(def())); mut(c); throwsCode(() => fb.validateFamilyBonusConfig(c), code); };
  bad((c) => { c.registration.amount = 10000.5; }, 'VALIDATION_registration.amount');
  bad((c) => { c.car.amount = -1; }, 'VALIDATION_car.amount');
  bad((c) => { c.relative.tiers[0].amount = 10000001; }, 'VALIDATION_relative.tiers');
  bad((c) => { c.relative.tiers = [{ count: 5, amount: 1 }, { count: 5, amount: 1 }]; }, 'VALIDATION_relative.tiers');
  bad((c) => { c.relative.tiers = []; }, 'VALIDATION_relative.tiers');
  bad((c) => { c.extra = 1; }, 'VALIDATION_extra');
  bad((c) => { c.spend.foo = 1; }, 'VALIDATION_spend.foo');
  bad((c) => { c.relative.unlimited = false; c.relative.maxCount = 3; }, 'VALIDATION_relative.maxCount'); // < охирги count
  bad((c) => { c.relative.maxCount = 9; }, 'VALIDATION_relative.maxCount'); // unlimited + maxCount
  bad((c) => { c.relative.relations = ['uncle']; }, 'VALIDATION_relative.relations');
  bad((c) => { c.car.categories = []; }, 'VALIDATION_car.categories');
  bad((c) => { c.ageMax = 10; }, 'VALIDATION_ageMax');
  bad((c) => { c.stage = 'on'; }, 'VALIDATION_stage');
  bad((c) => { c.spend.maxOrderSharePct = 0; }, 'VALIDATION_spend.maxOrderSharePct');
  bad((c) => { c.registration.enabled = 'yes'; }, 'VALIDATION_registration.enabled');
  const ok = JSON.parse(JSON.stringify(def()));
  ok.relative.restAmount = 0; ok.relative.unlimited = false; ok.relative.maxCount = 5;
  assert.strictEqual(fb.validateFamilyBonusConfig(ok).relative.maxCount, 5);
});
t('changedKeys: фақат ўзгарган йўллар', () => {
  const a = def(); const b = JSON.parse(JSON.stringify(a));
  b.relative.tiers = [{ count: 5, amount: 12000 }]; b.stage = 'public';
  assert.deepStrictEqual(fb.changedKeys(a, b), ['relative.tiers', 'stage']);
  assert.deepStrictEqual(fb.changedKeys(a, a), []);
});

// ── 50% — БУЮРТМА бўйича (зиддият §13-4; аввал қизил) ──
const G = (id, rem, pct, extra = {}) => ({ id, programId: 'p', remaining: rem, buckets: { supermarket: rem }, maxOrderSharePct: pct, expiresAtMs: NOW + 86400000, ...extra });
t('computeIncentivePlan: 2 грант × 50% — opts йўқ → эскидек (ҳар грант алоҳида, 100% гача)', () => {
  const plan = inc.computeIncentivePlan([G('a', 100000, 50), G('b', 100000, 50)], [{ category: 'supermarket', total: 100000 }], NOW);
  assert.strictEqual(plan.total, 100000);
});
t('computeIncentivePlan: orderCapAmount — 2 грант × 50% → жами 50% (floor, бутун сон)', () => {
  const plan = inc.computeIncentivePlan([G('a', 100000, 100), G('b', 100000, 100)], [{ category: 'supermarket', total: 99999 }], NOW,
    { orderCapAmount: fb.orderCapOf(99999, { pct: 50 }) });
  assert.strictEqual(plan.total, 49999);
  assert.ok(Number.isSafeInteger(plan.total));
  assert.strictEqual(plan.perGrant.reduce((s, p) => s + p.amount, 0), 49999);
});
t('computeIncentivePlan: orderCap 0 → ҳеч нарса; грант ўз чегараси кичик бўлса — ўзиники', () => {
  assert.strictEqual(inc.computeIncentivePlan([G('a', 50000, 100)], [{ category: 'supermarket', total: 1000 }], NOW, { orderCapAmount: 0 }).total, 0);
  assert.strictEqual(inc.computeIncentivePlan([G('a', 50000, 20)], [{ category: 'supermarket', total: 1000 }], NOW, { orderCapAmount: 500 }).total, 200);
});
t('applySpendRules: оилавий грант — энг кам буюртмадан паст бўлса чиқади, улуши 100 (буюртма чегараси); эскиси ўзгармайди', () => {
  const gs = [G('f', 1000, 50, { programId: fb.CONFIG_ID }), G('o', 1000, 30)];
  assert.deepStrictEqual(fb.applySpendRules(gs, { pct: 50, minOrderAmount: 5000 }, 4999).map((g) => g.id), ['o']);
  const ok = fb.applySpendRules(gs, { pct: 50, minOrderAmount: 5000 }, 5000);
  assert.deepStrictEqual(ok.map((g) => [g.id, g.maxOrderSharePct]), [['f', 100], ['o', 30]]);
  assert.strictEqual(fb.applySpendRules(gs, null, 0), gs);
  assert.strictEqual(fb.orderCapOf(1000, null), undefined);
});
t('spendRulesOf: конфиг ёқилган → ҳар кимга қоида; off / йўқ → null (H1: босқич рўйхати йўқ)', () => {
  const cfg = { ...def(), kind: fb.CONFIG_ID, stage: 'public' };
  assert.deepStrictEqual(fb.spendRulesOf(cfg, '998900000001', ''), { pct: 50, minOrderAmount: 0 });
  assert.deepStrictEqual(fb.spendRulesOf(cfg, '998900000002', 'xiva'), { pct: 50, minOrderAmount: 0 });
  assert.strictEqual(fb.spendRulesOf({ ...cfg, stage: 'off' }, '998900000001', ''), null);
  assert.strictEqual(fb.spendRulesOf(null, '998900000001', ''), null);
});
// ── H1 (эга 2026-12-25): ички синов/пилот ойнаси йўқ — оилавий бонус фақат ON (public) / OFF; тўхтатиш — grantsPaused ──
t('H1 validate: stage фақат off | public; internal/pilot ва internalPhones/pilotDistrictIds калитлари рад', () => {
  const bad = (mut, code) => { const c = JSON.parse(JSON.stringify(def())); mut(c); throwsCode(() => fb.validateFamilyBonusConfig(c), code); };
  bad((c) => { c.stage = 'internal'; }, 'VALIDATION_stage');
  bad((c) => { c.stage = 'pilot'; }, 'VALIDATION_stage');
  bad((c) => { c.internalPhones = []; }, 'VALIDATION_internalPhones');
  bad((c) => { c.pilotDistrictIds = []; }, 'VALIDATION_pilotDistrictIds');
  assert.deepStrictEqual(fb.STAGES, ['off', 'public']);
  assert.strictEqual('internalPhones' in def(), false);
  assert.strictEqual(fb.validateFamilyBonusConfig({ ...def(), stage: 'public' }).stage, 'public');
});
t('H1 stageAllows: public — ҳар ким (рақам/туман рўйхати йўқ); эски internal/pilot ҳужжати → ўчиқ (эски двигател)', () => {
  const on = { ...def(), kind: fb.CONFIG_ID, stage: 'public' };
  assert.deepStrictEqual(['998900000001', '998900000002'].map((k) => fb.stageAllows(on, k, '')), [true, true]);
  for (const st of ['internal', 'pilot', 'off']) {
    const c = { ...def(), kind: fb.CONFIG_ID, stage: st, internalPhones: ['998900000001'] };
    assert.deepStrictEqual([fb.engineActive(c), fb.stageAllows(c, '998900000001', '')], [false, false], st);
  }
  assert.strictEqual(fb.editableOf({ kind: fb.CONFIG_ID, stage: 'internal' }, NOW).stage, 'off');
});
t('carBucketOf: battery+oil+tire (саралланган)', () => {
  assert.strictEqual(fb.carBucketOf(['tire', 'oil', 'battery']), 'battery+oil+tire');
});

// ── бобо / буви / набира (bonusRelation) ──
const N = (id, gender, f, m, extra = {}) => ({ id, gender, fatherId: f || null, motherId: m || null, spouseId: null, ...extra });
const fam = [
  N('I', 'male', 'F', 'M'), N('F', 'male', 'GF', 'GM'), N('M', 'female', 'MGF', 'MGM'),
  N('GF', 'male'), N('GM', 'female'), N('MGF', 'male'), N('MGM', 'female'), N('GX', ''),
  N('K', 'male', 'I'), N('KK', 'female', 'K'), N('KD', '', 'K'),
];
t('bonusRelation: ота томон бобо/буви, она томон бобо/буви', () => {
  assert.deepStrictEqual(['GF', 'GM', 'MGF', 'MGM'].map((x) => kin.bonusRelation(fam, 'I', x)),
    ['grandfather', 'grandmother', 'grandfather', 'grandmother']);
});
t('bonusRelation: набира (ўғил/қиз), жинс номаълум → null, тўғридан-тўғри муносабат ўзгармайди', () => {
  assert.strictEqual(kin.bonusRelation(fam, 'I', 'KK'), 'granddaughter');
  assert.strictEqual(kin.bonusRelation(fam, 'I', 'KD'), null);
  assert.strictEqual(kin.bonusRelation(fam, 'I', 'F'), 'father');
  assert.strictEqual(kin.bonusRelation(fam, 'I', 'K'), 'son');
  const famX = fam.map((n) => (n.id === 'F' ? { ...n, motherId: 'GX' } : n));
  assert.strictEqual(kin.bonusRelation(famX, 'I', 'GX'), null);
});
t('bonusRelation: redirect бўйича (бобо тугуни бирлаштирилган)', () => {
  const famR = fam.map((n) => (n.id === 'F' ? { ...n, fatherId: 'OLD' } : n));
  assert.strictEqual(kin.bonusRelation(famR, 'I', 'GF', { OLD: 'GF' }), 'grandfather');
});
t('reverseRelation/counterOf/capsOf: бобо ↔ набира, чегаралар 4 / 60', () => {
  assert.deepStrictEqual([fl.reverseRelation('grandfather', 'male'), fl.reverseRelation('grandmother', 'female'), fl.reverseRelation('grandfather', '')],
    ['grandson', 'granddaughter', null]);
  assert.deepStrictEqual([fl.reverseRelation('grandson', 'male'), fl.reverseRelation('granddaughter', 'female')], ['grandfather', 'grandmother']);
  assert.deepStrictEqual([fl.counterOf('grandmother'), fl.counterOf('granddaughter')], ['grandparents', 'grandchildren']);
  const caps = fl.capsOf(null);
  assert.deepStrictEqual([caps.grandparents, caps.grandchildren], [4, 60]);
});

// ── M3 (эга 2026-12-25): ёш фарқи — ота/она ≥15, бобо/буви ≥30 (иккала йўналиш), бошқалар текширилмайди ──
t('M3 ageGapCheck: ота 15 йил роппа-роса ✔, 1 кун кам ✘; фарзанд томондан ҳам; бобо 30; ака-ука/турмуш ўртоғи — текширилмайди', () => {
  const ok = (rel, self, other) => fb.ageGapCheck(rel, self, other).ok;
  assert.strictEqual(ok('father', '2000-03-10', '1985-03-10'), true);
  assert.strictEqual(ok('father', '2000-03-10', '1985-03-11'), false);
  assert.strictEqual(fb.ageGapCheck('mother', '2000-03-10', '1990-01-01').code, 'AGE_GAP_IMPLAUSIBLE');
  assert.strictEqual(ok('son', '1985-03-10', '2000-03-10'), true);
  assert.strictEqual(ok('daughter', '1985-03-11', '2000-03-10'), false);
  assert.strictEqual(ok('grandfather', '2000-02-29', '1970-02-28'), true);
  assert.strictEqual(ok('grandmother', '2000-03-10', '1970-03-11'), false);
  assert.strictEqual(ok('grandson', '1970-03-10', '2000-03-10'), true);
  assert.strictEqual(ok('granddaughter', '1971-03-10', '2000-03-10'), false);
  assert.strictEqual(ok('father', '2000-03-10', '2010-01-01'), false, 'отаси боласидан ёш');
  for (const rel of ['brother', 'sister', 'spouse']) assert.strictEqual(ok(rel, '2000-03-10', '1940-01-01'), true, rel);
  assert.strictEqual(fb.ageGapCheck('father', '', '1980-01-01').code, 'AGE_UNKNOWN');
  assert.deepStrictEqual(fb.AGE_GAP_YEARS, { parent: 15, grandparent: 30 });
});

// ── L13: ҳисоб ўчиб куйган (forfeited) грантга бекор қилишдаги қайтариш — counters forfeitedAmount (expiredAmount эмас) ──
t('L13 commitIncentiveRefundInTx: forfeited грант → refund_forfeit, spent→forfeited; муддати ўтган → spent→expired', () => {
  const FV = { increment: (n) => ({ inc: n }), serverTimestamp: () => 'TS' };
  const fakeDb = { collection: (c) => ({ doc: (id) => ({ path: `${c}/${id}`, id }) }) };
  const run = (status, expMs, programId) => {
    const ops = [];
    const t = { update: (ref, d) => ops.push(['u', ref.path, d]), create: (ref, d) => ops.push(['c', ref.path, d]),
      set: (ref, d) => ops.push(['s', ref.path, d]) };
    const snap = { exists: true, data: () => ({ status, expiresAt: { toMillis: () => expMs }, remaining: 0, buckets: {} }) };
    const ctx = { uid: '998900000001', orderId: 'o1', entries: [{ pg: { grantId: 'g1', programId, amount: 700, byBucket: {} },
      ref: { path: 'incentive_grants/g1' }, snap, ledgerRef: { path: 'incentive_ledger/refund_o1_g1' }, done: false }] };
    const restored = inc.commitIncentiveRefundInTx(t, fakeDb, { firestore: { FieldValue: FV } }, ctx, { actor: 'x', nowMs: NOW });
    return { restored, ops };
  };
  const f = run('forfeited', NOW + 86400000, 'women_100k');
  const cnt = f.ops.find((o) => o[1] === 'incentive_programs/women_100k')[2];
  assert.deepStrictEqual([f.restored, cnt['counters.spentAmount'], cnt['counters.forfeitedAmount'], cnt['counters.expiredAmount']],
    [0, { inc: -700 }, { inc: 700 }, undefined]);
  assert.strictEqual(f.ops.find((o) => o[0] === 'c')[2].type, 'refund_forfeit');
  const e = run('active', NOW - 1000, 'women_100k');
  const cnt2 = e.ops.find((o) => o[1] === 'incentive_programs/women_100k')[2];
  assert.deepStrictEqual([cnt2['counters.expiredAmount'], cnt2['counters.forfeitedAmount']], [{ inc: 700 }, undefined]);
  const fam = run('forfeited', NOW + 86400000, fb.CONFIG_ID);
  const sh = fam.ops.find((o) => String(o[1]).startsWith('incentive_program_counters/'))[2];
  assert.deepStrictEqual([sh.counters.spentAmount, sh.counters.forfeitedAmount, sh.counters.expiredAmount], [{ inc: -700 }, { inc: 700 }, undefined]);
});

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
