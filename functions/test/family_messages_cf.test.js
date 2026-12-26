/**
 * S5 «AVA оилавий тармоғи» — оилавий хабарлар (5, 7-босқич) ва тасдиқ (эга 2026-12-24 §17а/§17б CONFIRMED).
 * ҲАҚИҚИЙ index.js экспорти `.run()` орқали, Firestore Emulator; FCM — stub (юборилган push'лар санаб борилади).
 *
 *   firebase emulators:exec --only firestore --project demo-family-s5 --config <scratch>/firebase.json
 *     "node <abs>/functions/test/family_messages_cf.test.js"
 *
 * Қулф:
 *   M1 preview: «Яқин оила» — тирик, AVA'ли, такрорсиз; собиқ хотин ва унинг отаси чиқарилади; аккаунтсиз — сон; вафот — йўқ
 *   M2 send → job → ҳар олувчига 1 ёзув + 1 push + «Хабарлар»да 1 ҳужжат; муаллиф ёзуви; телефон хабар ҳужжатида йўқ
 *   M3 бир opId ×2 → 1 хабар; job ×2 ва параллел → push сони ўзгармайди
 *   M4 includeNodeIds — собиқ хотин қўлда қўшилади
 *   M5 негатив: флаг OFF, рақам тасдиқланмаган (gate public), олувчи 0, нотўғри тур, сана 2 йилдан узоқ, аноним
 *   M6 таҳрир: сарлавҳа — push йўқ, summary янгиланади; сана — «Ўзгарди» push, ўша newsDocId
 *   M7 CAS: эски expectedVersion — STALE; муаллиф эмас — NOT_AUTHOR; икки параллел таҳрир — биттаси STALE
 *   M8 mute: msgPush:false — таҳрир push'и йўқ (Хабарлар'да бор); бекор — барибир push
 *   M9 бекор: муҳим push ҳаммага; такрор — already; бекордан кейин таҳрир — CANCELLED
 *   M10 бекор қилинган хабар ҳақида биринчи хабар юборилмайди (job бекордан кейин ишласа)
 *   M11 олувчи олиш (active:false, push йўқ) ва йўналиш қўшиш (фақат янгиларга «янги»)
 *   M12 тасдиқ: push йўқ, confirmedCount, кунлик навбат; такрор — already; муаллиф/бегона — рад; N/M рўйхати фақат муаллифга
 *   M13 бизнес-лимит йўқ: бир кунда 12 хабар (эски таклиф 10) — ҳаммаси ўтади
 *   M16 (§17в, эга 2026-12-25) юборувчига Тошкент кунида ≤ 50 янги хабар (созлама limits.messagesPerDayMax), параллел ва
 *       opId қайта — битта ўрин; таҳрир/бекор санамайди
 *   M15 (M5, эга 2026-12-25) ўзгариш push'и хабарга соатига ≤ 1: соат ичидаги таҳрирлар битта кечиктирилган push'га
 *       бирлашади (охирги қийматлар); вақти келгач sweep юборади — бир марта; кейинги таҳрир яна кечиктирилади
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19580';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-family-s5';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index.js');
const admin = require('firebase-admin');

const sent = [];
Object.defineProperty(admin, 'messaging', {
  configurable: true,
  value: () => ({ send: async (m) => { sent.push(m); return 'stub-id'; } }),
});

const db = admin.firestore();
const FV = admin.firestore.FieldValue;

const V = '998903450001'; // муаллиф
const W = '998903450002'; // хотини
const S = '998903450003'; // ўғли
const F = '998903450004'; // отаси
const D = '998903450005'; // вафот этган ука
const X = '998903450006'; // собиқ хотини
const XF = '998903450007'; // собиқ хотинининг отаси
const C2 = '998903450008'; // собиқ хотиндан ўғли
const U = '998903450009'; // амакиси
const O = '998903450010'; // бошқа оила
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, p) => fns[name].run(data, ctxOf(p));

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 4).join(' | ') : e}`);
  }
};
async function expectCode(promise, code) {
  await assert.rejects(promise, (e) => {
    const got = (e.details && e.details.code) || e.message;
    assert.strictEqual(got, code, `kod ${got}: ${e.message}`);
    return true;
  });
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
let op = 0;
const opId = () => `op-${Date.now()}-${++op}`;
const settings = (stages, extra = {}) => db.doc('settings/family_network').set({
  stages: { messages: 'public', albums: 'public', robotBirthdays: 'off', robotCeremonies: 'off', ...stages }, internalPhones: [], pilotDistrictIds: [], ...extra,
});
const runJobs = async (mid) => {
  const jobs = await db.collection('family_notify_jobs').where('messageId', '==', mid).get();
  for (const j of jobs.docs) await fns.onFamilyNotifyJob.run(null, { params: { jobId: j.id } });
  return jobs.size;
};
const pushesFor = (mid) => sent.filter((m) => m.data && m.data.messageId === mid);
const recs = async (mid) => (await db.collection('family_message_recipients').where('messageId', '==', mid).get()).docs.map((d) => d.data());
const DAY = 86400000;

async function seed() {
  await clearEmulator();
  sent.length = 0;
  const node = (id, d) => db.doc(`tree_persons/${id}`).set({
    fullName: '', gender: '', fatherId: null, motherId: null, spouseId: null, componentId: 'cmp_V', updatedAt: FV.serverTimestamp(), ...d,
  });
  const user = (p, d) => db.doc(`users/${p}`).set({ phone: `+${p}`, treeBackfillV: 1, fcmToken: `tok_${p}`, appLang: 'uz_Cyrl', ...d });
  await user(V, { name: 'Vali Karimov', treeComponentId: 'cmp_V', treePersonId: 'selfV' });
  await user(W, { name: 'Malika', treeComponentId: 'cmp_V', treePersonId: 'nW', appLang: 'ru' });
  await user(S, { name: 'Sardor', treeComponentId: 'cmp_V', treePersonId: 'nS', appLang: 'uz_Latn' });
  await user(F, { name: 'Karim', treeComponentId: 'cmp_V', treePersonId: 'nF' });
  await user(D, { name: 'Dilshod', treeComponentId: 'cmp_V', treePersonId: 'nD' });
  await user(X, { name: 'Xilola', treeComponentId: 'cmp_V', treePersonId: 'nX' });
  await user(XF, { name: 'Xasan', treeComponentId: 'cmp_V', treePersonId: 'nXF' });
  await user(C2, { name: 'Jasur', treeComponentId: 'cmp_V', treePersonId: 'nC2' });
  await user(U, { name: 'Umar', treeComponentId: 'cmp_V', treePersonId: 'nU' });
  await user(O, { name: 'Olim', treeComponentId: 'cmp_O', treePersonId: 'selfO' });
  await node('nGF', { fullName: 'Bobo', gender: 'male', isDeceased: true });
  await node('nF', { fullName: 'Karim', gender: 'male', fatherId: 'nGF', claimedBy: F });
  await node('nU', { fullName: 'Umar', gender: 'male', fatherId: 'nGF', claimedBy: U });
  await node('selfV', { fullName: 'Vali Karimov', gender: 'male', fatherId: 'nF', spouseId: 'nW', claimedBy: V,
    pastMarriages: [{ spouseId: 'nX', status: 'divorced' }] });
  await node('nW', { fullName: 'Malika', gender: 'female', spouseId: 'selfV', claimedBy: W });
  await node('nS', { fullName: 'Sardor', gender: 'male', fatherId: 'selfV', motherId: 'nW', claimedBy: S });
  await node('nB', { fullName: 'Bobur', gender: 'male', fatherId: 'nF' }); // аккаунтсиз
  await node('nD', { fullName: 'Dilshod', gender: 'male', fatherId: 'nF', claimedBy: D, isDeceased: true });
  await node('nXF', { fullName: 'Xasan', gender: 'male', claimedBy: XF });
  await node('nX', { fullName: 'Xilola', gender: 'female', fatherId: 'nXF', claimedBy: X, pastMarriages: [{ spouseId: 'selfV', status: 'divorced' }] });
  await node('nC2', { fullName: 'Jasur', gender: 'male', fatherId: 'selfV', motherId: 'nX', claimedBy: C2 });
  await node('selfO', { fullName: 'Olim', gender: 'male', claimedBy: O, componentId: 'cmp_O' });
  await settings({});
}
const send = (extra = {}, who = V) => call('sendFamilyMessage', {
  opId: opId(), type: 'wedding', title: 'Тўй', text: 'Келинглар', eventAtMs: Date.now() + 10 * DAY, timeKnown: true,
  place: { text: 'Гурлан, Наврўз тўйхонаси' }, sides: ['close'], ...extra,
}, who);
const CLOSE = [W, S, F, C2].sort();

async function main() {
  await seed();

  await check('M1 preview: яқин оила — W,S,F,C2 (тирик, AVA), собиқ хотин/отаси йўқ, Бобур — аккаунтсиз, вафот — йўқ', async () => {
    const r = await call('previewFamilyMessageRecipients', { sides: ['close'] }, V);
    assert.strictEqual(r.withAccount, 4, JSON.stringify(r));
    assert.strictEqual(r.withoutAccount, 1);
    assert.ok(!r.nodeIds.includes('nX') && !r.nodeIds.includes('nXF') && !r.nodeIds.includes('nD'));
    const r2 = await call('previewFamilyMessageRecipients', { sides: ['close', 'father'] }, V);
    assert.strictEqual(r2.withAccount, 5); // + амаки
    assert.ok(!JSON.stringify(r2).includes('998903'));
  });

  let mid;
  await check('M2 send → job → 4 ёзув + 4 push + «Хабарлар»да 1 ҳужжат/одам; муаллиф ёзуви; хабарда телефон йўқ', async () => {
    const r = await send();
    mid = r.messageId;
    assert.strictEqual(r.recipientCount, 4);
    const m = (await db.doc(`family_messages/${mid}`).get()).data();
    assert.ok(!JSON.stringify(m).includes('998903'), 'телефон хабар ҳужжатида');
    assert.strictEqual((await db.doc(`family_messages/${mid}/server/meta`).get()).data().authorUid, V);
    assert.strictEqual((await recs(mid)).length, 1); // job'гача фақат муаллиф
    await runJobs(mid);
    const rs = await recs(mid);
    assert.deepStrictEqual(rs.filter((x) => x.role === 'recipient').map((x) => x.uid).sort(), CLOSE);
    assert.strictEqual(pushesFor(mid).length, 4);
    assert.deepStrictEqual(pushesFor(mid).map((p) => p.token).sort(), CLOSE.map((p) => `tok_${p}`));
    for (const p of CLOSE) assert.ok((await db.doc(`admin_news/fm_${mid}_${p}`).get()).exists);
    const ru = pushesFor(mid).find((p) => p.token === `tok_${W}`);
    assert.ok(/Свадьба: Vali/.test(ru.notification.title), ru.notification.title);
    assert.ok(!ru.notification.body.includes('Келинглар'), 'эркин матн push\'да');
    assert.strictEqual(ru.data.screen, 'relatives');
    assert.strictEqual(ru.data.tab, 'messages');
  });

  await check('M3 бир opId ×2 → 1 хабар; job ×2 ва параллел → push сони ўзгармайди', async () => {
    const id = opId();
    const base = { opId: id, type: 'gathering', title: 'Йиғин', sides: ['close'], eventAtMs: Date.now() + 5 * DAY };
    const a = await call('sendFamilyMessage', base, V);
    const b = await call('sendFamilyMessage', base, V);
    assert.strictEqual(a.messageId, b.messageId);
    assert.strictEqual(b.replay, true);
    const jobs = await db.collection('family_notify_jobs').where('messageId', '==', a.messageId).get();
    await Promise.all([1, 2, 3].map(() => fns.onFamilyNotifyJob.run(null, { params: { jobId: jobs.docs[0].id } })));
    await runJobs(a.messageId);
    assert.strictEqual(pushesFor(a.messageId).length, 4);
  });

  await check('M4 includeNodeIds — собиқ хотин қўлда қўшилади', async () => {
    const r = await send({ includeNodeIds: ['nX'] });
    assert.strictEqual(r.recipientCount, 5);
    await runJobs(r.messageId);
    assert.ok((await recs(r.messageId)).some((x) => x.uid === X));
    assert.ok(!(await recs(r.messageId)).some((x) => x.uid === XF));
  });

  await check('M5 негатив: OFF, рақам тасдиқланмаган, 0 олувчи, нотўғри тур, узоқ сана, аноним', async () => {
    await settings({ messages: 'off' });
    await expectCode(send(), 'FAMILY_FEATURE_OFF');
    await settings({ messages: 'internal' }, { internalPhones: [W] });
    await expectCode(send(), 'FAMILY_FEATURE_OFF');
    await settings({});
    await db.doc('settings/phone_verification').set({ gateStage: 'public' });
    await expectCode(send(), 'PHONE_NOT_VERIFIED');
    await db.doc(`users/${V}`).update({ phoneVerified: true, phoneVerifiedPhone: V });
    await send(); // тасдиқланган — ўтади
    await db.doc('settings/phone_verification').delete();
    await expectCode(send({ sides: ['mother'] }), 'FAMILY_MSG_NO_RECIPIENTS');
    await expectCode(send({ type: 'party' }), 'FAMILY_MSG_INVALID');
    await expectCode(send({ eventAtMs: Date.now() + 800 * DAY }), 'FAMILY_MSG_INVALID');
    await expectCode(send({ title: 'x'.repeat(121) }), 'FAMILY_MSG_INVALID');
    await assert.rejects(fns.sendFamilyMessage.run({ opId: opId(), type: 'other', sides: ['close'] }, {}));
  });

  await check('M6 таҳрир: сарлавҳа — push йўқ, summary янгиланади; сана — «Ўзгарди» push, ўша newsDocId', async () => {
    const before = pushesFor(mid).length;
    const newsBefore = (await db.collection('admin_news').get()).size;
    const r = await call('updateFamilyMessage', { opId: opId(), messageId: mid, expectedVersion: 1, patch: { title: 'Катта тўй' } }, V);
    assert.deepStrictEqual([r.version, r.pushed], [2, false]);
    await runJobs(mid);
    assert.strictEqual(pushesFor(mid).length, before);
    assert.ok((await recs(mid)).every((x) => x.summary.title === 'Катта тўй'));
    const r2 = await call('updateFamilyMessage', { opId: opId(), messageId: mid, expectedVersion: 2, patch: { eventAtMs: Date.now() + 11 * DAY } }, V);
    assert.deepStrictEqual([r2.version, r2.pushed], [3, true]);
    await runJobs(mid);
    const ch = pushesFor(mid).slice(before);
    assert.strictEqual(ch.length, 4);
    assert.ok(ch.every((p) => p.data.kind === 'changed'), JSON.stringify(ch.map((p) => p.data.kind)));
    assert.strictEqual((await db.collection('admin_news').get()).size, newsBefore, '«Хабарлар»да янги ҳужжат пайдо бўлди');
    const hist = await db.collection(`family_messages/${mid}/history`).get();
    assert.strictEqual(hist.size, 3);
  });

  await check('M7 CAS: эски версия — STALE; муаллиф эмас — NOT_AUTHOR; параллел таҳрир — биттаси STALE', async () => {
    await expectCode(call('updateFamilyMessage', { opId: opId(), messageId: mid, expectedVersion: 1, patch: { title: 'A' } }, V), 'FAMILY_MSG_STALE');
    await expectCode(call('updateFamilyMessage', { opId: opId(), messageId: mid, expectedVersion: 3, patch: { title: 'A' } }, W), 'FAMILY_MSG_NOT_AUTHOR');
    const rs = await Promise.allSettled([
      call('updateFamilyMessage', { opId: opId(), messageId: mid, expectedVersion: 3, patch: { title: 'B1' } }, V),
      call('updateFamilyMessage', { opId: opId(), messageId: mid, expectedVersion: 3, patch: { title: 'B2' } }, V),
    ]);
    assert.strictEqual(rs.filter((x) => x.status === 'fulfilled').length, 1);
    assert.strictEqual(rs.find((x) => x.status === 'rejected').reason.details.code, 'FAMILY_MSG_STALE');
    await runJobs(mid);
  });

  await check('US2 setFamilySettings: илова `patch` калити ҳам сақланади (эски/жорий иловалар); `settings` ҳам ишлайди; бўш/нотўғри — рад', async () => {
    const r1 = await call('setFamilySettings', { patch: { msgPush: false } }, W);
    assert.strictEqual(r1.ok, true);
    assert.strictEqual(r1.settings.msgPush, false);
    const r2 = await call('setFamilySettings', { settings: { msgPush: true } }, W);
    assert.strictEqual(r2.settings.msgPush, true);
    await expectCode(call('setFamilySettings', {}, W), 'FAMILY_SETTINGS_INVALID');
    await expectCode(call('setFamilySettings', { patch: 'x' }, W), 'FAMILY_SETTINGS_INVALID');
  });

  await check('M8 mute: W msgPush:false — сана ўзгариши push йўқ (Хабарлар\'да бор); бекор — барибир push', async () => {
    await call('setFamilySettings', { settings: { msgPush: false } }, W);
    // M6'даги ўзгариш push'идан бир соат ўтган деб (M5 соатлик чегараси — M15 алоҳида текширади).
    await db.doc(`family_messages/${mid}/server/meta`).set({ changePushAtMs: Date.now() - 2 * 3600000 }, { merge: true });
    const m = (await db.doc(`family_messages/${mid}`).get()).data();
    const before = pushesFor(mid).length;
    await call('updateFamilyMessage', { opId: opId(), messageId: mid, expectedVersion: m.version, patch: { place: { text: 'Урганч' } } }, V);
    await runJobs(mid);
    const got = pushesFor(mid).slice(before);
    assert.strictEqual(got.length, 3);
    assert.ok(!got.some((p) => p.token === `tok_${W}`));
    const wn = (await db.doc(`admin_news/fm_${mid}_${W}`).get()).data();
    assert.ok(/Изменено/.test(wn.title), wn.title);
  });

  await check('M9 бекор: муҳим push ҳаммага (mute ҳам); такрор — already; кейин таҳрир — CANCELLED', async () => {
    const before = pushesFor(mid).length;
    const r = await call('cancelFamilyMessage', { opId: opId(), messageId: mid, reason: 'Сана кўчди' }, V);
    assert.ok(r.ok && r.version > 1);
    await runJobs(mid);
    const got = pushesFor(mid).slice(before);
    assert.strictEqual(got.length, 4);
    assert.ok(got.some((p) => p.token === `tok_${W}`));
    assert.ok(got.every((p) => p.data.kind === 'cancelled' && p.android.priority === 'high'));
    const again = await call('cancelFamilyMessage', { opId: opId(), messageId: mid }, V);
    assert.strictEqual(again.already, true);
    await expectCode(call('updateFamilyMessage', { opId: opId(), messageId: mid, expectedVersion: r.version, patch: { title: 'x' } }, V), 'FAMILY_MSG_CANCELLED');
    assert.strictEqual((await db.doc(`family_messages/${mid}`).get()).data().remind, false);
  });

  await check('M10 job бекордан кейин ишласа — биринчи хабар ва бекор push\'и юборилмайди', async () => {
    const r = await send();
    await call('cancelFamilyMessage', { opId: opId(), messageId: r.messageId }, V);
    await fns.onFamilyNotifyJob.run(null, { params: { jobId: `${r.messageId}_v1` } });
    await runJobs(r.messageId);
    assert.strictEqual(pushesFor(r.messageId).length, 0);
    assert.strictEqual((await recs(r.messageId)).filter((x) => x.role === 'recipient').length, 4);
  });

  await check('M11 олиб ташлаш — active:false, push йўқ; йўналиш қўшиш — фақат янгига «янги»', async () => {
    const r = await send();
    await runJobs(r.messageId);
    const n0 = pushesFor(r.messageId).length;
    const u = await call('updateFamilyMessage', { opId: opId(), messageId: r.messageId, expectedVersion: 1, removeNodeIds: ['nF'], addSides: ['father'] }, V);
    assert.deepStrictEqual([u.added, u.removed], [1, 1]);
    await runJobs(r.messageId);
    const got = pushesFor(r.messageId).slice(n0);
    assert.deepStrictEqual(got.map((p) => [p.token, p.data.kind]), [[`tok_${U}`, 'new']]);
    const fr = (await db.doc(`family_message_recipients/${r.messageId}_${F}`).get()).data();
    assert.strictEqual(fr.active, false);
    assert.strictEqual((await db.doc(`family_messages/${r.messageId}`).get()).data().recipientCount, 4);
  });

  await check('M12 тасдиқ: push йўқ, confirmedCount, кунлик навбат; такрор — already; муаллиф/бегона — рад; N/M фақат муаллифга', async () => {
    const r = await send();
    await runJobs(r.messageId);
    const n0 = sent.length;
    const c = await call('confirmFamilyMessage', { messageId: r.messageId }, S);
    assert.strictEqual(c.confirmedCount, 1);
    assert.strictEqual((await call('confirmFamilyMessage', { messageId: r.messageId }, S)).already, true);
    await call('confirmFamilyMessage', { messageId: r.messageId }, W);
    assert.strictEqual(sent.length, n0, 'тасдиқда push кетди');
    await expectCode(call('confirmFamilyMessage', { messageId: r.messageId }, V), 'FAMILY_MSG_NOT_RECIPIENT');
    await expectCode(call('confirmFamilyMessage', { messageId: r.messageId }, O), 'FAMILY_MSG_NOT_RECIPIENT');
    const m = (await db.doc(`family_messages/${r.messageId}`).get()).data();
    assert.strictEqual(m.confirmedCount, 2);
    const dig = (await db.collection('family_confirm_digest').where('uid', '==', V).get()).docs.map((d) => d.data());
    assert.strictEqual(dig.length, 1);
    assert.strictEqual(dig[0].total, 2);
    assert.strictEqual(dig[0].state, 'pending');
    const list = await call('getFamilyMessageConfirmations', { messageId: r.messageId }, V);
    assert.deepStrictEqual([list.confirmedCount, list.recipientCount], [2, 4]);
    assert.deepStrictEqual(list.confirmed.map((x) => x.nodeId).sort(), ['nS', 'nW']);
    await expectCode(call('getFamilyMessageConfirmations', { messageId: r.messageId }, S), 'FAMILY_MSG_NOT_AUTHOR');
  });

  await check('M13 бизнес-лимит йўқ: бир кунда 12 та хабар ўтади', async () => {
    for (let i = 0; i < 12; i++) await send({ type: 'other', title: `x${i}`, eventAtMs: null });
  });

  await check('M14 бошқа оила аъзоси бу хабарни таҳрир/бекор қила олмайди', async () => {
    const r = await send();
    await expectCode(call('cancelFamilyMessage', { opId: opId(), messageId: r.messageId }, O), 'FAMILY_MSG_NOT_AUTHOR');
    await expectCode(call('cancelFamilyMessage', { opId: opId(), messageId: 'nope_123' }, V), 'FAMILY_MSG_NOT_FOUND');
  });

  await check('M15 (M5) ўзгариш push\'и соатига ≤ 1; соат ичидаги таҳрирлар битта push (охирги қийматлар); вақти келгач — бир марта', async () => {
    await call('setFamilySettings', { settings: { msgPush: true } }, W); // M8 ўчирган эди
    const r = await send();
    const mid5 = r.messageId;
    await runJobs(mid5);
    const n0 = pushesFor(mid5).length;
    assert.strictEqual(n0, 4);
    const u1 = await call('updateFamilyMessage', { opId: opId(), messageId: mid5, expectedVersion: 1, patch: { eventAtMs: Date.now() + 12 * DAY } }, V);
    assert.ok(!u1.pushDeferred);
    await runJobs(mid5);
    assert.strictEqual(pushesFor(mid5).length, n0 + 4, 'биринчи ўзгариш — дарҳол');
    const u2 = await call('updateFamilyMessage', { opId: opId(), messageId: mid5, expectedVersion: 2, patch: { place: { text: 'Урганч' } } }, V);
    const u3 = await call('updateFamilyMessage', { opId: opId(), messageId: mid5, expectedVersion: 3, patch: { place: { text: 'Хива, Нурафшон' } } }, V);
    assert.deepStrictEqual([u2.pushDeferred, u3.pushDeferred, u3.version], [true, true, 4]);
    await runJobs(mid5);
    assert.strictEqual(pushesFor(mid5).length, n0 + 4, 'соат ичида қўшимча push');
    const jobs = (await db.collection('family_notify_jobs').where('messageId', '==', mid5).get()).docs.map((d) => [d.id, d.data()]);
    const pend = jobs.filter(([, j]) => j.state === 'queued');
    assert.deepStrictEqual(pend.map(([id, j]) => [id, j.version]), [[`${mid5}_v3`, 4]], JSON.stringify(jobs.map(([id, j]) => [id, j.state, j.version])));
    // Соат ўтди: sweep (сохта вақт) кечиктирилган ишни олади — ҳар олувчига БИТТА «Ўзгарди», охирги манзил билан.
    const functionsV1 = require('firebase-functions/v1');
    const treeCore = require('../tree_core').makeTreeCore({ db, admin, functions: functionsV1, canonicalUid: (v) => String(v), isUserProfileReady: async () => true });
    const cfgApi = require('../family_config').attachFamilyConfig({}, { functions: functionsV1, db, admin, requireCallerRoles: async () => '0', callerUid: () => '0' });
    const got = [];
    const mk = (nowMs) => require('../family_messages').attachFamilyMessages({}, { functions: functionsV1, db, admin, fnCaps: require('../function_caps'), treeCore,
      datingCallerUid: () => '0', canonicalUid: (v) => String(v), notifyUserInApp: async (x) => { if (x.extraData && x.extraData.messageId === mid5) got.push(x); }, phoneGate: null, cfgApi, nowMs: () => nowMs,
      bucket: () => ({ getFiles: async () => [[], null] }) });
    await mk(Date.now() + 10 * 60000).runSweep();
    assert.strictEqual(got.length, 0, 'вақти келмасдан юборилди');
    await mk(Date.now() + 61 * 60000).runSweep();
    assert.strictEqual(got.length, 4, JSON.stringify(got.map((x) => x.userId)));
    assert.ok(got.every((x) => x.extraData.kind === 'changed' && /Хива, Нурафшон/.test(x.body)), got[0] && got[0].body);
    await mk(Date.now() + 62 * 60000).runSweep();
    await runJobs(mid5);
    assert.strictEqual(got.length, 4, 'такрор push');
    assert.ok((await recs(mid5)).filter((x) => x.role === 'recipient').every((x) => x.notifiedV === 4 && x.summary.placeText === 'Хива, Нурафшон'));
    // Кейинги таҳрир — яна кечиктирилади (олдинги push ойнасидан бир соат).
    const u4 = await call('updateFamilyMessage', { opId: opId(), messageId: mid5, expectedVersion: 4, patch: { timeKnown: false } }, V);
    assert.strictEqual(u4.pushDeferred, true);
  });

  await check('M16 (§17в, эга 2026-12-25) юборувчига Тошкент кунида ≤ 50 янги хабар: 50-си ўтади, 51-си FAMILY_MSG_DAILY_LIMIT (3 тил); параллел — битта ғолиб; opId қайта — санамайди; таҳрир/бекор санамайди; кечаги санақ таъсир қилмайди; чегара созламадан', async () => {
    const C = require('../family_config');
    const today = C.dayKeyOf(Date.now());
    const yday = C.dayKeyOf(Date.now() - DAY);
    const cnt = async (p = V) => ((await db.doc(`family_msg_daily/${today}_${p}`).get()).data() || {}).count;
    await settings({}); // сукут: limits йўқ → 50
    // Кечаги кун тўла (50) — бугунга таъсир қилмайди.
    await db.doc(`family_msg_daily/${yday}_${V}`).set({ uid: V, day: yday, count: 50 });
    await db.doc(`family_msg_daily/${today}_${V}`).set({ uid: V, day: today, count: 48 });
    const r49 = await send({ title: '49' });
    assert.ok(r49.ok && !r49.replay);
    const op50 = opId();
    const r50 = await call('sendFamilyMessage', { opId: op50, type: 'gathering', title: '50', sides: ['close'] }, V);
    assert.ok(r50.ok, JSON.stringify(r50));
    assert.strictEqual(await cnt(), 50);
    // Шу opId қайта (тармоқ узилиши) — replay, санақ ўзгармайди, рад этилмайди.
    const again = await call('sendFamilyMessage', { opId: op50, type: 'gathering', title: '50', sides: ['close'] }, V);
    assert.deepStrictEqual([again.replay, again.messageId], [true, r50.messageId]);
    assert.strictEqual(await cnt(), 50);
    // 51-си — рад, 3 тилда матн, хабар яратилмайди.
    const before = (await db.collection('family_messages').get()).size;
    await assert.rejects(send({ title: '51' }), (e) => {
      assert.strictEqual(e.details && e.details.code, 'FAMILY_MSG_DAILY_LIMIT', e.message);
      for (const l of ['uz_Cyrl', 'uz_Latn', 'ru']) assert.ok(String((e.details.messages || {})[l] || '').length > 10, l);
      assert.strictEqual(e.details.limit, 50);
      return true;
    });
    assert.strictEqual((await db.collection('family_messages').get()).size, before);
    assert.strictEqual(await cnt(), 50);
    // Таҳрир ва бекор — чегарадан кейин ҳам ишлайди (санамайди).
    const up = await call('updateFamilyMessage', { opId: opId(), messageId: r50.messageId, expectedVersion: 1, patch: { title: '50+' } }, V);
    assert.ok(up.ok, JSON.stringify(up));
    const cn = await call('cancelFamilyMessage', { opId: opId(), messageId: r49.messageId, reason: 'test' }, V);
    assert.ok(cn.ok, JSON.stringify(cn));
    assert.strictEqual(await cnt(), 50);
    // Бошқа юборувчи — ўз санағи.
    const rw = await send({ title: 'W' }, W);
    assert.ok(rw.ok);
    assert.strictEqual(await cnt(W), 1);
    // Параллел: 49 дан икки бир вақтда — фақат биттаси ўтади.
    await db.doc(`family_msg_daily/${today}_${V}`).set({ uid: V, day: today, count: 49 });
    const par = await Promise.allSettled([send({ title: 'p1' }), send({ title: 'p2' })]);
    assert.strictEqual(par.filter((x) => x.status === 'fulfilled').length, 1, JSON.stringify(par.map((x) => x.status)));
    assert.strictEqual(par.find((x) => x.status === 'rejected').reason.details.code, 'FAMILY_MSG_DAILY_LIMIT');
    assert.strictEqual(await cnt(), 50);
    const ds = (await db.doc(`family_msg_daily/${today}_${V}`).get()).data();
    assert.ok(ds.expireAt && ds.expireAt.toMillis() > Date.now() + DAY, 'expireAt (TTL/cleanup)');
    // Чегара — ягона манба `settings/family_network.limits.messagesPerDayMax`.
    await settings({}, { limits: { photosPerMessage: 300, photosPerPerson: 50, messagesPerDayMax: 51 } });
    assert.ok((await send({ title: '51 (созлама 51)' })).ok);
    await expectCode(send({ title: '52' }), 'FAMILY_MSG_DAILY_LIMIT');
    await settings({});
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
