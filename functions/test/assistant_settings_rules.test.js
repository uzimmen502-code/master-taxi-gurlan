/**
 * settings/assistant (AVA AI конфиги) — firestore.rules: клиентга ўқиш ёпиқ (2026-12-13),
 * клиентдан ёзиш ҳеч кимга йўқ — admin/superadmin ҳам (2026-12-14).
 *
 * Ҳужжатда freeProPhones (телефонлар — шахсий маълумот, CLAUDE.md 40-банд), systemPrompt,
 * extraKnowledge, packages ва лимитлар бор. Уни фақат CF `assistant_chat.js` (Admin SDK) ўқийди;
 * илова ҳолатни `assistantGetStatus` callable'дан олади, админ панели бу ҳужжатни ўқимайди.
 * Аввал `match /settings/{docId}` уни ҳар кимга (кирмаганга ҳам) очиб берарди.
 *
 * Қулфланади:
 *   A — кирмаган, аноним сессия, оддий фойдаланувчи, dispatcher, admin, superadmin: get РАД;
 *   L — settings коллекциясини сўраб (бутун рўйхат ёки documentId бўйича) assistant'ни олиб бўлмайди;
 *   W — ҳеч ким (admin/superadmin ҳам) ёза олмайди: set/update/merge, ҳужжат йўқ бўлса create ҳам;
 *       ўчириш ҳеч кимга йўқ. systemPrompt ҳар фойдаланувчига кетади, freeProPhones — текин Plus (пул) ва
 *       телефонлар: audit'сиз клиент ёзуви бўлмасин (CLAUDE.md 41-банд). Таҳрир — фақат Admin SDK/консол.
 *       W0 назорати: admin ва superadmin контексти бошқа settings'га ёза олади (рад этиш — роль бузилганидан эмас).
 * Регрессия (G): бошқа очиқ settings ҳужжатлари ҳамон ўқилади; ёпиқ/чекланган қўшнилар ўзгармаган.
 *
 *   firebase emulators:exec --only firestore --project demo-assistant-settings-rules \
 *     "node test/assistant_settings_rules.test.js"
 *   RULES_FILE=<build/firestore_rules/firestore.rules ёки жонли нусха> — бошқа нусхани текшириш учун.
 */
'use strict';
const fs = require('fs');
const path = require('path');
const {
  initializeTestEnvironment, assertSucceeds, assertFails,
} = require('@firebase/rules-unit-testing');
const firebase = require('firebase/compat/app');
require('firebase/compat/firestore');

const RULES_PATH = process.env.RULES_FILE || path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080').split(':');

const SUPER = '998901112255';
const ADMIN = '998901112233';
const DISPATCHER = '998901112244';
const CUSTOMER = '998909990000';
// Синов қиймати (ҳақиқий рақам эмас).
const FREE_PRO_PHONE = '998900000001';

const ASSISTANT_DOC = {
  freeProPhones: [FREE_PRO_PHONE],
  systemPrompt: 'test prompt',
  extraKnowledge: 'test knowledge',
  packages: [{id: 'pass_10', days: 10, price: 25000}],
  dailyLimit: 30,
  freeDailyLimit: 5,
};

// Илова/админ панели кирмасдан ҳам ўқийдиган settings ҳужжатлари (lib/ бўйича, 2026-12-13).
const PUBLIC_SETTINGS = [
  'app', 'prices', 'splash', 'oil_change', 'restaurant_delivery', 'restaurant_sections',
  'restaurant_bookings', 'restaurant_seasons', 'restaurant_ramadan', 'wholesale_orders',
];

const results = [];
async function check(name, fn) {
  try {
    await fn();
    results.push(true);
    console.log(`PASS - ${name}`);
  } catch (e) {
    results.push(false);
    console.log(`FAIL - ${name} :: ${e.message}`);
  }
}

/** Сўров рад этилса (permission-denied) [] қайтаради; бошқа хато — тест хатоси (бўш ўтмасин). */
async function idsOrDenied(query) {
  try {
    return (await query.get()).docs.map((d) => d.id);
  } catch (e) {
    if (e && e.code === 'permission-denied') return [];
    throw e;
  }
}

