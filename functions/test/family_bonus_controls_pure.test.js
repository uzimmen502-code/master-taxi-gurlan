/**
 * «AVA оилавий бонус» — админ бошқаруви (эга 2026-12-25): соф қоидалар.
 *   node functions/test/family_bonus_controls_pure.test.js
 *
 * Қулф:
 *   G*  ёш фарқи конфигда (relative.ageGap, сукут 15/30, бутун 1…100, эски ҳужжат/версия — сукут)
 *   O*  car.onePerPerson (сукут true; эски ҳужжат — true)
 *   P*  сарфни тўхтатиш — ягона дарвоза (spendRulesOf/applySpendRules/planWithRules); суғурта йўли оилавий грантни ишлатолмайди
 *   E*  «тўхтатилган кунлар қайтарилсин» — incentives.effectiveExpiry (эга мисоли +31 кун; ўртада берилган грант; икки
 *       тўхташ; муддатдан кейинги тўхташ; ҳозир тўхтаб турган — куймайди; чегара лаҳзаси; эски ҳужжатлар аввалгидек)
 *   D*  кунлик ҳисоблагич ҳужжати (Тошкент куни, shard); қайтариш амалдаги муддат билан
 *   L*  оила тармоғи чегаралари (LIMIT_BOUNDS — ягона манба)
 *   T*  хато матнлари 3 тилда
 */
'use strict';
const assert = require('assert');
const fb = require('../family_bonus');
const inc = require('../incentives');
const fc = require('../family_config');

