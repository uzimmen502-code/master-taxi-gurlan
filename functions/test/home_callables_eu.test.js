/**
 * Бош экран callable'лари — Америка + Европа нусхаси (эга 2026-12-15, 3-тўлқин A3 + B).
 *
 *   node functions/test/home_callables_eu.test.js
 *
 * Emulator керак эмас: index.js эълон метамаълумоти (`__endpoint`) ва сохта экспортлар билан `run` узатиши.
 * Қулф:
 *  - ҳар номда: Америка нусхаси (минтақа сукут = us-central1) + `<ном>Eu` (`europe-west1`), иккаласи callable;
 *  - Европа нусхасида minInstances ЙЎҚ; Америка getSupermarketAccess доим уйғоқлиги (1) ўзгармаган;
 *  - иссиқлари 512 MB (fnCaps.hotCallable), recordSplashImpressionsEu — сукут; тайм-аут Америка нусхасиникидек;
 *  - listMyPendingDeviceTransfers (Европа, энг кўп чақирилган) — 512 MB, 30 с;
 *  - Европа нусхаси Америка ишлов берувчисини АЙНАН шу data/context билан чақиради, жавоб/хато ўзгармайди;
 *  - манба йўқ / ном банд → модул юкланишида хато (деплой қидируви ҳам йиқилади);
 *  - Eu номлари бошқа codebase'ларда (functions_demand, y) йўқ; илова рўйхати (бўлса) сервер рўйхати билан бир хил.
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const path = require('path');

process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-w3infra';
process.env.FUNCTIONS_EMULATOR = 'true';
process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';

const functions = require('firebase-functions');
const fnCaps = require('../function_caps');
const H = require('../home_callables_eu');
const fns = require('../index.js');

let pass = 0;
let failCount = 0;
async function check(name, fn) {
  try { await fn(); pass += 1; console.log(`PASS - ${name}`); } catch (e) {
    failCount += 1; console.log(`FAIL - ${name} :: ${e.message}`);
  }
}
const num = (v) => (typeof v === 'number' ? v : null);
const NAMES = Object.keys(H.HOME_CALLABLES_EU);

/** Сохта Америка callable'и: ҳақиқий onCall (endpoint), `run` — ёзиб олувчи. */
function fakeUs(reply, opts) {
  const calls = [];
  const fn = functions.runWith(opts || {}).https.onCall(async (data, context) => {
    calls.push({ data, context });
    if (reply instanceof Error) throw reply;
    return reply;
  });
  return { fn, calls };
}

