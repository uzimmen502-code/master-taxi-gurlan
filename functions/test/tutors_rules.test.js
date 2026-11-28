/**
 * «Ўқув марказлари ва репетиторлар» — Firestore rules (эга 2026-11-28).
 *
 *   firebase emulators:exec --only firestore --project demo-tutors-rules "node test/tutors_rules.test.js"
 *
 *   tutor_profiles/{phone} — эгаси (get) ва админ; рўйхат фақат админ; ёзиш йўқ (фақат CF)
 *   tutor_cards/{phone}    — ҳамма ўқийди (кирмаган ҳам); ёзиш йўқ (админ ҳам — маълумотни ўзгартира олмайди)
 *   tutor_contacts/{phone} — кирган (телефонли) фойдаланувчи get; рўйхат/ёзиш йўқ
 *   tutor_stats/{phone}    — эгаси ва админ; ёзиш йўқ
 *   tutor_stat_marks / tutor_events / tutor_config — ҳеч ким
 */
'use strict';
const path = require('path');
const fs = require('fs');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');
const { doc, getDoc, getDocs, setDoc, updateDoc, deleteDoc, collection, query, where } = require('firebase/firestore');

const RULES_PATH = process.env.RULES_FILE || path.join(__dirname, '..', '..', 'firestore.rules');
const EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
const [HOST, PORT] = EMULATOR_HOST.split(':');

const TUTOR = '998904445566';
const OTHER = '998907778899';
const ADMIN = '998901112233';

