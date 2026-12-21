/**
 * maxInstances чегаралари (эга 2026-12-06, «таклифингга розиман») — index.js'даги ҲАР экспорт.
 *
 *   node functions/test/function_caps.test.js
 *
 * Emulator керак эмас: фақат эълон метамаълумоти (`__endpoint`) ўқилади, ҳеч нарса чақирилмайди.
 * Қулф:
 *  - жадвал (scheduleTrigger)              → 1..SCHEDULER;
 *  - 1-авлод event trigger (Firestore ва ҳ.к.) → 1..TRIGGER;
 *  - 2-авлод event trigger                 → 1..TRIGGER_V2; ≥ 2 vCPU (видео transcode) → 1..HEAVY_V2;
 *  - оммавий onRequest                     → 1..HTTP;
 *  - callable'ларга чегара МЕРОС ЎТМАГАН (maxInstances йўқ) — умумий builder мерос регрессияси (4e17bb06 / f4b92f1f);
 *  - minInstances фақат атайлаб уйғоқ 7 функцияда (бошқасига юқса — ойлик ортиқча тўлов);
 *  - fnCaps ёрдамчилари: ҳар чақирув ЯНГИ объект, кирувчини ўзгартирмайди, чегарани устидан ёзади.
 * Янги тур (task queue, blocking ва ҳ.к.) пайдо бўлса тест йиқилади — аввал чегара қарори.
 */
'use strict';
const assert = require('assert');

process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-function-caps';
process.env.FUNCTIONS_EMULATOR = 'true';
process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';

const fnCaps = require('../function_caps');
const fns = require('../index.js');

const { MAX_INSTANCES: CAP } = fnCaps;
// Атайлаб доим уйғоқ (эга қарорлари: 11-28 checkDeviceBinding/createPhoneSession, 12-03 SM «1-йўл»).
const INTENTIONAL_WARM = new Set([
  'checkDeviceBinding',
  'createPhoneSession',
  // Эга 2026-12-20: US getSupermarketAccess → Европа нусхаси уйғоқ.
  'getSupermarketAccessEu',
  // Эга 2026-12-22: US partnerListSupermarketOffers / partnerGetSmRegistration → Европа нусхалари уйғоқ.
  'partnerListSupermarketOffersEu',
  'partnerGetSmRegistrationEu',
  'partnerListSupermarketOrders',
  'partnerGetSmFarmerOffer',
]);

let pass = 0;
let failCount = 0;
function check(name, fn) {
  try { fn(); pass += 1; console.log(`PASS - ${name}`); } catch (e) {
    failCount += 1; console.log(`FAIL - ${name} :: ${e.message}`);
  }
}

/** ResetValue (созланмаган) → null. */
const num = (v) => (typeof v === 'number' ? v : null);

function collect(obj, prefix, out) {
  for (const [k, v] of Object.entries(obj)) {
    const name = prefix ? `${prefix}-${k}` : k;
    if (typeof v === 'function' && v.__endpoint) out.push([name, v.__endpoint]);
    else if (v && typeof v === 'object' && !Array.isArray(v)) collect(v, name, out);
  }
  return out;
}

/** Тур ва унинг чегараси; callable → cap null (чегара кутилмайди). */
function classify(e) {
  if (e.scheduleTrigger) return { kind: 'scheduler', cap: CAP.SCHEDULER };
  if (e.eventTrigger && e.platform === 'gcfv1') return { kind: 'trigger_v1', cap: CAP.TRIGGER };
  if (e.eventTrigger && e.platform === 'gcfv2') {
    return Number(num(e.cpu)) >= 2
      ? { kind: 'heavy_v2', cap: CAP.HEAVY_V2 }
      : { kind: 'trigger_v2', cap: CAP.TRIGGER_V2 };
  }
  if (e.httpsTrigger) return { kind: 'http', cap: CAP.HTTP };
  if (e.callableTrigger) return { kind: 'callable', cap: null };
  return { kind: 'unknown', cap: null };
}

const endpoints = collect(fns, '', []);
const byKind = {};
for (const [name, e] of endpoints) {
  const c = classify(e);
  (byKind[c.kind] = byKind[c.kind] || []).push({ name, e, ...c });
}
console.log('endpoints:', endpoints.length, Object.fromEntries(Object.entries(byKind).map(([k, v]) => [k, v.length])));

check('index.js юкланди ва функциялар топилди (бўш ўтиш йўқ)', () => {
  assert.ok(endpoints.length > 500, `endpoints=${endpoints.length}`);
  for (const k of ['scheduler', 'trigger_v1', 'trigger_v2', 'heavy_v2', 'http', 'callable']) {
    assert.ok((byKind[k] || []).length > 0, `${k} йўқ`);
  }
});

check('номаълум турдаги функция йўқ (янги тур — аввал чегара қарори)', () => {
  assert.deepStrictEqual((byKind.unknown || []).map((x) => x.name), []);
});

