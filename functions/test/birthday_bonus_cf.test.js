/**
 * Birthday bonus — callable'лар (ҲАҚИҚИЙ index.js export'лари), Firestore Emulator + ledger (эга 2026-12-07).
 *
 *   firebase emulators:exec --only firestore --project demo-birthday-bonus "node test/birthday_bonus_cf.test.js"
 *
 * Қулфланади:
 *   R  dispatcher / user — grantBirthdayBonus, adminGet/SetBirthdayBonus* рад
 *   W  сервер «бугун туғилган кун» ойнасини текширади (D0, Тошкент); санаси йўқ — рад
 *   A  сумма фақат серверда: settings/birthday_bonus (версияли, admin_audit) → эски settings/app → 10 000; чек
 *   I  йилига бир марта: такрор ва параллел чақирув — битта ёзув, баланс бир марта
 *   U  ҳар бериш — admin_audit, claim, wallet_ledger, ledger журнали баланслашган
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:8080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-birthday-bonus';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index.js');
const admin = require('firebase-admin');
const ledger = require('../settlement_ledger');
const bb = require('../birthday_bonus');

const db = admin.firestore();
const ADMIN = '998906000001';
const SUPER = '998906000002';
const DISP = '998906000003';
const U1 = '998906000011'; // bugun tug'ilgan (YYYY-MM-DD)
const U2 = '998906000012'; // bugun tug'ilgan (D.M.YYYY)
const U3 = '998906000013'; // ertaga tug'ilgan
const U4 = '998906000014'; // sanasi yo'q
const U5 = '998906000015'; // bugun tug'ilgan — parallel
const U6 = '998906000016'; // bugun tug'ilgan — chek / o'chirilgan
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
async function rejectsWith(promise, code, msgPart) {
  try { await promise; } catch (e) {
    const c = String(e.code || '');
    if (code && !c.includes(code)) throw new Error(`kutilgan ${code}, keldi ${c} (${e.message})`);
    if (msgPart && !String(e.message).includes(msgPart) && !String((e.details || {}).code || '').includes(msgPart)) {
      throw new Error(`xabar "${msgPart}" emas: ${e.message}`);
    }
    return e;
  }
  throw new Error(`rad etilishi kerak edi (${code} ${msgPart || ''})`);
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const bal = async (uid) => ((await db.doc(`users/${uid}`).get()).data() || {}).bonusBalance || 0;
async function journalBalanced() {
  const s = await db.collection(ledger.COL_JOURNAL).get();
  for (const d of s.docs) {
    const legs = d.data().legs || [];
    const dr = legs.reduce((a, l) => a + (l.dr || 0), 0);
    const cr = legs.reduce((a, l) => a + (l.cr || 0), 0);
    assert.strictEqual(dr, cr, `journal ${d.id} Σdr ${dr} != Σcr ${cr}`);
  }
  return s.size;
}
const grant = (uid, who = ADMIN, extra = {}) => fns.grantBirthdayBonus.run({ uid, year: YEAR, ...extra }, ctxOf(who));

const today = bb.tashkentYmd(Date.now());
const YEAR = today.y;
const pad = (n) => String(n).padStart(2, '0');
const tomorrow = bb.tashkentYmd(Date.now() + 86400000);

async function seed() {
  await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
  await db.doc(`users/${SUPER}`).set({ role: 'superadmin' });
  await db.doc(`users/${DISP}`).set({ role: 'dispatcher' });
  await db.doc(`users/${U1}`).set({ role: 'user', bonusBalance: 0, birthDate: `1990-${pad(today.m)}-${pad(today.d)}` });
  await db.doc(`users/${U2}`).set({ role: 'user', bonusBalance: 500, birthDate: `${today.d}.${today.m}.1985` });
  await db.doc(`users/${U3}`).set({ role: 'user', bonusBalance: 0, birthDate: `1990-${pad(tomorrow.m)}-${pad(tomorrow.d)}` });
  await db.doc(`users/${U4}`).set({ role: 'user', bonusBalance: 0 });
  await db.doc(`users/${U5}`).set({ role: 'user', bonusBalance: 0, birthDate: `2001-${pad(today.m)}-${pad(today.d)}` });
  await db.doc(`users/${U6}`).set({ role: 'user', bonusBalance: 0, birthDate: `2002-${pad(today.m)}-${pad(today.d)}` });
}

async function main() {
  await clearEmulator();
  await seed();
  if (today.m === 2 && today.d === 29) console.log('ESLATMA: bugun 29.02 — test sanalari kabisa yiliga moslanmagan bo\'lishi mumkin');

  await check('C0 index.js: grantBirthdayBonus, adminGet/SetBirthdayBonus* ulangan', async () => {
    for (const n of ['grantBirthdayBonus', 'adminGetBirthdayBonusSettings', 'adminSetBirthdayBonusAmount']) assert.ok(fns[n], n);
  });

  await check('R1 dispatcher — berish, sozlamani o\'qish va yozish rad (ega 2026-12-07)', async () => {
    await rejectsWith(grant(U1, DISP), 'permission-denied');
    await rejectsWith(fns.adminGetBirthdayBonusSettings.run({}, ctxOf(DISP)), 'permission-denied');
    await rejectsWith(fns.adminSetBirthdayBonusAmount.run({ amount: 5000 }, ctxOf(DISP)), 'permission-denied');
    assert.strictEqual(await bal(U1), 0);
  });
  await check('R2 oddiy foydalanuvchi o\'ziga bera olmaydi; anonim — rad', async () => {
    await rejectsWith(grant(U1, U1), 'permission-denied');
    await rejectsWith(fns.grantBirthdayBonus.run({ uid: U1, year: YEAR }, {}), 'unauthenticated');
  });

  await check('W1 ertaga tug\'ilgan — NOT_BIRTHDAY; sanasi yo\'q — NO_BIRTHDATE (balans o\'zgarmaydi)', async () => {
    await rejectsWith(grant(U3), 'failed-precondition', 'BIRTHDAY_BONUS_NOT_BIRTHDAY');
    await rejectsWith(grant(U4), 'failed-precondition', 'BIRTHDAY_BONUS_NO_BIRTHDATE');
    assert.strictEqual(await bal(U3), 0);
    assert.strictEqual((await db.doc(`users/${U3}/birthday_bonus_claims/${YEAR}`).get()).exists, false);
  });
  await check('W2 o\'tgan/kelajak yil — rad', async () => {
    await rejectsWith(fns.grantBirthdayBonus.run({ uid: U1, year: YEAR - 1 }, ctxOf(ADMIN)), 'invalid-argument', 'BIRTHDAY_BONUS_YEAR_NOT_CURRENT');
    await rejectsWith(fns.grantBirthdayBonus.run({ uid: U1, year: YEAR + 1 }, ctxOf(ADMIN)), 'invalid-argument');
  });

  await check('A1 sozlama yo\'q — 10 000 (eski sukut); klient boshqa summa yuborsa rad', async () => {
    const s = await fns.adminGetBirthdayBonusSettings.run({}, ctxOf(ADMIN));
    assert.deepStrictEqual([s.amount, s.version, s.source, s.blockedReason], [10000, 0, 'default', null]);
    await rejectsWith(grant(U1, ADMIN, { amount: 999999 }), 'failed-precondition', 'BIRTHDAY_BONUS_AMOUNT_CHANGED');
    assert.strictEqual(await bal(U1), 0);
  });

  await check('U1 bugun tug\'ilgan — 10 000 qo\'shiladi; claim, wallet_ledger, admin_audit, journal', async () => {
    const r = await grant(U1, ADMIN, { amount: 10000 });
    assert.deepStrictEqual([r.ok, r.credited, r.year], [true, 10000, YEAR]);
    assert.strictEqual(await bal(U1), 10000);
    const claim = (await db.doc(`users/${U1}/birthday_bonus_claims/${YEAR}`).get()).data();
    assert.deepStrictEqual([claim.amount, claim.amountSource, claim.grantedBy], [10000, 'default', ADMIN]);
    assert.strictEqual((await db.doc(`users/${U1}/wallet_ledger/birthday_${YEAR}`).get()).data().amount, 10000);
    const audit = await db.collection('admin_audit').where('kind', '==', 'birthday_bonus_grant').get();
    assert.strictEqual(audit.size, 1);
    assert.deepStrictEqual([audit.docs[0].data().actor, audit.docs[0].data().target], [ADMIN, `users/${U1}`]);
    assert.ok(await journalBalanced() >= 1);
    assert.ok(Number.isInteger(await bal(U1)));
  });
  await check('I1 shu yil ikkinchi marta — ikkinchi pul yo\'q (idempotent natija)', async () => {
    const r = await grant(U1);
    assert.strictEqual(r.ok, true);
    assert.strictEqual(await bal(U1), 10000);
    assert.strictEqual((await db.collection('admin_audit').where('kind', '==', 'birthday_bonus_grant').get()).size, 1);
  });
  await check('I2 parallel 5 ta chaqiruv — bitta yozuv, balans bir marta', async () => {
    await Promise.allSettled([1, 2, 3, 4, 5].map(() => grant(U5)));
    assert.strictEqual(await bal(U5), 10000);
    const led = await db.collection(`users/${U5}/wallet_ledger`).get();
    assert.strictEqual(led.size, 1);
    await journalBalanced();
  });

  await check('A2 adminSetBirthdayBonusAmount: noto\'g\'ri qiymatlar rad (float, satr, manfiy, chekdan katta)', async () => {
    for (const amount of [5000.5, '5000', -1, bb.AMOUNT_CAP_UZS + 1, null]) {
      await rejectsWith(fns.adminSetBirthdayBonusAmount.run({ amount }, ctxOf(ADMIN)), 'invalid-argument');
    }
    assert.strictEqual((await db.doc('settings/birthday_bonus').get()).exists, false);
  });
  await check('A3 adminSetBirthdayBonusAmount: 7000 → settings v1 + admin_audit (before/after); qayta — o\'zgarmaydi', async () => {
    const r = await fns.adminSetBirthdayBonusAmount.run({ amount: 7000, expectedVersion: 0, reason: 'test' }, ctxOf(ADMIN));
    assert.deepStrictEqual([r.changed, r.version, r.amount], [true, 1, 7000]);
    const s = (await db.doc('settings/birthday_bonus').get()).data();
    assert.deepStrictEqual([s.amount, s.version, s.updatedBy], [7000, 1, ADMIN]);
    const a = await db.collection('admin_audit').where('kind', '==', 'birthday_bonus_amount').get();
    assert.strictEqual(a.size, 1);
    assert.deepStrictEqual([a.docs[0].data().before.amount, a.docs[0].data().after.amount], [10000, 7000]);
    const r2 = await fns.adminSetBirthdayBonusAmount.run({ amount: 7000 }, ctxOf(SUPER));
    assert.strictEqual(r2.changed, false);
  });
  await check('A4 eski versiya bilan yozish — VERSION_CONFLICT', async () => {
    await rejectsWith(fns.adminSetBirthdayBonusAmount.run({ amount: 6000, expectedVersion: 0 }, ctxOf(ADMIN)),
      'failed-precondition', 'BIRTHDAY_BONUS_VERSION_CONFLICT');
  });
  await check('A5 yangi summa (7000) bilan berish; eski ekran summasi (10000) — AMOUNT_CHANGED', async () => {
    await rejectsWith(grant(U2, ADMIN, { amount: 10000 }), 'failed-precondition', 'BIRTHDAY_BONUS_AMOUNT_CHANGED');
    const r = await grant(U2, ADMIN, { amount: 7000 });
    assert.strictEqual(r.credited, 7000);
    assert.strictEqual(await bal(U2), 7500);
  });
  await check('A6 summa 0 (o\'chirilgan) — DISABLED, pul yo\'q', async () => {
    await fns.adminSetBirthdayBonusAmount.run({ amount: 0 }, ctxOf(ADMIN));
    await rejectsWith(grant(U6), 'failed-precondition', 'BIRTHDAY_BONUS_DISABLED');
    assert.strictEqual(await bal(U6), 0);
  });
  await check('A7 settings hujjati yo\'q, eski settings/app.birthdayBonusAmount chekdan katta — OVER_CAP (fail-closed)', async () => {
    await db.doc('settings/birthday_bonus').delete();
    await db.doc('settings/app').set({ birthdayBonusAmount: bb.AMOUNT_CAP_UZS + 5000 });
    await rejectsWith(grant(U6), 'failed-precondition', 'BIRTHDAY_BONUS_OVER_CAP');
    assert.strictEqual(await bal(U6), 0);
  });
  await check('A8 eski settings/app.birthdayBonusAmount = 8000 — ishlatiladi (orqaga moslik)', async () => {
    await db.doc('settings/app').set({ birthdayBonusAmount: 8000 });
    const r = await grant(U6);
    assert.strictEqual(r.credited, 8000);
    assert.strictEqual(await bal(U6), 8000);
    assert.strictEqual((await db.doc(`users/${U6}/birthday_bonus_claims/${YEAR}`).get()).data().amountSource, 'legacy');
  });
  await check('U2 mavjud bo\'lmagan foydalanuvchi — not-found (hujjat yaratilmaydi)', async () => {
    await rejectsWith(grant('998906999999'), 'not-found');
    assert.strictEqual((await db.doc('users/998906999999').get()).exists, false);
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