let pass = 0; let fail = 0;
const t = (name, fn) => {
  try { fn(); pass++; console.log(`PASS - ${name}`); } catch (e) { fail++; console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 4).join(' | ') : e}`); }
};
const DAY = 86400000;
const HOUR = 3600000;
/** Тошкент вақти → ms. */
const tk = (y, m, d, h = 0, min = 0) => Date.UTC(y, m - 1, d, h, min) - 5 * HOUR;
const NOW = tk(2026, 12, 25, 12);
const def = () => fb.defaultConfig(NOW);
const throwsCode = (fn, code) => assert.throws(fn, (e) => e.code === code, code);
const FAM = fb.CONFIG_ID;
const pauseOf = (doc) => inc.spendPauseOf(doc);

// ══════════ G: ёш фарқи ══════════
t('G1 сукут конфиг: relative.ageGap 15/30; киришда йўқ бўлса — 15/30 (эски админ бандли)', () => {
  assert.deepStrictEqual(def().relative.ageGap, { parentYears: 15, grandparentYears: 30 });
  const c = def(); delete c.relative.ageGap;
  assert.deepStrictEqual(fb.validateFamilyBonusConfig(c).relative.ageGap, { parentYears: 15, grandparentYears: 30 });
});
t('G2 текширув: 1 ва 100 ✔ (чегара); 0, 101, 15.5, "15", манфий, калит йўқ, ортиқча калит, объект эмас ✘', () => {
  const ok = (p, g) => { const c = def(); c.relative.ageGap = { parentYears: p, grandparentYears: g }; return fb.validateFamilyBonusConfig(c).relative.ageGap; };
  assert.deepStrictEqual(ok(1, 100), { parentYears: 1, grandparentYears: 100 });
  assert.deepStrictEqual(ok(18, 40), { parentYears: 18, grandparentYears: 40 });
  for (const bad of [0, 101, 15.5, '15', -3, null, NaN]) {
    throwsCode(() => ok(bad, 30), 'VALIDATION_relative.ageGap.parentYears');
    throwsCode(() => ok(15, bad), 'VALIDATION_relative.ageGap.grandparentYears');
  }
  const c1 = def(); c1.relative.ageGap = { parentYears: 15 };
  throwsCode(() => fb.validateFamilyBonusConfig(c1), 'VALIDATION_relative.ageGap.grandparentYears');
  const c2 = def(); c2.relative.ageGap = { parentYears: 15, grandparentYears: 30, uncleYears: 5 };
  throwsCode(() => fb.validateFamilyBonusConfig(c2), 'VALIDATION_relative.ageGap.uncleYears'); // номаълум калит — мавжуд қоида (йўл билан)
  const c3 = def(); c3.relative.ageGap = 15;
  throwsCode(() => fb.validateFamilyBonusConfig(c3), 'VALIDATION_relative.ageGap');
});
t('G3 editableOf: эски ҳужжат (ageGap йўқ) → 15/30; сақланган 18/40 → 18/40; бузуқ қиймат → сукут (майдон бўйича)', () => {
  const stored = (rel) => fb.editableOf({ kind: FAM, stage: 'public', relative: rel }, NOW).relative.ageGap;
  assert.deepStrictEqual(stored({ enabled: true }), { parentYears: 15, grandparentYears: 30 });
  assert.deepStrictEqual(stored({ ageGap: { parentYears: 18, grandparentYears: 40 } }), { parentYears: 18, grandparentYears: 40 });
  assert.deepStrictEqual(stored({ ageGap: { parentYears: 0, grandparentYears: 'x' } }), { parentYears: 15, grandparentYears: 30 });
  assert.deepStrictEqual(stored({ ageGap: { parentYears: 20 } }), { parentYears: 20, grandparentYears: 30 });
  assert.deepStrictEqual(fb.editableOf(null, NOW).relative.ageGap, { parentYears: 15, grandparentYears: 30 });
});
t('G4 ageGapCheck: чегара конфигдан — фарқ = талаб ✔, талаб−1 ✘ (needYears қайтади); бобо — grandparentYears; берилмаса 15/30', () => {
  // ота 1980-06-01, фарзанд 1996-06-01 → фарқ 16 йил
  const f = '1980-06-01'; const s = '1996-06-01';
  assert.strictEqual(fb.ageGapCheck('father', s, f).ok, true, 'сукут 15: 16 ≥ 15');
  assert.strictEqual(fb.ageGapCheck('father', s, f, { parentYears: 16, grandparentYears: 30 }).ok, true, 'чегара: 16 ≥ 16');
  const r = fb.ageGapCheck('father', s, f, { parentYears: 17, grandparentYears: 30 });
  assert.deepStrictEqual([r.ok, r.code, r.gap, r.needYears], [false, 'AGE_GAP_IMPLAUSIBLE', 16, 17]);
  assert.strictEqual(fb.ageGapCheck('son', f, s, { parentYears: 17, grandparentYears: 30 }).code, 'AGE_GAP_IMPLAUSIBLE', 'иккала йўналиш');
  // бобо 1950-01-01, невара 1985-01-01 → 35 йил
  assert.strictEqual(fb.ageGapCheck('grandfather', '1985-01-01', '1950-01-01', { parentYears: 15, grandparentYears: 35 }).ok, true);
  assert.strictEqual(fb.ageGapCheck('grandson', '1950-01-01', '1985-01-01', { parentYears: 15, grandparentYears: 36 }).needYears, 36);
  assert.strictEqual(fb.ageGapCheck('brother', s, f, { parentYears: 99, grandparentYears: 99 }).ok, true, 'ака-ука — текширилмайди');
  // бузуқ gapYears → сукут 15/30
  assert.strictEqual(fb.ageGapCheck('father', s, f, { parentYears: 'x' }).ok, true);
  assert.strictEqual(fb.ageGapCheck('father', s, '1982-06-01', null).code, 'AGE_GAP_IMPLAUSIBLE');
});
t('G5 keepOptional: юборилмаган ageGap / onePerPerson — жорий сақланган қиймат қолади; юборилгани — ўзи; before йўқ — ўзгаришсиз', () => {
  const before = fb.editableOf({ relative: { ageGap: { parentYears: 18, grandparentYears: 40 } }, car: { onePerPerson: false } }, NOW);
  const input = def(); delete input.relative.ageGap; delete input.car.onePerPerson;
  const kept = fb.validateFamilyBonusConfig(fb.keepOptional(input, before));
  assert.deepStrictEqual([kept.relative.ageGap, kept.car.onePerPerson], [{ parentYears: 18, grandparentYears: 40 }, false]);
  assert.strictEqual(input.relative.ageGap, undefined, 'кириш ўзгартирилмайди');
  const given = def(); given.relative.ageGap = { parentYears: 20, grandparentYears: 45 }; given.car.onePerPerson = true;
  const g = fb.validateFamilyBonusConfig(fb.keepOptional(given, before));
  assert.deepStrictEqual([g.relative.ageGap, g.car.onePerPerson], [{ parentYears: 20, grandparentYears: 45 }, true]);
  assert.strictEqual(fb.keepOptional(input, null), input);
});
t('G6 changedKeys: ёш фарқи ва onePerPerson йўллари тарихда кўринади', () => {
  const a = fb.editableOf(null, NOW);
  const b = JSON.parse(JSON.stringify(a)); b.relative.ageGap.parentYears = 18; b.car.onePerPerson = false;
  assert.deepStrictEqual(fb.changedKeys(a, b), ['car.onePerPerson', 'relative.ageGap.parentYears']);
});

// ══════════ O: бир кишига битта машина бонуси ══════════
t('O1 car.onePerPerson: сукут true; киришда йўқ → true; false қабул; bool эмас ✘; эски ҳужжат → true; сақланган false → false', () => {
  assert.strictEqual(def().car.onePerPerson, true);
  const c = def(); delete c.car.onePerPerson;
  assert.strictEqual(fb.validateFamilyBonusConfig(c).car.onePerPerson, true);
  const c2 = def(); c2.car.onePerPerson = false;
  assert.strictEqual(fb.validateFamilyBonusConfig(c2).car.onePerPerson, false);
  for (const bad of [0, 1, 'false', null]) {
    const c3 = def(); c3.car.onePerPerson = bad;
    throwsCode(() => fb.validateFamilyBonusConfig(c3), 'VALIDATION_car.onePerPerson');
  }
  assert.strictEqual(fb.editableOf({ car: { enabled: true, amount: 20000 } }, NOW).car.onePerPerson, true);
  assert.strictEqual(fb.editableOf({ car: { onePerPerson: false } }, NOW).car.onePerPerson, false);
  assert.strictEqual(fb.editableOf({ car: { onePerPerson: 'no' } }, NOW).car.onePerPerson, true, 'фақат аниқ false ўчиради');
});

// ══════════ P: сарфни тўхтатиш — ягона дарвоза ══════════
const cfgDoc = (over = {}) => ({ kind: FAM, stage: 'public', spend: { validityDays: 365, minOrderAmount: 0, maxOrderSharePct: 50 }, ...over });
const grant = (id, programId, buckets, over = {}) => ({ id, programId, remaining: Object.values(buckets).reduce((a, b) => a + b, 0), buckets,
  maxOrderSharePct: 100, expiresAtMs: NOW + 90 * DAY, createdAtMs: NOW - 10 * DAY, ...over });
t('P1 spendRulesOf: тўхташ майдонлари йўқ (эски ҳужжат) → айнан { pct, minOrderAmount } (аввалги хулқ); ўчиқ → null', () => {
  assert.deepStrictEqual(fb.spendRulesOf(cfgDoc(), '998900000001', 'gurlan'), { pct: 50, minOrderAmount: 0 });
  assert.strictEqual(fb.spendRulesOf(cfgDoc({ stage: 'off' }), '998900000001', 'gurlan'), null);
  assert.strictEqual(fb.spendRulesOf(null, '998900000001', 'gurlan'), null);
  assert.deepStrictEqual(fb.spendRulesOf(cfgDoc({ spendPaused: false, spendPauses: [] }), 'x', 'y'), { pct: 50, minOrderAmount: 0 });
});
t('P2 spendRulesOf: тўхтатилган → spendPaused:true; дастур ўчиқ бўлса ҳам (pct:null) тўхташ кучда', () => {
  const on = fb.spendRulesOf(cfgDoc({ spendPaused: true, spendPausedAtMs: NOW - HOUR }), 'x', 'y');
  assert.deepStrictEqual([on.pct, on.minOrderAmount, on.spendPaused, on.pause.paused, on.pause.sinceMs], [50, 0, true, true, NOW - HOUR]);
  const off = fb.spendRulesOf(cfgDoc({ stage: 'off', spendPaused: true, spendPausedAtMs: NOW - HOUR }), 'x', 'y');
  assert.deepStrictEqual([off.pct, off.minOrderAmount, off.spendPaused], [null, 0, true]);
  assert.strictEqual(fb.orderCapOf(100000, off), undefined, 'ўчиқ дастур — буюртма чегараси йўқ (эскидек)');
  assert.strictEqual(fb.orderCapOf(100001, on), 50000, 'floor');
});
t('P3 тўхтатилганда оилавий бонуснинг УЧАЛА тури режага кирмайди; эски дастур гранти ишлайди; давомида — яна ишлайди', () => {
  const grants = [
    grant('ava_reg_1', FAM, { supermarket: 50000 }),
    grant('relative_link_1_x', FAM, { supermarket: 10000 }),
    grant('ava_car_1', FAM, { 'battery+oil+tire': 20000 }),
    grant('old_rel', 'relative_link', { supermarket: 30000 }),
  ];
  const lines = [{ category: 'supermarket', total: 200000 }, { category: 'oil', total: 100000 }];
  const paused = fb.spendRulesOf(cfgDoc({ spendPaused: true, spendPausedAtMs: NOW - HOUR }), 'x', 'y');
  const p = fb.planWithRules(grants, lines, NOW, paused, 300000);
  assert.deepStrictEqual(p.perGrant.map((g) => [g.grantId, g.amount]), [['old_rel', 30000]]);
  assert.strictEqual(p.total, 30000, 'фойдаланувчи қолганини ўз пули билан тўлайди');
  const resumed = fb.spendRulesOf(cfgDoc({ spendPaused: false, spendPauses: [{ startMs: NOW - HOUR, endMs: NOW - 1 }] }), 'x', 'y');
  const r = fb.planWithRules(grants, lines, NOW, resumed, 300000);
  assert.deepStrictEqual(r.perGrant.map((g) => g.grantId).sort(), ['ava_car_1', 'ava_reg_1', 'old_rel', 'relative_link_1_x']);
  assert.strictEqual(r.total, 110000);
  // дастур ўчиқ + тўхтатилган: оилавий грантлар чиқади, эски грант ўз улуши билан
  const off = fb.spendRulesOf(cfgDoc({ stage: 'off', spendPaused: true, spendPausedAtMs: NOW - HOUR }), 'x', 'y');
  assert.deepStrictEqual(fb.planWithRules(grants, lines, NOW, off, 300000).perGrant.map((g) => g.grantId), ['old_rel']);
});
t('P4 applySpendRules: rules null → ўзгаришсиз (айнан шу массив); тўхташ йўқ → аввалгидек (улуш 100, энг кам буюртма)', () => {
  const grants = [grant('a', FAM, { supermarket: 1000 }, { maxOrderSharePct: 50 })];
  assert.strictEqual(fb.applySpendRules(grants, null, 1000, NOW), grants);
  const out = fb.applySpendRules(grants, { pct: 50, minOrderAmount: 0 }, 1000, NOW);
  assert.deepStrictEqual([out[0].maxOrderSharePct, out[0].expiresAtMs], [100, grants[0].expiresAtMs]);
  assert.deepStrictEqual(fb.applySpendRules(grants, { pct: 50, minOrderAmount: 5000 }, 1000, NOW), []);
});
t('P5 суғурта тўлови (category insurance) оилавий бонус грантларини ишлата ОЛМАЙДИ (бакет мос эмас) — у ерда дарвоза керак эмас', () => {
  const grants = [grant('ava_reg_1', FAM, { supermarket: 50000 }), grant('ava_car_1', FAM, { 'battery+oil+tire': 20000 })];
  const p = inc.computeIncentivePlan(grants, [{ category: 'insurance', total: 500000 }], NOW);
  assert.deepStrictEqual([p.total, p.perGrant], [0, []]);
});

// ══════════ E: тўхтатилган кунлар қайтарилади ══════════
const g365 = (createdMs, over = {}) => ({ programId: FAM, createdAtMs: createdMs, expiresAtMs: createdMs + 365 * DAY, ...over });
t('E1 ЭГА МИСОЛИ: 1-январда берилган, 365 кун; сарф 1-мартда тўхтади, 1-апрелда давом этди (31 кун) → 31 кун кеч куяди', () => {
  const g = g365(tk(2027, 1, 1));
  const pause = pauseOf({ spendPaused: false, spendPauses: [{ startMs: tk(2027, 3, 1), endMs: tk(2027, 4, 1) }] });
  const e = inc.effectiveExpiry(g, pause, tk(2027, 6, 1));
  assert.strictEqual(e.baseMs, tk(2028, 1, 1), 'асл муддат: 31-декабрь охири');
  assert.strictEqual(e.ms, tk(2028, 2, 1), 'амалдаги: 31-январь охири (+31 кун)');
  assert.deepStrictEqual([e.extraMs, e.frozen], [31 * DAY, false]);
  assert.strictEqual(inc.expiryAlive(e, tk(2028, 1, 15)), true, 'асл муддатдан кейин ҳам яроқли');
  assert.strictEqual(inc.expiryAlive(e, tk(2028, 2, 1)), false, 'амалдаги муддат лаҳзасида куяди');
});
t('E2 тўхташ ўртасида берилган грант — фақат яратилганидан кейинги қисми (15-мартда берилган → 17 кун)', () => {
  const g = g365(tk(2027, 3, 15));
  const pause = pauseOf({ spendPauses: [{ startMs: tk(2027, 3, 1), endMs: tk(2027, 4, 1) }] });
  assert.strictEqual(inc.effectiveExpiry(g, pause, NOW).extraMs, 17 * DAY);
  // тўхташдан КЕЙИН берилган грант — ҳеч нарса
  assert.strictEqual(inc.effectiveExpiry(g365(tk(2027, 4, 2)), pause, NOW).extraMs, 0);
});
t('E3 икки тўхташ қўшилади (31 + 10 кун); биринчиси муддатни сургани учун иккинчиси ҳам ҳисобга киради', () => {
  const g = g365(tk(2027, 1, 1));
  const two = pauseOf({ spendPauses: [{ startMs: tk(2027, 3, 1), endMs: tk(2027, 4, 1) }, { startMs: tk(2027, 7, 1), endMs: tk(2027, 7, 11) }] });
  assert.strictEqual(inc.effectiveExpiry(g, two, NOW).extraMs, 41 * DAY);
  // иккинчи тўхташ асл муддатдан кейин, лекин сурилган муддат ичида бошланади → ҳисобга киради
  const chain = pauseOf({ spendPauses: [{ startMs: tk(2027, 3, 1), endMs: tk(2027, 4, 1) }, { startMs: tk(2028, 1, 10), endMs: tk(2028, 1, 20) }] });
  assert.strictEqual(inc.effectiveExpiry(g, chain, NOW).ms, tk(2028, 2, 11));
  // тартибсиз сақланган рўйхат ҳам бир хил натижа
  const shuffled = pauseOf({ spendPauses: [{ startMs: tk(2027, 7, 1), endMs: tk(2027, 7, 11) }, { startMs: tk(2027, 3, 1), endMs: tk(2027, 4, 1) }] });
  assert.strictEqual(inc.effectiveExpiry(g, shuffled, NOW).extraMs, 41 * DAY);
});
t('E4 муддати (амалда) ўтгандан КЕЙИН бошланган тўхташ — ҳеч нарса; айнан муддат лаҳзасида бошланган — ҳам йўқ; 1 мс олдин — киради', () => {
  const g = g365(tk(2027, 1, 1));
  const exp = tk(2028, 1, 1);
  const after = pauseOf({ spendPauses: [{ startMs: exp + DAY, endMs: exp + 11 * DAY }] });
  assert.deepStrictEqual([inc.effectiveExpiry(g, after, exp + 20 * DAY).ms, inc.effectiveExpiry(g, after, exp + 20 * DAY).extraMs], [exp, 0]);
  const at = pauseOf({ spendPauses: [{ startMs: exp, endMs: exp + 10 * DAY }] });
  assert.strictEqual(inc.effectiveExpiry(g, at, NOW).ms, exp, 'чегара: start == муддат');
  const before = pauseOf({ spendPauses: [{ startMs: exp - 1, endMs: exp + 10 * DAY - 1 }] });
  assert.strictEqual(inc.effectiveExpiry(g, before, NOW).ms, exp + 10 * DAY, 'чегара: start == муддат − 1 мс');
});
t('E5 ҳозир тўхтаб турибди: грант КУЙМАЙДИ (frozen), муддат сурилиб боради; тўхташ муддатдан кейин бошланган бўлса — музламайди', () => {
  const g = g365(tk(2027, 1, 1));
  const exp = tk(2028, 1, 1);
  const paused = pauseOf({ spendPaused: true, spendPausedAtMs: exp - 2 * DAY });
  for (const now of [exp - DAY, exp, exp + 30 * DAY, exp + 900 * DAY]) {
    const e = inc.effectiveExpiry(g, paused, now);
    assert.ok(e.frozen && e.ms > now && inc.expiryAlive(e, now), `куймайди: ${now - exp}`);
  }
  const late = pauseOf({ spendPaused: true, spendPausedAtMs: exp + DAY });
  const e2 = inc.effectiveExpiry(g, late, exp + 2 * DAY);
  assert.deepStrictEqual([e2.frozen, e2.ms, inc.expiryAlive(e2, exp + 2 * DAY)], [false, exp, false]);
  // spendPausedAtMs йўқ (бузуқ ҳужжат) — «ҳозирдан» деб олинади: яроқли грант музлайди, ўтгани — йўқ
  const noSince = pauseOf({ spendPaused: true });
  assert.strictEqual(inc.effectiveExpiry(g, noSince, exp - 1).frozen, true);
  assert.strictEqual(inc.effectiveExpiry(g, noSince, exp).frozen, false);
});
t('E6 давом эттириш — узлуксиз: тўхтаб турган пайтдаги қиймат = ёпилган оралиқ қиймати; қолган муддат камаймайди', () => {
  const g = g365(tk(2027, 1, 1));
  const since = tk(2027, 12, 31, 12); // муддатдан 12 соат олдин тўхтади
  const resumeAt = since + 40 * DAY + 5 * HOUR;
  const frozen = inc.effectiveExpiry(g, pauseOf({ spendPaused: true, spendPausedAtMs: since }), resumeAt);
  const closed = inc.effectiveExpiry(g, pauseOf({ spendPauses: [{ startMs: since, endMs: resumeAt }] }), resumeAt);
  assert.strictEqual(closed.ms, frozen.ms);
  assert.ok(closed.ms - resumeAt >= 12 * HOUR, 'давом этгандан кейин камида тўхташ пайтидаги қолдиқ (12 соат) қолади');
  assert.strictEqual(closed.extraMs, 41 * DAY, '40 кун 5 соат → 41 кун (юқорига)');
});
t('E7 яхлитлаш (PROPOSED): ҳар тўхташ тўлиқ кунларга ЮҚОРИГА — 1 соат → +1 кун; айнан 2 кун → +2 кун', () => {
  const g = g365(tk(2027, 1, 1));
  assert.strictEqual(inc.effectiveExpiry(g, pauseOf({ spendPauses: [{ startMs: tk(2027, 5, 1), endMs: tk(2027, 5, 1, 1) }] }), NOW).extraMs, DAY);
  assert.strictEqual(inc.effectiveExpiry(g, pauseOf({ spendPauses: [{ startMs: tk(2027, 5, 1), endMs: tk(2027, 5, 3) }] }), NOW).extraMs, 2 * DAY);
  assert.strictEqual(inc.effectiveExpiry(g, pauseOf({ spendPauses: [{ startMs: tk(2027, 5, 1), endMs: tk(2027, 5, 3) + 1 }] }), NOW).extraMs, 3 * DAY);
});
t('E8 фақат ava_family_bonus: бошқа дастур гранти ўзгармайди (тўхтаб турганда ҳам куяди)', () => {
  const pause = pauseOf({ spendPaused: true, spendPausedAtMs: tk(2027, 3, 1), spendPauses: [{ startMs: tk(2027, 1, 5), endMs: tk(2027, 2, 5) }] });
  for (const programId of ['women_100k', 'relative_link', 'car', 'spouse_link', undefined]) {
    const g = { ...g365(tk(2027, 1, 1)), programId };
    const e = inc.effectiveExpiry(g, pause, tk(2029, 1, 1));
    assert.deepStrictEqual([e.ms, e.extraMs, e.frozen, inc.expiryAlive(e, tk(2029, 1, 1))], [g.expiresAtMs, 0, false, false]);
  }
  assert.deepStrictEqual(inc.SPEND_PAUSE_PROGRAMS, [FAM]);
});
t('E9 эски ҳужжатлар аввалгидек: тўхташ майдонлари йўқ конфиг → сақланган муддат; createdAt йўқ грант → 0 деб (фойдасига); муддати йўқ → null', () => {
  const g = g365(tk(2027, 1, 1));
  for (const doc of [null, undefined, {}, { spendPauses: 'x' }, { spendPauses: [{ startMs: 5 }, null, { startMs: 9, endMs: 3 }] }]) {
    const e = inc.effectiveExpiry(g, pauseOf(doc), NOW);
    assert.deepStrictEqual([e.ms, e.baseMs, e.extraMs, e.frozen], [g.expiresAtMs, g.expiresAtMs, 0, false]);
  }
  assert.strictEqual(inc.effectiveExpiry(g, null, NOW).ms, g.expiresAtMs);
  const noCreated = { programId: FAM, expiresAtMs: tk(2028, 1, 1) };
  assert.strictEqual(inc.effectiveExpiry(noCreated, pauseOf({ spendPauses: [{ startMs: tk(2027, 3, 1), endMs: tk(2027, 4, 1) }] }), NOW).extraMs, 31 * DAY);
  assert.deepStrictEqual(inc.effectiveExpiry({ programId: FAM }, pauseOf({ spendPaused: true, spendPausedAtMs: 1 }), NOW), { ms: null, baseMs: null, extraMs: 0, frozen: false });
  assert.strictEqual(inc.expiryAlive({ ms: null, frozen: false }, NOW), false);
});
t('E10 материаллашган грант (expiresAt сурилган, асл қиймат expiresAtBase) — ҳисоб ДОИМ аслдан: икки марта қўшилмайди', () => {
  const pause = pauseOf({ spendPauses: [{ startMs: tk(2027, 3, 1), endMs: tk(2027, 4, 1) }] });
  const plain = inc.effectiveExpiry(g365(tk(2027, 1, 1)), pause, NOW);
  const materialized = inc.effectiveExpiry({ ...g365(tk(2027, 1, 1)), expiresAtMs: plain.ms, expiresAtBaseMs: tk(2028, 1, 1) }, pause, NOW);
  assert.deepStrictEqual(materialized, plain);
  const doc = { programId: FAM, createdAt: { toMillis: () => tk(2027, 1, 1) }, expiresAt: { toMillis: () => plain.ms }, expiresAtBase: { toMillis: () => tk(2028, 1, 1) } };
  assert.deepStrictEqual(inc.grantExpiryInput(doc), { programId: FAM, expiresAtMs: plain.ms, expiresAtBaseMs: tk(2028, 1, 1), createdAtMs: tk(2027, 1, 1) });
});
t('E11 чегара лаҳзаси: expiryAlive — муддат == ҳозир → куйган; +1 мс → яроқли (сарф режаси билан бир хил қоида)', () => {
  assert.strictEqual(inc.expiryAlive({ ms: NOW, frozen: false }, NOW), false);
  assert.strictEqual(inc.expiryAlive({ ms: NOW + 1, frozen: false }, NOW), true);
  assert.strictEqual(inc.expiryAlive({ ms: NOW - DAY, frozen: true }, NOW), true);
  const gr = [grant('a', FAM, { supermarket: 1000 }, { expiresAtMs: NOW }), grant('b', FAM, { supermarket: 1000 }, { expiresAtMs: NOW + 1 })];
  assert.deepStrictEqual(inc.computeIncentivePlan(gr, [{ category: 'supermarket', total: 5000 }], NOW).perGrant.map((x) => x.grantId), ['b']);
});
t('E12 сарф режаси амалдаги муддат билан: сақланган муддати ўтган, лекин тўхташ туфайли яроқли грант ИШЛАТИЛАДИ; тўхташсиз — йўқ', () => {
  const created = NOW - 400 * DAY;
  const g = grant('ava_reg_1', FAM, { supermarket: 50000 }, { createdAtMs: created, expiresAtMs: created + 365 * DAY }); // 35 кун олдин ўтган
  const lines = [{ category: 'supermarket', total: 60000 }];
  const noPause = fb.spendRulesOf(cfgDoc(), 'x', 'y');
  assert.strictEqual(fb.planWithRules([g], lines, NOW, noPause, 60000).total, 0);
  const with40 = fb.spendRulesOf(cfgDoc({ spendPauses: [{ startMs: NOW - 200 * DAY, endMs: NOW - 160 * DAY }] }), 'x', 'y');
  assert.strictEqual(fb.planWithRules([g], lines, NOW, with40, 60000).total, 30000, '50% чегара; грант яроқли (+40 кун)');
  const with30 = fb.spendRulesOf(cfgDoc({ spendPauses: [{ startMs: NOW - 200 * DAY, endMs: NOW - 170 * DAY }] }), 'x', 'y');
  assert.strictEqual(fb.planWithRules([g], lines, NOW, with30, 60000).total, 0, '+30 кун етмайди (35 кун олдин ўтган)');
});
t('E13 spendPauseOf: бузуқ оралиқлар ташланади, тартибланади; чегара — SPEND_PAUSE_INTERVALS_MAX = 200', () => {
  const p = pauseOf({ spendPaused: true, spendPausedAtMs: 77, spendPauses: [{ startMs: 30, endMs: 40 }, { startMs: 10, endMs: 20 }, { startMs: 5, endMs: 5 }, { startMs: 1.5, endMs: 9 }, 'x'] });
  assert.deepStrictEqual(p, { paused: true, sinceMs: 77, intervals: [{ startMs: 10, endMs: 20 }, { startMs: 30, endMs: 40 }] });
  assert.deepStrictEqual(pauseOf({ spendPaused: 'true' }), { paused: false, sinceMs: null, intervals: [] });
  assert.strictEqual(inc.SPEND_PAUSE_INTERVALS_MAX, 200);
});

// ══════════ D: кунлик ҳисоблагич ва қайтариш ══════════
const FV = { increment: (n) => ({ inc: n }), serverTimestamp: () => 'TS' };
const fakeDb = { collection: (c) => ({ doc: (id) => ({ path: `${c}/${id}`, id }) }) };
const fakeTx = () => {
  const ops = [];
  return { ops, update: (ref, d) => ops.push(['u', ref.path, d]), create: (ref, d) => ops.push(['c', ref.path, d]), set: (ref, d, o) => ops.push(['s', ref.path, d, o]) };
};
t('D1 programCounterIncInTx: оилавий бонус — shard + КУНЛИК ҳужжат (Тошкент куни, шу shard); dayIncs null → кунлик йўқ; эски дастур — фақат ўз ҳужжати', () => {
  const tx = fakeTx();
  const at = tk(2026, 12, 25, 23, 30); // Тошкент 25-декабрь 23:30 (UTC 18:30)
  inc.programCounterIncInTx(tx, fakeDb, FV, FAM, { grantedAmount: 50000, 'registration.grantedCount': 1 }, { seed: 'ava_reg_1', nowMs: at });
  const shard = inc.counterShardOf('ava_reg_1');
  assert.deepStrictEqual(tx.ops.map((o) => o[1]), [`incentive_program_counters/${FAM}_s${shard}`, `incentive_program_counters/${FAM}_d20261225_s${shard}`]);
  const day = tx.ops[1][2];
  assert.deepStrictEqual([day.scope, day.day, day.shard, day.counters], ['day', '20261225', shard, { grantedAmount: { inc: 50000 }, registration: { grantedCount: { inc: 1 } } }]);
  assert.deepStrictEqual(tx.ops[1][3], { merge: true });
  const tx2 = fakeTx();
  inc.programCounterIncInTx(tx2, fakeDb, FV, FAM, { spentAmount: 5 }, { seed: 'g', nowMs: tk(2026, 12, 26, 0, 1), dayIncs: null });
  assert.strictEqual(tx2.ops.length, 1);
  const tx3 = fakeTx();
  inc.programCounterIncInTx(tx3, fakeDb, FV, FAM, { spentAmount: -700 }, { seed: 'g', nowMs: tk(2026, 12, 26, 0, 1), dayIncs: { refundedAmount: 700 } });
  assert.deepStrictEqual([tx3.ops[1][1].includes('_d20261226_'), tx3.ops[1][2].counters], [true, { refundedAmount: { inc: 700 } }]);
  const tx4 = fakeTx();
  inc.programCounterIncInTx(tx4, fakeDb, FV, 'women_100k', { spentAmount: 5 }, { seed: 'g', nowMs: at });
  assert.deepStrictEqual(tx4.ops.map((o) => [o[0], o[1]]), [['u', 'incentive_programs/women_100k']]);
  assert.strictEqual(inc.dayCounterDocId(FAM, '20261225', 3), `${FAM}_d20261225_s3`);
});
const refundRun = ({ status = 'spent', programId = FAM, createdMs, expMs, pauses }) => {
  const tx = fakeTx();
  const snap = { exists: true, data: () => ({ status, programId, createdAt: { toMillis: () => createdMs }, expiresAt: { toMillis: () => expMs }, remaining: 0, buckets: {} }) };
  const ctx = { uid: '998900000001', orderId: 'o1', pauses, entries: [{ pg: { grantId: 'g1', programId, amount: 700, byBucket: { supermarket: 700 } },
    ref: { path: 'incentive_grants/g1' }, snap, ledgerRef: { path: 'incentive_ledger/refund_o1_g1' }, done: false }] };
  const restored = inc.commitIncentiveRefundInTx(tx, fakeDb, { firestore: { FieldValue: FV } }, ctx, { actor: 'x', nowMs: NOW });
  return { restored, type: tx.ops.find((o) => o[0] === 'c')[2].type, ops: tx.ops };
};
t('D2 бекор қилишда қайтариш — амалдаги муддат: тўхтаб турганда ҳам қайтади; тўхташдан кейин сақланган муддати ўтган грант ҳам қайтади', () => {
  const created = NOW - 370 * DAY; const exp = created + 365 * DAY; // сақланган муддат 5 кун олдин ўтган
  assert.deepStrictEqual([refundRun({ createdMs: created, expMs: exp }).restored, refundRun({ createdMs: created, expMs: exp }).type], [0, 'refund_forfeit'],
    'тўхташ маълумоти йўқ (эски чақирувчи) — аввалгидек куяди');
  const during = { [FAM]: pauseOf({ spendPaused: true, spendPausedAtMs: exp - DAY }) };
  const a = refundRun({ createdMs: created, expMs: exp, pauses: during });
  assert.deepStrictEqual([a.restored, a.type], [700, 'refund']);
  const upd = a.ops.find((o) => o[1] === 'incentive_grants/g1')[2];
  assert.deepStrictEqual([upd.remaining, upd.status, upd.buckets, 'expiresAt' in upd], [700, 'active', { supermarket: 700 }, false]);
  const dayDoc = a.ops.find((o) => String(o[1]).includes('_d'))[2];
  assert.deepStrictEqual(dayDoc.counters, { refundedAmount: { inc: 700 } });
  const after = { [FAM]: pauseOf({ spendPauses: [{ startMs: exp - 20 * DAY, endMs: exp - 10 * DAY }] }) };
  assert.deepStrictEqual([refundRun({ createdMs: created, expMs: exp, pauses: after }).restored], [700], '+10 кун: 5 кун олдин ўтган — ҳали яроқли');
  const short = { [FAM]: pauseOf({ spendPauses: [{ startMs: exp - 20 * DAY, endMs: exp - 17 * DAY }] }) };
  assert.deepStrictEqual([refundRun({ createdMs: created, expMs: exp, pauses: short }).type], ['refund_forfeit'], '+3 кун етмайди');
  // бошқа дастур гранти — тўхташ таъсир қилмайди
  const other = refundRun({ programId: 'women_100k', createdMs: created, expMs: exp, pauses: during });
  assert.deepStrictEqual([other.restored, other.type], [0, 'refund_forfeit']);
});

// ══════════ L: оила тармоғи чегаралари ══════════
t('L1 LIMIT_BOUNDS — ягона манба: чегара ичи ✔ (1, 1000), ташқари ✘ (0, 1001); эски ҳужжат (messagesPerDayMax йўқ) → 50', () => {
  assert.deepStrictEqual(fc.LIMIT_BOUNDS, { photosPerMessage: [1, 2000], photosPerPerson: [1, 2000], messagesPerDayMax: [1, 1000] });
  const base = { stages: { messages: 'off', albums: 'off', robotBirthdays: 'off', robotCeremonies: 'off' }, internalPhones: [], pilotDistrictIds: [] };
  const v = (limits) => fc.validateSettings({ ...base, limits }).ok;
  assert.deepStrictEqual([v({ photosPerMessage: 300, photosPerPerson: 50, messagesPerDayMax: 1 }), v({ photosPerMessage: 300, photosPerPerson: 50, messagesPerDayMax: 1000 }),
    v({ photosPerMessage: 300, photosPerPerson: 50 })], [true, true, true]);
  assert.deepStrictEqual([v({ photosPerMessage: 300, photosPerPerson: 50, messagesPerDayMax: 0 }), v({ photosPerMessage: 300, photosPerPerson: 50, messagesPerDayMax: 1001 }),
    v({ photosPerMessage: 300, photosPerPerson: 50, messagesPerDayMax: 12.5 }), v({ photosPerMessage: 2001, photosPerPerson: 50 }),
    v({ photosPerMessage: 300, photosPerPerson: 0 }), v({ photosPerMessage: 300, photosPerPerson: 50, extra: 1 })], [false, false, false, false, false, false]);
  assert.deepStrictEqual(fc.normalizeSettings({ limits: { photosPerMessage: 100, photosPerPerson: 20 } }).limits, { photosPerMessage: 100, photosPerPerson: 20, messagesPerDayMax: 50 });
  assert.deepStrictEqual(fc.normalizeSettings(null).limits, { photosPerMessage: 300, photosPerPerson: 50, messagesPerDayMax: 50 });
});

// ══════════ T: матнлар ва константалар ══════════
t('T1 янги хато кодлари 3 тилда (бўш эмас, бир-биридан фарқли); номаълум VALIDATION_* — умумий матн', () => {
  for (const code of ['VALIDATION_relative.ageGap', 'VALIDATION_relative.ageGap.parentYears', 'VALIDATION_relative.ageGap.grandparentYears',
    'VALIDATION_car.onePerPerson', 'VALIDATION_reason']) {
    const m = fb.errorMessages(code);
    assert.ok(m.uz_Cyrl && m.uz_Latn && m.ru, code);
    assert.ok(/[А-Яа-яЎўҚқҒғҲҳ]/.test(m.uz_Cyrl) && !/[А-Яа-я]/.test(m.uz_Latn) && m.ru !== m.uz_Cyrl, code);
    assert.notStrictEqual(m.uz_Cyrl, fb.errorMessages('VALIDATION').uz_Cyrl, code);
  }
  assert.strictEqual(fb.errorMessages('VALIDATION_part').ru, fb.errorMessages('VALIDATION').ru);
  assert.strictEqual(fb.errorMessages('constructor').ru, fb.errorMessages('PERMISSION_DENIED').ru, 'прототип калити хато матн бермайди');
});
t('T2 «шубҳали» белгилар: ≤ 5 та, номланган чегаралар; ҳисобот чегаралари', () => {
  assert.deepStrictEqual(fb.FLAG_SIGNALS, ['DEVICE_SHARED', 'FRESH_PAIR', 'RELATIVE_BURST', 'AGE_GAP_REJECTED', 'PLATE_CONTESTED']);
  assert.ok(fb.FLAG_SIGNALS.length <= 5);
  assert.deepStrictEqual([fb.RELATIVE_BURST_PER_DAY, fb.FRESH_PAIR_WINDOW_HOURS, fb.REPORT_TOP_LIMIT, fb.REPORT_DAYS, fb.REPORT_FLAGS_LIMIT_DEFAULT, fb.REPORT_FLAGS_LIMIT_MAX],
    [5, 24, 50, 30, 50, 100]);
  assert.deepStrictEqual(fb.REPORT_PARTS, ['top', 'daily', 'flags', 'expiry']);
  assert.strictEqual(fb.FLAGS, 'family_bonus_flags');
});

console.log(`\n${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