(async () => {
  await check('рўйхат: айнан 8 та callable — 6 бош экран (7 кунлик лог) + 2 ҳамкор кабинети (эга 2026-12-22)', () => {
    assert.deepStrictEqual(NAMES.slice().sort(), [
      'getCustomerPendingConfirmations', 'getHolidayCatalog', 'getMyIncentiveOffers',
      'getSupermarketAccess', 'insuranceGetMyState', 'partnerGetSmRegistration', 'partnerListSupermarketOffers',
      'recordSplashImpressions',
    ]);
    assert.ok(Object.isFrozen(H.HOME_CALLABLES_EU));
    assert.strictEqual(H.EU_REGION, 'europe-west1');
    assert.strictEqual(H.euNameOf('getHolidayCatalog'), 'getHolidayCatalogEu');
  });

  for (const name of NAMES) {
    await check(`${name}: Америка нусхаси ўрнида (us-central1), Европа нусхаси ${name}Eu (europe-west1)`, () => {
      const us = fns[name];
      const eu = fns[`${name}Eu`];
      assert.ok(us && us.__endpoint && us.__endpoint.callableTrigger, 'US callable йўқ');
      assert.ok(eu && eu.__endpoint && eu.__endpoint.callableTrigger, 'EU callable йўқ');
      const usRegion = us.__endpoint.region;
      assert.ok(usRegion === undefined || JSON.stringify(usRegion) === '["us-central1"]', `US region=${JSON.stringify(usRegion)}`);
      assert.deepStrictEqual(eu.__endpoint.region, ['europe-west1']);
      assert.strictEqual(eu.__endpoint.platform, 'gcfv1');
    });
    await check(`${name}Eu: minInstances ${H.HOME_CALLABLES_EU[name].warm ? '1 (эга 12-20)' : 'йўқ'}, maxInstances йўқ, тайм-аут US билан бир хил, хотира ${H.HOME_CALLABLES_EU[name].hot ? '512' : 'сукут'}`, () => {
      const us = fns[name].__endpoint;
      const eu = fns[`${name}Eu`].__endpoint;
      assert.strictEqual(num(eu.minInstances), H.HOME_CALLABLES_EU[name].warm ? 1 : null, 'EU minInstances');
      assert.ok(!(num(us.minInstances) > 0 && num(eu.minInstances) > 0), 'иккала нусха бирга уйғоқ эмас (такрорланмасин)');
      assert.strictEqual(num(eu.maxInstances), null);
      assert.strictEqual(num(eu.timeoutSeconds), num(us.timeoutSeconds));
      assert.strictEqual(num(eu.availableMemoryMb), H.HOME_CALLABLES_EU[name].hot ? 512 : null);
    });
  }

  await check('Эга 12-20: getSupermarketAccess — Америка уйғоқ ЭМАС, Европа уйғоқ (1, 256 MB сукут); қолган иссиқлари 512 MB', () => {
    const sm = fns.getSupermarketAccess.__endpoint;
    assert.strictEqual(num(sm.minInstances), null);
    const smEu = fns.getSupermarketAccessEu.__endpoint;
    assert.strictEqual(num(smEu.minInstances), 1);
    assert.strictEqual(num(smEu.availableMemoryMb), null, 'уйғоқ функцияга 512 — бўш нарх 2× (эга қарори)');
    for (const n of ['getHolidayCatalog', 'insuranceGetMyState', 'getMyIncentiveOffers', 'getCustomerPendingConfirmations']) {
      assert.strictEqual(num(fns[n].__endpoint.availableMemoryMb), 512, n);
      assert.strictEqual(num(fns[n].__endpoint.minInstances), null, n);
    }
    assert.strictEqual(num(fns.recordSplashImpressions.__endpoint.availableMemoryMb), null);
  });

  await check('Эга 12-22: partnerGetSmRegistration / partnerListSupermarketOffers — Америка уйғоқ ЭМАС (эски APK учун қолади), Европа уйғоқ (1, 256 MB сукут, тайм-аут сукут)', () => {
    for (const n of ['partnerGetSmRegistration', 'partnerListSupermarketOffers']) {
      const us = fns[n].__endpoint;
      const eu = fns[`${n}Eu`].__endpoint;
      assert.strictEqual(num(us.minInstances), null, `${n} US`);
      assert.strictEqual(num(us.availableMemoryMb), null, `${n} US хотира`);
      assert.strictEqual(num(eu.minInstances), 1, `${n}Eu`);
      assert.strictEqual(num(eu.availableMemoryMb), null, `${n}Eu: уйғоқ функцияга 512 — бўш нарх 2× (эга қарори)`);
      assert.strictEqual(num(eu.timeoutSeconds), null, `${n}Eu тайм-аут`);
      assert.deepStrictEqual(eu.region, ['europe-west1']);
    }
    // warmHttps'да қолганлари ўзгармаган.
    for (const n of ['partnerListSupermarketOrders', 'partnerGetSmFarmerOffer']) {
      assert.strictEqual(num(fns[n].__endpoint.minInstances), 1, n);
      assert.ok(!fns[`${n}Eu`], `${n}Eu йўқ`);
    }
  });

  await check('listMyPendingDeviceTransfers: europe-west1, 512 MB, 30 с, minInstances йўқ', () => {
    const e = fns.listMyPendingDeviceTransfers.__endpoint;
    assert.deepStrictEqual(e.region, ['europe-west1']);
    assert.strictEqual(num(e.availableMemoryMb), 512);
    assert.strictEqual(num(e.timeoutSeconds), 30);
    assert.strictEqual(num(e.minInstances), null);
  });

  await check('Eu номи index.js да фақат attachHomeCallablesEu орқали (бошқа экспорт билан тўқнашмайди)', () => {
    const euNames = Object.keys(fns).filter((k) => /Eu$/.test(k)).sort();
    assert.deepStrictEqual(euNames, NAMES.map(H.euNameOf).sort());
  });

  await check('Eu номлари бошқа codebase манбасида (functions_demand, y) йўқ', () => {
    const root = path.resolve(__dirname, '..', '..');
    const files = [];
    for (const dir of ['functions_demand', 'y']) {
      const walk = (d) => {
        if (!fs.existsSync(d)) return;
        for (const ent of fs.readdirSync(d, { withFileTypes: true })) {
          if (ent.name === 'node_modules' || ent.name.startsWith('.')) continue;
          const p = path.join(d, ent.name);
          if (ent.isDirectory()) walk(p); else if (p.endsWith('.js')) files.push(p);
        }
      };
      walk(path.join(root, dir));
    }
    assert.ok(files.length > 0, 'functions_demand манбаси топилмади');
    const hits = [];
    for (const f of files) {
      const s = fs.readFileSync(f, 'utf8');
      for (const n of NAMES) {
        if (new RegExp(`\\b${H.euNameOf(n)}\\b`).test(s)) hits.push(`${path.relative(root, f)}:${H.euNameOf(n)}`);
      }
    }
    assert.deepStrictEqual(hits, []);
  });

  await check('илова рўйхати (lib/core/firebase_functions_client.dart, бўлса) сервер рўйхати билан бир хил', () => {
    const f = path.resolve(__dirname, '..', '..', 'lib', 'core', 'firebase_functions_client.dart');
    const s = fs.existsSync(f) ? fs.readFileSync(f, 'utf8') : '';
    const m = s.match(/homeCallables\s*=\s*<String>\{([^}]*)\}/);
    if (!m) { console.log('  (SKIP: бу дарахтда илова рўйхати йўқ — сервер шохи)'); return; }
    const app = [...m[1].matchAll(/'([A-Za-z]+)'/g)].map((x) => x[1]).sort();
    assert.deepStrictEqual(app, NAMES.slice().sort());
  });

  await check('Европа нусхаси Америка ишлов берувчисини айнан шу data/context билан чақиради, жавоб ўзгармайди', async () => {
    const ex = {};
    const fake = {};
    for (const n of NAMES) { fake[n] = fakeUs({ ok: true, from: n }); ex[n] = fake[n].fn; }
    H.attachHomeCallablesEu(ex, { functions });
    const ctx = { auth: { uid: 'u1', token: { phone_number: '+998901234567' } }, app: undefined };
    const out = await ex.getHolidayCatalogEu.run({ a: 1 }, ctx);
    assert.deepStrictEqual(out, { ok: true, from: 'getHolidayCatalog' });
    assert.strictEqual(fake.getHolidayCatalog.calls.length, 1);
    assert.deepStrictEqual(fake.getHolidayCatalog.calls[0].data, { a: 1 });
    assert.strictEqual(fake.getHolidayCatalog.calls[0].context, ctx);
    assert.strictEqual(fake.getSupermarketAccess.calls.length, 0, 'бошқа функция чақирилмаган');
  });

  await check('Америка ишлов берувчиси хатоси (HttpsError) Европа нусхасидан ўзгармай чиқади', async () => {
    const ex = {};
    for (const n of NAMES) {
      ex[n] = fakeUs(new functions.https.HttpsError('unauthenticated', 'UNAUTHENTICATED')).fn;
    }
    H.attachHomeCallablesEu(ex, { functions });
    await assert.rejects(() => ex.getSupermarketAccessEu.run({}, {}), (e) => e.code === 'unauthenticated');
  });

  await check('тайм-аут Америка нусхасидан олинади; minInstances кўчмайди', () => {
    const ex = {};
    for (const n of NAMES) ex[n] = fakeUs({}, n === 'insuranceGetMyState' ? { timeoutSeconds: 45, minInstances: 1 } : {}).fn;
    H.attachHomeCallablesEu(ex, { functions });
    assert.strictEqual(ex.insuranceGetMyStateEu.__endpoint.timeoutSeconds, 45);
    assert.strictEqual(num(ex.insuranceGetMyStateEu.__endpoint.minInstances), null);
    assert.strictEqual(ex.insuranceGetMyStateEu.__endpoint.availableMemoryMb, 512);
  });

  await check('манба йўқ ёки callable эмас → HOME_CALLABLE_EU_SOURCE_MISSING', () => {
    const ex = {};
    for (const n of NAMES) ex[n] = fakeUs({}).fn;
    delete ex.getMyIncentiveOffers;
    assert.throws(() => H.attachHomeCallablesEu(ex, { functions }), /HOME_CALLABLE_EU_SOURCE_MISSING getMyIncentiveOffers/);
    const ex2 = {};
    for (const n of NAMES) ex2[n] = fakeUs({}).fn;
    ex2.recordSplashImpressions = functions.https.onRequest((req, res) => res.end());
    assert.throws(() => H.attachHomeCallablesEu(ex2, { functions }), /SOURCE_MISSING recordSplashImpressions/);
  });

  await check('Eu номи банд → HOME_CALLABLE_EU_NAME_TAKEN', () => {
    const ex = {};
    for (const n of NAMES) ex[n] = fakeUs({}).fn;
    ex.getHolidayCatalogEu = fakeUs({}).fn;
    assert.throws(() => H.attachHomeCallablesEu(ex, { functions }), /HOME_CALLABLE_EU_NAME_TAKEN getHolidayCatalogEu/);
  });

  await check('fnCaps.hotCallable: ЯНГИ объект, 512 MB, кирувчи ўзгармайди, minInstances → хато', () => {
    const input = Object.freeze({ timeoutSeconds: 30 });
    const a = fnCaps.hotCallable(input);
    assert.deepStrictEqual(a, { timeoutSeconds: 30, memory: '512MB' });
    assert.deepStrictEqual(input, { timeoutSeconds: 30 });
    assert.notStrictEqual(fnCaps.hotCallable(), fnCaps.hotCallable());
    assert.deepStrictEqual(fnCaps.hotCallable(), { memory: '512MB' });
    assert.strictEqual(fnCaps.HOT_CALLABLE_MEMORY, '512MB');
    assert.throws(() => fnCaps.hotCallable({ minInstances: 1 }), /HOT_CALLABLE_WITH_MIN_INSTANCES/);
    assert.ok(!('maxInstances' in a), 'callable чегараси йўқ (function_caps қоидаси)');
  });

  console.log(`\n${pass} passed, ${failCount} failed`);
  setTimeout(() => process.exit(failCount ? 1 : 0), 50);
})();
