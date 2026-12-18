/**
 * AVA AI agent yadrosi (ega 2026-12-15, S1-S10 / K1-K24; docs/ava_ai_contract_v1.md) — sof testlar.
 *
 *   node functions/test/ava_ai_core.test.js
 *
 * Emulator KERAK EMAS: in-memory Firestore taqlidi (where/array-contains-any, tranzaksiya, batch, increment)
 * va global `fetch` mock (OpenAI Responses API). Qamrov: budjet hisobi, bosqich, fail-closed darvoza, karta
 * tekshiruvchi, reestr, agent sikli (function_call → asbob → javob, chegaralar), asosiy asboblar,
 * assistantChat integratsiyasi (eski yo'l / agent / budjet / fail-closed), assistantCardResult, status.agent,
 * xotira (expiresAt, har 5), fon chaqiruvlari tokenlari.
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const os = require('os');
const path = require('path');

const C = require('../ava_ai/contract');
const budget = require('../ava_ai/budget');
const stage = require('../ava_ai/stage');
const gate = require('../ava_ai/gate');
const cardsLib = require('../ava_ai/cards');
const registry = require('../ava_ai/registry');
const agent = require('../ava_ai/agent');
const i18n = require('../ava_ai/i18n');
const coreTools = require('../ava_ai/tools/core');
const moduleGate = require('../module_gate');
const { attachAssistant, tashkentDayKey, parseAgentRequest, historyToInput, memoryTranscript, memoryFactAlive } = require('../assistant_chat');

// ---------------------------------------------------------------- fake db
class FakeTs { constructor(ms) { this.ms = ms; } toMillis() { return this.ms; } }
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
const clone = (v) => JSON.parse(JSON.stringify(v, (k, x) => (x instanceof FakeTs ? { __ts: x.ms } : x)),
  (k, x) => (x && typeof x === 'object' && '__ts' in x ? new FakeTs(x.__ts) : x));

function makeDb() {
  const store = new Map();
  let autoId = 0;
  const failOn = new Set(); // path prefix → get() throws
  const docRef = (p) => ({
    id: p.split('/').pop(),
    path: p,
    async get() {
      for (const f of failOn) if (p.startsWith(f)) throw new Error(`read failed ${p}`);
      return snap(p);
    },
    async set(data, opts) { store.set(p, applyData(store.get(p), data, !!(opts && opts.merge))); },
    async delete() { store.delete(p); },
    collection: (n) => colRef(`${p}/${n}`),
  });
  const snap = (p) => ({
    id: p.split('/').pop(),
    ref: docRef(p),
    exists: store.has(p),
    data: () => (store.has(p) ? clone(store.get(p)) : undefined),
  });
  const colRef = (p) => {
    const q = { limit: 0, desc: false, orderBy: null, wheres: [] };
    const api = {
      doc: (id) => docRef(`${p}/${id || `auto${++autoId}`}`),
      where(f, op, v) { q.wheres.push([f, op, v]); return api; },
      orderBy(f, dir) { q.orderBy = f; q.desc = dir === 'desc'; return api; },
      limit(n) { q.limit = n; return api; },
      async get() {
        for (const f of failOn) if (p.startsWith(f)) throw new Error(`query failed ${p}`);
        let docs = [...store.keys()]
          .filter((k) => k.startsWith(`${p}/`) && !k.slice(p.length + 1).includes('/'))
          .map((k) => snap(k));
        for (const [f, op, v] of q.wheres) {
          docs = docs.filter((d) => {
            const x = d.data()[f];
            if (op === '==') return x === v;
            if (op === 'array-contains-any') return Array.isArray(x) && x.some((y) => v.includes(y));
            if (op === 'array-contains') return Array.isArray(x) && x.includes(v);
            throw new Error(`op ${op}`);
          });
        }
        if (q.orderBy) {
          docs.sort((a, b) => {
            const av = a.data()[q.orderBy]; const bv = b.data()[q.orderBy];
            const am = av && av.toMillis ? av.toMillis() : Number(av) || 0;
            const bm = bv && bv.toMillis ? bv.toMillis() : Number(bv) || 0;
            return q.desc ? bm - am : am - bm;
          });
        }
        if (q.limit) docs = docs.slice(0, q.limit);
        return { docs, empty: docs.length === 0, size: docs.length };
      },
    };
    return api;
  };
  return {
    _store: store,
    _failOn: failOn,
    collection: (n) => colRef(n),
    async runTransaction(fn) {
      return fn({
        get: (ref) => ref.get(),
        set: (ref, data, opts) => { ref.set(data, opts); },
      });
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
}

const admin = {
  firestore: {
    FieldValue: { serverTimestamp: () => SERVER_TS, increment: (n) => new Increment(n) },
    Timestamp: { fromMillis: (ms) => new FakeTs(ms) },
  },
};
class HttpsError extends Error { constructor(code, message, details) { super(message); this.code = code; this.details = details; } }
const triggers = {};
const runWithOpts = [];
const functionsApi = {
  https: { HttpsError, onCall: (fn) => fn },
  runWith: (opts) => {
    runWithOpts.push(opts);
    return {
      https: { onCall: (fn) => fn },
      firestore: { document: (pattern) => ({ onCreate: (fn) => { triggers[pattern] = fn; return fn; } }) },
    };
  },
};
const settlementLedger = { prepareBonusInTx: async () => ({}), commitBonusInTx: () => {} };
const callCtx = (phone) => ({ auth: { token: { phone_number: `+${phone}` } } });
const callerPhone = (c) => (c.auth.token.phone_number || '').replace(/\D/g, '');
const canonicalUid = (v) => v;

async function expectError(promise, code, message) {
  try { await promise; } catch (e) {
    assert.strictEqual(e.code, code, `code: ${e.code} (${e.message})`);
    if (message) assert.strictEqual(e.message, message);
    return e;
  }
  assert.fail(`expected error ${code}/${message}`);
}

let pass = 0;
let failCount = 0;
async function check(name, fn) {
  try { await fn(); pass += 1; console.log(`PASS - ${name}`); } catch (e) {
    failCount += 1; console.log(`FAIL - ${name} :: ${e && e.stack}`);
  }
}

// Konsolni tinchlantirish (structured loglar ko'p) — xatolarni ko'rsatamiz.
const realLog = console.log;
const logs = [];
console.log = (...a) => {
  const s = a.join(' ');
  if (s.startsWith('PASS') || s.startsWith('FAIL') || s.startsWith('\n')) realLog(...a); else logs.push(s);
};
console.warn = (...a) => logs.push(a.join(' '));
console.error = (...a) => logs.push(a.join(' '));

const openAll = () => true;
const NOW = Date.now();

// ================================================================== tests
async function main() {
  // ---------------------------------------------------------- budget
  await check('B1 narx: terra/luna/noma\'lum model, kesh, butun mikro-USD (yuqoriga)', () => {
    const p = budget.normalizeModelPrices(undefined);
    assert.strictEqual(budget.costMicroUsd(p, 'gpt-6.1-terra', { inputTokens: 1000, cachedTokens: 400, outputTokens: 100 }), 600 + 20 + 500);
    assert.strictEqual(budget.costMicroUsd(p, 'gpt-6-luna', { inputTokens: 1000, cachedTokens: 0, outputTokens: 1000 }), 100 + 500);
    assert.strictEqual(budget.costMicroUsd(p, 'gpt-6-luna', { inputTokens: 3, cachedTokens: 0, outputTokens: 0 }), 1, 'ceil');
    assert.strictEqual(budget.costMicroUsd(p, 'mystery-model', { inputTokens: 10, outputTokens: 10 }), 10 + 50, 'terra narxi');
    assert.strictEqual(budget.costMicroUsd(p, 'gpt-6.1-terra', { inputTokens: 5, cachedTokens: 99, outputTokens: 0 }), 1, 'kesh ≤ kirish');
    const o = budget.normalizeModelPrices({ 'gpt-6-luna': { in: 0.2, cachedIn: 0.02, out: 1 }, bad: { in: -1, out: 1 }, x: 'str' });
    assert.deepStrictEqual(o['gpt-6-luna'], { inMicro: 200000, cachedMicro: 20000, outMicro: 1000000 });
    assert.ok(!o.bad && !o.x);
    assert.strictEqual(budget.dailyBudgetMicro(undefined), 3000000);
    assert.strictEqual(budget.dailyBudgetMicro('abc'), 3000000);
    assert.strictEqual(budget.dailyBudgetMicro(0.5), 500000);
    assert.strictEqual(budget.dailyBudgetMicro(0), 0);
  });

  // ---------------------------------------------------------- stage
  await check('S1 bosqich: off / internal (tester) / pilot (profil tumani) / public; stageMin auditoriyasi', () => {
    const T = '998900000001';
    const off = stage.normalizeAgentConfig({}, canonicalUid);
    assert.strictEqual(off.agentStage, 'off');
    assert.deepStrictEqual(stage.agentAccess(off, T, 'gurlan'), { enabled: false, stage: 'off', audience: null });
    const bogus = stage.normalizeAgentConfig({ agentStage: 'BETA', agentTesterIds: [T] }, canonicalUid);
    assert.strictEqual(stage.agentAccess(bogus, T, '').enabled, false, 'noto\'g\'ri qiymat = off');
    const internal = stage.normalizeAgentConfig({ agentStage: 'Internal', agentTesterIds: ['+998 90 000 00 01'] }, canonicalUid);
    assert.deepStrictEqual(stage.agentAccess(internal, T, ''), { enabled: true, stage: 'internal', audience: 'internal' });
    assert.strictEqual(stage.agentAccess(internal, '998900000002', 'gurlan').enabled, false, 'tester emas');
    const pilot = stage.normalizeAgentConfig({ agentStage: 'pilot', agentTesterIds: [T], agentPilotDistrictIds: ['gurlan', 'bad/id'] }, canonicalUid);
    assert.strictEqual(pilot.agentPilotDistrictIds.has('bad/id'), false);
    assert.deepStrictEqual(stage.agentAccess(pilot, '998900000002', 'gurlan'), { enabled: true, stage: 'pilot', audience: 'pilot' });
    assert.strictEqual(stage.agentAccess(pilot, '998900000002', 'urganch').enabled, false, 'pilot tumani emas');
    assert.strictEqual(stage.agentAccess(pilot, T, 'urganch').audience, 'internal', 'tester pilotda ham');
    const pub = stage.normalizeAgentConfig({ agentStage: 'public' }, canonicalUid);
    assert.deepStrictEqual(stage.agentAccess(pub, '998900000009', ''), { enabled: true, stage: 'public', audience: 'public' });
    // stageMin
    assert.strictEqual(stage.toolVisibleFor({ stageMin: 'internal' }, 'internal'), true);
    assert.strictEqual(stage.toolVisibleFor({ stageMin: 'internal' }, 'pilot'), false);
    assert.strictEqual(stage.toolVisibleFor({ stageMin: 'pilot' }, 'pilot'), true);
    assert.strictEqual(stage.toolVisibleFor({ stageMin: 'pilot' }, 'public'), false);
    assert.strictEqual(stage.toolVisibleFor({ stageMin: 'public' }, 'public'), true);
    assert.strictEqual(stage.toolVisibleFor({ stageMin: 'public' }, null), false);
  });

  await check('S2 profil tumani: districtId yoki service_areas orqali; xato → \'\'', async () => {
    const db = makeDb();
    db._store.set('service_areas/a1', { districtId: 'gurlan' });
    assert.strictEqual(await stage.profileDistrictOf(db, { districtId: 'xiva' }), 'xiva');
    assert.strictEqual(await stage.profileDistrictOf(db, { serviceAreaId: 'a1' }), 'gurlan');
    assert.strictEqual(await stage.profileDistrictOf(db, { serviceAreaId: 'nope' }), '');
    db._failOn.add('service_areas/');
    assert.strictEqual(await stage.profileDistrictOf(db, { serviceAreaId: 'a1' }), '');
  });

  // ---------------------------------------------------------- gate
  await check('G1 AI darvozasi FAIL-CLOSED; eski moduleOpenFor fail-open o\'zgarmagan', async () => {
    moduleGate.resetCache();
    const db = makeDb();
    // config yo'q → AI uchun yopiq, eski yo'l uchun ochiq (CONFIG_MISSING)
    const m1 = await gate.moduleOpenMap(db, '998900000001', ['intercity', 'supermarket'], { geo: { districtId: 'gurlan' } });
    assert.strictEqual(m1.failClosed, 'CONFIG_MISSING');
    assert.strictEqual(m1.open.get('intercity'), false);
    assert.strictEqual(m1.open.get('supermarket'), false);
    const legacy = await moduleGate.moduleOpenFor(db, 'intercity', '998900000001', { geo: { districtId: 'gurlan' } });
    assert.deepStrictEqual(legacy, { open: true, status: 'unknown', reason: 'CONFIG_MISSING' }, 'eski fail-open');
    // o'qish xatosi → yopiq
    moduleGate.resetCache();
    db._failOn.add('config/');
    const m2 = await gate.moduleOpenMap(db, '998900000001', ['intercity'], { geo: { districtId: 'gurlan' } });
    assert.strictEqual(m2.failClosed, 'CONFIG_READ_FAILED');
    assert.strictEqual(m2.open.get('intercity'), false);
    db._failOn.clear();
    // haqiqiy konfig: enforce + tuman override; car_insurance — openWhenUnset (ilova kModulesOpenWhenUnset)
    moduleGate.resetCache();
    db._store.set('config/module_defaults', { enforce: true, modules: { intercity: 'enabled', supermarket: 'hidden', jobs: 'soon' } });
    db._store.set('geo_district_modules/gurlan', { manualModules: ['supermarket'], modules: { supermarket: 'enabled' } });
    const m3 = await gate.moduleOpenMap(db, '998900000001', ['intercity', 'supermarket', 'jobs', 'car_insurance', 'realty'], { geo: { districtId: 'urganch' }, activeDistrictId: 'gurlan' });
    assert.strictEqual(m3.failClosed, null);
    assert.deepStrictEqual(Object.fromEntries(m3.open), { intercity: true, supermarket: true, jobs: false, car_insurance: true, realty: false });
    moduleGate.resetCache();
  });

  // ---------------------------------------------------------- cards
  await check('K1 karta: yaxshi open karta — tozalanadi, state new, modul nishondan', () => {
    const r = cardsLib.sanitizeCard({
      type: 'open', module: 'jobs', title: '  Гурлан → Тошкент\n ', note: 'x'.repeat(500), state: 'done',
      target: { id: 'intercity.search', params: { from: 'Гурлан', to: 'Тошкент', evil: '1' } },
    }, { isModuleOpen: openAll, id: 'c1' });
    assert.ok(r.card, r.error);
    assert.strictEqual(r.card.title, 'Гурлан → Тошкент');
    assert.strictEqual(r.card.state, 'new');
    assert.strictEqual(r.card.module, 'intercity', 'modul nishondan');
    assert.deepStrictEqual(r.card.target, { id: 'intercity.search', params: { from: 'Гурлан', to: 'Тошкент' } }, 'ruxsatsiz param tashlandi');
    assert.ok(r.card.note.length <= cardsLib.TEXT_MAX.note);
  });

  await check('K2 karta: noma\'lum tur/nishon/amal, majburiy param, yopiq modul, kasr summa → tashlanadi', () => {
    const e = (raw, open = openAll) => cardsLib.sanitizeCard(raw, { isModuleOpen: open }).error;
    assert.strictEqual(e({ type: 'carousel', title: 'x', target: { id: 'wallet.home' } }), 'CARD_TYPE_UNKNOWN');
    assert.strictEqual(e({ type: 'open', title: 'x', target: { id: 'SearchingScreen' } }), 'TARGET_UNKNOWN');
    assert.strictEqual(e({ type: 'confirm', title: 'x', action: { id: 'wallet.topup' } }), 'ACTION_UNKNOWN');
    assert.strictEqual(e({ type: 'open', title: 'x', target: { id: 'restaurant.page', params: {} } }), 'TARGET_PARAM_REQUIRED');
    assert.strictEqual(e({ type: 'open', title: 'x', target: { id: 'shop.item', params: { itemId: '../x' } } }), 'TARGET_PARAM_ID');
    assert.strictEqual(e({ type: 'open', title: 'x', target: { id: 'jobs.home', params: { kind: 'hack' } } }), 'TARGET_PARAM_ENUM');
    assert.strictEqual(e({ type: 'open', title: 'x', target: { id: 'intercity.search' } }, (m) => m !== 'intercity'), 'MODULE_CLOSED');
    assert.strictEqual(e({ type: 'open', title: 'x', target: { id: 'wallet.home' }, total: { amount: 10.5 } }), 'AMOUNT_NOT_INT');
    assert.strictEqual(e({ type: 'open', title: 'x', target: { id: 'wallet.home' }, lines: [{ label: 'a', amount: '100' }] }), 'AMOUNT_NOT_INT');
    assert.strictEqual(e({ type: 'open', title: 'x', target: { id: 'wallet.home' }, total: { amount: 1, currency: 'USD' } }), 'CURRENCY');
    assert.strictEqual(e({ type: 'open', title: '', target: { id: 'wallet.home' } }), 'CARD_TITLE_REQUIRED');
    assert.strictEqual(e({ type: 'open', title: 'x' }), 'OPEN_NEEDS_TARGET');
    assert.strictEqual(e({ type: 'confirm', title: 'x' }), 'CONFIRM_NEEDS_ACTION');
    assert.strictEqual(e({ type: 'compare', title: 'x', rows: [{ title: '' }] }), 'ROWS_REQUIRED');
    // modulsiz nishon (wallet.home) — darvozasiz ham o'tadi
    assert.ok(cardsLib.sanitizeCard({ type: 'open', title: 'W', target: { id: 'wallet.home' } }, { isModuleOpen: () => false }).card);
  });

  await check('K3 karta: amal — idemKey serverda ai_<16hex>, payload kimlik/idem kalitlari tashlanadi, expected butun', () => {
    const r = cardsLib.sanitizeCard({
      type: 'confirm', title: 'Банд қилиш',
      action: {
        id: 'intercity.book', idemKey: 'model-made',
        payload: { driverId: 'd1', passengers: 2, pricePerSeat: 120000, idempotencyKey: 'x', userPhone: '998901112233', userName: 'A' },
        expected: { amount: 240000 },
      },
    }, { isModuleOpen: openAll });
    assert.ok(r.card, r.error);
    assert.match(r.card.action.idemKey, C.LIMITS.idemKeyRe);
    assert.notStrictEqual(r.card.action.idemKey, 'model-made');
    assert.deepStrictEqual(r.card.action.payload, { driverId: 'd1', passengers: 2, pricePerSeat: 120000 });
    assert.deepStrictEqual(r.card.action.expected, { amount: 240000 });
    assert.strictEqual(r.card.module, 'intercity');
    const r2 = cardsLib.sanitizeCard({ type: 'confirm', title: 'x', action: { id: 'sm.checkout', expected: { amount: 1.2 } } }, { isModuleOpen: openAll });
    assert.strictEqual(r2.error, 'AMOUNT_NOT_INT');
    const r3 = cardsLib.sanitizeCard({ type: 'confirm', title: 'x', action: { id: 'sm.checkout', payload: { a: 'x'.repeat(2001) } } }, { isModuleOpen: openAll });
    assert.strictEqual(r3.error, 'PAYLOAD_STRING_TOO_LONG');
  });

  await check('K4 karta: ≤4 karta/xabar, ≤8 qator/karta, noto\'g\'ri qator tashlanadi, quote uchun expiresAt majburiy', () => {
    const open = { type: 'open', title: 't', target: { id: 'wallet.home' } };
    const many = cardsLib.sanitizeCards([open, open, open, open, open], { isModuleOpen: openAll });
    assert.strictEqual(many.cards.length, 4);
    assert.deepStrictEqual(many.dropped, [{ index: 4, error: 'TOO_MANY_CARDS' }]);
    assert.deepStrictEqual(many.cards.map((c) => c.id), ['c1', 'c2', 'c3', 'c4']);
    const cont = cardsLib.sanitizeCards([open, open], { isModuleOpen: openAll, startIndex: 3 });
    assert.strictEqual(cont.cards.length, 1, 'xabar bo\'yicha umumiy chegara');
    assert.strictEqual(cont.cards[0].id, 'c4');
    const rows = Array.from({ length: 12 }, (_, i) => ({ id: i === 1 ? 'r1' : `x${i}`, title: `R${i}`, amount: 1000 * i, badge: i === 0 ? 'best' : undefined }));
    rows[2] = { title: 'bad', amount: 1.5 };
    rows[3] = { title: 'closed', target: { id: 'supermarket.home' } };
    const cmp = cardsLib.sanitizeCard({ type: 'compare', title: 'Солиштириш', rows }, { isModuleOpen: (m) => m !== 'supermarket' });
    assert.ok(cmp.card, cmp.error);
    assert.strictEqual(cmp.card.rows.length, 6, '8 tadan 2 tasi yaroqsiz');
    assert.ok(cmp.card.rows.every((r) => r.state === 'new' && C.LIMITS.cardIdRe.test(r.id)));
    assert.strictEqual(new Set(cmp.card.rows.map((r) => r.id)).size, 6, 'qator id noyob');
    const q = cardsLib.sanitizeCards([{ type: 'open', title: 'q', target: { id: 'wallet.home' } }], { isModuleOpen: openAll, requireExpiresAt: true });
    assert.deepStrictEqual(q.dropped.map((d) => d.error), ['EXPIRES_REQUIRED']);
    const q2 = cardsLib.sanitizeCards([{ type: 'open', title: 'q', target: { id: 'wallet.home' }, expiresAt: Date.now() + 60000 }], { isModuleOpen: openAll, requireExpiresAt: true });
    assert.strictEqual(q2.cards.length, 1);
    const q3 = cardsLib.sanitizeCards([{ type: 'open', title: 'q', target: { id: 'wallet.home' }, expiresAt: Date.now() - 1 }], { isModuleOpen: openAll });
    assert.deepStrictEqual(q3.dropped.map((d) => d.error), ['EXPIRES_INVALID']);
  });

  // ---------------------------------------------------------- registry
  await check('R1 reestr: papkadan avto-yuklash, noto\'g\'ri/yiqiladigan fayl o\'tkaziladi, takror id', () => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'ava-ai-tools-'));
    const h = 'async () => ({ data: {} })';
    fs.writeFileSync(path.join(dir, 'a.js'), `module.exports = [
      { id: 'x.good', kind: 'read', level: 1, modules: ['supermarket'], stageMin: 'pilot', description: 'd', parameters: { type: 'object' }, handler: ${h} },
      { id: 'BadId', kind: 'read', level: 1, modules: [], stageMin: 'public', description: 'd', parameters: { type: 'object' }, handler: ${h} },
      { id: 'x.nostage', kind: 'read', level: 1, modules: [], stageMin: 'beta', description: 'd', parameters: { type: 'object' }, handler: ${h} },
    ];`);
    fs.writeFileSync(path.join(dir, 'b.js'), `module.exports = { tools: [
      { id: 'x.good', kind: 'read', level: 1, modules: [], stageMin: 'public', description: 'dup', parameters: { type: 'object' }, handler: ${h} },
      { id: 'y.any', kind: 'quote', level: 1, modules: [], stageMin: 'public', description: 'd', parameters: { type: 'object' }, handler: ${h} },
    ] };`);
    fs.writeFileSync(path.join(dir, 'c.js'), 'throw new Error("boom");');
    fs.writeFileSync(path.join(dir, 'd.txt'), 'ignored');
    const { tools, errors } = registry.loadToolsFrom(dir);
    assert.deepStrictEqual(tools.map((t) => t.id), ['x.good', 'y.any']);
    assert.deepStrictEqual(errors.map((e) => e.errorCode).sort(),
      ['TOOL_DEF_ID', 'TOOL_DEF_STAGE_MIN', 'TOOL_DUPLICATE_ID', 'TOOL_FILE_LOAD_FAILED'].sort());
    // saralash: auditoriya + modul
    const pub = registry.availableTools(tools, { audience: 'public', isModuleOpen: openAll });
    assert.deepStrictEqual(pub.map((t) => t.id), ['y.any'], 'pilot asbobi public\'ga ko\'rinmaydi');
    const pil = registry.availableTools(tools, { audience: 'pilot', isModuleOpen: (m) => m !== 'supermarket' });
    assert.deepStrictEqual(pil.map((t) => t.id), ['y.any'], 'yopiq modul asbobi yo\'q');
    const pil2 = registry.availableTools(tools, { audience: 'internal', isModuleOpen: openAll });
    assert.deepStrictEqual(pil2.map((t) => t.id), ['x.good', 'y.any']);
    const oa = registry.toOpenAiTools(pil2);
    assert.deepStrictEqual(oa.defs.map((d) => d.name), ['x__good', 'y__any']);
    assert.ok(oa.defs.every((d) => d.type === 'function' && d.strict === false && /^[a-zA-Z0-9_-]{1,64}$/.test(d.name)));
    fs.rmSync(dir, { recursive: true, force: true });
  });

  await check('R2 haqiqiy tools/ papkasi: core.js 4 asbobi xatosiz', () => {
    const { tools, errors } = registry.loadToolsFrom(registry.TOOLS_DIR);
    const ids = tools.map((t) => t.id);
    for (const id of ['ava.modules_open', 'ava.open', 'search.catalog', 'my.wallet_balance']) assert.ok(ids.includes(id), id);
    assert.deepStrictEqual(errors.filter((e) => e.file === 'core.js'), []);
  });

  // ---------------------------------------------------------- PII
  await check('P1 PII: telefon/manzil/karta/koordinata modelga bormaydi', () => {
    const out = agent.stripPii({
      name: 'Азиз', phone: '998901234567', userPhone: '+998 90 123 45 67', addressText: 'Гурлан, Мустақиллик 5',
      lat: 41.8, lng: 60.3, cardNumber: '8600123412341234', owner: 998901234567,
      note: 'тел +998 90 123-45-67, карта 8600 1234 5678 9012, нарх 120000',
      items: [{ title: 'Гуруч', price: 62000, customerPhone: '901234567' }],
    });
    assert.deepStrictEqual(Object.keys(out).sort(), ['items', 'name', 'note', 'owner']);
    assert.strictEqual(out.owner, null);
    assert.ok(!/\d{9}/.test(out.note.replace(/\s|-/g, '').replace('120000', '')), out.note);
    assert.ok(out.note.includes('120000'), 'oddiy narx qoladi');
    assert.deepStrictEqual(out.items, [{ title: 'Гуруч', price: 62000 }]);
  });

  // ---------------------------------------------------------- agent loop
  const echoTool = (id, extra = {}) => ({
    id, kind: 'read', level: 1, modules: [], stageMin: 'public', description: id,
    parameters: { type: 'object' }, handler: async (c, args) => ({ data: { args } }), ...extra,
  });

  await check('L1 sikl: function_call → asbob → yakuniy javob; output qaytariladi, call_id juftlanadi, kimlik args tashlanadi', async () => {
    const bodies = [];
    let seenCtxUid = null;
    const tool = echoTool('t.echo', {
      handler: async (c, args) => {
        seenCtxUid = c.uid;
        return { data: { args, phone: '998901112233' }, cards: [{ type: 'open', title: 'Ҳамён', target: { id: 'wallet.home' } }] };
      },
    });
    const callModel = async (body) => {
      bodies.push(JSON.parse(JSON.stringify(body)));
      if (bodies.length === 1) {
        return {
          text: '', webSearches: 0,
          functionCalls: [{ call_id: 'call_1', name: 't__echo', arguments: '{"q":"нон","uid":"998000000000","phone":"1"}' }],
          output: [
            { type: 'reasoning', id: 'rs_1', encrypted_content: 'ENC', summary: [] },
            { type: 'function_call', id: 'fc_1', call_id: 'call_1', name: 't__echo', arguments: '{}' },
          ],
        };
      }
      return { text: 'Тайёр', webSearches: 0, functionCalls: [], output: [] };
    };
    const ctx = { uid: '998900000001', now: Date.now(), lang: 'uz_Cyrl' };
    const r = await agent.runAgentLoop({
      callModel, baseBody: { model: 'm', instructions: 'i', store: false }, input: [{ role: 'user', content: 'салом' }],
      tools: [tool], ctx, isModuleOpen: openAll,
    });
    assert.strictEqual(r.text, 'Тайёр');
    assert.strictEqual(r.rounds, 2);
    assert.strictEqual(r.toolCalls, 1);
    assert.deepStrictEqual(r.toolIds, ['t.echo']);
    assert.strictEqual(r.cards.length, 1);
    assert.strictEqual(seenCtxUid, '998900000001', 'kimlik faqat ctx\'dan');
    assert.strictEqual(bodies[0].tool_choice, 'auto');
    assert.strictEqual(bodies[0].tools[0].name, 't__echo');
    const in2 = bodies[1].input;
    assert.deepStrictEqual(in2.slice(1, 3).map((x) => x.type), ['reasoning', 'function_call'], 'output qaytarildi (reasoning ham)');
    assert.strictEqual(in2[1].encrypted_content, 'ENC');
    const fco = in2[3];
    assert.strictEqual(fco.type, 'function_call_output');
    assert.strictEqual(fco.call_id, 'call_1');
    const parsed = JSON.parse(fco.output);
    assert.deepStrictEqual(parsed.data.args, { q: 'нон' }, 'uid/phone args\'dan tashlandi');
    assert.ok(!('phone' in parsed.data), 'PII olib tashlandi');
    assert.deepStrictEqual(parsed.cardsShown, [{ id: 'c1', type: 'open', title: 'Ҳамён' }]);
  });

  await check('L2 sikl chegaralari: ≤3 aylanish, ≤5 asbob chaqiruvi, oxirgi aylanishda tool_choice none', async () => {
    const bodies = [];
    let executed = 0;
    const tool = echoTool('t.echo', { handler: async () => { executed += 1; return { data: { n: executed } }; } });
    const callModel = async (body) => {
      bodies.push(body);
      const calls = Array.from({ length: 3 }, (_, i) => ({ call_id: `c${bodies.length}_${i}`, name: 't__echo', arguments: '{}' }));
      return { text: bodies.length === 3 ? 'oxiri' : '', functionCalls: calls, output: calls.map((c) => ({ type: 'function_call', ...c })) };
    };
    const r = await agent.runAgentLoop({
      callModel, baseBody: { model: 'm' }, input: [], tools: [tool], ctx: { uid: 'u', now: Date.now() }, isModuleOpen: openAll,
    });
    assert.strictEqual(r.rounds, 3);
    assert.strictEqual(executed, 5, 'faqat 5 ta bajarildi');
    assert.strictEqual(r.toolCalls, 5);
    assert.deepStrictEqual(bodies.map((b) => b.tool_choice), ['auto', 'auto', 'none']);
    const outs = bodies[2].input.filter((x) => x.type === 'function_call_output');
    assert.strictEqual(outs.length, 6, 'har function_call\'ga output (limitdan ortig\'iga xato)');
    assert.strictEqual(JSON.parse(outs[5].output).error, 'TOOL_CALL_LIMIT');
    assert.strictEqual(r.text, 'oxiri');
  });

  await check('L3 sikl: asbob xatosi/noma\'lum asbob/buzuq args — tuzilmali xato, navbat yiqilmaydi', async () => {
    const outputs = [];
    const bad = echoTool('t.bad', { handler: async () => { throw Object.assign(new Error('x'), { code: 'SOURCE_DOWN' }); } });
    const crash = echoTool('t.crash', { handler: async () => { throw new TypeError('undefined is not a function'); } });
    let n = 0;
    const callModel = async (body) => {
      n += 1;
      if (n === 1) {
        const calls = [
          { call_id: 'a', name: 't__bad', arguments: '{}' },
          { call_id: 'b', name: 't__crash', arguments: '{}' },
          { call_id: 'c', name: 'nope', arguments: '{}' },
          { call_id: 'd', name: 't__bad', arguments: '{oops' },
        ];
        return { text: '', functionCalls: calls, output: [] };
      }
      outputs.push(...body.input.filter((x) => x.type === 'function_call_output').map((x) => JSON.parse(x.output).error));
      return { text: 'кечирасиз', functionCalls: [], output: [] };
    };
    const r = await agent.runAgentLoop({ callModel, baseBody: {}, input: [], tools: [bad, crash], ctx: { now: Date.now() }, isModuleOpen: openAll });
    assert.strictEqual(r.text, 'кечирасиз');
    assert.deepStrictEqual(outputs, ['SOURCE_DOWN', 'TOOL_FAILED', 'UNKNOWN_TOOL', 'BAD_ARGUMENTS']);
  });

  await check('L4 sikl: navbat muddati tugasa yangi aylanish boshlanmaydi', async () => {
    let calls = 0;
    const r = await agent.runAgentLoop({
      callModel: async () => { calls += 1; return { text: 'x', functionCalls: [], output: [] }; },
      baseBody: {}, input: [], tools: [], ctx: { now: Date.now() }, isModuleOpen: openAll, deadlineMs: Date.now() + 1000,
    });
    assert.deepStrictEqual([calls, r.rounds, r.stoppedBy, r.text], [0, 0, 'deadline', '']);
  });

  // ---------------------------------------------------------- core tools
  const toolById = Object.fromEntries(coreTools.map((t) => [t.id, t]));
  await check('T1 ava.modules_open / ava.open: ochiq xizmatlar, id manbasi (ID_NOT_FROM_TOOLS), yopiq modul', async () => {
    const open = new Set(['intercity', 'supermarket', 'farm_market']);
    const ctx = { lang: 'ru', isModuleOpen: (m) => open.has(m), seenIds: new Set(), districtId: 'gurlan' };
    const mo = await toolById['ava.modules_open'].handler(ctx, {});
    assert.deepStrictEqual(mo.data.services.map((s) => s.id), ['intercity', 'supermarket', 'farm_market']);
    assert.strictEqual(mo.data.services[0].name, 'Междугороднее такси');
    assert.deepStrictEqual(mo.data.services[2].target, { id: 'market.home', params: { marketId: 'farm' } });
    const o = await toolById['ava.open'].handler(ctx, { target: 'intercity.search', params: { from: 'Гурлан', to: 'Тошкент', x: 'y' } });
    assert.deepStrictEqual(o.cards[0].target, { id: 'intercity.search', params: { from: 'Гурлан', to: 'Тошкент' } });
    assert.strictEqual(o.cards[0].title, 'Междугороднее такси');
    await assert.rejects(toolById['ava.open'].handler(ctx, { target: 'order.supermarket', params: { orderId: 'o123' } }), (e) => e.code === 'ID_NOT_FROM_TOOLS');
    ctx.seenIds.add('o123');
    const o2 = await toolById['ava.open'].handler(ctx, { target: 'order.supermarket', params: { orderId: 'o123' } });
    assert.strictEqual(o2.cards[0].target.params.orderId, 'o123');
    await assert.rejects(toolById['ava.open'].handler(ctx, { target: 'local_taxi.home' }), (e) => e.code === 'MODULE_CLOSED');
    await assert.rejects(toolById['ava.open'].handler(ctx, { target: 'SearchingScreen' }), (e) => e.code === 'TARGET_UNKNOWN');
    const w = await toolById['ava.open'].handler(ctx, { target: 'wallet.home' });
    assert.strictEqual(w.cards[0].title, 'Кошелёк');
  });
  await check('T1b Тилла бозори (2026-12-18): модул ёпиқ — рўйхатда йўқ; очиқ — «Тилла бозори» + market.home {marketId: gold}; карточка сарлавҳаси', async () => {
    const closed = await toolById['ava.modules_open'].handler({ lang: 'uz_Cyrl', isModuleOpen: () => false, seenIds: new Set() }, {});
    assert.ok(!closed.data.services.some((s) => s.id === 'gold_market'));
    const ctx = { lang: 'uz_Latn', isModuleOpen: (m) => m === 'gold_market', seenIds: new Set(), districtId: 'gurlan' };
    const mo = await toolById['ava.modules_open'].handler(ctx, {});
    assert.deepStrictEqual(mo.data.services, [{ id: 'gold_market', name: 'Tilla bozori', target: { id: 'market.home', params: { marketId: 'gold' } } }]);
    ctx.seenIds.add('gold');
    const o = await toolById['ava.open'].handler({ ...ctx, lang: 'ru' }, { target: 'market.home', params: { marketId: 'gold' } });
    assert.strictEqual(o.cards[0].title, 'Рынок золота');
  });

  await check('T2 search.catalog: active + array-contains-any, yopiq modul va telefon chiqmaydi, nishonlar', async () => {
    const db = makeDb();
    const put = (id, e) => db._store.set(`search_index/${id}`, { active: true, priorityBoost: 0, ...e });
    put('shop_item_i1', { type: 'shop_item', moduleId: 'cheap_products_home', sourceId: 'i1', title: 'Гуруч лазер', price: 62000, searchTokens: ['гуруч', 'guruch', 'лазер'], target: { ownerPhone: '998901112233', businessId: '' } });
    put('restaurant_r1', { type: 'restaurant', moduleId: 'restaurants', sourceId: 'r1', title: 'Палов маркази', searchTokens: ['палов', 'palov', 'гуруч'] });
    put('job_j1', { type: 'job', moduleId: 'jobs', sourceId: 'j1', title: 'Гуруч сотувчи керак', searchTokens: ['гуруч'], active: false });
    put('service_intercity', { type: 'service', moduleId: 'intercity', sourceId: 'intercity', title: 'Шаҳарлараро такси', searchTokens: ['такси'] });
    put('shop_998901112233', { type: 'shop', moduleId: 'cheap_products_home', sourceId: '998901112233', title: 'Гуруч дўкони', searchTokens: ['гуруч'], target: { ownerPhone: '998901112233' } });
    const ctx = { db, lang: 'uz_Cyrl', isModuleOpen: (m) => m !== 'restaurants' };
    const r = await toolById['search.catalog'].handler(ctx, { query: 'Guruch' });
    const titles = r.data.results.map((x) => x.title);
    assert.ok(titles.includes('Гуруч лазер'));
    assert.ok(!titles.includes('Палов маркази'), 'yopiq modul');
    assert.ok(!titles.includes('Гуруч сотувчи керак'), 'nofaol');
    const item = r.data.results.find((x) => x.title === 'Гуруч лазер');
    assert.deepStrictEqual(item.target, { id: 'shop.item', params: { itemId: 'i1' } });
    assert.strictEqual(item.price, 62000);
    const shop = r.data.results.find((x) => x.type === 'shop');
    assert.deepStrictEqual(shop.target, { id: 'aralash.home', params: { query: 'Гуруч дўкони' } });
    assert.ok(!JSON.stringify(r).includes('998901112233'), 'telefon yo\'q');
    await assert.rejects(toolById['search.catalog'].handler(ctx, { query: 'a' }), (e) => e.code === 'QUERY_TOO_SHORT');
  });

  await check('T3 my.wallet_balance: faqat ctx.uid hujjatidan, butun sonlar, karta wallet.home', async () => {
    const db = makeDb();
    db._store.set('users/998900000001', { bonusBalance: 150000, incentiveBalance: 20000, phone: '998900000001', addressText: 'x' });
    const lp = 'users/998900000001/wallet_ledger';
    // Тошкент куни: 2026-12-14 20:30Z = 2026-12-15 01:30 (UTC+5)
    db._store.set(`${lp}/w1`, { type: 'purchase_debit', amount: -25000, module: 'assistant', refType: 'assistant_package', refId: 'd10',
      meta: { note: 'тел 998901112233' }, createdAt: new FakeTs(Date.UTC(2026, 11, 14, 20, 30)), createdBy: '998900000001' });
    db._store.set(`${lp}/w2`, { type: 'transfer_out', amount: 5000, debitCredit: 'debit', refId: '998907776655', note: 'Алига',
      createdAt: new FakeTs(Date.UTC(2026, 11, 13, 10, 0)) });
    db._store.set(`${lp}/w3`, { type: 'weird type!', amount: 1.5, refType: 'x y', createdAt: new FakeTs(Date.UTC(2026, 11, 10, 10, 0)) });
    for (let i = 0; i < 12; i += 1) db._store.set(`${lp}/old${i}`, { type: 'topup', amount: 1000, createdAt: new FakeTs(Date.UTC(2026, 0, 1) + i) });
    const r = await toolById['my.wallet_balance'].handler({ db, uid: '998900000001', lang: 'uz_Cyrl' }, { uid: '998900000002' });
    assert.deepStrictEqual(
      { bonusBalance: r.data.bonusBalance, incentiveBalance: r.data.incentiveBalance, currency: r.data.currency },
      { bonusBalance: 150000, incentiveBalance: 20000, currency: 'UZS' });
    assert.strictEqual(r.data.recent.length, 10, '≤10 qator');
    assert.deepStrictEqual(r.data.recent.slice(0, 3), [
      { type: 'purchase_debit', amount: -25000, day: '2026-12-15', module: 'assistant', refType: 'assistant_package' },
      { type: 'transfer_out', amount: 5000, day: '2026-12-13', debitCredit: 'debit' },
      { type: 'other', amount: null, day: '2026-12-10' },
    ]);
    const s0 = JSON.stringify(r.data);
    assert.ok(!s0.includes('998907776655') && !s0.includes('998901112233') && !s0.includes('Алига') && !s0.includes('d10'), 'PII/refId yo\'q');
    assert.ok(!('recentUnavailable' in r.data));
    // tarix o'qilmasa — balans baribir qaytadi
    db._failOn.add(`${lp}`);
    const r2 = await toolById['my.wallet_balance'].handler({ db, uid: '998900000001', lang: 'uz_Cyrl' }, {});
    assert.deepStrictEqual([r2.data.bonusBalance, r2.data.recent, r2.data.recentUnavailable], [150000, [], true]);
    db._failOn.clear();
    const s = cardsLib.sanitizeCards(r.cards, { isModuleOpen: () => false });
    assert.strictEqual(s.cards.length, 1);
    assert.deepStrictEqual(s.cards[0].lines.map((l) => l.amount), [150000, 20000]);
    assert.strictEqual(s.cards[0].lines[0].value, '150 000 сўм');
  });

  // ---------------------------------------------------------- request parse / history / memory helpers
  await check('H1 so\'rov maydonlari: cardsVersion/lang/context tekshiruvi', () => {
    assert.deepStrictEqual(parseAgentRequest({ text: 'x' }), {
      cardsVersion: 0, wantsCards: false, lang: 'uz_Cyrl', context: { module: null, subject: null, activeDistrictId: null },
    });
    const p = parseAgentRequest({ cardsVersion: 1, lang: 'ru', context: { module: 'supermarket', subject: ` a\nb ${'z'.repeat(200)}`, activeDistrictId: 'gurlan' } });
    assert.strictEqual(p.wantsCards, true);
    assert.strictEqual(p.lang, 'ru');
    assert.strictEqual(p.context.module, 'supermarket');
    assert.ok(p.context.subject.length <= 80 && !p.context.subject.includes('\n'));
    assert.strictEqual(p.context.activeDistrictId, 'gurlan');
    const bad = parseAgentRequest({ cardsVersion: '1', lang: 'en', context: { module: 'Bad Module', activeDistrictId: '../x' } });
    assert.deepStrictEqual([bad.wantsCards, bad.lang, bad.context.module, bad.context.activeDistrictId], [false, 'uz_Cyrl', null, null]);
    assert.strictEqual(parseAgentRequest({ cardsVersion: 1.5 }).wantsCards, false);
  });

  await check('H2 tarix: karta holati belgisi (payloadsiz); xotira matni kartasiz; expiresAt/legacy', () => {
    const hist = [
      { role: 'user', text: 'салом' },
      { role: 'assistant', text: 'мана', cards: [{ id: 'c1', title: 'Ҳамён', state: 'done', action: { payload: { secret: 1 } } }] },
    ];
    const inp = historyToInput(hist, true);
    assert.strictEqual(inp[1].content, 'мана\n[карточка: Ҳамён — done]');
    assert.ok(!inp[1].content.includes('secret'));
    assert.strictEqual(historyToInput(hist, false)[1].content, 'мана');
    const tr = memoryTranscript(hist);
    assert.ok(!tr.includes('карточка') && !tr.includes('secret') && !tr.includes('Ҳамён'), tr);
    const now = Date.now();
    assert.strictEqual(memoryFactAlive({ expiresAt: new FakeTs(now + 1000) }, now), true);
    assert.strictEqual(memoryFactAlive({ expiresAt: new FakeTs(now - 1) }, now), false);
    assert.strictEqual(memoryFactAlive({ createdAt: new FakeTs(now - 181 * 86400000) }, now), false, 'legacy 180 kun');
    assert.strictEqual(memoryFactAlive({ createdAt: new FakeTs(now - 10 * 86400000) }, now), true);
  });

  // ---------------------------------------------------------- assistantChat integration
  const UID = '998900000001';
  const OTHER = '998900000002';
  const handlers = {};
  const db = makeDb();
  attachAssistant(handlers, { functions: functionsApi, db, admin, callerPhone, canonicalUid, settlementLedger });
  process.env.OPENAI_API_KEY = 'sk-test';
  db._store.set(`users/${UID}`, { phone: UID, bonusBalance: 50000, districtId: 'gurlan' });
  db._store.set(`users/${OTHER}`, { phone: OTHER, bonusBalance: 0, districtId: 'urganch' });
  db._store.set('config/module_defaults', { enforce: true, modules: { intercity: 'enabled', supermarket: 'enabled', local_taxi: 'hidden' } });

  let fetchBodies = [];
  let script = null; // (body, n) → output json
  global.fetch = async (url, opts) => {
    const body = JSON.parse(opts.body);
    fetchBodies.push(body);
    const json = script(body, fetchBodies.length);
    return { ok: true, status: 200, json: async () => json };
  };
  const textOut = (text, usage = { input_tokens: 100, output_tokens: 10 }) => ({
    output: [{ type: 'message', content: [{ type: 'output_text', text }] }], usage,
  });

  await check('I0 Q23: assistantChat runWith maxInstances 10; status.agent (off)', async () => {
    const chatOpts = runWithOpts.find((o) => o.secrets && o.timeoutSeconds === 120);
    assert.strictEqual(chatOpts.maxInstances, 10);
    db._store.set('settings/assistant', {});
    const st = await handlers.assistantGetStatus({}, callCtx(UID));
    assert.deepStrictEqual(st.agent, { enabled: false, stage: 'off' });
  });

  await check('I1 cardsVersion=1, lekin bosqich off → oddiy yo\'l: asbobsiz so\'rov, cards [] javobda', async () => {
    moduleGate.resetCache();
    db._store.set('settings/assistant', { freeDailyLimit: 50 });
    fetchBodies = [];
    script = () => textOut('Салом');
    const r = await handlers.assistantChat({ text: 'салом', cardsVersion: 1, lang: 'uz_Cyrl' }, callCtx(UID));
    assert.strictEqual(fetchBodies.length, 1);
    assert.strictEqual(fetchBodies[0].tools, undefined);
    assert.ok(!fetchBodies[0].instructions.includes('АГЕНТ РЕЖИМИ'));
    assert.deepStrictEqual(r.cards, []);
    assert.strictEqual(r.cardsVersion, 1);
    assert.deepStrictEqual(r.status.agent, { enabled: false, stage: 'off' });
  });

  let agentConvId = null;
  let agentMsgId = null;
  await check('I2 agent (internal tester): function_call ava__open → karta, xabarda saqlanadi, 1 xabar hisoblanadi, tokenlar budjetga', async () => {
    moduleGate.resetCache();
    db._store.set('settings/assistant', { freeDailyLimit: 50, agentStage: 'internal', agentTesterIds: [UID] });
    const day = tashkentDayKey();
    const usedBefore = (db._store.get(`users/${UID}/assistant_usage/${day}`) || {}).messages || 0;
    const budgetBefore = (db._store.get(`assistant_budget/${day}`) || {}).costMicroUsd || 0;
    fetchBodies = [];
    script = (body, n) => {
      if (n === 1) {
        return {
          output: [
            { type: 'reasoning', id: 'rs_1', encrypted_content: 'ENC', summary: [] },
            { type: 'function_call', id: 'fc_1', call_id: 'call_1', name: 'ava__open',
              arguments: JSON.stringify({ target: 'intercity.search', params: { from: 'Гурлан', to: 'Тошкент' }, uid: OTHER }) },
          ],
          usage: { input_tokens: 1000, input_tokens_details: { cached_tokens: 400 }, output_tokens: 50 },
        };
      }
      return textOut('Гурлан → Тошкент йўналишини очиш учун карточка тайёр.', { input_tokens: 1200, output_tokens: 30 });
    };
    const r = await handlers.assistantChat({
      text: 'Эртага Тошкентга кетишим керак', cardsVersion: 1, lang: 'uz_Cyrl',
      context: { module: 'intercity', subject: 'йўналиш', activeDistrictId: 'gurlan' },
    }, callCtx(UID));
    assert.strictEqual(fetchBodies.length, 2);
    const b1 = fetchBodies[0];
    assert.ok(b1.instructions.includes('АГЕНТ РЕЖИМИ'), 'agent prompt');
    assert.ok(b1.instructions.includes('Шаҳарлараро такси') && !b1.instructions.includes('Маҳаллий такси;'), 'ochiq xizmatlar ro\'yxati');
    assert.ok(b1.instructions.includes('«Шаҳарлараро такси» бўлимидан'), 'kontekst');
    assert.strictEqual(b1.store, false);
    assert.deepStrictEqual(b1.include, ['reasoning.encrypted_content']);
    assert.ok(b1.tools.some((t) => t.name === 'ava__open') && b1.tools.every((t) => t.type === 'function'));
    assert.ok(fetchBodies[1].input.some((x) => x.type === 'function_call_output' && x.call_id === 'call_1'));
    assert.strictEqual(r.cards.length, 1);
    assert.deepStrictEqual(r.cards[0].target, { id: 'intercity.search', params: { from: 'Гурлан', to: 'Тошкент' } });
    assert.strictEqual(r.cards[0].state, 'new');
    assert.deepStrictEqual(r.status.agent, { enabled: true, stage: 'internal' });
    const msg = db._store.get(`users/${UID}/assistant_conversations/${r.conversationId}/assistant_messages/${r.messageId}`);
    assert.strictEqual(msg.cardsVersion, 1);
    assert.deepStrictEqual(msg.cards, r.cards);
    const usage = db._store.get(`users/${UID}/assistant_usage/${day}`);
    assert.strictEqual(usage.messages, usedBefore + 1, '1 xabar (2 aylanish)');
    assert.strictEqual(usage.toolCalls, 1);
    // narx: (600*1 + 400*0.05 + 50*5)=870 → +1200 + 150 = 1350 → 2220
    const bud = db._store.get(`assistant_budget/${day}`);
    assert.strictEqual(bud.costMicroUsd - budgetBefore, 870 + 1350);
    const line = logs.map((l) => { try { return JSON.parse(l); } catch (_) { return null; } })
      .filter((x) => x && x.action === 'assistantChat' && x.mode === 'agent').pop();
    assert.deepStrictEqual([line.tools, line.rounds, line.result, line.costMicroUsd], [['ava.open'], 2, 'ok', 2220]);
    assert.ok(line.uidHash && !JSON.stringify(line).includes(UID), 'logda telefon yo\'q');
    agentConvId = r.conversationId;
    agentMsgId = r.messageId;
  });

  await check('I3 agent bosqichi bor, lekin tester emas → oddiy yo\'l', async () => {
    fetchBodies = [];
    script = () => textOut('ok');
    const r = await handlers.assistantChat({ text: 'салом', cardsVersion: 1 }, callCtx(OTHER));
    assert.strictEqual(fetchBodies[0].tools, undefined);
    assert.deepStrictEqual(r.status.agent, { enabled: false, stage: 'internal' });
  });

  await check('I4 budjet oshgan → asboblar yo\'q (oddiy chat davom etadi)', async () => {
    moduleGate.resetCache();
    db._store.set('settings/assistant', { freeDailyLimit: 50, agentStage: 'public', dailyBudgetUsd: 0.000001 });
    fetchBodies = [];
    script = () => textOut('oddiy');
    const r = await handlers.assistantChat({ text: 'салом', cardsVersion: 1 }, callCtx(UID));
    assert.strictEqual(fetchBodies[0].tools, undefined, 'budjet → asbobsiz');
    assert.strictEqual(r.reply, 'oddiy');
    assert.deepStrictEqual(r.cards, []);
    const line = logs.map((l) => { try { return JSON.parse(l); } catch (_) { return null; } })
      .filter((x) => x && x.action === 'assistantChat').pop();
    assert.strictEqual(line.errorCode, 'AI_BUDGET_EXCEEDED');
  });

  await check('I5 fail-closed: module_defaults yo\'q → modulli nishon kartasi rad (MODULE_CLOSED), xizmatlar ro\'yxati bo\'sh', async () => {
    moduleGate.resetCache();
    const saved = db._store.get('config/module_defaults');
    db._store.delete('config/module_defaults');
    db._store.set('settings/assistant', { freeDailyLimit: 50, agentStage: 'public' });
    fetchBodies = [];
    let toolOut = null;
    script = (body, n) => {
      if (n === 1) {
        return { output: [{ type: 'function_call', id: 'fc', call_id: 'k1', name: 'ava__open', arguments: '{"target":"intercity.search"}' }], usage: {} };
      }
      toolOut = JSON.parse(body.input.find((x) => x.type === 'function_call_output').output);
      return textOut('ёпиқ');
    };
    const r = await handlers.assistantChat({ text: 'такси', cardsVersion: 1 }, callCtx(UID));
    assert.strictEqual(toolOut.error, 'MODULE_CLOSED');
    assert.deepStrictEqual(r.cards, []);
    assert.ok(fetchBodies[0].instructions.includes('рўйхатни ҳозир аниқлаб бўлмади'));
    db._store.set('config/module_defaults', saved);
    moduleGate.resetCache();
  });

  await check('I6 OpenAI xatosi agent yo\'lida → xabar qaytariladi (refund), sarf yoziladi', async () => {
    moduleGate.resetCache();
    const day = tashkentDayKey();
    const before = db._store.get(`users/${UID}/assistant_usage/${day}`).messages;
    const budBefore = db._store.get(`assistant_budget/${day}`).calls;
    let n = 0;
    global.fetch = async (url, opts) => {
      n += 1;
      if (n === 1) {
        return { ok: true, status: 200, json: async () => ({ output: [{ type: 'function_call', call_id: 'z', name: 'ava__modules_open', arguments: '{}' }], usage: { input_tokens: 10, output_tokens: 1 } }) };
      }
      return { ok: false, status: 500, json: async () => ({ error: { message: 'boom' } }) };
    };
    await expectError(handlers.assistantChat({ text: 'x', cardsVersion: 1 }, callCtx(UID)), 'unavailable', 'upstream_error');
    assert.strictEqual(db._store.get(`users/${UID}/assistant_usage/${day}`).messages, before, 'refund');
    assert.strictEqual(db._store.get(`assistant_budget/${day}`).calls, budBefore + 1, 'to\'langan chaqiruv hisobda');
    global.fetch = async (url, opts) => {
      const body = JSON.parse(opts.body);
      fetchBodies.push(body);
      return { ok: true, status: 200, json: async () => script(body, fetchBodies.length) };
    };
  });

  // ---------------------------------------------------------- assistantCardResult
  await check('C1 assistantCardResult: o\'tishlar, idempotentlik, egalik, refId tekshiruvi', async () => {
    const base = { conversationId: agentConvId, messageId: agentMsgId, cardId: 'c1' };
    await expectError(handlers.assistantCardResult({ ...base, result: 'done' }, {}), 'unauthenticated');
    await expectError(handlers.assistantCardResult({ ...base, result: 'maybe' }, callCtx(UID)), 'invalid-argument', 'result');
    await expectError(handlers.assistantCardResult({ ...base, result: 'done', refId: 'bad id!' }, callCtx(UID)), 'invalid-argument', 'refId');
    await expectError(handlers.assistantCardResult({ ...base, cardId: 'C-1', result: 'done' }, callCtx(UID)), 'invalid-argument', 'cardId');
    await expectError(handlers.assistantCardResult({ ...base, cardId: 'c9', result: 'done' }, callCtx(UID)), 'not-found', 'card_not_found');
    // boshqa foydalanuvchi — o'z yo'lida hujjat yo'q
    await expectError(handlers.assistantCardResult({ ...base, result: 'done' }, callCtx(OTHER)), 'not-found', 'message_not_found');
    const p = `users/${UID}/assistant_conversations/${agentConvId}/assistant_messages/${agentMsgId}`;
    let r = await handlers.assistantCardResult({ ...base, result: 'failed', errorCode: 'price_changed' }, callCtx(UID));
    assert.deepStrictEqual(r, { ok: true, state: 'failed' });
    assert.strictEqual(db._store.get(p).cards[0].errorCode, 'price_changed');
    r = await handlers.assistantCardResult({ ...base, result: 'failed' }, callCtx(UID));
    assert.deepStrictEqual(r, { ok: true, state: 'failed' }, 'takror no-op');
    r = await handlers.assistantCardResult({ ...base, result: 'cancelled' }, callCtx(UID));
    assert.deepStrictEqual(r, { ok: false, state: 'failed' }, 'failed → cancelled mumkin emas');
    r = await handlers.assistantCardResult({ ...base, result: 'done', refId: 'bk_123' }, callCtx(UID));
    assert.deepStrictEqual(r, { ok: true, state: 'done' }, 'failed → done');
    const card = db._store.get(p).cards[0];
    assert.strictEqual(card.refId, 'bk_123');
    assert.ok(!('errorCode' in card));
    r = await handlers.assistantCardResult({ ...base, result: 'done', refId: 'other' }, callCtx(UID));
    assert.deepStrictEqual(r, { ok: true, state: 'done' });
    assert.strictEqual(db._store.get(p).cards[0].refId, 'bk_123', 'takror refId\'ni o\'zgartirmaydi');
    r = await handlers.assistantCardResult({ ...base, result: 'failed' }, callCtx(UID));
    assert.deepStrictEqual(r, { ok: false, state: 'done' }, 'done — yakuniy');
    // qator darajasi
    const doc = db._store.get(p);
    doc.cards.push({ id: 'c2', type: 'status', title: 's', state: 'new', rows: [{ id: 'r1', title: 'a', state: 'new' }, { id: 'r2', title: 'b', state: 'new' }] });
    db._store.set(p, doc);
    r = await handlers.assistantCardResult({ ...base, cardId: 'c2', rowId: 'r2', result: 'cancelled' }, callCtx(UID));
    assert.deepStrictEqual(r, { ok: true, state: 'cancelled' });
    const c2 = db._store.get(p).cards[1];
    assert.deepStrictEqual([c2.state, c2.rows[0].state, c2.rows[1].state], ['new', 'new', 'cancelled']);
    // cancelled → done (lid 2026-12-15: prefill checkout'dan chiqib, keyin shu kartadan yakunlash)
    r = await handlers.assistantCardResult({ ...base, cardId: 'c2', rowId: 'r2', result: 'done', refId: 'ord_9' }, callCtx(UID));
    assert.deepStrictEqual(r, { ok: true, state: 'done' });
    assert.strictEqual(db._store.get(p).cards[1].rows[1].refId, 'ord_9');
    r = await handlers.assistantCardResult({ ...base, cardId: 'c2', rowId: 'r2', result: 'cancelled' }, callCtx(UID));
    assert.deepStrictEqual(r, { ok: false, state: 'done' }, 'done → cancelled mumkin emas');
    r = await handlers.assistantCardResult({ ...base, cardId: 'c2', rowId: 'r1', result: 'cancelled' }, callCtx(UID));
    assert.deepStrictEqual(r, { ok: true, state: 'cancelled' });
    r = await handlers.assistantCardResult({ ...base, cardId: 'c2', rowId: 'r1', result: 'failed' }, callCtx(UID));
    assert.deepStrictEqual(r, { ok: false, state: 'cancelled' }, 'cancelled → failed mumkin emas');
    await expectError(handlers.assistantCardResult({ ...base, cardId: 'c2', rowId: 'r9', result: 'done' }, callCtx(UID)), 'not-found', 'row_not_found');
  });

  // ---------------------------------------------------------- memory + background tokens
  await check('M1 trigger: har 5-xabarda xotira, fakt expiresAt = +180 kun, fon tokenlari usage + budjetga', async () => {
    db._store.set('settings/assistant', {}); // standart: memoryEveryNMessages = 5
    const pattern = Object.keys(triggers)[0];
    const conv = 'mconv';
    const msgPath = (id) => `users/${UID}/assistant_conversations/${conv}/assistant_messages/${id}`;
    db._store.set(msgPath('u1'), { role: 'user', text: 'Исмим Азиз, Урганчда яшайман', createdAt: new FakeTs(1) });
    db._store.set(msgPath('a1'), { role: 'assistant', text: 'Танишганимдан хурсандман', createdAt: new FakeTs(2), cards: [{ id: 'c1', title: 'СИРЛИ', action: { payload: { x: 'PAYLOAD' } } }] });
    const memInputs = [];
    global.fetch = async (url, opts) => {
      const body = JSON.parse(opts.body);
      if (body.max_output_tokens === 300) memInputs.push(body.input);
      const text = body.max_output_tokens === 300 ? '{"facts": ["Исми Азиз"]}' : 'Танишув';
      return { ok: true, status: 200, json: async () => textOut(text, { input_tokens: 200, output_tokens: 20 }) };
    };
    const day = tashkentDayKey();
    const u0 = { ...(db._store.get(`users/${UID}/assistant_usage/${day}`) || {}) };
    const b0 = { ...(db._store.get(`assistant_budget/${day}`) || {}) };
    await triggers[pattern]({ data: () => ({ role: 'assistant', userMessageCount: 3, needsTitle: false }) }, { params: { uid: UID, convId: conv } });
    assert.strictEqual(memInputs.length, 0, '3-xabarda xotira yo\'q');
    await triggers[pattern]({ data: () => ({ role: 'assistant', userMessageCount: 5, needsTitle: true }) }, { params: { uid: UID, convId: conv } });
    assert.strictEqual(memInputs.length, 1, '5-xabarda xotira');
    assert.ok(!memInputs[0].includes('PAYLOAD') && !memInputs[0].includes('СИРЛИ'), 'karta xotira matniga tushmaydi');
    const facts = [...db._store.entries()].filter(([k]) => k.startsWith(`users/${UID}/assistant_memory/`)).map(([, v]) => v);
    assert.strictEqual(facts.length, 1);
    const exp = facts[0].expiresAt.toMillis();
    assert.ok(Math.abs(exp - (Date.now() + 180 * 86400000)) < 60000, '180 kun');
    const u1 = db._store.get(`users/${UID}/assistant_usage/${day}`);
    const b1 = db._store.get(`assistant_budget/${day}`);
    // 2 chaqiruv (sarlavha + xotira), luna: 200*0.1 + 20*0.5 = 30 mikro har biri
    assert.strictEqual(u1.inputTokens - (u0.inputTokens || 0), 400);
    assert.strictEqual(u1.outputTokens - (u0.outputTokens || 0), 40);
    assert.strictEqual(b1.calls - (b0.calls || 0), 2);
    assert.strictEqual(b1.costMicroUsd - (b0.costMicroUsd || 0), 60);
    assert.strictEqual(u1.messages, u0.messages, 'fon chaqiruvi xabar hisobiga kirmaydi');
  });

  await check('M2 eskirgan xotira fakti prompt\'ga kirmaydi', async () => {
    db._store.set(`users/${UID}/assistant_memory/old`, { text: 'ESKI FAKT', createdAt: new FakeTs(Date.now() - 200 * 86400000) });
    db._store.set(`users/${UID}/assistant_memory/exp`, { text: 'MUDDATI OTGAN', createdAt: new FakeTs(Date.now() - 1000), expiresAt: new FakeTs(Date.now() - 1) });
    db._store.set('settings/assistant', { freeDailyLimit: 100 });
    const bodies = [];
    global.fetch = async (url, opts) => {
      bodies.push(JSON.parse(opts.body));
      return { ok: true, status: 200, json: async () => textOut('ok') };
    };
    await handlers.assistantChat({ text: 'мен кимман' }, callCtx(UID));
    assert.ok(bodies[0].instructions.includes('Исми Азиз'));
    assert.ok(!bodies[0].instructions.includes('ESKI FAKT') && !bodies[0].instructions.includes('MUDDATI OTGAN'));
  });

  await check('X1 i18n: til normallash va modul nomlari', () => {
    assert.strictEqual(i18n.normLang('xx'), 'uz_Cyrl');
    assert.strictEqual(i18n.moduleName('supermarket', 'uz_Latn'), 'AVA Supermarket');
    assert.strictEqual(i18n.moduleName('nope', 'ru'), null);
    assert.strictEqual(i18n.formatAmount(1250000), '1 250 000');
    for (const t of Object.values(C.TARGETS)) {
      // chatgpt — shu chatning o'zi (price_search.home sarlavhasi alohida satr)
      if (t.module && t.module !== 'chatgpt') assert.ok(i18n.MODULE_NAMES[t.module], `nom yo'q: ${t.module}`);
    }
    for (const l of C.LANGS) assert.ok(i18n.STRINGS[l].price_search_title && i18n.STRINGS[l].orders_title);
    assert.deepStrictEqual(Object.keys(i18n.STRINGS.uz_Latn).sort(), Object.keys(i18n.STRINGS.uz_Cyrl).sort());
    assert.deepStrictEqual(Object.keys(i18n.STRINGS.ru).sort(), Object.keys(i18n.STRINGS.uz_Cyrl).sort());
  });

  realLog(`\n${pass} passed, ${failCount} failed`);
  process.exit(failCount ? 1 : 0);
}

main().catch((e) => { realLog(e && e.stack); process.exit(1); });