async function main() {
  const env = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-assistant-settings-rules',
    firestore: {rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT)},
  });
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.doc(`users/${SUPER}`).set({role: 'superadmin'});
    await db.doc(`users/${ADMIN}`).set({role: 'admin'});
    await db.doc(`users/${DISPATCHER}`).set({role: 'dispatcher'});
    await db.doc(`users/${CUSTOMER}`).set({role: 'user'});
    await db.doc('settings/assistant').set(ASSISTANT_DOC);
    for (const id of PUBLIC_SETTINGS) await db.doc(`settings/${id}`).set({v: 1});
    await db.doc('settings/courier').set({deliveryFee: 5000});
    await db.doc('settings/supermarket').set({testerIds: ['998900000002']});
    await db.doc('settings/wallet_bot').set({depositCardNumber: '8600000000000000'});
    await db.doc('settings/sm_catalog_version').set({version: 1});
  });

  const as = (p) => env.authenticatedContext(`uid_${p}`, {phone_number: `+${p}`}).firestore();
  const unauth = () => env.unauthenticatedContext().firestore();
  /** Аноним сессия: auth бор, телефон claim йўқ. */
  const anon = () => env.authenticatedContext('anon_uid_1', {}).firestore();
  const WHO = {
    'кирмаган': unauth,
    'аноним': anon,
    'фойдаланувчи': () => as(CUSTOMER),
    'dispatcher': () => as(DISPATCHER),
    'admin': () => as(ADMIN),
    'superadmin': () => as(SUPER),
  };

  // Назорат: рад этишлар «rules юкланмади» сабабли бўлмасин.
  await check('R0 назорат: rules юкланган — settings/prices кирмаганга ўқилади, settings/assistant эмуляторда бор', async () => {
    await assertSucceeds(unauth().doc('settings/prices').get());
    await env.withSecurityRulesDisabled(async (ctx) => {
      const d = (await ctx.firestore().doc('settings/assistant').get()).data();
      if (!d || !Array.isArray(d.freeProPhones)) throw new Error('settings/assistant seed йўқ');
    });
  });

  // ── A: ўқиш (get) ───────────────────────────────────────────────────
  for (const [name, db] of Object.entries(WHO)) {
    await check(`A-${name}: settings/assistant ўқий олмайди (get)`, async () => {
      await assertFails(db().doc('settings/assistant').get());
    });
  }

  // ── L: рўйхат/сўров орқали ҳам чиқмасин ─────────────────────────────
  for (const [name, db] of Object.entries(WHO)) {
    await check(`L-${name}: settings рўйхати/documentId сўрови assistant'ни бермайди`, async () => {
      const docId = firebase.firestore.FieldPath.documentId();
      const queries = {
        'бутун коллекция': db().collection('settings'),
        'documentId == assistant': db().collection('settings').where(docId, '==', 'assistant'),
        'documentId in [app, assistant]': db().collection('settings').where(docId, 'in', ['app', 'assistant']),
      };
      for (const [label, q] of Object.entries(queries)) {
        const ids = await idsOrDenied(q);
        if (ids.includes('assistant')) throw new Error(`${label}: натижада assistant бор`);
      }
    });
  }

  // ── W: ёзиш — ҳеч ким, admin/superadmin ҳам (2026-12-14) ─────────────
  // Назорат: admin/superadmin контексти ҳақиқатан ёза олади — пастдаги рад этишлар роль ишламаганидан эмас.
  await check('W0 назорат: admin ва superadmin settings/app\'га ёза олади', async () => {
    await assertSucceeds(as(ADMIN).doc('settings/app').set({orderAcceptMode: 'manual'}, {merge: true}));
    await assertSucceeds(as(SUPER).doc('settings/app').set({orderAcceptMode: 'manual'}, {merge: true}));
  });
  for (const name of Object.keys(WHO)) {
    await check(`W-${name}: settings/assistant'га ёза олмайди (set/update/merge)`, async () => {
      const db = WHO[name]();
      await assertFails(db.doc('settings/assistant').set({freeProPhones: [CUSTOMER]}));
      await assertFails(db.doc('settings/assistant').update({systemPrompt: 'x'}));
      await assertFails(db.doc('settings/assistant').set({freeProPhones: [CUSTOMER]}, {merge: true}));
    });
  }
  for (const [name, db] of Object.entries(WHO)) {
    await check(`W-${name}: settings/assistant'ни ўчира олмайди`, async () => {
      await assertFails(db().doc('settings/assistant').delete());
    });
  }
  await check('W-ҳужжат ўзгармади (Admin SDK билан текширилди)', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => {
      const d = (await ctx.firestore().doc('settings/assistant').get()).data();
      if (JSON.stringify(d) !== JSON.stringify(ASSISTANT_DOC)) throw new Error(JSON.stringify(d));
    });
  });
  // Ҳужжат йўқ бўлса set = create: уни ҳам ҳеч ким (admin/superadmin ҳам) ярата олмасин.
  await check('W-create: settings/assistant йўқ бўлганда ҳеч ким ярата олмайди (set, set+merge)', async () => {
    await env.withSecurityRulesDisabled(async (ctx) => ctx.firestore().doc('settings/assistant').delete());
    try {
      for (const [name, db] of Object.entries(WHO)) {
        try {
          await assertFails(db().doc('settings/assistant').set({systemPrompt: 'x'}));
          await assertFails(db().doc('settings/assistant').set({freeProPhones: [CUSTOMER]}, {merge: true}));
        } catch (e) {
          throw new Error(`${name}: ${e.message}`);
        }
      }
      await env.withSecurityRulesDisabled(async (ctx) => {
        if ((await ctx.firestore().doc('settings/assistant').get()).exists) throw new Error('ҳужжат яратилиб қолди');
      });
    } finally {
      await env.withSecurityRulesDisabled(async (ctx) => ctx.firestore().doc('settings/assistant').set(ASSISTANT_DOC));
    }
  });

  // ── G: регрессия ────────────────────────────────────────────────────
  await check(`G1 очиқ settings (${PUBLIC_SETTINGS.join(', ')}): кирмаган, аноним, фойдаланувчи ўқийди`, async () => {
    for (const id of PUBLIC_SETTINGS) {
      for (const name of ['кирмаган', 'аноним', 'фойдаланувчи']) {
        try {
          await assertSucceeds(WHO[name]().doc(`settings/${id}`).get());
        } catch (e) {
          throw new Error(`${name} → settings/${id}: ${e.message}`);
        }
      }
    }
  });
  await check('G2 settings/courier (алоҳида match): кирган ўқийди, кирмаган — йўқ', async () => {
    await assertSucceeds(as(CUSTOMER).doc('settings/courier').get());
    await assertFails(unauth().doc('settings/courier').get());
  });
  await check('G3 settings/supermarket: admin ўқийди, фойдаланувчи — йўқ', async () => {
    await assertSucceeds(as(ADMIN).doc('settings/supermarket').get());
    await assertFails(as(CUSTOMER).doc('settings/supermarket').get());
  });
  await check('G4 settings/sm_catalog_version: кирган ўқийди, кирмаган — йўқ', async () => {
    await assertSucceeds(as(CUSTOMER).doc('settings/sm_catalog_version').get());
    await assertFails(unauth().doc('settings/sm_catalog_version').get());
  });
  await check('G5 settings/wallet_bot: ҳеч ким ўқимайди (superadmin ҳам)', async () => {
    await assertFails(unauth().doc('settings/wallet_bot').get());
    await assertFails(as(SUPER).doc('settings/wallet_bot').get());
  });
  await check('G6 settings/app: admin ёзади, фойдаланувчи ёзмайди (ўзгармаган)', async () => {
    await assertSucceeds(as(ADMIN).doc('settings/app').set({orderAcceptMode: 'manual'}, {merge: true}));
    await assertFails(as(CUSTOMER).doc('settings/app').set({orderAcceptMode: 'x'}, {merge: true}));
  });

  await env.cleanup();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} assistant settings rules checks passed.`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
