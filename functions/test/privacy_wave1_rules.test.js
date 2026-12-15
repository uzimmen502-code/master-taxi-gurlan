/**
 * Махфийлик тўлқини, 1-қисм (эга 2026-12-15, «ҳа»): ҲУЖЖАТ ID'си ТЕЛЕФОН бўлган коллекцияларда `list` ёпилди,
 * `get` (ID билан ўқиш) ўзгармади — эски APK'лар (≤147) фақат ID билан ўқийди:
 *   • `tv_public_profiles/{phone}` — `get` ҳаммага, `list` фақат админ;
 *   • `tv_public_profiles/{phone}/followers/{phone}` — `get` isAuth, `list` фақат админ;
 *   • `tv_shops/{phone}` — `get` ҳаммага, `list` (шу жумладан `where publicId ==`) фақат админ;
 *   • `tv_clips/{id}/likes/{phone}` — `get` isAuth, `list` фақат админ;
 *   • `ev_charging_stations/{id}/confirmations/{phone}` — `get` эганинг ўзи/админ, `list` фақат админ (илова фақат ёзади);
 *   • `provider_trips` — фақат ҳайдовчининг ўзи ва админ (клиент кодида ўқувчи йўқ);
 *   • `demand_ratings` — фақат админ (клиент кодида ўқувчи йўқ);
 *   • `settings/account_deletion`, `settings/phone_verification` (телефон рўйхатлари) — клиентга ёпиқ (фақат сервер);
 *   • `wholesale_stock` (`sellerId` = телефон) — `get` ҳаммага, `list` фақат админ.
 * Эски илова ёзувлари (исм/расм, обуна транзакцияси, дўкон яратиш/номи, лайк, станция тасдиғи) ўзгармаганини ҳам
 * текширади.
 *
 * Rules ўзгариши ПАТЧ сифатида (жонли rules манбаи — бошқа worktree): патчни қўллаб, шу тестни ишга туширинг.
 *   RULES_FILE=<патчланган firestore.rules> \
 *   firebase emulators:exec --only firestore --project demo-<id> --config <cfg> "node test/privacy_wave1_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { serverTimestamp, increment } = require('firebase/firestore');

const RULES_PATH = process.env.RULES_FILE || process.env.RULES_PATH || path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18180').split(':');

const OWNER = '998911000021';
const VIEWER = '998911000022';
const OTHER = '998911000023';
const ADMIN = '998901110020';
const CLIP = 'clipPriv1';
const PUBLIC_ID = 'AbCdEfGh23';
const STATION = 'evPriv1';

const results = [];
async function check(name, fn) {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
}

async function main() {
  const env = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-privacy-wave1',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  console.log(`rules: ${RULES_PATH}`);

  const seed = () => env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.collection('users').doc(ADMIN).set({ role: 'admin' });
    await db.collection('tv_public_profiles').doc(OWNER).set({ name: 'Ega kanali', followerCount: 1, totalViewCount: 5 });
    await db.collection('tv_public_profiles').doc(OWNER).collection('followers').doc(OTHER).set({ createdAt: new Date() });
    await db.collection('tv_shops').doc(OWNER).set({ name: 'Ega dokoni', ownerPhone: OWNER, publicId: PUBLIC_ID });
    await db.collection('tv_clips').doc(CLIP).set({ ownerPhone: OWNER, status: 'active', title: 't', createdAt: new Date() });
    await db.collection('tv_clips').doc(CLIP).collection('likes').doc(OTHER).set({ createdAt: new Date() });
    await db.collection('ev_charging_stations').doc(STATION).set({ name: 'EV 1', lat: 41.5, lng: 60.6, status: 'active' });
    await db.collection('ev_charging_stations').doc(STATION).collection('confirmations').doc(OTHER)
      .set({ userId: OTHER, confirmedAt: new Date() });
    await db.collection('provider_trips').doc('pt1').set({ driverId: OWNER, from: 'gurlan', to: 'urganch' });
    await db.collection('provider_trips').doc('pt_empty').set({ driverId: '', from: 'x', to: 'y' });
    await db.collection('demand_ratings').doc(`dm1_${OTHER}`)
      .set({ demandId: 'dm1', raterId: OTHER, subjectId: OWNER, side: 'customer', stars: 5, comment: 'ok' });
    await db.collection('settings').doc('account_deletion').set({ allow: [OWNER], updatedBy: ADMIN });
    await db.collection('settings').doc('phone_verification').set({ testerIds: [OWNER], pilotIds: [OTHER] });
    await db.collection('settings').doc('app').set({ tvAutoApprove: false });
    await db.collection('settings').doc('prices').set({ base: 5000 });
    await db.collection('wholesale_stock').doc('wp1').set({ sellerId: OWNER, packs: { p1: 3 } });
  });
  await seed();

  const as = (p) => env.authenticatedContext(`uid_${p}`, { phone_number: `+${p}` }).firestore();
  const anon = () => env.authenticatedContext('anon_session_1', {}).firestore();
  const unauth = () => env.unauthenticatedContext().firestore();

  // ── tv_public_profiles ──
  await check('tv_public_profiles: ID билан ўқиш — кирмаган, аноним, бегона (эски илова визиткаси)', async () => {
    await assertSucceeds(unauth().collection('tv_public_profiles').doc(OWNER).get());
    await assertSucceeds(anon().collection('tv_public_profiles').doc(OWNER).get());
    await assertSucceeds(as(VIEWER).collection('tv_public_profiles').doc(OWNER).get());
    await assertSucceeds(unauth().collection('tv_public_profiles').doc(VIEWER).get()); // йўқ ҳужжат ҳам (кеш учун)
  });
  await check('tv_public_profiles: рўйхат/сўров — кирмаган, аноним, телефонли, эганинг ўзи — РАД', async () => {
    await assertFails(unauth().collection('tv_public_profiles').get());
    await assertFails(unauth().collection('tv_public_profiles').where('name', '==', 'Ega kanali').get());
    await assertFails(anon().collection('tv_public_profiles').limit(10).get());
    await assertFails(as(VIEWER).collection('tv_public_profiles').get());
    await assertFails(as(OWNER).collection('tv_public_profiles').get());
  });
  await check('tv_public_profiles: админ рўйхати — ўтади', async () => {
    await assertSucceeds(as(ADMIN).collection('tv_public_profiles').get());
  });
  await check('tv_public_profiles: эски илова ёзуви (upsert исм, upsertPhoto) — ўзгаришсиз', async () => {
    await assertSucceeds(as(VIEWER).collection('tv_public_profiles').doc(VIEWER)
      .set({ name: 'Viewer', updatedAt: serverTimestamp() }, { merge: true }));
    await assertSucceeds(as(VIEWER).collection('tv_public_profiles').doc(VIEWER)
      .set({ photoUrl: 'https://example.com/a.jpg', updatedAt: serverTimestamp() }, { merge: true }));
    await assertFails(as(OTHER).collection('tv_public_profiles').doc(VIEWER)
      .set({ name: 'Hijack', updatedAt: serverTimestamp() }, { merge: true }));
  });

  // ── followers ──
  await check('followers: ўз обуна ҳужжатини ID билан ўқиш (isFollowing) — ўтади; кирмаган — рад (аввалгидек)', async () => {
    await assertSucceeds(as(OTHER).collection('tv_public_profiles').doc(OWNER).collection('followers').doc(OTHER).get());
    await assertSucceeds(as(VIEWER).collection('tv_public_profiles').doc(OWNER).collection('followers').doc(VIEWER).get());
    await assertFails(unauth().collection('tv_public_profiles').doc(OWNER).collection('followers').doc(OTHER).get());
  });
  await check('followers: рўйхат — телефонли, аноним, канал эгаси — РАД; админ — ўтади', async () => {
    await assertFails(as(VIEWER).collection('tv_public_profiles').doc(OWNER).collection('followers').get());
    await assertFails(anon().collection('tv_public_profiles').doc(OWNER).collection('followers').get());
    await assertFails(as(OWNER).collection('tv_public_profiles').doc(OWNER).collection('followers').get());
    await assertSucceeds(as(ADMIN).collection('tv_public_profiles').doc(OWNER).collection('followers').get());
  });
  await check('followers: эски илова toggleFollow транзакцияси (ҳужжат + followerCount +1) — ўтади', async () => {
    const db = as(VIEWER);
    const target = db.collection('tv_public_profiles').doc(OWNER);
    const fol = target.collection('followers').doc(VIEWER);
    await assertSucceeds(db.runTransaction(async (tx) => {
      await tx.get(fol);
      await tx.get(target);
      tx.set(fol, { createdAt: serverTimestamp() });
      tx.update(target, { followerCount: increment(1) });
    }));
  });

  // ── tv_shops ──
  await check('tv_shops: ID билан ўқиш — кирмаган, аноним, бегона (fetchShop/hasShop/номи)', async () => {
    await assertSucceeds(unauth().collection('tv_shops').doc(OWNER).get());
    await assertSucceeds(anon().collection('tv_shops').doc(OWNER).get());
    await assertSucceeds(as(VIEWER).collection('tv_shops').doc(OWNER).get());
    await assertSucceeds(unauth().collection('tv_shops').doc(VIEWER).get()); // йўқ ҳужжат (ownerIdsWithShop)
  });
  await check('tv_shops: рўйхат ва `publicId` → телефон сўрови — кирмаган, аноним, телефонли, эга — РАД', async () => {
    await assertFails(unauth().collection('tv_shops').get());
    await assertFails(unauth().collection('tv_shops').where('publicId', '==', PUBLIC_ID).limit(1).get());
    await assertFails(anon().collection('tv_shops').where('publicId', '==', PUBLIC_ID).get());
    await assertFails(as(VIEWER).collection('tv_shops').where('publicId', '==', PUBLIC_ID).get());
    await assertFails(as(OWNER).collection('tv_shops').get());
  });
  await check('tv_shops: админ рўйхати — ўтади', async () => {
    await assertSucceeds(as(ADMIN).collection('tv_shops').where('publicId', '==', PUBLIC_ID).get());
  });
  await check('tv_shops: эски илова ensureShop (яратиш) ва saveName (номи) — ўзгаришсиз', async () => {
    const db = as(VIEWER);
    await assertSucceeds(db.collection('tv_shops').doc(VIEWER).set({ name: 'Yangi', ownerPhone: VIEWER, createdAt: serverTimestamp() }));
    await assertSucceeds(db.collection('tv_shops').doc(VIEWER).update({ name: 'Yangi nom' }));
    await assertFails(as(OTHER).collection('tv_shops').doc(VIEWER).update({ name: 'Hijack' }));
  });

  // ── likes ──
  await check('likes: ўз лайк ҳужжатини ID билан ўқиш (isLiked/_likedPerClip) — ўтади, йўқ ҳужжат ҳам', async () => {
    await assertSucceeds(as(OTHER).collection('tv_clips').doc(CLIP).collection('likes').doc(OTHER).get());
    await assertSucceeds(as(VIEWER).collection('tv_clips').doc(CLIP).collection('likes').doc(VIEWER).get());
    await assertFails(unauth().collection('tv_clips').doc(CLIP).collection('likes').doc(OTHER).get()); // аввалгидек
  });
  await check('likes: лайкчилар рўйхати — телефонли, аноним, клип эгаси — РАД; админ — ўтади', async () => {
    await assertFails(as(VIEWER).collection('tv_clips').doc(CLIP).collection('likes').get());
    await assertFails(anon().collection('tv_clips').doc(CLIP).collection('likes').limit(5).get());
    await assertFails(as(OWNER).collection('tv_clips').doc(CLIP).collection('likes').get());
    await assertFails(unauth().collection('tv_clips').doc(CLIP).collection('likes').get());
    await assertSucceeds(as(ADMIN).collection('tv_clips').doc(CLIP).collection('likes').get());
  });
  await check('likes: эски илова лайк ёзуви (ўз ҳужжати, транзакцияда tx.get + set) — ўтади; бегона ID — рад', async () => {
    const db = as(VIEWER);
    const ref = db.collection('tv_clips').doc(CLIP).collection('likes').doc(VIEWER);
    await assertSucceeds(db.runTransaction(async (tx) => {
      await tx.get(ref);
      tx.set(ref, { createdAt: serverTimestamp() });
    }));
    await assertFails(db.collection('tv_clips').doc(CLIP).collection('likes').doc(OWNER).set({ createdAt: serverTimestamp() }));
  });

  // ── ev_charging_stations/confirmations ──
  await check('ev confirmations: эски илова ёзуви (ўз ID, `set` такрори ҳам) — ўтади; бегона ID — рад', async () => {
    const ref = (db, p) => db.collection('ev_charging_stations').doc(STATION).collection('confirmations').doc(p);
    await assertSucceeds(ref(as(VIEWER), VIEWER).set({ userId: VIEWER, confirmedAt: serverTimestamp() }));
    await assertSucceeds(ref(as(VIEWER), VIEWER).set({ userId: VIEWER, confirmedAt: serverTimestamp() }));
    await assertFails(ref(as(VIEWER), OWNER).set({ userId: OWNER, confirmedAt: serverTimestamp() }));
  });
  await check('ev confirmations: рўйхат ва бегона ҳужжат — телефонли, аноним — РАД; ўзиники ва админ — ўтади', async () => {
    const col = (db) => db.collection('ev_charging_stations').doc(STATION).collection('confirmations');
    await assertFails(col(as(VIEWER)).get());
    await assertFails(col(anon()).get());
    await assertFails(col(as(VIEWER)).doc(OTHER).get());
    await assertSucceeds(col(as(OTHER)).doc(OTHER).get());
    await assertSucceeds(col(as(ADMIN)).get());
  });
  await check('ev станциялар: ҳужжат ва рўйхат — телефонли фойдаланувчига аввалгидек очиқ (харита)', async () => {
    await assertSucceeds(as(VIEWER).collection('ev_charging_stations').doc(STATION).get());
    await assertSucceeds(as(VIEWER).collection('ev_charging_stations').limit(5).get());
  });

  // ── provider_trips ──
  await check('provider_trips: бегона телефонли, аноним, кирмаган — ўқий олмайди (ҳужжат ва рўйхат)', async () => {
    await assertFails(as(VIEWER).collection('provider_trips').doc('pt1').get());
    await assertFails(as(VIEWER).collection('provider_trips').get());
    await assertFails(anon().collection('provider_trips').get());
    await assertFails(anon().collection('provider_trips').doc('pt_empty').get()); // бўш driverId — аноним ўтмайди
    await assertFails(unauth().collection('provider_trips').doc('pt1').get());
  });
  await check('provider_trips: ҳайдовчининг ўзи (ҳужжат ва `where driverId == мен`) ва админ — ўтади', async () => {
    await assertSucceeds(as(OWNER).collection('provider_trips').doc('pt1').get());
    await assertSucceeds(as(OWNER).collection('provider_trips').where('driverId', '==', OWNER).get());
    await assertSucceeds(as(ADMIN).collection('provider_trips').get());
  });

  // ── demand_ratings ──
  await check('demand_ratings: телефонли (баҳоловчи ва баҳоланган ҳам), аноним — РАД; админ — ўтади', async () => {
    await assertFails(as(VIEWER).collection('demand_ratings').get());
    await assertFails(anon().collection('demand_ratings').limit(5).get());
    await assertFails(as(OTHER).collection('demand_ratings').doc(`dm1_${OTHER}`).get());
    await assertSucceeds(as(ADMIN).collection('demand_ratings').get());
  });

  // ── settings: телефон рўйхатли ҳужжатлар ──
  await check('settings/account_deletion ва phone_verification — кирмаган, аноним, телефонли, админ — РАД (фақат сервер)', async () => {
    for (const doc of ['account_deletion', 'phone_verification']) {
      await assertFails(unauth().collection('settings').doc(doc).get());
      await assertFails(anon().collection('settings').doc(doc).get());
      await assertFails(as(VIEWER).collection('settings').doc(doc).get());
      await assertFails(as(ADMIN).collection('settings').doc(doc).get());
    }
  });
  await check('назорат: settings/app ва бошқа очиқ ҳужжатлар — аввалгидек ҳаммага', async () => {
    await assertSucceeds(unauth().collection('settings').doc('app').get());
    await assertSucceeds(unauth().collection('settings').doc('prices').get());
  });

  // ── wholesale_stock ──
  await check('wholesale_stock: ID билан ўқиш/тинглаш — кирмаган ҳам (аввалгидек); рўйхат — фақат админ', async () => {
    await assertSucceeds(unauth().collection('wholesale_stock').doc('wp1').get());
    await assertSucceeds(unauth().collection('wholesale_stock').doc('missing').get());
    await assertFails(unauth().collection('wholesale_stock').get());
    await assertFails(as(VIEWER).collection('wholesale_stock').where('sellerId', '==', OWNER).get());
    await assertSucceeds(as(ADMIN).collection('wholesale_stock').get());
  });

  // ── ўзгармаганлар (назорат) ──
  await check('назорат: tv_clips рўйхати ҳамон очиқ (эски илова лентаси — 2-қисмгача ўзгармайди)', async () => {
    await assertSucceeds(unauth().collection('tv_clips').where('status', '==', 'active').limit(5).get());
  });

  await env.cleanup();
  const failed = results.filter((r) => !r).length;
  console.log(`\n${results.length - failed}/${results.length} privacy wave 1 Firestore rules checks passed.`);
  if (failed) process.exitCode = 1;
}

main().catch((e) => { console.error('FATAL', e); process.exitCode = 1; });
