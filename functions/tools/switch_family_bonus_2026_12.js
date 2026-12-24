/**
 * «AVA оилавий бонус»га ўтиш (эга 2026-12-24 D1–D7, SPEC §4). C БОСҚИЧИ ВОСИТАСИ — фақат эганинг рухсати билан.
 * Сукут — DRY-RUN (ҳеч нарса ёзилмайди). Ҳар ёзув — транзакцияда, `admin_audit` билан; конфиг ўзгариши — ўзгармас нусха
 * `incentive_program_versions/ava_family_bonus_v<n>` (adminSetFamilyBonusConfig билан бир хил шакл).
 *
 *   node functions/tools/switch_family_bonus_2026_12.js --step internal --owner 998XXXXXXXXX [--apply]
 *       1) `incentive_programs/ava_family_bonus` яратади: сукут қийматлар (SPEC §14а), stage `internal`, internalPhones [эга],
 *          registeredSince = бугун (Тошкент куни боши). Ҳужжат бор бўлса — тўхтайди.
 *   node functions/tools/switch_family_bonus_2026_12.js --step public --year 2026 [--apply]
 *       2) БИР транзакцияда: конфиг stage `public` (version+1), `women_100k.stage='off'`,
 *          `insurance_campaigns/<йил>.bonusEnabled=false` (мой чегирмаси қолади — Q11). Мавжуд грантлар ўзгармайди.
 *   node functions/tools/switch_family_bonus_2026_12.js --step rollback --year 2026 [--apply]
 *       Тескари: конфиг stage `off` (эски двигател қайтади), women_100k ва суғурта бонуси — `public` олдидаги қийматга
 *       (охирги `family_bonus_switch` аудитидан).
 *
 * Эмулятор: FIRESTORE_EMULATOR_HOST берилса, service account талаб қилинмайди (тест: test/family_bonus_cf.test.js W1).
 */
'use strict';
const fb = require('../family_bonus');

const PROGRAMS = 'incentive_programs';
const WOMEN = 'women_100k';
const AUDIT_KIND = 'family_bonus_switch';

function argOf(argv, name) {
  const i = argv.indexOf(`--${name}`);
  return i >= 0 && i + 1 < argv.length ? argv[i + 1] : null;
}

