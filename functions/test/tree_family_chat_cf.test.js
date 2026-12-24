/**
 * «Хабар ёзиш» — оила аъзоси билан чат (S2, эга 2026-12-24 «Қариндошга «Хабар ёзиш» тугмасини қўш»):
 * `openFamilyChat({nodeId})` → мавжуд `deal_chats` чати (source `family`), кейин `sendDealMessage`/`markDealChatRead`.
 * ҲАҚИҚИЙ index.js экспорти `.run()` орқали, Firestore Emulator; FCM — stub.
 *
 *   firebase emulators:exec --only firestore --project demo-family-chat --config <scratch>/firebase.json
 *     "node <abs>/functions/test/tree_family_chat_cf.test.js"
 *
 * Қулф:
 *   C1 бир оила, тирик, AVA'га уланган — чат яратилади: members = иккала рақам, source family, исмлар; жавобда рақам ЙЎҚ
 *   C2 қайта очиш (иккала томондан) — ўша битта чат (симметрик ID), created:false
 *   C3 бошқа оила тугуни — TREE_NOT_MEMBER, чат йўқ
 *   C4 уланмаган (claimedBy йўқ) / вафот этган / placeholder / ўзи — TREE_CHAT_UNAVAILABLE
 *   C5 хабар — sendDealMessage ишлайди, push сарлавҳаси — юборувчининг исми (маҳсулот номи эмас)
 *   C6 нотўғри/йўқ nodeId — TREE_INVALID_REQUEST / TREE_NODE_NOT_FOUND; аноним — рад
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19521';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-family-chat';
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

const V = '998903440001'; // оила боши
const M = '998903440002'; // синглиси, ўз ҳисоби бор
const D = '998903440003'; // вафот этган, ҳисоби бор эди
const X = '998903440009'; // бошқа оила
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
const chatCount = async () => (await db.collection('deal_chats').get()).size;

async function seed() {
  await clearEmulator();
  const node = (id, d) => db.doc(`tree_persons/${id}`).set({
    fullName: '', gender: '', fatherId: null, motherId: null, spouseId: null, componentId: 'cmp_V',
    updatedAt: FV.serverTimestamp(), ...d,
  });
  const user = (p, d) => db.doc(`users/${p}`).set({ phone: `+${p}`, treeBackfillV: 1, ...d });
  await user(V, { name: 'Vali Karimov', treeComponentId: 'cmp_V', treePersonId: 'selfV' });
  await user(M, { name: 'Malika', treeComponentId: 'cmp_V', treePersonId: 'selfM' });
  await user(D, { name: 'Dilshod', treeComponentId: 'cmp_V', treePersonId: 'nD' });
  await user(X, { name: 'Xurshid', treeComponentId: 'cmp_X', treePersonId: 'selfX' });
  await node('selfV', { fullName: 'Vali Karimov', gender: 'male', fatherId: 'nF', claimedBy: V, ownerUid: V });
  await node('selfM', { fullName: 'Malika Karimova', gender: 'female', fatherId: 'nF', claimedBy: M, ownerUid: M });
  await node('nF', { fullName: 'Karim', gender: 'male', ownerUid: V });
  await node('nB', { fullName: 'Bobur', gender: 'male', fatherId: 'nF', ownerUid: V });
  await node('nD', { fullName: 'Dilshod', gender: 'male', fatherId: 'nF', claimedBy: D, ownerUid: D, isDeceased: true });
  await node('nPh', { fullName: '', gender: 'male', isPlaceholder: true, claimedBy: '998903440077' });
  await node('selfX', { fullName: 'Xurshid', gender: 'male', claimedBy: X, ownerUid: X, componentId: 'cmp_X' });
}

async function main() {
  await seed();
  let chatId = '';

  await check('C1 бир оила, тирик, уланган — чат: members, source family, исмлар; жавобда рақам йўқ', async () => {
    const r = await call('openFamilyChat', { nodeId: 'selfM' }, V);
    assert.strictEqual(r.ok, true);
    assert.strictEqual(r.created, true);
    assert.ok(typeof r.chatId === 'string' && r.chatId.startsWith('fm-'), r.chatId);
    assert.deepStrictEqual(Object.keys(r).sort(), ['chatId', 'created', 'ok']);
    const c = (await db.doc(`deal_chats/${r.chatId}`).get()).data();
    assert.deepStrictEqual([...c.members].sort(), [V, M].sort());
    assert.deepStrictEqual([c.source, c.market, c.productTitle], ['family', 'family', '']);
    assert.deepStrictEqual(c.names, { [V]: 'Vali', [M]: 'Malika' });
    assert.deepStrictEqual(c.unread, { [V]: 0, [M]: 0 });
    chatId = r.chatId;
  });

  await check('C2 қайта очиш (иккала томондан) — ўша чат, created:false', async () => {
    const a = await call('openFamilyChat', { nodeId: 'selfM' }, V);
    const b = await call('openFamilyChat', { nodeId: 'selfV' }, M);
    assert.deepStrictEqual([a.chatId, a.created, b.chatId, b.created], [chatId, false, chatId, false]);
    assert.strictEqual(await chatCount(), 1);
  });

  await check('C3 бошқа оила — TREE_NOT_MEMBER, чат йўқ (иккала йўналиш)', async () => {
    await expectCode(call('openFamilyChat', { nodeId: 'selfX' }, V), 'TREE_NOT_MEMBER');
    await expectCode(call('openFamilyChat', { nodeId: 'selfV' }, X), 'TREE_NOT_MEMBER');
    assert.strictEqual(await chatCount(), 1);
  });

  await check('C4 уланмаган / вафот этган / placeholder / ўзи — TREE_CHAT_UNAVAILABLE', async () => {
    for (const id of ['nB', 'nD', 'nPh', 'selfV']) {
      await expectCode(call('openFamilyChat', { nodeId: id }, V), 'TREE_CHAT_UNAVAILABLE');
    }
    assert.strictEqual(await chatCount(), 1);
  });

  await check('C5 sendDealMessage — хабар етади, push сарлавҳаси юборувчи исми', async () => {
    await db.doc(`users/${M}`).set({ fcmToken: 'tok-M' }, { merge: true });
    sent.length = 0;
    const r = await call('sendDealMessage', { chatId, text: 'Assalomu alaykum', clientId: 'cl-000001' }, V);
    assert.strictEqual(r.ok, true);
    const c = (await db.doc(`deal_chats/${chatId}`).get()).data();
    assert.deepStrictEqual([c.lastMessage, c.lastFrom, c.unread[M]], ['Assalomu alaykum', V, 1]);
    assert.strictEqual(sent.length, 1, 'push yo\'q');
    assert.ok(sent[0].notification.title.includes('Vali'), sent[0].notification.title);
    assert.ok(!JSON.stringify(sent[0].notification).includes(V), 'push matnida raqam'); // data.chatId — boshqa deal chatlaridek
    const { familyChatPushTitle } = require('../deal_chats');
    assert.strictEqual(familyChatPushTitle({ source: 'family', names: { [V]: 'Vali' }, productTitle: '' }, V), 'Vali');
    assert.strictEqual(familyChatPushTitle({ source: 'ad', names: { [V]: 'Vali' }, productTitle: 'Olma' }, V), 'Olma');
  });

  await check('C6 нотўғри / йўқ nodeId; аноним — рад', async () => {
    await expectCode(call('openFamilyChat', { nodeId: 'a/b' }, V), 'TREE_INVALID_REQUEST');
    await expectCode(call('openFamilyChat', {}, V), 'TREE_INVALID_REQUEST');
    await expectCode(call('openFamilyChat', { nodeId: 'nNope' }, V), 'TREE_NODE_NOT_FOUND');
    await assert.rejects(fns.openFamilyChat.run({ nodeId: 'selfM' }, { auth: { uid: 'anon', token: {} } }));
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