async function main() {
  const testEnv = await initializeTestEnvironment({
    projectId: 'demo-tutors-rules',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  const results = [];
  async function check(name, fn) {
    try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
      results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
    }
  }
  const as = (p) => testEnv.authenticatedContext(`u${p}`, { phone_number: `+${p}` }).firestore();
  const anonAuth = () => testEnv.authenticatedContext('anon1', {}).firestore();
  const anon = () => testEnv.unauthenticatedContext().firestore();

  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await setDoc(doc(db, `users/${ADMIN}`), { role: 'admin' });
    await setDoc(doc(db, `users/${TUTOR}`), { role: 'user' });
    await setDoc(doc(db, `tutor_profiles/${TUTOR}`), { fullName: 'А Б', adminState: 'active', freeUntil: 1, listed: true });
    await setDoc(doc(db, `tutor_cards/${TUTOR}`), { fullName: 'А Б', listKeys: ['math|all', 'math|d:gurlan'] });
    await setDoc(doc(db, `tutor_contacts/${TUTOR}`), { phone: TUTOR });
    await setDoc(doc(db, `tutor_stats/${TUTOR}`), { views: 3 });
    await setDoc(doc(db, `tutor_stat_marks/${TUTOR}_view_${OTHER}_2026-11-28`), { at: 1 });
    await setDoc(doc(db, 'tutor_events/e1'), { tutorId: TUTOR, type: 'created' });
    await setDoc(doc(db, 'tutor_config/main'), { billingEnforced: false });
  });

  await check('R1 tutor_cards: ҳамма ўқийди (кирмаган ҳам) — get ва listKeys сўрови', async () => {
    await assertSucceeds(getDoc(doc(anon(), `tutor_cards/${TUTOR}`)));
    await assertSucceeds(getDocs(query(collection(anon(), 'tutor_cards'), where('listKeys', 'array-contains-any', ['math|d:gurlan', 'math|on']))));
    await assertSucceeds(getDocs(query(collection(as(OTHER), 'tutor_cards'), where('listKeys', 'array-contains', 'math|all'))));
  });
  await check('R2 tutor_cards: ҳеч ким ёза олмайди (ўқитувчи ҳам, админ ҳам)', async () => {
    await assertFails(setDoc(doc(as(TUTOR), `tutor_cards/${TUTOR}`), { fullName: 'x' }));
    await assertFails(updateDoc(doc(as(ADMIN), `tutor_cards/${TUTOR}`), { fullName: 'x' }));
    await assertFails(deleteDoc(doc(as(ADMIN), `tutor_cards/${TUTOR}`)));
    await assertFails(setDoc(doc(as(OTHER), 'tutor_cards/new'), { fullName: 'x' }));
  });
  await check('R3 tutor_profiles: эгаси ва админ ўқийди; бегона/кирмаган — йўқ; рўйхат фақат админ', async () => {
    await assertSucceeds(getDoc(doc(as(TUTOR), `tutor_profiles/${TUTOR}`)));
    await assertSucceeds(getDoc(doc(as(ADMIN), `tutor_profiles/${TUTOR}`)));
    await assertFails(getDoc(doc(as(OTHER), `tutor_profiles/${TUTOR}`)));
    await assertFails(getDoc(doc(anon(), `tutor_profiles/${TUTOR}`)));
    await assertFails(getDoc(doc(anonAuth(), `tutor_profiles/${TUTOR}`)));
    await assertFails(getDocs(collection(as(TUTOR), 'tutor_profiles')));
    await assertSucceeds(getDocs(collection(as(ADMIN), 'tutor_profiles')));
  });
  await check('R4 tutor_profiles: мижоз ёза олмайди (давр/ҳолат/нархни ўзи ўзгартира олмайди; админ ҳам — фақат CF)', async () => {
    await assertFails(updateDoc(doc(as(TUTOR), `tutor_profiles/${TUTOR}`), { freeUntil: 9e12 }));
    await assertFails(updateDoc(doc(as(TUTOR), `tutor_profiles/${TUTOR}`), { adminState: 'active' }));
    await assertFails(setDoc(doc(as(OTHER), `tutor_profiles/${OTHER}`), { fullName: 'x', listed: true }));
    await assertFails(updateDoc(doc(as(ADMIN), `tutor_profiles/${TUTOR}`), { fullName: 'x' }));
    await assertFails(deleteDoc(doc(as(ADMIN), `tutor_profiles/${TUTOR}`)));
  });
  await check('R5 tutor_contacts: фақат телефонли кирган фойдаланувчи get; меҳмон/аноним/рўйхат/ёзиш — йўқ', async () => {
    await assertSucceeds(getDoc(doc(as(OTHER), `tutor_contacts/${TUTOR}`)));
    await assertFails(getDoc(doc(anon(), `tutor_contacts/${TUTOR}`)));
    await assertFails(getDoc(doc(anonAuth(), `tutor_contacts/${TUTOR}`)));
    await assertFails(getDocs(collection(as(OTHER), 'tutor_contacts')));
    await assertFails(setDoc(doc(as(TUTOR), `tutor_contacts/${TUTOR}`), { phone: TUTOR }));
  });
  await check('R6 tutor_stats: эгаси ва админ; бегона — йўқ; ёзиш (ҳисобни ошириш) — йўқ', async () => {
    await assertSucceeds(getDoc(doc(as(TUTOR), `tutor_stats/${TUTOR}`)));
    await assertSucceeds(getDoc(doc(as(ADMIN), `tutor_stats/${TUTOR}`)));
    await assertFails(getDoc(doc(as(OTHER), `tutor_stats/${TUTOR}`)));
    await assertFails(updateDoc(doc(as(TUTOR), `tutor_stats/${TUTOR}`), { views: 1000 }));
  });
  await check('R7 tutor_stat_marks / tutor_events / tutor_config: ҳеч ким (админ ҳам)', async () => {
    for (const p of [`tutor_stat_marks/${TUTOR}_view_${OTHER}_2026-11-28`, 'tutor_events/e1', 'tutor_config/main']) {
      await assertFails(getDoc(doc(as(ADMIN), p)));
      await assertFails(setDoc(doc(as(ADMIN), p), { x: 1 }));
    }
    await assertFails(setDoc(doc(as(TUTOR), 'tutor_config/main'), { billingEnforced: false }));
  });

  await testEnv.cleanup();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
