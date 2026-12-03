/**
 * Эга 2026-12-03 давоми (rules):
 *   - `oil_change_bookings`: эга бронни ФАҚАТ `new` ҳолатидан `cancelled` қила олади (тасдиқланган/бажарилган/бекор
 *     қилинганни — йўқ); бошқа майдон, бегона, бошқа ҳолат — рад; админ — аввалгидек;
 *   - `requests` (эски очиқ коллекция) — ЁПИҚ: ҳеч ким ўқий/ёза олмайди (код ишлатмайди).
 *
 *   firebase emulators:exec --only firestore --project demo-oil-requests "node test/oil_bookings_requests_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const { initializeTestEnvironment, assertSucceeds, assertFails } = require('@firebase/rules-unit-testing');

const RULES_PATH = process.env.RULES_FILE || path.join(__dirname, '..', '..', 'firestore.rules');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080').split(':');
const OWNER = '998905557701';
const STRANGER = '998905557702';
const ADMIN = '998905557709';

async function main() {
  const env = await initializeTestEnvironment({
    projectId: 'demo-oil-requests',
    firestore: { rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT) },
  });
  const results = [];
  const check = async (name, fn) => {
    try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
      results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
    }
  };
  const booking = (status, uid = OWNER) => ({
    uid, vehicleId: 'v1', packageId: 'p1', servicePointId: 's1', slotAt: new Date(), status,
  });
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    await db.doc(`users/${OWNER}`).set({ role: 'user' });
    await db.doc(`users/${STRANGER}`).set({ role: 'user' });
    await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
    for (const s of ['new', 'confirmed', 'done', 'cancelled']) await db.doc(`oil_change_bookings/b_${s}`).set(booking(s));
    await db.doc('oil_change_bookings/b_new2').set(booking('new'));
    await db.doc('oil_change_bookings/b_new3').set(booking('new'));
    await db.doc('oil_change_bookings/b_nostatus').set({ uid: OWNER, vehicleId: 'v1' });
    await db.doc('requests/r1').set({ text: 'eski' });
  });
  const as = (p) => env.authenticatedContext(`uid_${p}`, { phone_number: `+${p}` }).firestore();
  const anon = () => env.unauthenticatedContext().firestore();

  // ── B. Мой алмаштириш брони ──
  await check('B1 egasi yangi (new) bronni bekor qiladi', () =>
    assertSucceeds(as(OWNER).doc('oil_change_bookings/b_new').update({ status: 'cancelled', updatedAt: new Date() })));
  await check('B2 tasdiqlangan (confirmed) bronni egasi bekor qila olmaydi', () =>
    assertFails(as(OWNER).doc('oil_change_bookings/b_confirmed').update({ status: 'cancelled', updatedAt: new Date() })));
  await check('B3 bajarilgan (done) bronni egasi bekor qila olmaydi', () =>
    assertFails(as(OWNER).doc('oil_change_bookings/b_done').update({ status: 'cancelled' })));
  await check('B4 bekor qilingan bronni qayta yozib bo\'lmaydi (cancelled → cancelled, updatedAt)', () =>
    assertFails(as(OWNER).doc('oil_change_bookings/b_cancelled').update({ status: 'cancelled', updatedAt: new Date() })));
  await check('B5 holatsiz eski hujjat — egasi bekor qila olmaydi', () =>
    assertFails(as(OWNER).doc('oil_change_bookings/b_nostatus').update({ status: 'cancelled' })));
  await check('B6 begona yangi bronni bekor qila olmaydi', () =>
    assertFails(as(STRANGER).doc('oil_change_bookings/b_new2').update({ status: 'cancelled' })));
  await check('B7 egasi boshqa holat yoza olmaydi (new → confirmed)', () =>
    assertFails(as(OWNER).doc('oil_change_bookings/b_new2').update({ status: 'confirmed' })));
  await check('B8 egasi bekor qilishda boshqa maydon o\'zgartira olmaydi (slotAt)', () =>
    assertFails(as(OWNER).doc('oil_change_bookings/b_new2').update({ status: 'cancelled', slotAt: new Date(Date.now() + 1e7) })));
  await check('B9 admin tasdiqlangan bronni o\'zgartiradi (avvalgidek)', () =>
    assertSucceeds(as(ADMIN).doc('oil_change_bookings/b_confirmed').update({ status: 'done' })));
  await check('B10 egasi o\'z bronini o\'qiydi; begona — yo\'q (regressiya)', async () => {
    await assertSucceeds(as(OWNER).doc('oil_change_bookings/b_new3').get());
    await assertFails(as(STRANGER).doc('oil_change_bookings/b_new3').get());
  });
  await check('B11 yangi bron faqat new holatida yaratiladi (regressiya)', async () => {
    await assertSucceeds(as(OWNER).collection('oil_change_bookings').add(booking('new')));
    await assertFails(as(OWNER).collection('oil_change_bookings').add(booking('confirmed')));
  });

  // ── E. Эски `requests` коллекцияси ──
  await check('E1 requests: anonim/foydalanuvchi o\'qiy olmaydi', async () => {
    await assertFails(anon().doc('requests/r1').get());
    await assertFails(as(OWNER).doc('requests/r1').get());
    await assertFails(as(OWNER).collection('requests').limit(5).get());
  });
  await check('E2 requests: yaratish/yangilash/o\'chirish — rad (anonim ham, foydalanuvchi ham)', async () => {
    await assertFails(anon().collection('requests').add({ text: 'x' }));
    await assertFails(as(OWNER).doc('requests/r2').set({ text: 'x' }));
    await assertFails(as(OWNER).doc('requests/r1').update({ text: 'y' }));
    await assertFails(as(OWNER).doc('requests/r1').delete());
  });

  await env.cleanup();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}
main().catch((e) => { console.error(e); process.exit(1); });
