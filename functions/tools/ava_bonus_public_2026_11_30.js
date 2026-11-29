/**
 * «AVA бонус» — ҲАММАГА (эга 2026-11-30: «ҳаммага ёқ, иловадан рўйҳатдан ўтганларга кўриниши керак»; аёллар — «ҳа» 365 кун).
 * Рўйхатдан ўтмаганлар олмайди: грант/суғурта users ҳужжатини талаб қилади (сервер текширади).
 *   node functions/tools/ava_bonus_public_2026_11_30.js [--apply]
 */
'use strict';
const admin = require('firebase-admin');
const ins = require('../car_insurance');
const APPLY = process.argv.includes('--apply');
const ACTOR = 'tool:ava_bonus_public_2026_11_30';
admin.initializeApp({ credential: admin.credential.cert(require(process.env.AVA_SERVICE_ACCOUNT || 'D:/projects/ava_gurlan/functions/service-account.json')) });
const db = admin.firestore();
const FV = admin.firestore.FieldValue;
const ts = () => FV.serverTimestamp();

(async () => {
  const get = async (p) => (await db.doc(p).get()).data() || {};
  const rel = await get('incentive_programs/relative_link');
  const women = await get('incentive_programs/women_100k');
  const camp = await get('insurance_campaigns/2026');
  const cfg = await get('insurance_config/main');
  const plan = [
    ['incentive_programs/relative_link', { stage: rel.stage }, { stage: 'public' }],
    ['incentive_programs/women_100k', { stage: women.stage, validityDays: women.validityDays }, { stage: 'public', validityDays: 365 }],
    ['insurance_campaigns/2026', { stage: camp.stage }, { stage: 'public' }],
    ['insurance_config/main', { stage: cfg.stage }, { stage: 'public' }],
  ];
  // Текширув: суғурта созламалари валидатордан ўтсин.
  const c2 = ins.validateCampaign(2026, { ...Object.fromEntries(['stage', 'internalPhones', 'pilotDistrictIds', 'bonusEnabled', 'bonusAmount', 'bonusValidityDays', 'bonusMaxOrderSharePct', 'bonusBudgetTotal', 'bonusCategories', 'oilEnabled', 'oilSteps'].map((k) => [k, camp[k]])), stage: 'public' });
  if (!c2.ok) throw new Error('campaign ' + c2.errors.join(','));
  const g2 = ins.validateConfig({ stage: 'public', internalPhones: cfg.internalPhones || [], pilotDistrictIds: cfg.pilotDistrictIds || [], agentPhones: cfg.agentPhones || [], reporterPhones: cfg.reporterPhones || [], kaskoEnabled: cfg.kaskoEnabled === true, remindersEnabled: cfg.remindersEnabled !== false });
  if (!g2.ok) throw new Error('config ' + g2.errors.join(','));
  for (const [p, a, b] of plan) console.log(`${p}\n  from ${JSON.stringify(a)}\n  to   ${JSON.stringify(b)}`);
  if (!APPLY) { console.log('\nDRY-RUN — nothing written.'); return; }
  await db.runTransaction(async (t) => {
    for (const [p, a, b] of plan) {
      t.update(db.doc(p), { ...b, updatedAt: ts(), updatedBy: ACTOR, ...(p.startsWith('insurance_campaigns') ? { version: FV.increment(1) } : {}) });
      t.create(db.collection('admin_audit').doc(), { action: 'ava_bonus_public', target: p, actor: ACTOR, from: a, to: b, reason: 'эга 2026-11-30: «ҳаммага ёқ»', at: ts() });
    }
  });
  console.log('\nAPPLIED.');
})().catch((e) => { console.error('FAILED:', e.message); process.exit(1); });
