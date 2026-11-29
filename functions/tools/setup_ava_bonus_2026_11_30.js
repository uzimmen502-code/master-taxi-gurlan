/**
 * «AVA бонус» прод созламаси (эга 2026-11-30: «маъқул» — ҳаммаси аввал ички синовда).
 *   node functions/tools/setup_ava_bonus_2026_11_30.js            — DRY-RUN (ҳеч нарса ёзмайди)
 *   node functions/tools/setup_ava_bonus_2026_11_30.js --apply    — ёзади (admin_audit билан)
 * Ёзишлар admin callable'лари билан бир хил текширувдан ўтади (validateFamilyProgram / validateCampaign / validateConfig).
 */
'use strict';
const path = require('path');
const admin = require('firebase-admin');
const fl = require('../family_links');
const ins = require('../car_insurance');

const APPLY = process.argv.includes('--apply');
const ACTOR = 'tool:setup_ava_bonus_2026_11_30';
admin.initializeApp({ credential: admin.credential.cert(require(process.env.AVA_SERVICE_ACCOUNT || 'D:/projects/ava_gurlan/functions/service-account.json')) });
const db = admin.firestore();
const FV = admin.firestore.FieldValue;
const ts = () => FV.serverTimestamp();
const BIG = 100000000000; // программа даражасида амалда чексиз; ҳақиқий чегара — вилоят бюджети (200 млрд)
const mask = (a) => (a || []).map((p) => `***${String(p).slice(-4)}`);

