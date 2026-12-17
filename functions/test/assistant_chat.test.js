/**
 * assistant_chat.js — kunlik limit / Pro / paket sotib olish / suhbatlar /
 * xotira (trigger) mantig'i.
 *
 * Emulator KERAK EMAS: minimal in-memory Firestore taqlidi (doc/get/set/
 * delete/runTransaction/batch/orderBy+limit, ichma-ich kolleksiyalar) va
 * global `fetch` mock (OpenAI). settlementLedger ham stub.
 *
 * Ishlatish: npm run test:assistant
 */
'use strict';
const assert = require('assert');
const {
  attachAssistant, tashkentDayKey, parseMemoryFacts, fallbackTitle,
  reasoningParam, ASSISTANT_DEFAULTS,
} = require('../assistant_chat');
const UTILITY_MODEL = ASSISTANT_DEFAULTS.utilityModel;

// ---------------------------------------------------------------- fake db
class FakeTs {
  constructor(ms) { this.ms = ms; }
  toMillis() { return this.ms; }
}
const SERVER_TS = Symbol('serverTimestamp');
class Increment { constructor(n) { this.n = n; } }

function applyData(prev, data, merge) {
  const out = merge ? { ...(prev || {}) } : {};
  for (const [k, v] of Object.entries(data)) {
    if (v === SERVER_TS) out[k] = new FakeTs(Date.now());
    else if (v instanceof Increment) out[k] = (Number(out[k]) || 0) + v.n;
    else out[k] = v;
  }
  return out;
}

function makeDb() {
  const store = new Map(); // path -> data
  let autoId = 0;
  const docRef = (path) => ({
    id: path.split('/').pop(),
    path,
    async get() { return snap(path); },
    async set(data, opts) {
      store.set(path, applyData(store.get(path), data, !!(opts && opts.merge)));
    },
    async delete() { store.delete(path); },
    collection: (name) => colRef(`${path}/${name}`),
  });
  const snap = (path) => ({
    id: path.split('/').pop(),
    ref: docRef(path),
    exists: store.has(path),
    data: () => (store.has(path) ? { ...store.get(path) } : undefined),
  });
  const colRef = (path) => {
    const q = { _limit: 0, _desc: false, _orderBy: null };
    const api = {
      doc: (id) => docRef(`${path}/${id || `auto${++autoId}`}`),
      orderBy(f, dir) { q._orderBy = f; q._desc = dir === 'desc'; return api; },
      limit(n) { q._limit = n; return api; },
      async get() {
        let docs = [...store.keys()]
          .filter((k) => k.startsWith(`${path}/`) && !k.slice(path.length + 1).includes('/'))
          .map((k) => snap(k));
        if (q._orderBy) {
          docs.sort((a, b) => {
            const av = a.data()[q._orderBy]; const bv = b.data()[q._orderBy];
            const am = av && av.toMillis ? av.toMillis() : Number(av) || 0;
            const bm = bv && bv.toMillis ? bv.toMillis() : Number(bv) || 0;
            return q._desc ? bm - am : am - bm;
          });
        }
        if (q._limit) docs = docs.slice(0, q._limit);
        return { docs, empty: docs.length === 0, size: docs.length };
      },
    };
    return api;
  };
  const db = {
    _store: store,
    collection: (name) => colRef(name),
    async runTransaction(fn) {
      const t = {
        get: (ref) => ref.get(),
        set: (ref, data, opts) => { ref.set(data, opts); },
      };
      return fn(t);
    },
    batch() {
      const ops = [];
      return {
        set: (ref, data, opts) => ops.push(() => ref.set(data, opts)),
        delete: (ref) => ops.push(() => store.delete(ref.path)),
        async commit() { for (const op of ops) await op(); },
      };
    },
  };
  return db;
}

const admin = {
  firestore: {
    FieldValue: {
      serverTimestamp: () => SERVER_TS,
      increment: (n) => new Increment(n),
    },
    Timestamp: { fromMillis: (ms) => new FakeTs(ms) },
  },
};

class HttpsError extends Error {
  constructor(code, message, details) {
    super(message); this.code = code; this.details = details;
  }
}
const handlers = {};
const triggers = {};
const functionsApi = {
  https: { HttpsError, onCall: (fn) => fn },
  runWith: () => ({
    https: { onCall: (fn) => fn },
    firestore: {
      document: (pattern) => ({
        onCreate: (fn) => { triggers[pattern] = fn; return fn; },
      }),
    },
  }),
};