for (const kind of ['scheduler', 'trigger_v1', 'trigger_v2', 'heavy_v2', 'http']) {
  check(`${kind}: ҳаммасида 1 ≤ maxInstances ≤ чегара`, () => {
    const bad = (byKind[kind] || [])
      .filter((x) => { const m = num(x.e.maxInstances); return m === null || m < 1 || m > x.cap; })
      .map((x) => `${x.name}=${num(x.e.maxInstances)} (чегара ${x.cap})`);
    assert.deepStrictEqual(bad, []);
  });
}

// Эга 2026-12-15 Қ23 — ягона истисно: агент цикли харажати (assistantChat → AI_AGENT_CALLABLE).
const CAPPED_CALLABLES = { assistantChat: CAP.AI_AGENT_CALLABLE };

check('callable: trigger/жадвал чегараси мерос ўтмаган (maxInstances йўқ; истисно фақат Қ23)', () => {
  const leaked = (byKind.callable || [])
    .filter((x) => num(x.e.maxInstances) !== (CAPPED_CALLABLES[x.name] == null ? null : CAPPED_CALLABLES[x.name]))
    .map((x) => `${x.name}=${num(x.e.maxInstances)}`);
  assert.deepStrictEqual(leaked, []);
});

check('Қ23: assistantChat maxInstances = 10, бошқа ассистент callable\'ларида йўқ', () => {
  assert.strictEqual(CAP.AI_AGENT_CALLABLE, 10);
  assert.strictEqual(num(fns.assistantChat.__endpoint.maxInstances), 10);
  for (const n of ['assistantGetStatus', 'assistantCardResult', 'assistantBuyPackage']) {
    assert.strictEqual(num(fns[n].__endpoint.maxInstances), null, n);
  }
});

check('minInstances фақат атайлаб уйғоқ 7 функцияда', () => {
  const warm = endpoints.filter(([, e]) => (num(e.minInstances) || 0) > 0).map(([n]) => n).sort();
  assert.deepStrictEqual(warm, [...INTENTIONAL_WARM].sort());
});

check('видео transcode (heavy_v2) — 4 та: 3 tv_clips + entertainment', () => {
  assert.deepStrictEqual((byKind.heavy_v2 || []).map((x) => x.name).sort(), [
    'onTvClipBackfillRequested', 'onTvClipCreatedV2', 'onTvClipVideoReplacedV2', 'transcodeEntertainmentVideo',
  ]);
});

check('releaseStaleReservations (ҳар дақиқа, навбат тозаловчи) — жадвал чегараси 1', () => {
  assert.strictEqual(num(fns.releaseStaleReservations.__endpoint.maxInstances), CAP.SCHEDULER);
});

check('fnCaps: ҳар чақирув ЯНГИ объект (умумий ўзгарувчан options йўқ)', () => {
  const a = fnCaps.trigger();
  const b = fnCaps.trigger();
  assert.notStrictEqual(a, b);
  a.maxInstances = 999;
  a.timeoutSeconds = 540;
  assert.deepStrictEqual(fnCaps.trigger(), { maxInstances: CAP.TRIGGER });
});

check('fnCaps: кирувчи opts ўзгармайди, бошқа созламалар сақланади, чегара устидан ёзилади', () => {
  const input = Object.freeze({ timeoutSeconds: 300, memory: '256MB', maxInstances: 99 });
  assert.deepStrictEqual(fnCaps.scheduler(input), { timeoutSeconds: 300, memory: '256MB', maxInstances: CAP.SCHEDULER });
  assert.deepStrictEqual(input, { timeoutSeconds: 300, memory: '256MB', maxInstances: 99 });
  assert.deepStrictEqual(fnCaps.triggerV2({ document: 'a/{b}', region: 'europe-west1' }),
    { document: 'a/{b}', region: 'europe-west1', maxInstances: CAP.TRIGGER_V2 });
  assert.strictEqual(fnCaps.heavyV2().maxInstances, CAP.HEAVY_V2);
  assert.strictEqual(fnCaps.http(undefined).maxInstances, CAP.HTTP);
});

check('чегара қийматлари: жадвал 1, trigger callable/HTTP дан паст, heavy энг паст', () => {
  assert.strictEqual(CAP.SCHEDULER, 1);
  assert.ok(CAP.HEAVY_V2 <= CAP.TRIGGER && CAP.TRIGGER <= CAP.TRIGGER_V2 && CAP.TRIGGER_V2 <= CAP.HTTP);
  assert.ok(Object.isFrozen(CAP));
});

console.log(`\n${pass} passed, ${failCount} failed`);
// index.js таймерлари/уланишлари жараённи ушлаб қолмасин.
setTimeout(() => process.exit(failCount ? 1 : 0), 50);
