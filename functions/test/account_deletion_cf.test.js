/**
 * HISOBNI O'CHIRISH — so'rov, bekor qilish, ijro (`account_deletion.js`), Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-acct-del-cf \
 *     "node test/account_deletion_cf.test.js"
 *
 * Tashqi effektlar (Auth, Storage, vaqt) inyeksiya qilinadi. Haqiqiy settlement_ledger ishlatiladi:
 * hamyon so'ndirilganda passenger_credit == bonusBalance invarianti tekshiriladi.
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-acct-del-cf';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const admin = require('firebase-admin');
admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const db = admin.firestore();
const { createAccountDeletion } = require('../account_deletion');

const U = '998901112233';
const U9 = '901112233';
const OTHER = '998907776655';
const DAY = 24 * 60 * 60 * 1000;
const HOUR = 60 * 60 * 1000;
const T0 = 1_800_000_000_000;

let T = T0;
const calls = { authDeleted: [], storagePaths: [], storagePrefixes: [] };
let authFailures = 0; // nechta marta deleteUser xato bersin
const fakeAuth = {
  async getUserByPhoneNumber(p) {
    if (p !== `+${U}`) { const e = new Error('nf'); e.code = 'auth/user-not-found'; throw e; }
    return { uid: 'auth_uid_u' };
  },
  async deleteUser(uid) {
    if (authFailures > 0) { authFailures -= 1; throw new Error('auth down'); }
    calls.authDeleted.push(uid);
  },
};
const svc = () => createAccountDeletion({
  db, admin, auth: fakeAuth, now: () => T,
  deleteStoragePath: async (p) => { calls.storagePaths.push(p); },
  deleteStoragePrefix: async (p) => { calls.storagePrefixes.push(p); },
  log: () => {},
});

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.message}`);
  }
};
async function expectCode(promise, code) {
  await assert.rejects(promise, (e) => { assert.strictEqual(e.code, code, `kod ${e.code}: ${e.message}`); return true; });
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (path) => (await db.doc(path).get());
const exists = async (path) => (await get(path)).exists;
const countCol = async (path) => (await db.collection(path).get()).size;
const enable = (on = true, waitDays) => db.collection('settings').doc('account_deletion')
  .set(on ? { enabled: true, ...(waitDays ? { waitDays } : {}) } : { enabled: false });

async function seedUser() {
  T = T0;
  authFailures = 0;
  calls.authDeleted.length = 0; calls.storagePaths.length = 0; calls.storagePrefixes.length = 0;
  await clearEmulator();
  await enable(true);
  await db.collection('users').doc(U).set({
    name: 'Ali', phone: `+${U}`, birthDate: '1990-01-01', address: { manual: 'Gurlan' }, role: 'user',
    bonusBalance: 50000, fcmToken: 'tok', accountId: 'acc_u',
  });
  await db.collection('users').doc(OTHER).set({ name: 'Vali', phone: `+${OTHER}`, bonusBalance: 777, role: 'user' });
  await db.collection('ledger_accounts').doc(`passenger_credit:${U}`).set({ type: 'liability', ownerUid: U, balance: 50000 });
  await db.collection('ledger_accounts').doc('admin_clearing').set({ type: 'asset', ownerUid: '', balance: 0 });
  const u = db.collection('users').doc(U);
  await u.collection('wallet_ledger').doc('l1').set({ type: 'topup', amount: 50000 });
  await u.collection('vehicles').doc('v1').set({ plate: '01A777AA' });
  await u.collection('saved_tv_clips').doc('c1').set({ clipId: 'x' });
  await u.collection('favorites').doc('ads_a1').set({ collection: 'ads', itemId: 'a1', title: 't' });
  await u.collection('assistant_conversations').doc('c1').collection('assistant_messages').doc('m1').set({ text: 'salom' });
  await u.collection('fcm_tokens').doc('t1').set({ token: 'tok' });
  await db.collection('device_bindings').doc('a'.repeat(64)).set({ phone: U, fingerprint: { androidId: 'x' } });
  await db.collection('device_aliases').doc(U).set({ phone: U });
  await db.collection('telegram_links').doc('tg1').set({ uid: U, telegramUsername: 'ali' });
  // S1 (audit 2026-12-07): eski hujjatda begona yo'llar ham bo'lishi mumkin — ular O'CHIRILMAYDI.
  await db.collection('dating_profiles').doc(U).set({ displayName: 'Ali', photos: [
    { path: `dating/${U}/p1.jpg` }, { path: `dating/${OTHER}/victim.jpg` }, { path: `tv_clips/${OTHER}/v.mp4` },
    { path: `dating/${U}/../x.jpg` }, { path: '' }, { url: 'https://example.com/only-url.jpg' },
  ] });
  await db.collection('dating_profiles_public').doc(U).set({ displayName: 'Ali' });
  await db.collection('dating_interests').doc('i1').set({ fromId: U, toId: OTHER });
  await db.collection('dating_interests').doc('i2').set({ fromId: OTHER, toId: U });
  await db.collection('dating_blocks').doc(U).collection('list').doc('b1').set({ id: OTHER });
  await db.collection('dating_matches').doc('m1').set({ users: [U, OTHER] });
  await db.collection('dating_matches').doc('m1').collection('messages').doc('x').set({ text: 'hi', senderId: U });
  await db.collection('orders').doc('o_done').set({ userPhone: U, status: 'completed', total: 10000 });
  await db.collection('orders').doc('o_other').set({ userPhone: OTHER, status: 'new' });
}

async function requestAndDue(s = svc()) {
  await s.request(U);
  T = T0 + 11 * DAY;
}

async function main() {
  await seedUser();

  await check(`C1 dars' yopiq (fail-closed): sozlama yo'q yoki enabled=false → ACCOUNT_DELETION_DISABLED`, async () => {
    await db.collection('settings').doc('account_deletion').delete();
    await expectCode(svc().request(U), 'ACCOUNT_DELETION_DISABLED');
    await enable(false);
    await expectCode(svc().request(U), 'ACCOUNT_DELETION_DISABLED');
    assert.strictEqual(await exists(`account_deletions/${U}`), false);
    const p = await svc().preview(U);
    assert.strictEqual(p.enabled, false); // ko'rish ishlaydi
    await enable(true);
  });

  await check(`C2 so'rov: PENDING, 10 kun, users.deletion belgisi, voqea; takroriy so'rov o'zgartirmaydi`, async () => {
    const r = await svc().request(U);
    assert.strictEqual(r.status, 'PENDING');
    assert.strictEqual(r.duplicate, false);
    assert.strictEqual(r.scheduledForMs, T0 + 10 * DAY);
    const st = (await get(`account_deletions/${U}`)).data();
    assert.strictEqual(st.status, 'PENDING');
    assert.strictEqual(st.walletAtRequest, 50000);
    assert.strictEqual(st.scheduledFor.toMillis(), T0 + 10 * DAY);
    assert.strictEqual((await get(`users/${U}`)).data().deletion.status, 'PENDING');
    assert.strictEqual(await countCol(`account_deletions/${U}/events`), 1);
    T = T0 + 3 * DAY;
    const r2 = await svc().request(U);
    assert.strictEqual(r2.duplicate, true);
    assert.strictEqual(r2.scheduledForMs, T0 + 10 * DAY); // kechiktirilmadi
    assert.strictEqual(await countCol(`account_deletions/${U}/events`), 1);
  });

  await check(`C3 waitDays sozlamasi (3 kun) hisobga olinadi; 0 yoki xato qiymat → 10`, async () => {
    await seedUser();
    await enable(true, 3);
    assert.strictEqual((await svc().request(U)).scheduledForMs, T0 + 3 * DAY);
    await seedUser();
    await db.collection('settings').doc('account_deletion').set({ enabled: true, waitDays: 0 });
    assert.strictEqual((await svc().request(U)).scheduledForMs, T0 + 10 * DAY);
    await seedUser();
    await db.collection('settings').doc('account_deletion').set({ enabled: true, waitDays: 999 });
    assert.strictEqual((await svc().request(U)).scheduledForMs, T0 + 60 * DAY); // yuqori chegara
  });

  await check(`C4 blokirovka bor → ACCOUNT_DELETION_BLOCKED, hech narsa yozilmaydi`, async () => {
    await seedUser();
    await db.collection('orders').doc('o_new').set({ userPhone: U, status: 'new' });
    await assert.rejects(svc().request(U), (e) => {
      assert.strictEqual(e.code, 'ACCOUNT_DELETION_BLOCKED');
      assert.deepStrictEqual(e.extra.blockers.map((b) => b.code), ['ORDER_ACTIVE']);
      assert.ok(!('sample' in e.extra.blockers[0]), 'hujjat ID klientga chiqmasin');
      return true;
    });
    assert.strictEqual(await exists(`account_deletions/${U}`), false);
    assert.strictEqual((await get(`users/${U}`)).data().deletion, undefined);
  });

  await check(`C5 noma'lum hisob → ACCOUNT_NOT_FOUND, arvoh users hujjati yaratilmaydi`, async () => {
    await seedUser();
    await expectCode(svc().request('998909990000'), 'ACCOUNT_NOT_FOUND');
    assert.strictEqual(await exists('users/998909990000'), false);
    assert.strictEqual(await exists('account_deletions/998909990000'), false);
  });

  await check(`C6 bekor qilish: CANCELLED, users.deletion olinadi; qayta bekor qilish va so'rovsiz — NOT_PENDING`, async () => {
    await seedUser();
    await expectCode(svc().cancel(U), 'ACCOUNT_DELETION_NOT_PENDING'); // so'rovsiz
    await svc().request(U);
    const r = await svc().cancel(U);
    assert.strictEqual(r.status, 'CANCELLED');
    assert.strictEqual((await get(`account_deletions/${U}`)).data().status, 'CANCELLED');
    assert.strictEqual((await get(`users/${U}`)).data().deletion, undefined);
    await expectCode(svc().cancel(U), 'ACCOUNT_DELETION_NOT_PENDING');
    // bekor qilingandan keyin yangi so'rov mumkin
    assert.strictEqual((await svc().request(U)).status, 'PENDING');
  });

  await check(`E1 muddat kelmaguncha ijro — SKIPPED, hech narsa o'chmaydi`, async () => {
    await seedUser();
    await svc().request(U);
    T = T0 + 9 * DAY;
    assert.strictEqual((await svc().execute(U)).status, 'SKIPPED');
    assert.strictEqual((await get(`users/${U}`)).data().bonusBalance, 50000);
    assert.strictEqual(await exists(`users/${U}/vehicles/v1`), true);
    assert.strictEqual(calls.authDeleted.length, 0);
  });

  await check(`E2 to'liq ijro: hamyon so'ndiriladi, qobiq, shaxsiy ma'lumot o'chadi, moliyaviy yozuv qoladi`, async () => {
    await seedUser();
    const s = svc();
    await requestAndDue(s);
    const r = await s.execute(U);
    assert.strictEqual(r.status, 'DONE', JSON.stringify(r));
    // hamyon: bonusBalance 0, ledger yozuvi, invariant
    const user = (await get(`users/${U}`)).data();
    assert.strictEqual(user.bonusBalance, 0);
    assert.strictEqual(user.deleted, true);
    for (const k of ['name', 'phone', 'birthDate', 'address', 'fcmToken', 'accountId', 'deletion']) {
      assert.ok(!(k in user), `qobiqda ${k} qolgan`);
    }
    const pc = (await get(`ledger_accounts/passenger_credit:${U}`)).data();
    assert.strictEqual(pc.balance, 0, 'passenger_credit == bonusBalance buzildi');
    assert.strictEqual((await get('ledger_accounts/admin_clearing')).data().balance, -50000);
    const j = (await get(`journal_entries/bonus:acct_del_forfeit_${U}`)).data();
    assert.strictEqual(j.kind, 'account_deletion_forfeit');
    assert.strictEqual(j.amount, 50000);
    // moliyaviy tarix foydalanuvchi yo'lidan arxivga ko'chdi (raqam qayta berilsa yangi egasi ko'rmasin) — yo'qolmadi
    assert.strictEqual(await countCol(`users/${U}/wallet_ledger`), 0);
    assert.strictEqual((await get(`account_deletion_archive/${U}/wallet_ledger/${U}__l1`)).data().amount, 50000);
    assert.strictEqual((await get(`account_deletion_archive/${U}/wallet_ledger/${U}__account_deletion_${U}`)).data().amount, -50000);
    assert.strictEqual(await exists('orders/o_done'), true);
    // shaxsiy ost-kolleksiyalar o'chdi
    assert.strictEqual(await countCol(`users/${U}/vehicles`), 0);
    assert.strictEqual(await countCol(`users/${U}/saved_tv_clips`), 0);
    assert.strictEqual(await countCol(`users/${U}/favorites`), 0);
    assert.strictEqual(await countCol(`users/${U}/fcm_tokens`), 0);
    assert.strictEqual(await countCol(`users/${U}/assistant_conversations/c1/assistant_messages`), 0);
    // qurilma/telegram
    assert.strictEqual(await exists(`device_bindings/${'a'.repeat(64)}`), false);
    assert.strictEqual(await exists(`device_aliases/${U}`), false);
    assert.strictEqual(await exists('telegram_links/tg1'), false);
    // Auth
    assert.deepStrictEqual(calls.authDeleted, ['auth_uid_u']);
    // holat va tarix
    const st = (await get(`account_deletions/${U}`)).data();
    assert.strictEqual(st.status, 'DONE');
    for (const name of ['forfeit_wallet', 'delete_device_and_links', 'delete_user_subcollections', 'dating_own_side',
      'delete_public_content', 'delete_view_stats', 'release_ev_stations', 'delete_provider_and_support', 'anonymize_records',
      'archive_wallet_ledger', 'user_shell', 'auth_delete']) {
      assert.strictEqual(st.steps[name].done, true, name);
    }
    assert.strictEqual((await db.collection('account_deletion_history').get()).size, 1);
    // begona foydalanuvchi tegilmadi
    assert.strictEqual((await get(`users/${OTHER}`)).data().bonusBalance, 777);
    assert.strictEqual((await get('orders/o_other')).data().status, 'new');
  });

  await check(`E3 tanishuv: o'z tomoni o'chadi, MATCH VA CHAT QOLADI; suratlar Storage'dan (faqat o'z papkasi — S1)`, async () => {
    await seedUser();
    const s = svc();
    await requestAndDue(s);
    await s.execute(U);
    assert.strictEqual(await exists(`dating_profiles/${U}`), false);
    assert.strictEqual(await exists(`dating_profiles_public/${U}`), false);
    assert.strictEqual(await exists('dating_interests/i1'), false);
    assert.strictEqual(await exists('dating_interests/i2'), false);
    assert.strictEqual(await countCol(`dating_blocks/${U}/list`), 0);
    assert.strictEqual(await exists('dating_matches/m1'), true);
    assert.strictEqual(await countCol('dating_matches/m1/messages'), 1);
    assert.deepStrictEqual(calls.storagePaths, [`dating/${U}/p1.jpg`]);
    assert.ok(calls.storagePrefixes.includes(`dating/${U}/`));
  });

  await check(`E4 ijro paytida yangi blokirovka → POSTPONED, hech narsa o'chmaydi; blok ketgach va vaqt o'tgach DONE`, async () => {
    await seedUser();
    const s = svc();
    await s.request(U);
    await db.collection('trips').doc('t_new').set({ userPhone: U, status: 'searching' });
    T = T0 + 11 * DAY;
    const r = await s.execute(U);
    assert.strictEqual(r.status, 'POSTPONED');
    assert.deepStrictEqual(r.blockers.map((b) => b.code), ['TRIP_ACTIVE']);
    assert.strictEqual((await get(`users/${U}`)).data().bonusBalance, 50000);
    assert.strictEqual(await exists(`users/${U}/vehicles/v1`), true);
    assert.strictEqual(calls.authDeleted.length, 0);
    // darhol qayta urinish — hali erta (nextCheckAt +24 soat)
    assert.strictEqual((await s.execute(U)).status, 'SKIPPED');
    await db.collection('trips').doc('t_new').update({ status: 'completed' });
    T += 25 * HOUR;
    assert.strictEqual((await s.execute(U)).status, 'DONE');
    assert.strictEqual((await get(`users/${U}`)).data().deleted, true);
  });

  await check(`E5 uzilishdan keyin davom: Auth xato → POSTPONED; ikkinchi urinishda DONE; hamyon BIR marta so'ndirildi`, async () => {
    await seedUser();
    const s = svc();
    await requestAndDue(s);
    authFailures = 1;
    const r1 = await s.execute(U);
    assert.strictEqual(r1.status, 'POSTPONED');
    assert.strictEqual(r1.error, true);
    const mid = (await get(`account_deletions/${U}`)).data();
    assert.strictEqual(mid.steps.user_shell.done, true);
    assert.ok(!mid.steps.auth_delete, 'auth_delete tugamagan');
    assert.ok(mid.lastError.includes('auth down'));
    T += 2 * HOUR;
    const r2 = await s.execute(U);
    assert.strictEqual(r2.status, 'DONE', JSON.stringify(r2));
    assert.deepStrictEqual(calls.authDeleted, ['auth_uid_u']);
    const j = await db.collection('journal_entries').where('kind', '==', 'account_deletion_forfeit').get();
    assert.strictEqual(j.size, 1, `hamyon ikki marta so'ndirildi`);
    assert.strictEqual((await get('ledger_accounts/admin_clearing')).data().balance, -50000);
    assert.strictEqual((await get(`account_deletions/${U}`)).data().attempts, 2);
  });

  await check(`E6 5 muvaffaqiyatsiz urinish → FAILED (admin ko'radi), 6-urinish yo'q`, async () => {
    await seedUser();
    const s = svc();
    await requestAndDue(s);
    authFailures = 100;
    let last;
    for (let i = 0; i < 5; i++) { last = await s.execute(U); T += 2 * HOUR; }
    assert.strictEqual(last.status, 'FAILED');
    assert.strictEqual((await get(`account_deletions/${U}`)).data().status, 'FAILED');
    assert.strictEqual((await s.execute(U)).status, 'SKIPPED'); // FAILED o'z-o'zidan olinmaydi
    // FAILED'ni foydalanuvchi bekor qila oladi
    assert.strictEqual((await s.cancel(U)).status, 'CANCELLED');
  });

  await check(`E7 parallel ikki ijro: faqat bittasi ishlaydi (DONE + SKIPPED), hamyon bir marta`, async () => {
    await seedUser();
    const s = svc();
    await requestAndDue(s);
    const [a, b] = await Promise.all([s.execute(U), s.execute(U)]);
    const sts = [a.status, b.status].sort();
    assert.deepStrictEqual(sts, ['DONE', 'SKIPPED'], JSON.stringify([a, b]));
    const j = await db.collection('journal_entries').where('kind', '==', 'account_deletion_forfeit').get();
    assert.strictEqual(j.size, 1);
  });

  await check(`E8 EXECUTING lease tugagach (jarayon o'lgan) boshqa ijrochi qabul qiladi, tugallangan qadamlar qayta ishlamaydi`, async () => {
    await seedUser();
    const s = svc();
    await requestAndDue(s);
    await db.collection('account_deletions').doc(U).update({
      status: 'EXECUTING', attempts: 1,
      leaseUntil: admin.firestore.Timestamp.fromMillis(T - 1000),
      steps: { forfeit_wallet: { done: true, atMs: T, result: { forfeited: [] } } },
    });
    // forfeit "bajarilgan" deb belgilangan — qayta ishlanmaydi, demak balans qoladi (sinov: qadam o'tkazib yuboriladi)
    const r = await s.execute(U);
    assert.strictEqual(r.status, 'DONE');
    assert.strictEqual((await get(`users/${U}`)).data().deleted, true);
    assert.strictEqual((await db.collection('journal_entries').where('kind', '==', 'account_deletion_forfeit').get()).size, 0);
  });

  await check(`E9 lease tugamagan EXECUTING — boshqa ijrochi tegmaydi`, async () => {
    await seedUser();
    const s = svc();
    await requestAndDue(s);
    await db.collection('account_deletions').doc(U).update({
      status: 'EXECUTING', leaseUntil: admin.firestore.Timestamp.fromMillis(T + 10 * 60 * 1000),
    });
    assert.strictEqual((await s.execute(U)).status, 'SKIPPED');
    assert.strictEqual((await get(`users/${U}`)).data().bonusBalance, 50000);
  });

  await check(`E10 ikki shakldagi hujjat (9 va 12 xonali): ikkalasi ham so'ndiriladi va qobiqqa aylanadi`, async () => {
    await seedUser();
    await db.collection('users').doc(U9).set({ name: 'Ali eski', phone: U9, bonusBalance: 1200, role: 'user' });
    await db.collection('ledger_accounts').doc(`passenger_credit:${U9}`).set({ type: 'liability', ownerUid: U9, balance: 1200 });
    const s = svc();
    await requestAndDue(s);
    assert.strictEqual((await s.execute(U)).status, 'DONE');
    for (const id of [U, U9]) {
      const d = (await get(`users/${id}`)).data();
      assert.strictEqual(d.deleted, true, id);
      assert.strictEqual(d.bonusBalance, 0, id);
    }
    assert.strictEqual((await get('ledger_accounts/admin_clearing')).data().balance, -51200);
    assert.strictEqual((await get(`ledger_accounts/passenger_credit:${U9}`)).data().balance, 0);
  });

  await check(`E11 hamyon 0 bo'lsa — journal yozilmaydi; manfiy balans tegilmaydi`, async () => {
    await seedUser();
    await db.collection('users').doc(U).update({ bonusBalance: 0 });
    const s = svc();
    await requestAndDue(s);
    assert.strictEqual((await s.execute(U)).status, 'DONE');
    assert.strictEqual((await db.collection('journal_entries').get()).size, 0);
    await seedUser();
    await db.collection('users').doc(U).update({ bonusBalance: -5 });
    const s2 = svc();
    await requestAndDue(s2);
    assert.strictEqual((await s2.execute(U)).status, 'DONE');
    assert.strictEqual((await db.collection('journal_entries').get()).size, 0);
  });

  await check(`E12 so'rov va ijro orasida foydalanuvchi hujjati o'chib ketgan bo'lsa — arvoh yaratilmaydi`, async () => {
    await seedUser();
    const s = svc();
    await requestAndDue(s);
    await db.collection('users').doc(U).delete();
    const r = await s.execute(U);
    assert.strictEqual(r.status, 'DONE');
    assert.strictEqual(await exists(`users/${U}`), false, 'arvoh hujjat yaratildi');
  });

  await check(`R1 runDue: faqat muddati kelganlar; sozlama o'chiq bo'lsa hech narsa ishlamaydi`, async () => {
    await seedUser();
    await db.collection('users').doc(OTHER).update({ bonusBalance: 0 });
    await db.collection('orders').doc('o_other').delete(); // OTHER'ning faol buyurtmasi blokirovka qilardi
    const s = svc();
    await s.request(U);
    T = T0 + 5 * DAY;
    await s.request(OTHER); // OTHER 15-kuni
    T = T0 + 11 * DAY;
    const r = await s.runDue();
    assert.strictEqual(r.processed, 1);
    assert.strictEqual((await get(`account_deletions/${U}`)).data().status, 'DONE');
    assert.strictEqual((await get(`account_deletions/${OTHER}`)).data().status, 'PENDING');
    await enable(false);
    T = T0 + 20 * DAY;
    assert.deepStrictEqual(await s.runDue(), { processed: 0, skipped: 'disabled' });
    assert.strictEqual((await get(`account_deletions/${OTHER}`)).data().status, 'PENDING');
  });

  await check(`R2 o'chirilgandan keyin qayta ro'yxatdan o'tgan (yangi users hujjati) yangi so'rov yubora oladi; tarix saqlanadi`, async () => {
    await seedUser();
    const s = svc();
    await requestAndDue(s);
    await s.execute(U);
    await db.collection('users').doc(U).set({ name: 'Ali yangi', phone: `+${U}`, role: 'user', bonusBalance: 0 });
    const r = await s.request(U);
    assert.strictEqual(r.status, 'PENDING');
    assert.strictEqual(r.duplicate, false);
    assert.strictEqual((await db.collection('account_deletion_history').get()).size, 1);
    const types = (await db.collection(`account_deletions/${U}/events`).get()).docs.map((d) => d.data().type).sort();
    assert.deepStrictEqual(types, ['done', 'executing', 'requested', 'requested'], 'voqealar jurnali saqlanmadi');
  });

  await check(`AL1 INTERNAL: allow ro'yxati — ro'yxatdagi telefon so'rov yubora oladi, boshqalar DISABLED (preview ham enabled=false)`, async () => {
    await seedUser();
    await db.collection('settings').doc('account_deletion').set({ enabled: true, allow: [OTHER] });
    await db.collection('orders').doc('o_other').delete(); // OTHER'ning faol buyurtmasi bloklamasin
    const s = svc();
    await expectCode(s.request(U), 'ACCOUNT_DELETION_DISABLED');
    assert.strictEqual((await s.preview(U)).enabled, false);
    assert.strictEqual((await s.preview(OTHER)).enabled, true);
    assert.strictEqual((await s.request(OTHER)).status, 'PENDING');
    assert.strictEqual(await exists(`account_deletions/${U}`), false);
    // bo'sh ro'yxat = hamma (PUBLIC)
    await db.collection('settings').doc('account_deletion').set({ enabled: true, allow: [] });
    assert.strictEqual((await s.request(U)).status, 'PENDING');
  });

  await check(`AL2 allow 9 xonali/+ shaklda berilsa ham normallashadi; enabled=false bo'lsa ro'yxat ahamiyatsiz`, async () => {
    await seedUser();
    await db.collection('settings').doc('account_deletion').set({ enabled: true, allow: ['+998 90 111-22-33', U9] });
    assert.deepStrictEqual((await svc().readConfig()).allow, [U]);
    assert.strictEqual((await svc().request(U)).status, 'PENDING');
    await seedUser();
    await db.collection('settings').doc('account_deletion').set({ enabled: false, allow: [U] });
    await expectCode(svc().request(U), 'ACCOUNT_DELETION_DISABLED');
  });

  await check(`AL3 mavjud so'rov ijrosi allow ro'yxatiga qaramaydi (so'rov vaqtida ruxsat bor edi)`, async () => {
    await seedUser();
    await db.collection('settings').doc('account_deletion').set({ enabled: true, allow: [U] });
    const s = svc();
    await s.request(U);
    await db.collection('settings').doc('account_deletion').set({ enabled: true, allow: [OTHER] });
    T = T0 + 11 * DAY;
    const r = await s.runDue();
    assert.strictEqual(r.processed, 1);
    assert.strictEqual((await get(`account_deletions/${U}`)).data().status, 'DONE');
  });

  await check(`R3 qobiq qayta ro'yxatdan o'tganda tiriladi: flaglar olinadi, createdAt yangilanadi; boshqa holatda tegilmaydi`, async () => {
    const { reviveShellIfNeeded } = require('../account_deletion');
    await seedUser();
    const s = svc();
    await requestAndDue(s);
    await s.execute(U);
    const ref = db.collection('users').doc(U);
    const shell = (await ref.get()).data();
    assert.strictEqual(shell.deleted, true);
    // telefon yo'q — tegilmaydi
    assert.strictEqual(await reviveShellIfNeeded({ admin, ref, before: shell, after: shell }), false);
    assert.strictEqual((await ref.get()).data().deleted, true);
    // klient yangi ro'yxatdan o'tishda profil yozadi
    const before = shell;
    await ref.update({ phone: `+${U}`, name: 'Ali yangi' });
    const after = (await ref.get()).data();
    assert.strictEqual(await reviveShellIfNeeded({ admin, ref, before, after }), true);
    const live = (await ref.get()).data();
    assert.ok(!('deleted' in live) && !('deletedAt' in live));
    assert.ok(live.createdAt && live.revivedAt);
    assert.strictEqual(live.name, 'Ali yangi');
    // takror chaqiruv — before.deleted yo'q: tegilmaydi
    assert.strictEqual(await reviveShellIfNeeded({ admin, ref, before: live, after: live }), false);
    // oddiy (qobiq emas) hujjat — tegilmaydi
    assert.strictEqual(await reviveShellIfNeeded({ admin, ref, before: { phone: 'x' }, after: { phone: 'y' } }), false);
  });

  await check(`P1 preview: faqat o'qiydi; hamyon, pullik xizmat va blokirovkalarni qaytaradi`, async () => {
    await seedUser();
    await db.collection('users').doc(U).update({
      realtyPro: { expiresAt: admin.firestore.Timestamp.fromMillis(T0 + 5 * DAY) },
      realtyUnlocksLeft: 2,
      assistantPaidUntil: admin.firestore.Timestamp.fromMillis(T0 + 5 * DAY),
    });
    await db.collection('orders').doc('o_new').set({ userPhone: U, status: 'accepted' });
    const before = (await get(`users/${U}`)).updateTime.toMillis();
    const p = await svc().preview(U);
    assert.strictEqual(p.walletAmount, 50000);
    assert.deepStrictEqual(p.paidServices.sort(), ['assistant_package', 'realty_pro', 'realty_unlocks']);
    assert.deepStrictEqual(p.blockers.map((b) => b.code), ['ORDER_ACTIVE']);
    assert.strictEqual(p.waitDays, 10);
    assert.strictEqual(p.state, null);
    assert.strictEqual((await get(`users/${U}`)).updateTime.toMillis(), before);
    assert.strictEqual(await exists(`account_deletions/${U}`), false);
  });

  await check(`H1 yashirgichlar (hide/unhide): so'rovda chaqiriladi, bekor qilinganda qaytariladi, xato so'rovni to'xtatmaydi`, async () => {
    await seedUser();
    const log = [];
    const s = createAccountDeletion({
      db, admin, auth: fakeAuth, now: () => T, log: () => {},
      hiders: [
        { name: 'ok', async hide() { log.push('hide:ok'); }, async unhide() { log.push('unhide:ok'); } },
        { name: 'bad', async hide() { throw new Error('boom'); }, async unhide() { log.push('unhide:bad'); } },
      ],
    });
    await s.request(U);
    assert.deepStrictEqual(log, ['hide:ok']);
    assert.strictEqual((await get(`account_deletions/${U}`)).data().hidePending, true);
    await s.cancel(U);
    assert.deepStrictEqual(log, ['hide:ok', 'unhide:ok', 'unhide:bad']);
  });

  // ── AVAGram лайклари (эга 2026-12-15 «қўш»): кўзгу орқали, иловадаги unlike каби −1 ──
  const { reconcileLikeMirror, removeLikesOfLiker } = require('../tv_liked_mirror');
  const likeOf = (clip, liker) => db.doc(`tv_clips/${clip}/likes/${liker}`);
  const mirrorOf = (liker, clip) => db.doc(`users/${liker}/liked_tv_clips/${clip}`);
  async function seedLikes() {
    const ts = admin.firestore.Timestamp.fromMillis(1);
    await likeOf('c1', U).set({ createdAt: ts });
    await mirrorOf(U, 'c1').set({ clipId: 'c1', createdAt: ts });
    await db.doc('tv_clip_stats/c1').set({ likeCount: 2 });
    await likeOf('c2', U9).set({}); // eski APK: 9 xonali ID — stats hujjati yo'q
    await mirrorOf(U9, 'c2').set({ clipId: 'c2', createdAt: ts });
    await mirrorOf(U, 'c3').set({ clipId: 'c3', createdAt: ts }); // ortiqcha ko'zgu (manba yo'q)
    await likeOf('c1', OTHER).set({});
    await mirrorOf(OTHER, 'c1').set({ clipId: 'c1', createdAt: ts });
    await likeOf('c4', U).set({}); // ko'zgusiz (backfill'gacha) — topilmaydi (hujjatlangan cheklov)
  }

  await check(`L1 ijro: AVAGram layklari ko'zgu orqali o'chadi (12 va 9 xona), stats −1 har laykka; ortiqcha ko'zgu −1 bermaydi; begona tegilmaydi`, async () => {
    await seedUser();
    await seedLikes();
    const s = svc();
    await requestAndDue(s);
    assert.strictEqual((await s.execute(U)).status, 'DONE');
    for (const p of [`tv_clips/c1/likes/${U}`, `tv_clips/c2/likes/${U9}`,
      `users/${U}/liked_tv_clips/c1`, `users/${U}/liked_tv_clips/c3`, `users/${U9}/liked_tv_clips/c2`]) {
      assert.strictEqual(await exists(p), false, p);
    }
    assert.strictEqual((await get('tv_clip_stats/c1')).data().likeCount, 1);
    assert.strictEqual((await get('tv_clip_stats/c2')).data().likeCount, -1); // delta (ilova unlike kabi)
    assert.strictEqual(await exists('tv_clip_stats/c3'), false);
    assert.strictEqual(await exists(`tv_clips/c1/likes/${OTHER}`), true);
    assert.strictEqual(await exists(`users/${OTHER}/liked_tv_clips/c1`), true);
    assert.strictEqual(await exists(`tv_clips/c4/likes/${U}`), true, "ko'zgusiz layk topilmaydi");
    const st = (await get(`account_deletions/${U}`)).data();
    assert.strictEqual(st.steps.delete_tv_likes.done, true);
    assert.deepStrictEqual(st.steps.delete_tv_likes.result, { likes: 2, mirrors: 3 });
    // Trigger keyin ishlasa — manba ham, ko'zgu ham yo'q → noop (ko'zgu qayta yaratilmaydi).
    assert.strictEqual(await reconcileLikeMirror(db, 'c1', U), 'noop');
  });

  await check(`L2 idempotent: qadam qayta yuritilsa — 0/0, stats o'zgarmaydi; tuzilgan log (telefon faqat dumi)`, async () => {
    const logs = [];
    const s = createAccountDeletion({ db, admin, auth: fakeAuth, now: () => T, log: (o) => logs.push(o) });
    const step = s.STEPS.find((x) => x.name === 'delete_tv_likes');
    const identity = { d12: U, d9: U9, ids: [U, U9] };
    assert.deepStrictEqual(await step.run({ identity, uid: U }), { likes: 0, mirrors: 0 });
    assert.strictEqual((await get('tv_clip_stats/c1')).data().likeCount, 1);
    assert.strictEqual(logs.length, 1);
    assert.deepStrictEqual([logs[0].action, logs[0].result, logs[0].user, logs[0].likes], ['delete_tv_likes', 'ok', U.slice(-4), 0]);
    assert.ok(!JSON.stringify(logs[0]).includes(U9), "logda to'liq telefon yo'q");
    const names = s.STEPS.map((x) => x.name);
    assert.ok(names.indexOf('delete_tv_likes') > names.indexOf('delete_user_subcollections'));
    assert.ok(names.indexOf('delete_tv_likes') < names.indexOf('user_shell'));
  });

  await check(`L3 sahifalash + bo'laklar: 75 layk (sahifa 30) — hammasi, har klip −1; 75 manbasiz ko'zgu (sahifa 50, bo'lak 20) −1 bermaydi`, async () => {
    await clearEmulator();
    for (let i = 0; i < 75; i += 1) {
      const id = `k${String(i).padStart(3, '0')}`;
      await likeOf(id, U).set({});
      await mirrorOf(U, id).set({ clipId: id });
    }
    const first = await removeLikesOfLiker(db, admin, U, { page: 30, chunk: 30 });
    assert.deepStrictEqual(first, { likes: 75, mirrors: 75 });
    for (let i = 0; i < 75; i += 1) await mirrorOf(U, `x${i}`).set({ clipId: `x${i}` }); // ortiqcha ko'zgular
    const r = await removeLikesOfLiker(db, admin, U, { page: 50, chunk: 20 });
    assert.deepStrictEqual(r, { likes: 0, mirrors: 75 });
    assert.strictEqual((await db.collection(`users/${U}/liked_tv_clips`).get()).size, 0);
    assert.strictEqual((await db.collectionGroup('likes').get()).size, 0);
    const stats = await db.collection('tv_clip_stats').get();
    assert.strictEqual(stats.size, 75);
    assert.ok(stats.docs.every((d) => d.data().likeCount === -1));
  });

  // ── Кўришлар статистикаси (эга 2026-12-17 «ҳа»): shop_stats (кунлик) + shop_stats_total (жами) ──
  const OLD = '998935554433'; // эски рақам (users.phone — рақам алмашгандан кейин)
  async function seedViewStats() {
    const put = (owner, day, d) => db.doc(`shop_stats/${owner}_${day}`).set({ ownerPhone: owner, day, ...d });
    await put(U, '20261215', { shopViews: 3, src: { market: 3 } });
    await put(U, '20261216', { productViews: 2, items: { i1: 2 } });
    await put(OLD, '20261210', { shopViews: 1 });
    await put(OTHER, '20261216', { shopViews: 5 });
    await db.doc(`shop_stats_total/${U}`).set({ ownerPhone: U, shopViews: 40, productViews: 9, throughDay: '20261216' });
    await db.doc(`shop_stats_total/${OLD}`).set({ ownerPhone: OLD, shopViews: 1, productViews: 0, throughDay: '20261216' });
    await db.doc(`shop_stats_total/${OTHER}`).set({ ownerPhone: OTHER, shopViews: 5, productViews: 0, throughDay: '20261216' });
  }

  await check(`V1 ijro: ko'rishlar statistikasi o'chadi (kunlik + jami, eski raqam ham); begona tegilmaydi; qadam tartibi`, async () => {
    await seedUser();
    await db.collection('users').doc(U).update({ phone: `+${OLD}` });
    await seedViewStats();
    const s = svc();
    await requestAndDue(s);
    assert.strictEqual((await s.execute(U)).status, 'DONE');
    for (const p of [`shop_stats/${U}_20261215`, `shop_stats/${U}_20261216`, `shop_stats/${OLD}_20261210`,
      `shop_stats_total/${U}`, `shop_stats_total/${OLD}`]) {
      assert.strictEqual(await exists(p), false, p);
    }
    assert.strictEqual((await get(`shop_stats/${OTHER}_20261216`)).data().shopViews, 5);
    assert.strictEqual((await get(`shop_stats_total/${OTHER}`)).data().shopViews, 5);
    const st = (await get(`account_deletions/${U}`)).data();
    assert.strictEqual(st.steps.delete_view_stats.done, true);
    assert.deepStrictEqual(st.steps.delete_view_stats.result, { daily: 3, totals: 2 });
    assert.ok(!JSON.stringify(st.steps.delete_view_stats.result).includes(U.slice(3)), "natijada telefon yo'q");
    const names = s.STEPS.map((x) => x.name);
    assert.ok(names.indexOf('delete_view_stats') > names.indexOf('delete_public_content'), "do'kon/mahsulot o'chgandan keyin");
    assert.ok(names.indexOf('delete_view_stats') < names.indexOf('user_shell'));
  });

  await check(`V2 idempotent + sahifalash: 405 kunlik hujjat (sahifa 400) — hammasi, keyin jami; qayta yuritsa 0/0`, async () => {
    await clearEmulator();
    const step = svc().STEPS.find((x) => x.name === 'delete_view_stats');
    const identity = { d12: U, d9: U9, ids: [U, U9], forms: [U, U9, `+${U}`] };
    const base = Date.UTC(2025, 0, 1);
    for (let i = 0; i < 405; i += 135) {
      const b = db.batch();
      for (let k = i; k < i + 135; k += 1) {
        const day = new Date(base + k * DAY).toISOString().slice(0, 10).replace(/-/g, '');
        b.set(db.doc(`shop_stats/${U}_${day}`), { ownerPhone: U, day, shopViews: 1 });
      }
      await b.commit();
    }
    await db.doc(`shop_stats_total/${U}`).set({ ownerPhone: U, shopViews: 405, productViews: 0, throughDay: '20260209' });
    assert.deepStrictEqual(await step.run({ identity, uid: U }), { daily: 405, totals: 1 });
    assert.strictEqual(await countCol('shop_stats'), 0);
    assert.strictEqual(await exists(`shop_stats_total/${U}`), false);
    assert.deepStrictEqual(await step.run({ identity, uid: U }), { daily: 0, totals: 0 });
  });

  await check(`V3 o'chirishdan keyin kunlik «jami» ishi qolgan statistikadan jami QAYTA YARATMAYDI (manba yo'q)`, async () => {
    const dd = require('../daily_digest');
    await clearEmulator();
    await seedViewStats();
    const step = svc().STEPS.find((x) => x.name === 'delete_view_stats');
    const identity = { d12: U, d9: U9, ids: [U, U9], forms: [U, U9, `+${U}`] };
    // Ish U qatorlarini ўқиб бўлган; шу пайтда ҳисоб ўчирилади (кунлик + жами); кейин иш ёзишга ўтади.
    const N = Date.UTC(2026, 11, 17, 4 - 5, 17);
    const r = await dd.accumulateViewTotals(db, admin, { nowMs: N, throughDay: '20261214',
      afterRead: async () => { await step.run({ identity, uid: U }); } });
    assert.strictEqual(r.gone, 1, JSON.stringify(r));
    assert.strictEqual(await exists(`shop_stats_total/${U}`), false, 'jami qayta yaratildi');
    assert.strictEqual(await exists(`shop_stats_total/${OTHER}`), true);
  });

  await check(`F1 (M7) оилавий тармоқ: рақам қайта берилса эски оила/хабар/робот/чат мероси қолмайди; бошқаларнинг шажараси ЎЧМАЙДИ; 2× — идемпотент`, async () => {
    await seedUser();
    const FV = admin.firestore.FieldValue;
    const tp = (id, d) => db.doc(`tree_persons/${id}`).set({ fullName: id, componentId: `cmp_${U}`, fatherId: null, motherId: null, spouseId: null, ...d });
    await db.doc(`users/${U}`).set({ treeComponentId: `cmp_${U}`, treePersonId: 'nU' }, { merge: true });
    await tp('nU', { claimedBy: U, ownerUid: U, createdBy: U, fatherId: 'nF' });           // «Мен»
    await tp('nF', { claimedBy: OTHER, ownerUid: OTHER, createdBy: OTHER });               // отаси (бошқа одам)
    await tp('nKidShared', { ownerUid: U, createdBy: U, fatherId: 'nU' });                 // ўзи қўшган, бошқа боғланган ↓
    await tp('nGrand', { ownerUid: OTHER, fatherId: 'nKidShared' });
    await tp('nPrivate', { ownerUid: U, createdBy: U, motherId: 'nU' });                   // фақат ўзиники
    await tp('nClaimedOther', { claimedBy: U, ownerUid: OTHER, createdBy: OTHER });        // бошқа яратган, у claim қилган
    await db.doc(`family_message_recipients/m1_${U}`).set({ messageId: 'm1', uid: U, role: 'author', active: true });
    await db.doc(`family_message_recipients/m1_${OTHER}`).set({ messageId: 'm1', uid: OTHER, role: 'recipient', active: true });
    await db.doc('family_messages/m1/server/meta').set({ authorUid: U });
    await db.doc(`family_message_recipients/m2_${U}`).set({ messageId: 'm2', uid: U, role: 'recipient', active: true });
    await db.doc(`family_settings/${U}`).set({ bdMode: 'all' });
    await db.doc(`family_robot_daily/2026-12-25_${U}`).set({ uid: U, date: '2026-12-25', items: [] });
    await db.doc(`family_confirm_digest/2026-12-25_${U}`).set({ uid: U, day: '2026-12-25', state: 'pending' });
    const [lo, hi] = U < OTHER ? [U, OTHER] : [OTHER, U];
    await db.doc(`deal_chats/fm-${lo}_${hi}`).set({ members: [U, OTHER], source: 'family', names: { [U]: 'Ali', [OTHER]: 'Vali' },
      nodeIds: { [U]: 'nU', [OTHER]: 'nF' }, unread: { [U]: 0, [OTHER]: 1 } });
    await db.doc('deal_chats/shop1').set({ members: [U, OTHER], source: 'market' });
    await db.doc('tree_link_invites/i1').set({ fromUid: OTHER, toPhone: U, status: 'pending', fromNodeId: 'nF' });
    await db.doc('tree_link_invites/i2').set({ fromUid: U, toUid: OTHER, status: 'accepted' });
    const s = svc();
    await requestAndDue(s);
    const r = await s.execute(U);
    assert.strictEqual(r.status, 'DONE', JSON.stringify(r));
    const n = async (id) => ((await get(`tree_persons/${id}`)).exists ? (await get(`tree_persons/${id}`)).data() : null);
    const self = await n('nU');
    assert.ok(self, '«Мен» тугуни ўчди (отасининг шажарасидан)');
    assert.ok(!('claimedBy' in self) && !('ownerUid' in self) && !('createdBy' in self), JSON.stringify(self));
    assert.strictEqual(self.fatherId, 'nF');
    assert.strictEqual((await n('nF')).claimedBy, OTHER);
    const ks = await n('nKidShared');
    assert.ok(ks && !('ownerUid' in ks) && !('createdBy' in ks), 'бошқа боғланган тугун қолиши керак');
    assert.strictEqual(await n('nPrivate'), null, 'фақат ўзиники — ўчади (S1 §22а)');
    const co = await n('nClaimedOther');
    assert.ok(co && !('claimedBy' in co) && co.ownerUid === OTHER);
    assert.strictEqual(await exists(`family_message_recipients/m1_${U}`), false);
    assert.strictEqual(await exists(`family_message_recipients/m2_${U}`), false);
    assert.strictEqual(await exists(`family_message_recipients/m1_${OTHER}`), true);
    const meta = (await get('family_messages/m1/server/meta')).data();
    assert.ok(!('authorUid' in meta) && meta.authorDeleted === true);
    for (const pth of [`family_settings/${U}`, `family_robot_daily/2026-12-25_${U}`, `family_confirm_digest/2026-12-25_${U}`]) {
      assert.strictEqual(await exists(pth), false, pth);
    }
    const ch = (await get(`deal_chats/fm-${lo}_${hi}`)).data();
    assert.deepStrictEqual(ch.members, [OTHER]);
    assert.ok(!(U in ch.names) && !(U in ch.nodeIds) && !(U in ch.unread));
    assert.deepStrictEqual((await get('deal_chats/shop1')).data().members, [U, OTHER], 'бозор чати ўзгармасин');
    assert.strictEqual((await get('tree_link_invites/i1')).data().status, 'cancelled');
    assert.strictEqual((await get('tree_link_invites/i2')).data().status, 'accepted');
    const sh = (await get(`users/${U}`)).data();
    assert.ok(sh.deleted === true && sh.treeComponentId && sh.treeComponentId !== `cmp_${U}` && !('treePersonId' in sh), JSON.stringify(sh));
    assert.strictEqual((await get(`account_deletions/${U}`)).data().steps.detach_family.done, true);
    // Идемпотент: қадамни қайта юритиш — ҳеч нарса ўзгармайди.
    const step = s.STEPS ? s.STEPS.find((x) => x.name === 'detach_family') : null;
    if (step) {
      const again = await step.run({ identity: (await get(`account_deletions/${U}`)).data().identity || { ids: [U, U9], d12: U }, uid: U });
      assert.ok(Object.values(again).every((v) => v === 0), JSON.stringify(again));
    }
  });
}

main().then(() => {
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}).catch((e) => { console.error(e); process.exit(1); });