/** Режа ва (apply бўлса) ёзув. Қайтаради: { plan: [{path, from, to}], applied }. */
async function runSwitch(db, admin, { step, apply = false, owner = null, year = null, actor, nowMs = Date.now() }) {
  const FV = admin.firestore.FieldValue;
  const TS = admin.firestore.Timestamp;
  const ts = () => FV.serverTimestamp();
  const cfgRef = db.doc(`${PROGRAMS}/${fb.CONFIG_ID}`);
  const womenRef = db.doc(`${PROGRAMS}/${WOMEN}`);
  const toStored = (clean) => {
    const { registration, ...rest } = clean;
    return { ...rest, registration: { enabled: registration.enabled, amount: registration.amount,
      registeredSince: TS.fromMillis(registration.registeredSinceMs) } };
  };
  if (!['internal', 'public', 'rollback'].includes(step)) throw new Error('STEP: internal | public | rollback');
  if (step !== 'internal' && !/^20\d\d$/.test(String(year || ''))) throw new Error('--year керак (масалан 2026)');
  const campRef = step === 'internal' ? null : db.doc(`insurance_campaigns/${year}`);

  return db.runTransaction(async (t) => {
    const cfgSnap = await t.get(cfgRef);
    const cur = cfgSnap.exists ? cfgSnap.data() : null;
    const plan = [];
    const writes = [];
    const configChange = (next, reason) => {
      const before = cur ? fb.editableOf(cur, nowMs) : null;
      const clean = fb.validateFamilyBonusConfig(next);
      const version = (cur && Number.isSafeInteger(cur.version) ? cur.version : 0) + 1;
      const keys = fb.changedKeys(before, clean);
      const stored = toStored(clean);
      plan.push({ path: cfgRef.path, from: before ? { stage: before.stage, version: cur.version } : null, to: { stage: clean.stage, version } });
      writes.push(() => {
        t.set(cfgRef, {
          ...stored, kind: fb.CONFIG_ID, key: fb.CONFIG_ID, version, grantsPaused: !!(cur && cur.grantsPaused === true),
          updatedAt: ts(), updatedBy: actor,
          ...(cur ? {} : { createdAt: ts(), createdBy: actor,
            counters: { grantedAmount: 0, grantedCount: 0, spentAmount: 0, expiredAmount: 0, revokedAmount: 0, forfeitedAmount: 0 } }),
        }, { merge: true });
        t.create(db.collection(fb.VERSIONS).doc(`${fb.CONFIG_ID}_v${version}`), {
          key: fb.CONFIG_ID, version, kind: 'config', config: stored, grantsPaused: !!(cur && cur.grantsPaused === true),
          reason, changedKeys: keys, actor, at: ts(),
        });
        t.create(db.collection('admin_audit').doc(), {
          kind: 'family_bonus_config', action: 'familyBonusConfig', actor, target: cfgRef.path, version, before, after: clean,
          changedKeys: keys, reason, at: ts(),
        });
      });
    };

    if (step === 'internal') {
      if (cur) throw new Error(`${cfgRef.path} аллақачон бор (version ${cur.version}) — тўхтатилди`);
      if (!/^998\d{9}$/.test(String(owner || ''))) throw new Error('--owner 998XXXXXXXXX керак');
      const c = fb.defaultConfig(nowMs);
      c.stage = 'internal';
      c.internalPhones = [owner];
      configChange(c, 'эга 2026-12-24: оилавий бонус — ички синов (switch_family_bonus_2026_12 internal)');
    } else {
      if (!cur || cur.kind !== fb.CONFIG_ID) throw new Error(`${cfgRef.path} йўқ — аввал --step internal`);
      const [wSnap, cSnap] = await Promise.all([t.get(womenRef), t.get(campRef)]);
      const women = wSnap.exists ? wSnap.data() : null;
      const camp = cSnap.exists ? cSnap.data() : null;
      let prev = null;
      if (step === 'rollback') {
        // Бир майдонли сўров (композит индекс керак эмас); охиргиси — хотирада.
        const q = await t.get(db.collection('admin_audit').where('kind', '==', AUDIT_KIND));
        const last = q.docs.map((d) => d.data()).filter((x) => x.step === 'public')
          .sort((a, b) => (b.at && b.at.toMillis ? b.at.toMillis() : 0) - (a.at && a.at.toMillis ? a.at.toMillis() : 0))[0];
        prev = last ? last.before : null;
        if (!prev) throw new Error('олдинги `public` аудити топилмади — rollback қийматлари номаълум');
      }
      const next = fb.editableOf(cur, nowMs);
      next.stage = step === 'public' ? 'public' : 'off';
      configChange(next, step === 'public' ? 'эга 2026-12-24: оилавий бонус — ҳаммага; эски дастурлар янги бермайди'
        : 'rollback: оилавий бонус ўчирилди, эски двигател');
      const wTo = step === 'public' ? 'off' : prev.womenStage;
      const cTo = step === 'public' ? false : prev.campaignBonusEnabled;
      const before = { womenStage: women ? women.stage : null, campaignBonusEnabled: camp ? camp.bonusEnabled === true : null };
      if (women && women.stage !== wTo && wTo) plan.push({ path: womenRef.path, from: { stage: women.stage }, to: { stage: wTo } });
      if (camp && (camp.bonusEnabled === true) !== cTo && typeof cTo === 'boolean') {
        plan.push({ path: campRef.path, from: { bonusEnabled: camp.bonusEnabled === true }, to: { bonusEnabled: cTo } });
      }
      writes.push(() => {
        if (women && women.stage !== wTo && wTo) t.update(womenRef, { stage: wTo, updatedAt: ts(), updatedBy: actor });
        if (camp && (camp.bonusEnabled === true) !== cTo && typeof cTo === 'boolean') {
          t.update(campRef, { bonusEnabled: cTo, version: FV.increment(1), updatedAt: ts(), updatedBy: actor });
        }
        t.create(db.collection('admin_audit').doc(), {
          kind: AUDIT_KIND, action: 'familyBonusSwitch', step, actor, before,
          after: { womenStage: wTo, campaignBonusEnabled: cTo, configStage: next.stage }, year: Number(year), at: ts(),
        });
      });
    }
    if (apply) for (const w of writes) w();
    return { plan, applied: !!apply };
  });
}

module.exports = { runSwitch };

if (require.main === module) {
  const admin = require('firebase-admin');
  const argv = process.argv.slice(2);
  if (process.env.FIRESTORE_EMULATOR_HOST) admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT || 'demo-family-bonus' });
  else admin.initializeApp({ credential: admin.credential.cert(require(process.env.AVA_SERVICE_ACCOUNT || 'D:/projects/ava_gurlan/functions/service-account.json')) });
  const args = { step: argOf(argv, 'step'), owner: argOf(argv, 'owner'), year: argOf(argv, 'year'), apply: argv.includes('--apply'),
    actor: 'tool:switch_family_bonus_2026_12' };
  runSwitch(admin.firestore(), admin, args).then((r) => {
    for (const p of r.plan) console.log(`${p.path}\n  from ${JSON.stringify(p.from)}\n  to   ${JSON.stringify(p.to)}`);
    console.log(r.applied ? '\nAPPLIED.' : '\nDRY-RUN — nothing written.');
  }).catch((e) => { console.error('FAILED:', e.message); process.exit(1); });
}
