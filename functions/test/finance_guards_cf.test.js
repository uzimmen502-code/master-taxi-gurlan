/**
 * Moliya himoyasi (ega 2026-12-07, admin audit P1) — HAQIQIY Firestore Emulator + ledger.
 *
 *   firebase emulators:exec --only firestore --project demo-finance-guards \
 *     --config <abs>/firebase.tests.json "node test/finance_guards_cf.test.js"
 *
 * Qulflanadi:
 *   P  sof: 9/12 alias, tasodifiy auth.uid raqamlari hisobga olinmaydi, chegara tahlili, chegara nuqtasi
 *   S  o'z hamyoni/hisobi bo'yicha amal taqiq: cashExchange, walletToCash (12 va 9 xonali alias,
 *      superadmin ham), creditChange, creditSupplier, confirmPayout, rejectPayout, migrateFloatToWallet,
 *      receiveCourierCash, grantBirthdayBonus
 *   A  admin_audit — ledger posti bilan AYNI tranzaksiyada (audit yozilmasa post ham yo'q), haqiqiy rol
 *   I  bir xil opId qayta — ikkinchi post ham, ikkinchi audit ham yo'q
 *   T  chegara: yo'q → avvalgidek; amount == chegara → darhol, chegara+1 → pending; xato qiymat → hammasi
 *      pending; chegara olib tashlansa kutilayotgan so'rov chetlab o'tilmaydi
 *   D  ikkinchi tasdiq: boshlagan ≠ tasdiqlovchi, tasdiqlovchi ≠ maqsad, rad etish, parallel tasdiq bitta post
 *   R  kim chaqira oladi O'ZGARMADI (admin → cashExchange rad; dispatcher → tasdiq rad)
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18761';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-finance-guards';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const G = require('../finance_guards');

const db = admin.firestore();

const FIN1 = '998901110001';
const FIN2 = '998901110002';
const SUPER = '998901110003';
const ADMIN = '998901110004';
const DISP = '998901110005';
const AUDITOR = '998901110006';
const U1 = '998901110010';
const U2 = '998901110011';
const U3 = '998901110012';

const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 3).join(' | ') : e}`);
  }
};
const rejectsCode = (p, code, errorCode) => assert.rejects(p, (e) => {
  assert.strictEqual(e.code, code, `code ${e.code} (${e.message})`);
  if (errorCode) assert.strictEqual(e.details && e.details.errorCode, errorCode, `errorCode ${e.details && e.details.errorCode}`);
  return true;
});
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const bal = async (uid) => ((await db.doc(`users/${uid}`).get()).data() || {}).bonusBalance || 0;
const count = async (col) => (await db.collection(col).get()).size;
const auditsFor = async (opId) => (await db.collection('admin_audit').where('opId', '==', opId).get()).docs.map((d) => d.data());
const setThreshold = (v) => db.doc('settings/anomaly_settings').set({ financeSecondApprovalThreshold: v }, { merge: true });
const clearThreshold = () => db.doc('settings/anomaly_settings').set(
    { financeSecondApprovalThreshold: admin.firestore.FieldValue.delete() }, { merge: true });
const cex = (who, phone, amount, opId, extra = {}) => fns.cashExchange.run({ phone, amount, opId, ...extra }, ctxOf(who));
const w2c = (who, phone, amount, opId) => fns.walletToCash.run({ phone, amount, opId }, ctxOf(who));
const decide = (who, approvalId, approve, reason) => fns.adminDecideFinanceApproval.run({ approvalId, approve, reason }, ctxOf(who));

async function main() {
  // ── P. sof funksiyalar ───────────────────────────────────────────────
  await check('P1 9/12 alias bir xil hisob; boshqa raqam — boshqa', async () => {
    assert.ok(G.sameAccount('998901110001', '901110001'));
    assert.ok(G.sameAccount('+998 90 111 00 01', '998901110001'));
    assert.ok(!G.sameAccount('998901110001', '998901110002'));
    assert.ok(!G.sameAccount('', ''));
    assert.ok(!G.sameAccount('12345', '12345'));
  });
  await check('P2 tasodifiy Firebase auth.uid ichidagi raqamlar hisobga olinmaydi; sof raqamli uid olinadi', async () => {
    assert.deepStrictEqual(G.callerIdsOf({ auth: { uid: 'a9b0c1d1e1f1g0h0i0j1', token: {} } }), []);
    assert.deepStrictEqual(G.callerIdsOf({ auth: { uid: '998901110001', token: {} } }), ['998901110001']);
    assert.ok(G.isSelfOperation({ auth: { uid: 'x', token: { phone_number: '+998901110001' } } }, '901110001'));
  });
  await check('P3 chegara tahlili: yo\'q/null → o\'chiq; musbat butun → faol; 0/manfiy/kasr/matn → xato (hammasi tasdiqqa)', async () => {
    assert.deepStrictEqual(G.parseThreshold(undefined), { active: false, value: null, invalid: false });
    assert.deepStrictEqual(G.parseThreshold(null), { active: false, value: null, invalid: false });
    assert.deepStrictEqual(G.parseThreshold(100000), { active: true, value: 100000, invalid: false });
    for (const bad of [0, -5, 1.5, '100000', true, {}]) {
      assert.deepStrictEqual(G.parseThreshold(bad), { active: true, value: 0, invalid: true }, String(bad));
    }
  });
  await check('P4 chegara nuqtasi: amount == N → tasdiqsiz, N+1 → tasdiq; chegara yo\'q → hech qachon', async () => {
    const t = G.parseThreshold(100000);
    assert.strictEqual(G.requiresSecondApproval(t, 100000), false);
    assert.strictEqual(G.requiresSecondApproval(t, 100001), true);
    assert.strictEqual(G.requiresSecondApproval(G.parseThreshold(undefined), 10 ** 12), false);
    assert.strictEqual(G.requiresSecondApproval(G.parseThreshold('x'), 1), true);
  });

  await clearEmulator();
  const users = {
    [FIN1]: { role: 'finance' }, [FIN2]: { role: 'finance' }, [SUPER]: { role: 'superadmin' },
    [ADMIN]: { role: 'admin' }, [DISP]: { role: 'dispatcher' }, [AUDITOR]: { role: 'auditor' },
    [U1]: { role: 'user' }, [U2]: { role: 'user' }, [U3]: { role: 'user' },
  };
  for (const [p, d] of Object.entries(users)) {
    await db.doc(`users/${p}`).set({ phone: p, bonusBalance: 0, name: 'Test User', birthDate: '1990-01-01', ...d });
  }

  // ── R. rollar o'zgarmadi ─────────────────────────────────────────────
  await check('R1 admin cashExchange chaqira olmaydi (avvalgidek finance/superadmin)', async () => {
    await rejectsCode(cex(ADMIN, U1, 1000, 'r1_op_0001'), 'permission-denied');
    assert.strictEqual(await count('journal_entries'), 0);
  });

  // ── S. o'z hisobi taqiq ──────────────────────────────────────────────
  await check('S1 finance o\'ziga cashExchange (12 xona) → FINANCE_SELF_OPERATION_FORBIDDEN, hech narsa yozilmaydi', async () => {
    await rejectsCode(cex(FIN1, FIN1, 50000, 's1_op_0001'), 'permission-denied', 'FINANCE_SELF_OPERATION_FORBIDDEN');
    assert.strictEqual(await bal(FIN1), 0);
    assert.strictEqual(await count('journal_entries'), 0);
    assert.strictEqual(await count('admin_audit'), 0);
  });
  await check('S2 o\'ziga 9 xonali alias va «+998 90 …» ko\'rinishida → rad; 3 tilli matn details.messages da', async () => {
    await rejectsCode(cex(FIN1, '901110001', 50000, 's2_op_0001'), 'permission-denied', 'FINANCE_SELF_OPERATION_FORBIDDEN');
    await rejectsCode(cex(FIN1, '+998 90 111 00 01', 50000, 's2_op_0002'), 'permission-denied', 'FINANCE_SELF_OPERATION_FORBIDDEN');
    const e = await cex(FIN1, '901110001', 1, 's2_op_0003').catch((x) => x);
    assert.ok(e.details.messages.uz_Cyrl && e.details.messages.uz_Latn && e.details.messages.ru);
    assert.strictEqual(await count('journal_entries'), 0);
  });
  await check('S3 walletToCash o\'zidan (alias) → rad; superadmin ham o\'ziga cashExchange qila olmaydi', async () => {
    await rejectsCode(w2c(FIN1, '901110001', 1000, 's3_op_0001'), 'permission-denied', 'FINANCE_SELF_OPERATION_FORBIDDEN');
    await rejectsCode(cex(SUPER, SUPER, 1000, 's3_op_0002'), 'permission-denied', 'FINANCE_SELF_OPERATION_FORBIDDEN');
    assert.strictEqual(await count('journal_entries'), 0);
  });

  // ── A/I. boshqa hamyon, audit, idempotentlik ─────────────────────────
  const OP5 = 'a5_op_000001';
  await check('A1 boshqa foydalanuvchiga cashExchange ruxsat; audit (actor, actorRole, action, target, amount, opId, reason); postedRole haqiqiy', async () => {
    const r = await cex(FIN1, U1, 20000, OP5, { reason: 'kassa naqd' });
    assert.strictEqual(r.ok, true);
    assert.strictEqual(r.bonusBalance, 20000);
    assert.strictEqual(r.idempotent, false);
    const a = (await db.doc(`admin_audit/${G.auditIdOf('cash_exchange', OP5)}`).get()).data();
    assert.strictEqual(a.kind, 'finance_operation');
    assert.strictEqual(a.action, 'cash_exchange');
    assert.strictEqual(a.actor, FIN1);
    assert.strictEqual(a.actorRole, 'finance');
    assert.strictEqual(a.target, U1);
    assert.strictEqual(a.amount, 20000);
    assert.strictEqual(a.opId, OP5);
    assert.strictEqual(a.reason, 'kassa naqd');
    for (const k of [`cashExchange_in:${OP5}`, `cashExchange_wallet:${OP5}`]) {
      const j = (await db.doc(`journal_entries/${k}`).get()).data();
      assert.strictEqual(j.postedBy, FIN1);
      assert.strictEqual(j.postedRole, 'finance');
    }
  });
  await check('A2 superadmin chaqirsa postedRole = superadmin (qattiq \'finance\' emas)', async () => {
    await cex(SUPER, U2, 5000, 'a2_op_000001');
    const j = (await db.doc('journal_entries/cashExchange_wallet:a2_op_000001').get()).data();
    assert.strictEqual(j.postedRole, 'superadmin');
    assert.strictEqual((await auditsFor('a2_op_000001'))[0].actorRole, 'superadmin');
  });
  await check('I1 xuddi shu opId qayta → idempotent: pul ham, audit ham ikki marta yo\'q', async () => {
    const jBefore = await count('journal_entries');
    const r = await cex(FIN1, U1, 20000, OP5, { reason: 'kassa naqd' });
    assert.strictEqual(r.idempotent, true);
    assert.strictEqual(await bal(U1), 20000);
    assert.strictEqual(await count('journal_entries'), jBefore);
    assert.strictEqual((await auditsFor(OP5)).length, 1);
    assert.strictEqual((await db.collection(`users/${U1}/wallet_ledger`).get()).size, 1);
  });
  await check('A3 atomarlik: audit yozuvi yozilolmasa (ID band) — ledger posti ham YO\'Q (bir tranzaksiya)', async () => {
    const op = 'a3_op_000001';
    await db.doc(`admin_audit/${G.auditIdOf('wallet_to_cash', op)}`).set({ blocker: true });
    await assert.rejects(w2c(FIN1, U1, 5000, op));
    assert.strictEqual((await db.doc(`journal_entries/walletToCash:${op}`).get()).exists, false);
    assert.strictEqual(await bal(U1), 20000);
    await db.doc(`admin_audit/${G.auditIdOf('wallet_to_cash', op)}`).delete();
  });
  await check('A4 walletToCash boshqa foydalanuvchidan → ok + audit; yetarli emas → rad, audit yo\'q', async () => {
    const r = await w2c(FIN1, U1, 7000, 'a4_op_000001');
    assert.strictEqual(r.bonusBalance, 13000);
    const a = await auditsFor('a4_op_000001');
    assert.strictEqual(a.length, 1);
    assert.strictEqual(a[0].action, 'wallet_to_cash');
    await rejectsCode(w2c(FIN1, U1, 999999, 'a4_op_000002'), 'failed-precondition');
    assert.strictEqual((await auditsFor('a4_op_000002')).length, 0);
  });

  // ── T. chegara ───────────────────────────────────────────────────────
  await check('T1 chegara qo\'yilmagan → katta summa ham darhol (avvalgidek), finance_approvals bo\'sh', async () => {
    const r = await cex(FIN1, U3, 10000000, 't1_op_000001');
    assert.strictEqual(r.ok, true);
    assert.strictEqual(r.pendingApproval, undefined);
    assert.strictEqual(await bal(U3), 10000000);
    assert.strictEqual(await count('finance_approvals'), 0);
  });

  await setThreshold(100000);
  await check('T2 chegara 100000: amount == 100000 → darhol bajariladi', async () => {
    const r = await cex(FIN1, U2, 100000, 't2_op_000001');
    assert.strictEqual(r.pendingApproval, undefined);
    assert.strictEqual(await bal(U2), 105000);
  });
  const OPT3 = 't3_op_000001';
  const APP3 = G.approvalIdOf('cashExchange', OPT3);
  await check('T3 amount == 100001 → pending_approval: pul yo\'q, jurnal yo\'q, so\'rov + «requested» audit', async () => {
    const r = await cex(FIN1, U2, 100001, OPT3, { reason: 'katta naqd' });
    assert.strictEqual(r.status, 'pending_approval');
    assert.strictEqual(r.pendingApproval, true);
    assert.strictEqual(r.approvalId, APP3);
    assert.strictEqual(r.threshold, 100000);
    assert.ok(r.messages.uz_Cyrl && r.messages.uz_Latn && r.messages.ru);
    assert.strictEqual(await bal(U2), 105000);
    assert.strictEqual((await db.doc(`journal_entries/cashExchange_in:${OPT3}`).get()).exists, false);
    const ap = (await db.doc(`finance_approvals/${APP3}`).get()).data();
    assert.strictEqual(ap.status, 'pending');
    assert.strictEqual(ap.initiator, FIN1);
    assert.strictEqual(ap.initiatorRole, 'finance');
    assert.strictEqual(ap.amount, 100001);
    assert.strictEqual(ap.target, U2);
    const a = await auditsFor(OPT3);
    assert.strictEqual(a.length, 1);
    assert.strictEqual(a[0].action, 'cash_exchange_approval_requested');
  });
  await check('T4 pending so\'rov qayta (xuddi shu opId) → yana pending, bitta so\'rov, bitta audit', async () => {
    const r = await cex(FIN1, U2, 100001, OPT3);
    assert.strictEqual(r.status, 'pending_approval');
    assert.strictEqual(r.idempotent, true);
    assert.strictEqual(await count('finance_approvals'), 1);
    assert.strictEqual((await auditsFor(OPT3)).length, 1);
  });
  await check('T5 xuddi shu opId boshqa summa bilan → already-exists FINANCE_OPID_CONFLICT', async () => {
    await rejectsCode(cex(FIN1, U2, 200000, OPT3), 'already-exists', 'FINANCE_OPID_CONFLICT');
  });

  // ── D. ikkinchi tasdiq ───────────────────────────────────────────────
  await check('D1 boshlagan xodim o\'zi tasdiqlay olmaydi → FINANCE_APPROVER_SAME_AS_INITIATOR, pul yo\'q', async () => {
    await rejectsCode(decide(FIN1, APP3, true), 'permission-denied', 'FINANCE_APPROVER_SAME_AS_INITIATOR');
    await rejectsCode(decide(FIN1, APP3, false), 'permission-denied', 'FINANCE_APPROVER_SAME_AS_INITIATOR');
    assert.strictEqual((await db.doc(`finance_approvals/${APP3}`).get()).data().status, 'pending');
    assert.strictEqual(await bal(U2), 105000);
  });
  await check('D2 dispatcher/auditor tasdiqlay olmaydi (rol); auditor navbatni ko\'radi', async () => {
    await rejectsCode(decide(DISP, APP3, true), 'permission-denied');
    await rejectsCode(decide(AUDITOR, APP3, true), 'permission-denied');
    const l = await fns.adminListFinanceApprovals.run({}, ctxOf(AUDITOR));
    assert.strictEqual(l.items.length, 1);
    assert.strictEqual(l.items[0].id, APP3);
  });
  await check('D3 boshqa finance tasdiqlaydi → bajariladi; audit actor=tasdiqlovchi, initiator=boshlagan; so\'rov approved (atomar)', async () => {
    const r = await decide(FIN2, APP3, true, 'tekshirildi');
    assert.strictEqual(r.status, 'approved');
    assert.strictEqual(r.bonusBalance, 205001);
    const ap = (await db.doc(`finance_approvals/${APP3}`).get()).data();
    assert.strictEqual(ap.status, 'approved');
    assert.strictEqual(ap.approvedBy, FIN2);
    assert.strictEqual(ap.processingAt, undefined);
    const a = (await db.doc(`admin_audit/${G.auditIdOf('cash_exchange', OPT3)}`).get()).data();
    assert.strictEqual(a.actor, FIN2);
    assert.strictEqual(a.actorRole, 'finance');
    assert.strictEqual(a.initiator, FIN1);
    assert.strictEqual(a.approvalId, APP3);
    assert.strictEqual(a.reason, 'katta naqd');
    assert.strictEqual(a.approverNote, 'tekshirildi');
    const j = (await db.doc(`journal_entries/cashExchange_wallet:${OPT3}`).get()).data();
    assert.strictEqual(j.postedBy, FIN2);
  });
  await check('D4 qayta tasdiq va boshlaganning qayta chaqiruvi → idempotent, ikkinchi pul/audit yo\'q', async () => {
    const r = await decide(FIN2, APP3, true);
    assert.strictEqual(r.idempotent, true);
    const r2 = await cex(FIN1, U2, 100001, OPT3);
    assert.strictEqual(r2.ok, true);
    assert.strictEqual(r2.idempotent, true);
    assert.strictEqual(await bal(U2), 205001);
    assert.strictEqual((await auditsFor(OPT3)).length, 2); // requested + executed
  });
  await check('D5 tasdiqlovchi maqsad hisob egasi bo\'lsa → rad; superadmin (uchinchi shaxs) tasdiqlaydi', async () => {
    const op = 'd5_op_000001';
    const r = await cex(FIN1, FIN2, 150000, op);
    assert.strictEqual(r.status, 'pending_approval');
    await rejectsCode(decide(FIN2, r.approvalId, true), 'permission-denied', 'FINANCE_SELF_OPERATION_FORBIDDEN');
    assert.strictEqual(await bal(FIN2), 0);
    const ok = await decide(SUPER, r.approvalId, true);
    assert.strictEqual(ok.status, 'approved');
    assert.strictEqual(await bal(FIN2), 150000);
    assert.strictEqual((await db.doc(`journal_entries/cashExchange_wallet:${op}`).get()).data().postedRole, 'superadmin');
  });
  await check('D6 walletToCash > chegara → pending; rad etish (audit AYNI tx); boshlagan qayta → REJECTED; rad etilganni tasdiq → NOT_PENDING', async () => {
    const op = 'd6_op_000001';
    const r = await w2c(FIN1, U3, 200000, op);
    assert.strictEqual(r.status, 'pending_approval');
    const rj = await decide(FIN2, r.approvalId, false, 'hujjat yo\'q');
    assert.strictEqual(rj.status, 'rejected');
    const ap = (await db.doc(`finance_approvals/${r.approvalId}`).get()).data();
    assert.strictEqual(ap.status, 'rejected');
    assert.strictEqual(ap.rejectedBy, FIN2);
    const a = (await auditsFor(op)).map((x) => x.action).sort();
    assert.deepStrictEqual(a, ['wallet_to_cash_approval_rejected', 'wallet_to_cash_approval_requested']);
    await rejectsCode(w2c(FIN1, U3, 200000, op), 'failed-precondition', 'FINANCE_APPROVAL_REJECTED');
    await rejectsCode(decide(SUPER, r.approvalId, true), 'failed-precondition', 'FINANCE_APPROVAL_NOT_PENDING');
    assert.strictEqual(await bal(U3), 10000000);
    assert.strictEqual((await db.doc(`journal_entries/walletToCash:${op}`).get()).exists, false);
  });
  await check('D7 parallel ikki tasdiqlovchi → faqat BITTA post (pul bir marta)', async () => {
    const op = 'd7_op_000001';
    const r = await w2c(FIN1, U3, 300000, op);
    const out = await Promise.allSettled([decide(FIN2, r.approvalId, true), decide(SUPER, r.approvalId, true)]);
    assert.ok(out.some((o) => o.status === 'fulfilled'), JSON.stringify(out.map((o) => o.status)));
    // Ijara egasi tugatmagan bo'lsa ikkinchisi IN_PROGRESS oladi — kutib, qayta urinamiz.
    if (!out.every((o) => o.status === 'fulfilled')) {
      const rejected = out.find((o) => o.status === 'rejected');
      assert.ok(['FINANCE_APPROVAL_IN_PROGRESS', 'FINANCE_APPROVAL_NOT_PENDING']
          .includes(rejected.reason.details && rejected.reason.details.errorCode), rejected.reason.message);
    }
    assert.strictEqual(await bal(U3), 9700000);
    assert.strictEqual((await db.collection(`users/${U3}/wallet_ledger`).where('refId', '==', op).get()).size, 1);
    assert.strictEqual((await auditsFor(op)).filter((x) => x.action === 'wallet_to_cash').length, 1);
  });
  await check('D8 chegara olib tashlansa ham kutilayotgan so\'rov chetlab o\'tilmaydi', async () => {
    const op = 'd8_op_000001';
    const r = await cex(FIN1, U1, 500000, op);
    assert.strictEqual(r.status, 'pending_approval');
    await clearThreshold();
    const r2 = await cex(FIN1, U1, 500000, op);
    assert.strictEqual(r2.status, 'pending_approval');
    assert.strictEqual(await bal(U1), 13000);
    // yangi opId esa chegarasiz — darhol (avvalgidek)
    const r3 = await cex(FIN1, U1, 500000, 'd8_op_000002');
    assert.strictEqual(r3.pendingApproval, undefined);
    assert.strictEqual(await bal(U1), 513000);
  });
  await check('T6 chegara xato qiymat (matn) → xavfsiz tomonga: 1 so\'m ham pending', async () => {
    await setThreshold('yuz ming');
    const r = await cex(FIN1, U1, 1, 't6_op_000001');
    assert.strictEqual(r.status, 'pending_approval');
    assert.strictEqual(r.threshold, 0);
    await clearThreshold();
  });

  // ── boshqa moliya callable'lari ──────────────────────────────────────
  // rel/1209 (2026-12-07): creditChange — dispatcher-scope A: faqat admin/superadmin (dispatcher rad), operator ADMIN.
  await check('S4 creditChange: operator o\'ziga (9 xonali alias) → rad; dispatcher → rad; boshqaga → ok, postedRole=admin, audit; qayta → 1 audit', async () => {
    await rejectsCode(fns.creditChange.run({ userPhone: '901110004', orderTotal: 1000, cashPaid: 5000, idempotencyKey: 'cc_self_1' }, ctxOf(ADMIN)),
        'permission-denied', 'FINANCE_SELF_OPERATION_FORBIDDEN');
    assert.strictEqual(await count('wallet_idempotency'), 0);
    const data = { userPhone: U2, orderTotal: 1000, cashPaid: 5000, idempotencyKey: 'cc_ok_1', refType: 'order', refId: 'o1' };
    await assert.rejects(fns.creditChange.run(data, ctxOf(DISP)), (e) => e.code === 'permission-denied');
    assert.strictEqual(await count('wallet_idempotency'), 0);
    const r = await fns.creditChange.run(data, ctxOf(ADMIN));
    assert.strictEqual(r.credited, 4000);
    await fns.creditChange.run(data, ctxOf(ADMIN));
    assert.strictEqual(await bal(U2), 209001);
    const a = await auditsFor('cc_ok_1');
    assert.strictEqual(a.length, 1);
    assert.strictEqual(a[0].action, 'credit_change');
    assert.strictEqual(a[0].actorRole, 'admin');
    assert.strictEqual((await db.doc('journal_entries/bonus:cc_ok_1').get()).data().postedRole, 'admin');
  });
  await check('S5 creditSupplier: admin o\'ziga → rad; boshqaga → ok, postedRole=admin, audit', async () => {
    await rejectsCode(fns.creditSupplier.run({ userPhone: ADMIN, amount: 5000, dateKey: '2026-12-07' }, ctxOf(ADMIN)),
        'permission-denied', 'FINANCE_SELF_OPERATION_FORBIDDEN');
    await fns.creditSupplier.run({ userPhone: U3, amount: 5000, dateKey: '2026-12-07', note: 'sut' }, ctxOf(ADMIN));
    const key = `supplier_${U3}_2026-12-07_milk`;
    const a = await auditsFor(key);
    assert.strictEqual(a.length, 1);
    assert.strictEqual(a[0].actorRole, 'admin');
    assert.strictEqual(a[0].reason, 'sut');
    assert.strictEqual((await db.doc(`journal_entries/bonus:${key}`).get()).data().postedRole, 'admin');
  });
  await check('S6 confirmPayout: o\'z arizasi (9 xonali userPhone) → rad; boshqa finance → ok + audit AYNI tx', async () => {
    await db.doc(`users/${FIN1}`).set({ bonusBalance: 60000 }, { merge: true });
    await db.doc('payout_requests/pr_self').set({ userPhone: FIN1, amount: 10000, status: 'pending' });
    await rejectsCode(fns.confirmPayout.run({ requestId: 'pr_self' }, ctxOf(FIN1)), 'permission-denied', 'FINANCE_SELF_OPERATION_FORBIDDEN');
    await db.doc('payout_requests/pr_alias').set({ userPhone: '901110001', amount: 10000, status: 'pending' });
    await rejectsCode(fns.confirmPayout.run({ requestId: 'pr_alias' }, ctxOf(FIN1)), 'permission-denied', 'FINANCE_SELF_OPERATION_FORBIDDEN');
    assert.strictEqual((await db.doc('payout_requests/pr_self').get()).data().status, 'pending');
    await fns.confirmPayout.run({ requestId: 'pr_self' }, ctxOf(FIN2));
    assert.strictEqual(await bal(FIN1), 50000);
    const a = await auditsFor('payout_confirm_pr_self');
    assert.strictEqual(a.length, 1);
    assert.strictEqual(a[0].actor, FIN2);
    assert.strictEqual((await db.doc('journal_entries/bonus:payout_confirm_pr_self').get()).data().postedRole, 'finance');
  });
  await check('S7 rejectPayout: o\'z arizasi → rad; boshqa → ok + audit (sabab bilan)', async () => {
    await rejectsCode(fns.rejectPayout.run({ requestId: 'pr_alias' }, ctxOf(FIN1)), 'permission-denied', 'FINANCE_SELF_OPERATION_FORBIDDEN');
    await fns.rejectPayout.run({ requestId: 'pr_alias', reason: 'karta xato' }, ctxOf(SUPER));
    const a = await auditsFor('payout_reject_pr_alias');
    assert.strictEqual(a.length, 1);
    assert.strictEqual(a[0].actorRole, 'superadmin');
    assert.strictEqual(a[0].reason, 'karta xato');
  });
  await check('S8 migrateFloatToWallet: chaqiruvchining o\'z float\'i ko\'chmaydi (skippedSelf), boshqasi ko\'chadi + audit; ikkinchi xodim o\'zinikini ko\'chiradi', async () => {
    await db.doc(`ledger_accounts/driver_float:${FIN1}`).set({ type: 'liability', ownerUid: FIN1, balance: 3000 });
    await db.doc(`ledger_accounts/driver_float:${U1}`).set({ type: 'liability', ownerUid: U1, balance: 4000 });
    const r = await fns.migrateFloatToWallet.run({ dryRun: false }, ctxOf(FIN1));
    assert.deepStrictEqual(r.skippedSelf.map((x) => x.uid), [FIN1]);
    assert.deepStrictEqual(r.migrated.map((x) => x.uid), [U1]);
    assert.strictEqual((await auditsFor(`floatToWallet:${U1}`)).length, 1);
    const r2 = await fns.migrateFloatToWallet.run({ dryRun: false }, ctxOf(FIN2));
    assert.deepStrictEqual(r2.migrated.map((x) => x.uid), [FIN1]);
    assert.strictEqual((await db.doc(`journal_entries/floatToWallet:${FIN1}`).get()).data().postedBy, FIN2);
  });
  await check('S9 receiveCourierCash: o\'z kuryer naqdini (9 xonali alias) yopolmaydi; boshqa xodim → ok, postedRole haqiqiy, audit 1 marta', async () => {
    await db.doc(`ledger_accounts/courier_cash:${FIN1}`).set({ type: 'asset', ownerUid: FIN1, balance: 8000 });
    await rejectsCode(fns.receiveCourierCash.run({ courierPhone: '901110001', amount: 8000, opId: 's9_op_0001' }, ctxOf(FIN1)),
        'permission-denied', 'FINANCE_SELF_OPERATION_FORBIDDEN');
    assert.strictEqual((await db.doc('journal_entries/courierInkassa:s9_op_0001').get()).exists, false);
    const r = await fns.receiveCourierCash.run({ courierPhone: FIN1, amount: 8000, opId: 's9_op_0002' }, ctxOf(SUPER));
    assert.strictEqual(r.ok, true);
    await fns.receiveCourierCash.run({ courierPhone: FIN1, amount: 8000, opId: 's9_op_0002' }, ctxOf(SUPER));
    assert.strictEqual((await db.doc('journal_entries/courierInkassa:s9_op_0002').get()).data().postedRole, 'superadmin');
    const a = await auditsFor('s9_op_0002');
    assert.strictEqual(a.length, 1);
    assert.strictEqual(a[0].action, 'courier_inkassa');
    assert.strictEqual(a[0].target, FIN1);
    assert.strictEqual(a[0].amount, 8000);
  });
  // rel/1209 (2026-12-07): grantBirthdayBonus — birthday_bonus.js (dispatcher-scope: faqat admin/superadmin,
  // server «bugun tug'ilgan kun» oynasi). Shu sababli operator ADMIN, foydalanuvchi sanasi — bugun (Toshkent).
  await check('S10 grantBirthdayBonus: operator o\'ziga (9 xonali alias) → rad; dispatcher → rad; boshqaga → ok, postedRole haqiqiy, audit 1 marta', async () => {
    const tk = require('../birthday_bonus').tashkentYmd(Date.now());
    const year = tk.y;
    const todayBirth = `1990-${String(tk.m).padStart(2, '0')}-${String(tk.d).padStart(2, '0')}`;
    await db.doc(`users/${ADMIN}`).set({ birthDate: todayBirth }, { merge: true });
    await db.doc(`users/${U2}`).set({ birthDate: todayBirth }, { merge: true });
    await rejectsCode(fns.grantBirthdayBonus.run({ uid: '901110004', year }, ctxOf(ADMIN)),
        'permission-denied', 'FINANCE_SELF_OPERATION_FORBIDDEN');
    assert.strictEqual((await db.doc(`wallet_idempotency/birthday_${ADMIN}_${year}`).get()).exists, false);
    await assert.rejects(fns.grantBirthdayBonus.run({ uid: U2, year }, ctxOf(DISP)), (e) => e.code === 'permission-denied');
    const before = await bal(U2);
    await fns.grantBirthdayBonus.run({ uid: U2, year }, ctxOf(ADMIN));
    await fns.grantBirthdayBonus.run({ uid: U2, year }, ctxOf(ADMIN));
    assert.strictEqual(await bal(U2), before + 10000);
    const key = `birthday_${U2}_${year}`;
    const a = await auditsFor(key);
    assert.strictEqual(a.length, 1);
    assert.strictEqual(a[0].action, 'birthday_bonus');
    assert.strictEqual(a[0].actorRole, 'admin');
    assert.strictEqual((await db.doc(`journal_entries/bonus:${key}`).get()).data().postedRole, 'admin');
  });

  // ── T/D (ega 2026-12-07): ikkinchi tasdiq creditSupplier va confirmPayout ga ham ───────────
  await setThreshold(200000);
  await check('T7 creditSupplier > chegara → pending (pul yo\'q); boshlagan rad; boshqa xodim tasdiqlaydi → bir marta', async () => {
    const before = await bal(U3);
    const r = await fns.creditSupplier.run({ userPhone: U3, amount: 200001, dateKey: '2026-12-08', note: 'gurunch' }, ctxOf(ADMIN));
    assert.strictEqual(r.status, 'pending_approval');
    assert.strictEqual(await bal(U3), before);
    const eq = await fns.creditSupplier.run({ userPhone: U3, amount: 200000, dateKey: '2026-12-09' }, ctxOf(ADMIN));
    assert.strictEqual(eq.pendingApproval, undefined, 'amount == chegara → darhol');
    assert.strictEqual(await bal(U3), before + 200000);
    await rejectsCode(decide(ADMIN, r.approvalId, true), 'permission-denied'); // admin — tasdiqlovchi roli emas
    await rejectsCode(decide(U3, r.approvalId, true), 'permission-denied');
    const ok = await decide(FIN1, r.approvalId, true, 'ok');
    assert.strictEqual(ok.status, 'approved');
    assert.strictEqual(await bal(U3), before + 400001);
    const again = await fns.creditSupplier.run({ userPhone: U3, amount: 200001, dateKey: '2026-12-08', note: 'gurunch' }, ctxOf(ADMIN));
    assert.strictEqual(again.ok, true);
    assert.strictEqual(await bal(U3), before + 400001);
    const key = `supplier_${U3}_2026-12-08_milk`;
    const a = (await auditsFor(key)).map((x) => x.action).sort();
    assert.deepStrictEqual(a, ['supplier_credit', 'supplier_credit_approval_requested']);
    const ex = (await auditsFor(key)).find((x) => x.action === 'supplier_credit');
    assert.strictEqual(ex.actor, FIN1);
    assert.strictEqual(ex.initiator, ADMIN);
    assert.strictEqual(ex.reason, 'gurunch');
    assert.strictEqual((await db.doc(`journal_entries/bonus:${key}`).get()).data().postedBy, FIN1);
  });
  await check('T8 confirmPayout > chegara → pending (ariza pending, pul yo\'q); boshlagan tasdiqlay olmaydi; superadmin tasdiqlaydi', async () => {
    await db.doc(`users/${U1}`).set({ bonusBalance: 600000 }, { merge: true });
    await db.doc('payout_requests/pr_big').set({ userPhone: U1, amount: 250000, status: 'pending' });
    const r = await fns.confirmPayout.run({ requestId: 'pr_big' }, ctxOf(FIN1));
    assert.strictEqual(r.status, 'pending_approval');
    assert.strictEqual((await db.doc('payout_requests/pr_big').get()).data().status, 'pending');
    assert.strictEqual(await bal(U1), 600000);
    await rejectsCode(decide(FIN1, r.approvalId, true), 'permission-denied', 'FINANCE_APPROVER_SAME_AS_INITIATOR');
    const ok = await decide(SUPER, r.approvalId, true);
    assert.strictEqual(ok.status, 'approved');
    assert.strictEqual(await bal(U1), 350000);
    assert.strictEqual((await db.doc('payout_requests/pr_big').get()).data().status, 'completed');
    const a = (await auditsFor('payout_confirm_pr_big')).find((x) => x.action === 'payout_confirm');
    assert.strictEqual(a.actor, SUPER);
    assert.strictEqual(a.approvalId, r.approvalId);
    const again = await decide(SUPER, r.approvalId, true);
    assert.strictEqual(again.idempotent, true);
    assert.strictEqual(await bal(U1), 350000);
  });
  await check('T9 rejectPayout (rad etish) chegaradan katta bo\'lsa ham ikkinchi tasdiqsiz', async () => {
    await db.doc('payout_requests/pr_big_rej').set({ userPhone: U2, amount: 900000, status: 'pending' });
    await fns.rejectPayout.run({ requestId: 'pr_big_rej', reason: 'x' }, ctxOf(FIN1));
    assert.strictEqual((await db.doc('payout_requests/pr_big_rej').get()).data().status, 'rejected');
  });
  await clearThreshold();

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}
main().catch((e) => { console.error(e); process.exit(1); });