(async () => {
  const car200 = (await db.doc('incentive_programs/car_200k').get()).data() || {};
  const owner = car200.internalPhones || [];
  if (owner.length !== 1) throw new Error('owner phone not found in car_200k.internalPhones');
  const plan = [];

  // 1) Оила бонуслари: 365 кун, программа бюджети катта (вилоят бюджети чеклайди); қариндош — умр бўйи 10, ички синов.
  for (const [id, extra] of [['relative_link', { stage: 'internal', internalPhones: owner, maxBonusLinks: 10 }], ['spouse_link', {}]]) {
    const cur = (await db.doc(`incentive_programs/${id}`).get()).data() || {};
    const p = {};
    for (const k of fl.PROGRAM_KEYS || ['title', 'stage', 'internalPhones', 'pilotDistrictIds', 'amount', 'minOrderAmount', 'maxOrderSharePct', 'validityDays', 'budgetTotal', 'maxParents', 'maxSiblings', 'maxBonusLinks']) if (cur[k] !== undefined && cur[k] !== null) p[k] = cur[k];
    Object.assign(p, { validityDays: 365, budgetTotal: BIG }, extra);
    if (id === 'spouse_link') { delete p.maxParents; delete p.maxSiblings; delete p.maxBonusLinks; }
    const v = fl.validateFamilyProgram(id, p);
    if (!v.ok) throw new Error(`${id}: ${v.errors.join(',')}`);
    plan.push({ what: id, from: { stage: cur.stage, days: cur.validityDays, budget: cur.budgetTotal, maxBonusLinks: cur.maxBonusLinks, internal: mask(cur.internalPhones) }, to: { stage: p.stage, days: p.validityDays, budget: p.budgetTotal, maxBonusLinks: p.maxBonusLinks, internal: mask(p.internalPhones) },
      run: (t) => {
        t.set(db.doc(`incentive_programs/${id}`), { ...p, kind: id, key: id, audience: { gender: 'any' }, buckets: [{ category: 'supermarket', amount: p.amount }], budgetDaily: 0, updatedAt: ts(), updatedBy: ACTOR }, { merge: true });
        t.set(db.collection('admin_audit').doc(), { kind: 'incentive_program_upsert', programKind: id, actor: ACTOR, target: `incentive_programs/${id}`, after: { validityDays: 365, budgetTotal: BIG, ...(extra.stage ? { stage: extra.stage } : {}), ...(extra.maxBonusLinks ? { maxBonusLinks: extra.maxBonusLinks } : {}) }, reason: 'AVA бонус (эга 2026-11-30)', at: ts() });
      } });
  }

  // 2) Эски «Машина эгалари учун 200 000» — ўчиқ (ўрнига суғурта кампанияси танлови).
  plan.push({ what: 'car_200k', from: { stage: car200.stage }, to: { stage: 'off' }, run: (t) => {
    t.update(db.doc('incentive_programs/car_200k'), { stage: 'off', updatedAt: ts(), updatedBy: ACTOR });
    t.create(db.collection('admin_audit').doc(), { action: 'incentiveStage', programId: 'car_200k', actor: ACTOR, from: car200.stage || 'off', to: 'off', at: ts() });
  } });

  // 3) Суғурта кампанияси 2026: А) 100 000 бонус (шина/мой/аккумулятор + Супермаркет) ёки Б) мой 25/50/75/100 %.
  const camp = ins.validateCampaign(2026, {
    stage: 'internal', internalPhones: owner, pilotDistrictIds: [],
    bonusEnabled: true, bonusAmount: 100000, bonusValidityDays: 365, bonusMaxOrderSharePct: 50, bonusBudgetTotal: BIG,
    bonusCategories: ['tire', 'oil', 'battery', 'supermarket'],
    oilEnabled: true, oilSteps: [{ count: 1, pct: 25 }, { count: 2, pct: 50 }, { count: 3, pct: 75 }, { count: 4, pct: 100 }],
  });
  if (!camp.ok) throw new Error(`campaign: ${camp.errors.join(',')}`);
  const campSnap = await db.doc('insurance_campaigns/2026').get();
  const progSnap = await db.doc('incentive_programs/car_insurance_bonus').get();
  plan.push({ what: 'insurance_campaigns/2026', from: campSnap.exists ? { stage: campSnap.get('stage') } : 'none', to: { stage: 'internal', bonus: 100000, cats: camp.value.bonusCategories, oil: camp.value.oilSteps }, run: (t) => {
    const ref = db.doc('insurance_campaigns/2026');
    if (campSnap.exists) t.update(ref, { ...camp.value, version: FV.increment(1), updatedAt: ts(), updatedBy: ACTOR });
    else t.create(ref, { ...camp.value, version: 1, counters: { bonusGrantedAmount: 0, bonusGrantedCount: 0 }, createdAt: ts(), createdBy: ACTOR, updatedAt: ts(), updatedBy: ACTOR });
    const prog = { kind: 'car_insurance_bonus', key: 'car_insurance_bonus', stage: 'off',
      title: { uz_Cyrl: 'Машина суғуртаси бонуси', uz_Latn: 'Maşina suğurtasi bonusi', ru: 'Бонус за страховку авто' },
      amount: 100000, buckets: [], maxOrderSharePct: 50, validityDays: 365, budgetTotal: BIG, budgetDaily: 0, updatedAt: ts(), updatedBy: ACTOR };
    if (progSnap.exists) t.update(db.doc('incentive_programs/car_insurance_bonus'), prog);
    else t.create(db.doc('incentive_programs/car_insurance_bonus'), { ...prog, version: 1, createdAt: ts(), createdBy: ACTOR, counters: { grantedAmount: 0, grantedCount: 0, spentAmount: 0, expiredAmount: 0, revokedAmount: 0 } });
    t.create(db.collection('admin_audit').doc(), { action: 'insurance_campaign', actor: ACTOR, year: 2026, stage: 'internal', bonusAmount: 100000, oilSteps: camp.value.oilSteps, at: ts() });
  } });

  // 4) Суғурта модули — очилади (эга «модулни оч»; аввал ички синов). Нарх жадвали v1 ва бошқа майдонлар сақланади.
  const cfgSnap = await db.doc('insurance_config/main').get();
  const cur = cfgSnap.data() || {};
  const cfg = ins.validateConfig({ stage: 'internal', internalPhones: owner, pilotDistrictIds: cur.pilotDistrictIds || [], agentPhones: cur.agentPhones || [], reporterPhones: cur.reporterPhones || [], kaskoEnabled: cur.kaskoEnabled === true, remindersEnabled: cur.remindersEnabled !== false });
  if (!cfg.ok) throw new Error(`config: ${cfg.errors.join(',')}`);
  plan.push({ what: 'insurance_config/main', from: { stage: cur.stage || 'off', activeTariffVersion: cur.activeTariffVersion }, to: { stage: 'internal', internal: mask(owner), activeTariffVersion: cur.activeTariffVersion }, run: (t) => {
    t.set(db.doc('insurance_config/main'), { ...cfg.value, updatedAt: ts(), updatedBy: ACTOR }, { merge: true });
    t.create(db.collection('admin_audit').doc(), { action: 'insurance_config', actor: ACTOR, from: { stage: cur.stage || 'off', kaskoEnabled: cur.kaskoEnabled === true }, to: { stage: 'internal', kaskoEnabled: cfg.value.kaskoEnabled }, at: ts() });
  } });

  for (const x of plan) console.log(`${x.what}\n  from ${JSON.stringify(x.from)}\n  to   ${JSON.stringify(x.to)}`);
  if (!APPLY) { console.log('\nDRY-RUN — nothing written. Re-run with --apply.'); return; }
  await db.runTransaction(async (t) => { for (const x of plan) x.run(t); });
  console.log('\nAPPLIED.');
})().catch((e) => { console.error('FAILED:', e.message); process.exit(1); });
