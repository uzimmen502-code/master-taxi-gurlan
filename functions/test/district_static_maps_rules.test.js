/**
 * firestore.rules — `district_static_maps/{kind}_{districtId}` (эга 2026-12-06): кирган фойдаланувчи
 * (телефонли ёки аноним сессия) ўқийди; ҳеч ким ёзолмайди (админ ҳам — фақат `districtStaticMapsDaily`,
 * Admin SDK). `server_config/district_static_maps` — клиентга умуман ёпиқ.
 *
 *   firebase emulators:exec --only firestore --project demo-dsm-rules "node test/district_static_maps_rules.test.js"
 *   RULES_FILE=<build/firestore_rules/firestore.rules> — қурилган (изоҳсиз) нусхани ҳам текшириш учун.
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, getDoc, getDocs, setDoc, updateDoc, deleteDoc, collection, query, where } = require('firebase/firestore');

const RULES_PATH = process.env.RULES_FILE || path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080').split(':');

const USER = '998904445566';
const ADMIN = '998901112233';

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-dsm-rules',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  const results = [];
  async function check(name, fn) {
    try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
      results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
    }
  }
  const as = (p) => testEnv.authenticatedContext(`u${p}`, { phone_number: `+${p}` }).firestore();
  const anonSession = () => testEnv.authenticatedContext('anon1', {}).firestore();
  const unauth = () => testEnv.unauthenticatedContext().firestore();
  const META = 'district_static_maps/realty_gurlan';

  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, `users/${ADMIN}`), { role: 'admin' });
    await setDoc(doc(db, `users/${USER}`), { role: 'user' });
    await setDoc(doc(db, META), { kind: 'realty', districtId: 'gurlan', imageUrl: 'https://x', itemCount: 3 });
    await setDoc(doc(db, 'server_config/district_static_maps'), { kinds: { realty: true } });
  });

  await check('R1 кирган (телефонли ва аноним сессия) — get ва list', async () => {
    await assertSucceeds(getDoc(doc(as(USER), META)));
    await assertSucceeds(getDoc(doc(anonSession(), META)));
    await assertSucceeds(getDocs(query(collection(as(USER), 'district_static_maps'), where('kind', '==', 'realty'))));
    // Мавжуд бўлмаган туман — ўқиш рухсат (илова «ҳали расм йўқ» деб кўрсатади).
    await assertSucceeds(getDoc(doc(as(USER), 'district_static_maps/realty_xiva')));
  });
  await check('R2 кирмаган — ўқиёлмайди', async () => {
    await assertFails(getDoc(doc(unauth(), META)));
    await assertFails(getDocs(collection(unauth(), 'district_static_maps')));
  });
  await check('R3 ҳеч ким ёзолмайди — фойдаланувчи, аноним, админ ҳам (create/update/delete)', async () => {
    for (const db of [as(USER), anonSession(), as(ADMIN)]) {
      await assertFails(setDoc(doc(db, 'district_static_maps/realty_xiva'), { kind: 'realty', imageUrl: 'https://evil' }));
      await assertFails(updateDoc(doc(db, META), { imageUrl: 'https://evil' }));
      await assertFails(deleteDoc(doc(db, META)));
    }
    await assertFails(setDoc(doc(unauth(), 'district_static_maps/realty_xiva'), { kind: 'realty' }));
  });
  await check('R4 server_config/district_static_maps — клиентга ёпиқ (ўқиш ҳам, ёзиш ҳам; админ ҳам)', async () => {
    for (const db of [as(USER), as(ADMIN)]) {
      await assertFails(getDoc(doc(db, 'server_config/district_static_maps')));
      await assertFails(setDoc(doc(db, 'server_config/district_static_maps'), { kinds: { realty: true } }));
    }
  });

  await testEnv.cleanup();
  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