const ledgerCalls = [];
const settlementLedger = {
  prepareBonusInTx: async (t, db, uid, o) => ({ uid, o }),
  commitBonusInTx: (t, ctx, input) => { ledgerCalls.push(input); },
};

const ctx = (phone) => ({ auth: { token: { phone_number: `+${phone}` } } });
const callerPhone = (c) => (c.auth.token.phone_number || '').replace(/\D/g, '');
const canonicalUid = (v) => v;

async function expectError(promise, code, message) {
  try {
    await promise;
  } catch (e) {
    assert.strictEqual(e.code, code, `code: ${e.code} (${e.message})`);
    if (message) assert.strictEqual(e.message, message);
    return e;
  }
  assert.fail(`expected error ${code}/${message}`);
}

/** Trigger'ni qo'lda chaqirish: oxirgi yozilgan assistant xabari uchun. */
async function fireTrigger(db, uid, convId) {
  const pattern = Object.keys(triggers)[0];
  const msgs = await db.collection('users').doc(uid)
    .collection('assistant_conversations').doc(convId)
    .collection('assistant_messages').orderBy('createdAt', 'desc').limit(1).get();
  const snap = msgs.docs[0];
  await triggers[pattern](snap, { params: { uid, convId, msgId: snap.id } });
}

// ---------------------------------------------------------------- tests
async function main() {
  const UID = '998901234567';
  const db = makeDb();
  db._store.set(`users/${UID}`, { phone: UID, bonusBalance: 20000 });
  const PKGS = [{ id: 'd7', days: 7, price: 15000 }, { id: 'd15', days: 15, price: 25000 }, { id: 'd30', days: 30, price: 30000, promo: true }];
  db._store.set('settings/assistant', { freeDailyLimit: 2, proWebSearchDailyLimit: 1, memoryEveryNMessages: 1, packages: PKGS });

  let fetchCalls = [];
  global.fetch = async (url, opts) => {
    const body = JSON.parse(opts.body);
    fetchCalls.push(body);
    const output = [];
    let text;
    if (body.model === UTILITY_MODEL && body.max_output_tokens === 40) {
      text = '"Salom va tanishuv"';
    } else if (body.model === UTILITY_MODEL) {
      text = '{"facts": ["Isimi Aziz", "Urganchda yashaydi"]}';
    } else {
      if (body.tools) output.push({ type: 'web_search_call' });
      text = `echo:${body.input.at(-1).content}`;
    }
    output.push({ type: 'message', content: [{ type: 'output_text', text }] });
    return { ok: true, status: 200, json: async () => ({ output, usage: { input_tokens: 3, output_tokens: 2 } }) };
  };
  process.env.OPENAI_API_KEY = 'sk-test';

  // «Нарх қидириш» ҳисоби (price_search.js) — бу ерда фақат дарвозалар текширилади, ҳақиқий ҳисоб
  // price_search_cf.test.js (emulator)да. Stub ФАҚАТ attach пайтида (assistantPriceSearch уни шу пайт яратади);
  // AI асбоблари (ava_ai/tools/commerce.js) кейин ҳақиқийсини олади.
  const psLib = require('../price_search');
  const realCreatePriceSearch = psLib.createPriceSearch;
  const psCalls = [];
  psLib.createPriceSearch = () => ({
    search: async (args) => {
      psCalls.push(args);
      if (args.query === 'xato') throw new Error('boom');
      return { offers: [], partial: false, counts: {}, supermarketStatus: 'not_requested' };
    },
  });
  attachAssistant(handlers, {
    functions: functionsApi, db, admin, callerPhone, canonicalUid, settlementLedger,
  });
  psLib.createPriceSearch = realCreatePriceSearch;
  assert.ok(handlers.onAssistantMessageCreated, 'trigger eksport qilingan');

  // 1) status — bepul
  let st = await handlers.assistantGetStatus({}, ctx(UID));
  assert.strictEqual(st.pro, false);
  assert.strictEqual(st.dailyLimit, 2);
  assert.strictEqual(st.packages.length, 3);
  assert.strictEqual(st.balance, 20000);

  // 1b) mehmon (anonim sessiya, telefonsiz; ega 2026-12-17 «körsatilaversin») — FAQAT server kaliti, boşqa hech narsa;
  // auth yöq — avvalgidek unauthenticated; çat — avvalgidek telefon talab qiladi.
  const anon = { auth: { uid: 'anonUid1', token: {} } };
  assert.deepStrictEqual(await handlers.assistantGetStatus({}, anon), { enabled: true, guest: true }, 'mehmon: kalit sukut yoqiq');
  assert.deepStrictEqual(await handlers.assistantGetStatus({}, { auth: { uid: 'a2', token: { phone_number: '+12345' } } }),
    { enabled: true, guest: true }, '< 9 raqam — mehmon');
  db._store.set('settings/assistant', { ...db._store.get('settings/assistant'), enabled: false });
  assert.deepStrictEqual(await handlers.assistantGetStatus({}, anon), { enabled: false, guest: true }, 'mehmon: kalit öçiq');
  assert.strictEqual((await handlers.assistantGetStatus({}, ctx(UID))).enabled, false, 'röyxatdan ötgan: öşa kalit');
  db._store.set('settings/assistant', { ...db._store.get('settings/assistant'), enabled: true });
  await expectError(handlers.assistantGetStatus({}, {}), 'unauthenticated');
  await expectError(handlers.assistantChat({ text: 'hi' }, anon), 'permission-denied', 'Phone required');
  assert.strictEqual((await handlers.assistantGetStatus({}, ctx(UID))).guest, undefined, 'röyxatdan ötgan — töliq holat');

  // 2) auth talab
  await expectError(handlers.assistantChat({ text: 'hi' }, {}), 'unauthenticated');
  await expectError(handlers.assistantChat({ text: '' }, ctx(UID)), 'invalid-argument');
  await expectError(handlers.assistantChat({ text: 'x', conversationId: 'nope' }, ctx(UID)), 'not-found');

  // 3) 2 ta bepul xabar (bitta suhbat), 3-chisi daily_limit
  let r = await handlers.assistantChat({ text: 'salom' }, ctx(UID));
  assert.strictEqual(r.reply, 'echo:salom');
  assert.strictEqual(r.status.usedToday, 1);
  assert.ok(r.conversationId, 'yangi suhbat id');
  const convId = r.conversationId;
  assert.strictEqual(fetchCalls[0].tools, undefined, 'bepulda web_search yo\'q');
  // gpt-5-mini 2026-12-11 da o'chirildi → gpt-6.1-terra; effort yuboriladi
  assert.strictEqual(fetchCalls[0].model, 'gpt-6.1-terra', 'standart chat modeli');
  assert.deepStrictEqual(fetchCalls[0].reasoning, { effort: 'low' }, 'gpt-6 uchun ham effort');
  // Eski APK yo'li (cardsVersion yo'q) — so'rov tanasi shakli o'zgarmagan, asboblar/karta yo'q (ega 2026-12-15)
  assert.deepStrictEqual(Object.keys(fetchCalls[0]).sort(),
    ['input', 'instructions', 'max_output_tokens', 'model', 'reasoning', 'store'], 'eski so\'rov shakli');
  assert.strictEqual(fetchCalls[0].store, false);
  assert.ok(!('cards' in r) && !('cardsVersion' in r), 'eski javobda cards yo\'q');
  assert.ok(!('agent' in r.status), 'eski status shakli');
  for (const gone of ['AVA ДЎКОНИ', 'ТАОМЛАР', 'СОТИНГ', 'Гурлан тумани', 'АГЕНТ РЕЖИМИ', 'ChatGPT']) {
    assert.ok(!fetchCalls[0].instructions.includes(gone), `prompt'da «${gone}» qolmagan`);
  }
  const conv1 = db._store.get(`users/${UID}/assistant_conversations/${convId}`);
  assert.strictEqual(conv1.title, 'salom', 'fallback sarlavha');
  assert.ok(conv1.expiresAt.toMillis() > Date.now() + 364 * 86400000, '365 kun TTL');

  r = await handlers.assistantChat({ text: 'ikki', conversationId: convId }, ctx(UID));
  assert.strictEqual(r.conversationId, convId);
  assert.strictEqual(r.status.usedToday, 2);
  const err = await expectError(handlers.assistantChat({ text: 'uch', conversationId: convId }, ctx(UID)), 'resource-exhausted', 'daily_limit');
  assert.strictEqual(err.details.pro, false);
  assert.strictEqual(fetchCalls.length, 2, 'limitdan keyin OpenAI chaqirilmaydi');

  // tarix: 4 ta hujjat (2 user + 2 assistant), 2-so'rovda 1-suhbat kontekstga kirgan
  const hist = await db.collection('users').doc(UID).collection('assistant_conversations')
    .doc(convId).collection('assistant_messages').get();
  assert.strictEqual(hist.size, 4);
  assert.strictEqual(fetchCalls[1].input.length, 3, 'history(2) + yangi xabar');
  assert.strictEqual(fetchCalls[1].input[1].role, 'assistant');
  assert.strictEqual(db._store.get(`users/${UID}/assistant_conversations/${convId}`).messageCount, 4);

  // 4) trigger: sarlavha (1-javob) + xotira
  const before = fetchCalls.length;
  // 1-javob xabarini topib trigger'ni chaqiramiz (needsTitle=true)
  const firstBot = [...db._store.entries()].find(([k, v]) => k.includes(`/${convId}/assistant_messages/`) && v.needsTitle === true);
  assert.ok(firstBot, 'needsTitle xabari bor');
  const pattern = Object.keys(triggers)[0];
  await triggers[pattern](
    { id: firstBot[0].split('/').pop(), data: () => firstBot[1] },
    { params: { uid: UID, convId, msgId: 'x' } },
  );
  assert.strictEqual(fetchCalls.length, before + 2, 'title + memory chaqiruvi');
  for (const c of fetchCalls.slice(before)) {
    assert.strictEqual(c.model, 'gpt-6-luna', 'utilita modeli');
    assert.deepStrictEqual(c.reasoning, { effort: 'none' }, 'utilita reasoning\'siz');
  }
  assert.strictEqual(db._store.get(`users/${UID}/assistant_conversations/${convId}`).title, 'Salom va tanishuv');
  const mem = await db.collection('users').doc(UID).collection('assistant_memory').get();
  assert.strictEqual(mem.size, 2, 'xotira 2 ta fakt');
  // takror trigger — dublikat yozilmaydi
  await fireTrigger(db, UID, convId);
  assert.strictEqual((await db.collection('users').doc(UID).collection('assistant_memory').get()).size, 2);

  // 5) yangi suhbatda xotira prompt'ga kiradi
  db._store.set('settings/assistant', { freeDailyLimit: 10, proWebSearchDailyLimit: 1, memoryEveryNMessages: 1, packages: PKGS });
  r = await handlers.assistantChat({ text: 'men kimman?' }, ctx(UID));
  assert.notStrictEqual(r.conversationId, convId, 'yangi suhbat');
  const lastBody = fetchCalls.at(-1);
  assert.ok(lastBody.instructions.includes('ЭСДА ТУТИЛГАНЛАР'), 'xotira bo\'limi');
  assert.ok(lastBody.instructions.includes('Isimi Aziz'));
  assert.strictEqual(lastBody.input.length, 1, `yangi suhbat — tarix yo'q: ${JSON.stringify(lastBody.input)}`);

  // 6) rename / delete suhbat, delete memory
  await handlers.assistantRenameConversation({ conversationId: convId, title: '  Mening  chatim ' }, ctx(UID));
  assert.strictEqual(db._store.get(`users/${UID}/assistant_conversations/${convId}`).title, 'Mening chatim');
  assert.strictEqual(db._store.get(`users/${UID}/assistant_conversations/${convId}`).titleAuto, false);
  const del = await handlers.assistantDeleteConversation({ conversationId: convId }, ctx(UID));
  assert.strictEqual(del.deleted, 4);
  assert.strictEqual(db._store.has(`users/${UID}/assistant_conversations/${convId}`), false);
  const memId = (await db.collection('users').doc(UID).collection('assistant_memory').get()).docs[0].id;
  await handlers.assistantDeleteMemory({ memoryId: memId }, ctx(UID));
  assert.strictEqual((await db.collection('users').doc(UID).collection('assistant_memory').get()).size, 1);
  await handlers.assistantDeleteMemory({ memoryId: '*' }, ctx(UID));
  assert.strictEqual((await db.collection('users').doc(UID).collection('assistant_memory').get()).size, 0);

  // 7) paket: noma'lum id / idempotencyKey yo'q / balans yetmaydi
  await expectError(handlers.assistantBuyPackage({ packageId: 'x', idempotencyKey: 'k1' }, ctx(UID)), 'invalid-argument', 'unknown_package');
  await expectError(handlers.assistantBuyPackage({ packageId: 'd7' }, ctx(UID)), 'invalid-argument');
  const ins = await expectError(handlers.assistantBuyPackage({ packageId: 'd30', idempotencyKey: 'k2', pricingAck: 'pass_v2' }, ctx(UID)), 'failed-precondition', 'insufficient_balance');
  assert.strictEqual(ins.details.balance, 20000);

  // 8) d7 sotib olish — balans 5000, Pro 7 kun; idempotent
  const t0 = Date.now();
  const buy = await handlers.assistantBuyPackage({ packageId: 'd7', idempotencyKey: 'k3', pricingAck: 'pass_v2' }, ctx(UID));
  assert.strictEqual(buy.balance, 5000);
  assert.ok(buy.paidUntil >= t0 + 7 * 86400000 - 5);
  assert.strictEqual(ledgerCalls.length, 1);
  assert.strictEqual(ledgerCalls[0].refType, 'assistant_package');
  const dup = await handlers.assistantBuyPackage({ packageId: 'd7', idempotencyKey: 'k3', pricingAck: 'pass_v2' }, ctx(UID));
  assert.strictEqual(dup.balance, 5000);
  assert.strictEqual(ledgerCalls.length, 1);

  // 9) Pro: web_search 1 marta, keyin o'chadi
  st = await handlers.assistantGetStatus({}, ctx(UID));
  assert.strictEqual(st.pro, true);
  assert.strictEqual(st.webSearchLimit, 1);
  r = await handlers.assistantChat({ text: 'ob-havo' }, ctx(UID));
  assert.deepStrictEqual(fetchCalls.at(-1).tools, [{ type: 'web_search' }]);
  assert.strictEqual(r.webSearches, 1);
  r = await handlers.assistantChat({ text: 'yana' }, ctx(UID));
  assert.strictEqual(fetchCalls.at(-1).tools, undefined, 'web search limiti tugadi');

  // 10) OpenAI xatosi — xabar hisobi qaytariladi
  const usedBefore = r.status.usedToday;
  global.fetch = async () => ({ ok: false, status: 500, json: async () => ({ error: { message: 'boom' } }) });
  await expectError(handlers.assistantChat({ text: 'x' }, ctx(UID)), 'unavailable', 'upstream_error');
  assert.strictEqual(db._store.get(`users/${UID}/assistant_usage/${tashkentDayKey()}`).messages, usedBefore, 'refund');

  // 11) API kaliti yo'q
  delete process.env.OPENAI_API_KEY;
  await expectError(handlers.assistantChat({ text: 'x' }, ctx(UID)), 'failed-precondition', 'api_key_missing');

  // 12a) default paket — 24 soatlik Plus 25 000 (ega 2026-11-17; doimiy `once` sotilmaydi)
  db._store.set('settings/assistant', {});
  const dst = await handlers.assistantGetStatus({}, ctx(UID));
  assert.deepStrictEqual(dst.packages, [{ id: 'd10', days: 10, price: 25000, promo: false, oneTime: false }]);
  // Эга 2026-12-18: нарх қидируви чегарасиз — dailyLimit null, usedToday доим 0.
  assert.deepStrictEqual(dst.priceSearch, { enabled: false, dailyLimit: null, usedToday: 0 }, 'priceSearchStage yo\'q = off');

  // 12b) 10 kunlik pass (ega 2026-11-17): eski ilova (pricingAck yo'q / noma'lum) — rad; pass_v3 (yangi) va pass_v2 (o'tish) — 10 kun; faol paytda +10 kun
  const P2 = '998901112233';
  db._store.set(`users/${P2}`, { phone: P2, bonusBalance: 60000 });
  const old = await expectError(handlers.assistantBuyPackage({ packageId: 'd10', idempotencyKey: 'p2a' }, ctx(P2)), 'failed-precondition', 'app_update_required');
  await expectError(handlers.assistantBuyPackage({ packageId: 'd10', idempotencyKey: 'p2x', pricingAck: 'pass_v1' }, ctx(P2)), 'failed-precondition', 'app_update_required');
  assert.strictEqual(old.details.reason, 'app_update_required');
  assert.strictEqual(db._store.get(`users/${P2}`).bonusBalance, 60000, 'eski ilovada pul yechilmaydi');
  const tb = Date.now();
  const b1 = await handlers.assistantBuyPackage({ packageId: 'd10', idempotencyKey: 'p2b', pricingAck: 'pass_v3' }, ctx(P2));
  assert.strictEqual(b1.debited, 25000);
  assert.strictEqual(b1.balance, 35000);
  assert.ok(b1.paidUntil >= tb + 10 * 86400000 - 5 && b1.paidUntil <= Date.now() + 10 * 86400000, '10 kun to\'lov paytidan');
  const b2 = await handlers.assistantBuyPackage({ packageId: 'd10', idempotencyKey: 'p2c', pricingAck: 'pass_v2' }, ctx(P2));
  assert.strictEqual(b2.paidUntil, b1.paidUntil + 10 * 86400000, 'faol bo\'lsa joriy tugash vaqtidan +10 kun (pass_v2 ham qabul)');
  assert.strictEqual(b2.balance, 10000);
  const b2dup = await handlers.assistantBuyPackage({ packageId: 'd10', idempotencyKey: 'p2c', pricingAck: 'pass_v2' }, ctx(P2));
  assert.strictEqual(b2dup.balance, 10000, 'idempotent — ikki marta yechilmaydi');
  // muddat o'tgan — Pro emas (chegara: aynan hozir tugagan)
  db._store.set(`users/${P2}`, { ...db._store.get(`users/${P2}`), assistantPaidUntil: new FakeTs(Date.now()) });
  assert.strictEqual((await handlers.assistantGetStatus({}, ctx(P2))).pro, false, 'tugagan pass — Pro emas');

  // 12c) Нарх қидириш дарвозалари (эга 2026-12-18 «Нарх қидириш ёпилмасин», Plus ва кунлик чекловни «олиб ташла»):
  // ФАҚАТ телефонли фойдаланувчи + priceSearchStage. AI чат калити (`enabled`), Plus, кунлик чегара — таъсир қилмайди;
  // assistant_usage ўқилмайди/ёзилмайди.
  const usagePath = (p) => `users/${p}/assistant_usage/${tashkentDayKey()}`;
  const ps = (p, q = 'olma') => handlers.assistantPriceSearch({ query: q, districtId: 'gurlan' }, ctx(p));
  // манфий: босқич йўқ (= off) / чат калити ўчиқ ва босқич йўқ / off → ёпиқ, ҳисоб чақирилмайди
  await expectError(ps(P2), 'failed-precondition', 'price_search_off');
  db._store.set('settings/assistant', { enabled: false });
  await expectError(ps(P2), 'failed-precondition', 'price_search_off');
  db._store.set('settings/assistant', { enabled: false, priceSearchStage: 'off' });
  const offErr = await expectError(ps(P2), 'failed-precondition', 'price_search_off');
  assert.ok(offErr.details.requestId, 'requestId');
  // манфий: телефонсиз меҳмон / тизимга кирмаган — аввалгидек (requireUid)
  await expectError(handlers.assistantPriceSearch({ query: 'olma', districtId: 'gurlan' }, anon), 'permission-denied', 'Phone required');
  await expectError(handlers.assistantPriceSearch({ query: 'olma', districtId: 'gurlan' }, {}), 'unauthenticated', 'Login required');
  assert.strictEqual(psCalls.length, 0, 'yopiq — hisob chaqirilmaydi');
  // internal: фақат тестчи
  db._store.set('settings/assistant', { priceSearchStage: 'INTERNAL', priceSearchTesterIds: ['+998 90 111 22 33'] });
  const ist = await handlers.assistantGetStatus({}, ctx(P2));
  assert.strictEqual(ist.priceSearch.enabled, true, 'internal: tester');
  assert.strictEqual((await handlers.assistantGetStatus({}, ctx(UID))).priceSearch.enabled, false, 'internal: tester emas');
  await expectError(ps(UID), 'failed-precondition', 'price_search_off');
  // мусбат: Plus'сиз тестчи (P2 пакети ўтган) — қидирув ИШЛАЙДИ, usage ҳужжатига тегилмайди
  const p2UsageBefore = JSON.stringify(db._store.get(usagePath(P2)) || null);
  const r1 = await ps(P2);
  assert.strictEqual(r1.ok, true);
  assert.ok(r1.requestId, 'requestId');
  assert.strictEqual(psCalls.length, 1);
  assert.deepStrictEqual(psCalls[0].buyer, { districtId: 'gurlan', lat: null, lng: null });
  assert.strictEqual(psCalls[0].includeSupermarket, false);
  // текширув аввалгидек (ҳисоб чақирилмайди)
  await expectError(ps(P2, 'o'), 'invalid-argument', 'query_too_short');
  await expectError(handlers.assistantPriceSearch({ query: 'olma', districtId: '' }, ctx(P2)), 'invalid-argument', 'location_required');
  assert.strictEqual(psCalls.length, 1);
  // ҳисоб хатоси → price_search_failed; ҳисоблагич «қайтариш» ёзуви ҳам йўқ
  await expectError(ps(P2, 'xato'), 'unavailable', 'price_search_failed');
  assert.strictEqual(JSON.stringify(db._store.get(usagePath(P2)) || null), p2UsageBefore, 'assistant_usage o\'zgarmadi');
  // мусбат + чегара: AI чат калити ЎЧИҚ + public + Plus йўқ + eski priceSearchDailyLimit 0 → 50 марта ҳам ишлайди
  db._store.set('settings/assistant', { enabled: false, priceSearchStage: 'public', priceSearchDailyLimit: 0 });
  const FREE = '998901119999';
  db._store.set(`users/${FREE}`, { phone: FREE, bonusBalance: 0 });
  for (let i = 0; i < 50; i += 1) {
    assert.strictEqual((await ps(FREE)).ok, true, `${i + 1}-qidiruv`);
  }
  assert.strictEqual(psCalls.length, 52, '1 + xato + 50');
  assert.strictEqual(db._store.has(usagePath(FREE)), false, 'assistant_usage yozilmaydi');
  const cst = await handlers.assistantGetStatus({}, ctx(FREE));
  assert.strictEqual(cst.enabled, false, 'chat kaliti o\'chiq');
  assert.strictEqual(cst.pro, false);
  assert.deepStrictEqual(cst.priceSearch, { enabled: true, dailyLimit: null, usedToday: 0 }, 'chat yopiq — narx qidiruvi ochiq');
  // чат эса аввалгидек ёпиқ (ўзгармаган)
  await expectError(handlers.assistantChat({ text: 'x' }, ctx(FREE)), 'unavailable', 'assistant_disabled');
  db._store.set('settings/assistant', { priceSearchStage: 'bogus' });
  assert.strictEqual((await handlers.assistantGetStatus({}, ctx(P2))).priceSearch.enabled, false, 'noto\'g\'ri qiymat = off');
  await expectError(ps(P2), 'failed-precondition', 'price_search_off');
  db._store.set('settings/assistant', {});

  // 12) freeProPhones — paketsiz doimiy Pro
  const OWNER = '998912778777';
  db._store.set(`users/${OWNER}`, { phone: OWNER, bonusBalance: 0 });
  const ost = await handlers.assistantGetStatus({}, ctx(OWNER));
  assert.strictEqual(ost.pro, true);
  assert.strictEqual(ost.unlimited, true);
  assert.strictEqual(ost.paidUntil, null);

  // 12d) S5 (audit 2026-12-07): suhbat o'chirilganda 8000 dan ko'p xabar ham TO'LIQ o'chadi (eskisi 20×400
  // dan keyin to'xtab, ota hujjatni baribir o'chirar va xabarlar egasiz qolardi); xato bo'lsa ota qoladi.
  const S5 = '998900000555';
  const convPath = (c) => `users/${S5}/assistant_conversations/${c}`;
  const seedConv = (c, n) => {
    db._store.set(convPath(c), { title: c });
    for (let i = 0; i < n; i += 1) db._store.set(`${convPath(c)}/assistant_messages/m${i}`, { text: `x${i}`, createdAt: new FakeTs(i) });
  };
  const msgLeft = (c) => [...db._store.keys()].filter((k) => k.startsWith(`${convPath(c)}/assistant_messages/`)).length;
  seedConv('big', 8401); // > 20×400
  const bigDel = await handlers.assistantDeleteConversation({ conversationId: 'big' }, ctx(S5));
  assert.strictEqual(bigDel.deleted, 8401);
  assert.strictEqual(msgLeft('big'), 0, 'egasiz xabarlar qoldi');
  assert.strictEqual(db._store.has(convPath('big')), false);
  seedConv('b400', 400); // chegara: aynan bitta to'la sahifa
  assert.strictEqual((await handlers.assistantDeleteConversation({ conversationId: 'b400' }, ctx(S5))).deleted, 400);
  assert.strictEqual(msgLeft('b400') + Number(db._store.has(convPath('b400'))), 0);
  seedConv('empty', 0); // chegara: xabarsiz
  assert.strictEqual((await handlers.assistantDeleteConversation({ conversationId: 'empty' }, ctx(S5))).deleted, 0);
  assert.strictEqual(db._store.has(convPath('empty')), false);
  // negativ: 2-sahifada yozish xatosi — ota hujjat O'CHMAYDI (qayta urinish davom ettiradi)
  seedConv('fail', 900);
  const realBatch = db.batch;
  let commits = 0;
  db.batch = () => {
    const b = realBatch();
    const commit = b.commit;
    b.commit = async () => { commits += 1; if (commits === 2) throw new Error('write failed'); return commit(); };
    return b;
  };
  await assert.rejects(handlers.assistantDeleteConversation({ conversationId: 'fail' }, ctx(S5)), /write failed/);
  db.batch = realBatch;
  assert.strictEqual(db._store.has(convPath('fail')), true, 'xatoda ota hujjat o\'chib ketdi');
  assert.strictEqual(msgLeft('fail'), 500);
  assert.strictEqual((await handlers.assistantDeleteConversation({ conversationId: 'fail' }, ctx(S5))).deleted, 500);
  assert.strictEqual(msgLeft('fail') + Number(db._store.has(convPath('fail'))), 0);

  // 13) yordamchilar
  assert.strictEqual(tashkentDayKey(Date.UTC(2026, 8, 21, 20, 30)), '2026-09-22');
  assert.deepStrictEqual(parseMemoryFacts('text {"facts":["a b c", ""]} tail'), ['a b c']);
  assert.deepStrictEqual(parseMemoryFacts('garbage'), []);
  assert.strictEqual(fallbackTitle('  bir  ikki uch to\'rt besh olti yetti '), 'bir ikki uch to\'rt besh olti');
  const { needsCyrillicFix } = require('../assistant_chat');
  assert.strictEqual(needsCyrillicFix('Python ва JavaScript фарқи?',
    'Quyida Python va JavaScript asosiy farqlari — qisqa jadval ko‘rinishida:\n| Xususiyat | Python | JavaScript |\n| Turlanish | dinamik, o‘qish oson | dinamik, brauzerda ishlaydi |'), true);
  assert.strictEqual(needsCyrillicFix('Python ва JavaScript фарқи?', 'Python ва JavaScript фарқлари:\n```js\nconst a = 1;\n```\n- Python динамик'), false, 'kod bloki hisobga olinmaydi');
  assert.strictEqual(needsCyrillicFix('Salom, qanday?', 'Salom! Yaxshi.'), false, 'lotin savol — tegilmaydi');
  // reasoning: gpt-5…gpt-9 va o* — ha; gpt-4.1 — yo'q; bo'sh effort — yo'q
  assert.deepStrictEqual(reasoningParam('gpt-6.1-terra', 'low'), { effort: 'low' });
  assert.deepStrictEqual(reasoningParam('gpt-6-luna', 'none'), { effort: 'none' });
  assert.deepStrictEqual(reasoningParam('gpt-5-mini', 'low'), { effort: 'low' });
  assert.deepStrictEqual(reasoningParam('o3', 'medium'), { effort: 'medium' });
  assert.strictEqual(reasoningParam('gpt-4.1-mini', 'low'), null, 'reasoning\'siz model');
  assert.strictEqual(reasoningParam('gpt-6.1-terra', ''), null, 'effort yo\'q');

  console.log('assistant_chat.test.js: OK (15 bo\'lim)');
}

main().catch((e) => { console.error(e); process.exit(1); });
