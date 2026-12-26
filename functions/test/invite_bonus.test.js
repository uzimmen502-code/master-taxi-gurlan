/**
 * «Таклиф бонуси» (invite_bonus.js, эга 2026-12-26) — эмуляторсиз: ҳақиқий `firebase-functions` (HttpsError, onCall.run),
 * ҚАТЪИЙ хотирадаги Firestore (test/helpers/strict_fake_firestore.js — ёзишдан кейин ўқиш, create/update шартлари,
 * параллел транзакция зиддияти ва қайта уриниш).
 *
 *   node test/invite_bonus.test.js
 *
 * Қулф:
 *   P1–P5   соф: конфиг текшируви, босқич дарвозаси, код/ҳавола, саҳифа HTML (мавжуд ва номаълум код — бир хил), матнлар
 *   A1–A2   админ: рухсат, версия, ўзгармас нусха, admin_audit before/after, ўзгаришсиз, baseVersion, текширув
 *   L1–L3   getMyInviteLink: телефон токени, код бир марта, параллел, тўқнашув, enabled/amount босқичга қараб
 *   H1      саҳифа ишлови: 0 ўқиш, мавжуд ва номаълум код — бир хил
 *   G1–G17  claimInvite: ижобий грант; ўзини ўзи; эски ҳисоб; коддан олдин рўйхат; бошқа код билан такрор; қурилма; босқич;
 *           чеклов; умумий/кунлик бюджет; сумма йўқ; тасдиқсиз → pending → грант; такрор; параллел; тўхтатиш; trigger йўли
 *   O1      лог: action/result/errorCode, тўлиқ рақам йўқ      R1  rules: учта коллекция ёпиқ      I1  двигател билан мослик
 */
'use strict';
const assert = require('assert');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const functions = require('firebase-functions');
const fnCaps = require('../function_caps');
const ib = require('../invite_bonus');
const inc = require('../incentives');
const fb = require('../family_bonus');
const deviceKeys = require('../device_binding_keys');
const { isPhoneVerified } = require('../phone_verification');
const { convertText } = require('../tools/uz_latin_alphabet');
const { makeFirestore, makeAdmin, FakeTimestamp } = require('./helpers/strict_fake_firestore');

const HOUR = 3600000;
const DAY = 86400000;
/** 2026-12-26 11:00 Тошкент (сонияга текис — Auth `creationTime` сония аниқлигида). */
const T0 = Date.UTC(2026, 11, 26, 6, 0, 0);
const BASE = 'https://ava.example';
const PLAY = 'https://play.google.com/store/apps/details?id=uz.ava.gurlan';
const APK = 'https://ava.example/downloads/';
const SA = '998917000001'; // superadmin
const AD = '998917000002'; // admin
const A = '998901110001'; // таклиф қилувчи
const B = '998901110002'; // иккинчи таклиф қилувчи
const X = '998902220001'; // таклиф қилинган
const Y = '998902220002';
const Z = '998902220003';

const CONSOLE = { log: console.log, warn: console.warn, error: console.error };
let capturing = 0;
const results = [];
async function check(name, fn) {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 6).join(' | ') : e}`);
  }
}
const devKey = (name) => crypto.createHash('sha256').update(`dev_${name}`).digest('hex');
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });

function world({ now = T0, newCode } = {}) {
  let clock = now;
  const db = makeFirestore({ nowMs: () => clock });
  const authUsers = new Map();
  const admin = makeAdmin(db, authUsers);
  const notes = [];
  const logs = [];
  const fns = {};
  const callerPhone = (context) => String(((context && context.auth && context.auth.token) || {}).phone_number || '').replace(/\D/g, '');
  // index.js requireCallerRole нусхаси (тест дублёри): токен рақами + users.role.
  const requireCallerRole = async (context, roles, denied) => {
    if (!context || !context.auth) throw new functions.https.HttpsError('unauthenticated', 'Authentication required');
    const uid = callerPhone(context);
    if (!uid || uid.length < 9) throw new functions.https.HttpsError('unauthenticated', 'Phone token required');
    const doc = await db.collection('users').doc(uid).get();
    const role = (doc.data() || {}).role || 'user';
    if (!roles.includes(role)) throw new functions.https.HttpsError('permission-denied', denied || 'Insufficient role');
    return { uid, role };
  };
  const api = ib.attachInviteBonus(fns, {
    functions, db, admin, fnCaps, callerPhone, requireCallerRole, isPhoneVerified,
    notifyUserInApp: async (n) => { notes.push(n); },
    publicBase: BASE, playUrl: PLAY, apkUrl: APK, nowMs: () => clock, newCode,
  });
  const w = {
    db, api, fns, notes, logs, authUsers,
    now: () => clock,
    setNow: (ms) => { clock = ms; },
    advance: (ms) => { clock += ms; },
    /** Чақирув пайтида console ушланади (лог текшируви + тоза чиқиш); параллел чақирувлар учун санагич. */
    async run(fn) {
      const grab = (...a) => { logs.push(a.map((x) => (typeof x === 'string' ? x : JSON.stringify(x))).join(' ')); };
      if (capturing++ === 0) { console.log = grab; console.warn = grab; console.error = grab; }
      try { return await fn(); } finally { if (--capturing === 0) Object.assign(console, CONSOLE); }
    },
    call: (name, data, p) => w.run(() => fns[name].run(data, p === null ? {} : ctxOf(p))),
    /** Хато кутилади → { code, status, details }. */
    async fail(name, data, p) {
      let err = null;
      try { await w.call(name, data, p); } catch (e) { err = e; }
      assert.ok(err, `${name}: хато кутилган эди`);
      return { code: (err.details && err.details.code) || err.message, status: err.code, details: err.details || {} };
    },
    /** Фойдаланувчи: users + Auth (яратилган вақт) + қурилма (алиас v2 + боғланиш). */
    addUser(p, { verified = true, createdMs = T0 - 100 * DAY, device = p, deviceFirstMs, districtId = 'gurlan', appLang = 'uz_Cyrl',
      role = 'user', profile = true, bind = true } = {}) {
      authUsers.set(`+${p}`, { uid: `uid_${p}`, creationMs: createdMs });
      if (profile) {
        db._seed(`users/${p}`, {
          role, name: `User ${p.slice(-2)}`, districtId, appLang, incentiveBalance: 0, bonusBalance: 0,
          ...(verified ? { phoneVerified: true, phoneVerifiedPhone: p, phoneVerifiedMethod: 'telegram_contact' } : {}),
        });
      }
      if (device) {
        const key = devKey(device);
        db._seed(`device_aliases/${p}`, { phone: p, deviceFingerprintHash: key, keyVersion: deviceKeys.KEY_VERSION });
        if (bind) {
          db._seed(`device_bindings/${key}`, {
            phone: p, deviceFingerprintHash: key, keyVersion: deviceKeys.KEY_VERSION,
            firstRegisteredAt: FakeTimestamp.fromMillis(deviceFirstMs == null ? createdMs - 5000 : deviceFirstMs),
          });
        }
      }
    },
    verify(p) {
      const d = db._data(`users/${p}`);
      db._seed(`users/${p}`, { ...d, phoneVerified: true, phoneVerifiedPhone: p, phoneVerifiedMethod: 'telegram_contact' });
    },
    async setConfig(over = {}, reason = 'тест созламаси') {
      const cur = db._data(`incentive_programs/${ib.CONFIG_ID}`) || {};
      return w.call('adminSetInviteBonusConfig', { config: cfgOf(over), reason, baseVersion: cur.version || 0 }, SA);
    },
    link: async (p) => (await w.call('getMyInviteLink', {}, p)).code,
    grants: () => db._paths('incentive_grants').map((k) => ({ id: k.split('/').pop(), ...db._data(k) })),
    balance: (p) => db._data(`users/${p}`).incentiveBalance,
    claim: (p) => db._data(`${ib.CLAIMS}/${p}`),
  };
  db._seed(`users/${SA}`, { role: 'superadmin', name: 'Bosh admin' });
  db._seed(`users/${AD}`, { role: 'admin', name: 'Admin' });
  return w;
}
const cfgOf = (over = {}) => ({ stage: 'public', amount: 10000, maxPerInviter: 20, budgetTotal: 1000000, budgetDaily: 0, ...over });

/**
 * Стандарт саҳна: A (эски, тасдиқланган) ҳавола олади (код T0 да), 1 соатдан кейин X рўйхатдан ўтади, яна 1 соатдан кейин
 * даъво қилади. → { w, code }.
 */
async function scene({ cfg = {}, inviter = {}, invitee = {}, config = true, world: wopts } = {}) {
  const w = world(wopts);
  w.addUser(A, inviter);
  if (config) await w.setConfig(cfg);
  const code = await w.link(A);
  w.advance(HOUR);
  w.addUser(X, { createdMs: w.now(), ...invitee });
  w.advance(HOUR);
  return { w, code };
}

async function main() {
  // ══════════ Соф ══════════
  await check('P1 конфиг текшируви: мажбурий пул майдонлари (сукут йўқ), чегаралар, номаълум калит, нормаллаш', async () => {
    const def = ib.defaultConfig();
    assert.deepStrictEqual([def.stage, def.amount, def.maxPerInviter, def.budgetTotal, def.budgetDaily], ['off', null, null, null, null]);
    const famSpend = fb.defaultConfig(0).spend;
    assert.deepStrictEqual([def.validityDays, def.maxOrderSharePct, def.newUserWindowHours], [famSpend.validityDays, famSpend.maxOrderSharePct, 72]);
    const c = ib.validateInviteBonusConfig(cfgOf({ testerIds: ['901234567', '+998 90 123-45-67', '998911112233'], pilotDistrictIds: ['urganch', 'gurlan'] }));
    assert.deepStrictEqual(c, {
      stage: 'public', amount: 10000, maxPerInviter: 20, budgetTotal: 1000000, budgetDaily: 0, validityDays: 365, maxOrderSharePct: 50,
      newUserWindowHours: 72, testerIds: ['998901234567', '998911112233'], pilotDistrictIds: ['gurlan', 'urganch'], paused: false,
    });
    const bad = (over, code) => assert.throws(() => ib.validateInviteBonusConfig({ ...cfgOf(), ...over }), (e) => e.code === code, code);
    const without = (k) => { const x = cfgOf(); delete x[k]; return x; };
    for (const k of ['stage', 'amount', 'maxPerInviter', 'budgetTotal', 'budgetDaily']) {
      assert.throws(() => ib.validateInviteBonusConfig(without(k)), (e) => e.code === `VALIDATION_${k}`, k);
    }
    bad({ amount: 0 }, 'VALIDATION_amount');
    bad({ amount: 10000.5 }, 'VALIDATION_amount');
    bad({ amount: '10000' }, 'VALIDATION_amount');
    bad({ amount: -1 }, 'VALIDATION_amount');
    bad({ amount: 10000001 }, 'VALIDATION_amount');
    bad({ maxPerInviter: 0 }, 'VALIDATION_maxPerInviter');
    bad({ maxPerInviter: 1.5 }, 'VALIDATION_maxPerInviter');
    bad({ budgetTotal: 9999 }, 'VALIDATION_budgetTotal'); // < amount
    bad({ budgetDaily: 9999 }, 'VALIDATION_budgetDaily'); // 0 эмас ва < amount
    bad({ budgetDaily: 1000001 }, 'VALIDATION_budgetDaily'); // > budgetTotal
    bad({ budgetDaily: -1 }, 'VALIDATION_budgetDaily');
    assert.strictEqual(ib.validateInviteBonusConfig(cfgOf({ budgetDaily: 10000 })).budgetDaily, 10000); // чегара: = amount
    assert.strictEqual(ib.validateInviteBonusConfig(cfgOf({ budgetTotal: 10000 })).budgetTotal, 10000); // чегара: = amount
    bad({ stage: 'beta' }, 'VALIDATION_stage');
    bad({ validityDays: 0 }, 'VALIDATION_validityDays');
    bad({ maxOrderSharePct: 101 }, 'VALIDATION_maxOrderSharePct');
    bad({ newUserWindowHours: 0 }, 'VALIDATION_newUserWindowHours');
    bad({ newUserWindowHours: 72.5 }, 'VALIDATION_newUserWindowHours');
    bad({ testerIds: ['12345'] }, 'VALIDATION_testerIds');
    bad({ testerIds: 'x' }, 'VALIDATION_testerIds');
    bad({ pilotDistrictIds: ['a b'] }, 'VALIDATION_pilotDistrictIds');
    bad({ paused: 'yes' }, 'VALIDATION_paused');
    bad({ bonus: 1 }, 'VALIDATION_bonus'); // номаълум калит
    assert.throws(() => ib.validateInviteBonusConfig(null), (e) => e.code === 'VALIDATION_config');
    // editableOf: бузуқ/йўқ пул майдони — null (тўлов йўқ), ихтиёрийлар — сукут.
    const e = ib.editableOf({ stage: 'public', amount: 10000.5, maxPerInviter: 5 });
    assert.deepStrictEqual([e.amount, e.maxPerInviter, e.budgetTotal, e.validityDays, ib.payable(e)], [null, 5, null, 365, false]);
  });

  await check('P2 босқич дарвозаси (таклиф қилувчи бўйича): off/internal/pilot/public, сумма йўқ, тўхтатилган, номаълум босқич', async () => {
    const doc = (over) => ({ kind: ib.CONFIG_ID, ...cfgOf(over) });
    assert.strictEqual(ib.gateOf(null, A, {}), 'PROGRAM_OFF');
    assert.strictEqual(ib.gateOf(cfgOf(), A, {}), 'PROGRAM_OFF'); // kind йўқ — конфиг эмас
    assert.strictEqual(ib.gateOf(doc({ stage: 'off' }), A, {}), 'PROGRAM_OFF');
    assert.strictEqual(ib.gateOf(doc({ stage: 'beta' }), A, {}), 'PROGRAM_OFF');
    assert.strictEqual(ib.gateOf(doc({ stage: 'internal', testerIds: [B] }), A, {}), 'NOT_IN_STAGE');
    assert.strictEqual(ib.gateOf(doc({ stage: 'internal', testerIds: [A] }), A, {}), null);
    assert.strictEqual(ib.gateOf(doc({ stage: 'pilot', pilotDistrictIds: ['gurlan'] }), A, { districtId: 'urganch' }), 'NOT_IN_STAGE');
    assert.strictEqual(ib.gateOf(doc({ stage: 'pilot', pilotDistrictIds: ['gurlan'] }), A, { districtId: 'gurlan' }), null);
    assert.strictEqual(ib.gateOf(doc({ stage: 'pilot', testerIds: [A] }), A, { districtId: 'urganch' }), null);
    assert.strictEqual(ib.gateOf(doc({ stage: 'pilot' }), A, { districtId: 'gurlan' }), 'NOT_IN_STAGE'); // рўйхатлар бўш
    assert.strictEqual(ib.gateOf(doc(), A, {}), null);
    const noAmount = doc(); delete noAmount.amount;
    assert.strictEqual(ib.gateOf(noAmount, A, {}), 'PROGRAM_NOT_CONFIGURED');
    assert.strictEqual(ib.gateOf(doc({ maxPerInviter: null }), A, {}), 'PROGRAM_NOT_CONFIGURED');
    assert.strictEqual(ib.gateOf(doc({ paused: true }), A, {}), 'GRANTS_PAUSED');
    assert.strictEqual(ib.gateOf(doc({ stage: 'off', paused: true }), A, {}), 'PROGRAM_OFF');
  });

  await check('P3 код ва ҳавола: шакл, нормаллаш, Play referrer URL-кодланган', async () => {
    const seen = new Set();
    for (let i = 0; i < 200; i++) {
      const c = ib.newCode();
      assert.ok(ib.CODE_RE.test(c), c);
      seen.add(c);
    }
    assert.strictEqual(seen.size, 200);
    assert.strictEqual(ib.normCode('  ABCDEFGH23 '), 'abcdefgh23');
    for (const badCode of ['', null, undefined, 'short', 'abcdefghi1x', 'abcdefghil', 'abcdefgh-1', '../../etc/x', 'abcde fgh1']) {
      assert.strictEqual(ib.normCode(badCode), '', String(badCode));
    }
    assert.ok(/^ava_invite_\d{15}$/.test(`${ib.GRANT_PREFIX}_${ib.newGrantSuffix()}`));
    assert.strictEqual(ib.inviteUrlOf(`${BASE}/`, 'abcdefgh23'), `${BASE}/r/abcdefgh23`);
    assert.strictEqual(ib.inviteUrlOf(BASE, 'bad'), BASE);
    assert.strictEqual(ib.playUrlWithCode(PLAY, 'abcdefgh23'), `${PLAY}&referrer=ava_ref%3Dabcdefgh23`);
    assert.strictEqual(ib.playUrlWithCode('https://p.example/app', 'abcdefgh23'), 'https://p.example/app?referrer=ava_ref%3Dabcdefgh23');
    assert.strictEqual(ib.playUrlWithCode(PLAY, 'bad code'), PLAY);
  });

  await check('P4 саҳифа HTML: умумий OG, Play referrer, APK захира; мавжуд ва номаълум код — бир хил; шахсий маълумот йўқ', async () => {
    const h1 = ib.buildInvitePageHtml({ code: 'abcdefgh23', lang: 'uz', playUrl: PLAY, apkUrl: APK, publicBase: BASE });
    const h2 = ib.buildInvitePageHtml({ code: 'zzzzzzzz99', lang: 'uz', playUrl: PLAY, apkUrl: APK, publicBase: BASE });
    assert.strictEqual(h1.split('abcdefgh23').join('#'), h2.split('zzzzzzzz99').join('#'));
    assert.ok(h1.includes('<meta property="og:title" content="AVA иловасига таклиф">'));
    assert.ok(h1.includes('<meta property="og:description"'));
    assert.ok(h1.includes(`<meta property="og:url" content="${BASE}/r/abcdefgh23">`));
    assert.ok(h1.includes(`href="${PLAY}&amp;referrer=ava_ref%3Dabcdefgh23"`));
    assert.ok(h1.includes(`<a class="alt" href="${APK}">`));
    assert.ok(h1.includes('noindex'));
    const bad = ib.buildInvitePageHtml({ code: '<script>', lang: 'uz', playUrl: PLAY, apkUrl: APK, publicBase: BASE });
    assert.ok(!bad.includes('referrer=') && !bad.includes('<script>') && bad.includes(`href="${PLAY}"`) && bad.includes(`content="${BASE}"`));
    const ru = ib.buildInvitePageHtml({ code: 'abcdefgh23', lang: 'ru', playUrl: PLAY, apkUrl: APK, publicBase: BASE });
    assert.ok(ru.includes('<html lang="ru">') && ru.includes('Приглашение в приложение AVA'));
    assert.ok(!/998\d{9}/.test(h1));
  });

  await check('P5 матнлар: 3 тил, uz_Latn янги алифбода, «ҳамён/hamyon/кошелёк» йўқ', async () => {
    const codes = ['PHONE_REQUIRED', 'INVALID_CODE', 'SELF_INVITE', 'ALREADY_CLAIMED', 'NOT_NEW_USER', 'ACCOUNT_AGE_UNKNOWN', 'INVITE_CODE_COLLISION',
      'REGISTERED_BEFORE_INVITE', 'SAME_DEVICE_AS_INVITER', 'DEVICE_TAKEN', 'DEVICE_NOT_NEW', 'NO_DEVICE', 'PROGRAM_OFF', 'NOT_IN_STAGE',
      'PROGRAM_NOT_CONFIGURED', 'GRANTS_PAUSED', 'INVITER_NOT_FOUND', 'PERMISSION_DENIED', 'CONFIG_VERSION_CONFLICT', 'VALIDATION_amount', 'VALIDATION_reason'];
    for (const code of codes) {
      const m = ib.errorMessages(code);
      for (const lang of ['uz_Cyrl', 'uz_Latn', 'ru']) assert.ok(typeof m[lang] === 'string' && m[lang].length > 5, `${code}.${lang}`);
      assert.strictEqual(convertText(m.uz_Latn), m.uz_Latn, code);
      assert.ok(/[а-яёўқғҳ]/i.test(m.uz_Cyrl) && /[а-яё]/i.test(m.ru) && !/[а-яёўқғҳ]/i.test(m.uz_Latn), code);
    }
    for (const lang of ['uz_Cyrl', 'uz_Latn', 'ru']) {
      const t = ib.NOTICE.granted[lang];
      assert.ok(t.title && t.lead, lang);
    }
    assert.strictEqual(convertText(ib.NOTICE.granted.uz_Latn.title), ib.NOTICE.granted.uz_Latn.title);
    assert.strictEqual(convertText(ib.NOTICE.granted.uz_Latn.lead), ib.NOTICE.granted.uz_Latn.lead);
    const src = fs.readFileSync(path.join(__dirname, '..', 'invite_bonus.js'), 'utf8');
    assert.ok(!/ҳамён|ҳамен|hamyon|кошел/i.test(src));
    assert.ok(ib.FINAL_CODES.includes('ALREADY_CLAIMED') && !ib.FINAL_CODES.includes('PROGRAM_OFF'));
    assert.deepStrictEqual([ib.statusOf('PHONE_REQUIRED'), ib.statusOf('INVALID_CODE'), ib.statusOf('ACCOUNT_AGE_UNKNOWN'), ib.statusOf('SELF_INVITE')],
      ['unauthenticated', 'invalid-argument', 'unavailable', 'failed-precondition']);
  });

  // ══════════ Админ ══════════
  await check('A1 таҳрир фақат superadmin; admin кўради (canEdit:false); оддий — рад; сақланмагунча сумма йўқ', async () => {
    const w = world();
    w.addUser(A);
    assert.strictEqual((await w.fail('adminSetInviteBonusConfig', { config: cfgOf(), reason: 'xxx' }, AD)).code, 'PERMISSION_DENIED');
    assert.strictEqual((await w.fail('adminSetInviteBonusConfig', { config: cfgOf(), reason: 'xxx' }, A)).code, 'PERMISSION_DENIED');
    assert.strictEqual((await w.fail('adminGetInviteBonusConfig', {}, A)).code, 'PERMISSION_DENIED');
    assert.strictEqual((await w.fail('adminGetInviteBonusConfig', {}, null)).status, 'unauthenticated');
    assert.strictEqual(w.db._data(`incentive_programs/${ib.CONFIG_ID}`), undefined);
    const g = await w.call('adminGetInviteBonusConfig', {}, AD);
    assert.deepStrictEqual([g.ok, g.exists, g.canEdit, g.version, g.config.stage, g.config.amount, g.config.maxPerInviter, g.config.budgetTotal, g.config.budgetDaily],
      [true, false, false, 0, 'off', null, null, null, null]);
    assert.deepStrictEqual(g.totals, { rewardedInvitees: 0, grantedAmount: 0, pendingClaims: 0, todayGrantedAmount: 0, spentAmount: 0,
      expiredAmount: 0, revokedAmount: 0, forfeitedAmount: 0 });
    assert.strictEqual((await w.call('adminGetInviteBonusConfig', {}, SA)).canEdit, true);
  });

  await check('A2 superadmin: version 1 + ўзгармас нусха + аудит before/after; ўзгаришсиз; baseVersion; текширув; 2-ўзгариш', async () => {
    const w = world();
    const r = await w.setConfig({ testerIds: [A] }, 'ишга тушириш');
    assert.deepStrictEqual([r.ok, r.changed, r.version], [true, true, 1]);
    const doc = w.db._data(`incentive_programs/${ib.CONFIG_ID}`);
    assert.deepStrictEqual([doc.kind, doc.key, doc.version, doc.stage, doc.amount, doc.maxPerInviter, doc.paused, doc.updatedBy, doc.createdBy],
      [ib.CONFIG_ID, ib.CONFIG_ID, 1, 'public', 10000, 20, false, SA, SA]);
    assert.deepStrictEqual(doc.counters, { grantedAmount: 0, grantedCount: 0, spentAmount: 0, expiredAmount: 0, revokedAmount: 0, forfeitedAmount: 0 });
    assert.ok(inc.isSpecialProgram(ib.CONFIG_ID, doc));
    const v1 = w.db._data(`incentive_program_versions/${ib.CONFIG_ID}_v1`);
    assert.deepStrictEqual([v1.version, v1.kind, v1.config.amount, v1.config.testerIds, v1.reason, v1.actor], [1, 'config', 10000, [A], 'ишга тушириш', SA]);
    const audits = () => w.db._paths('admin_audit').map((k) => w.db._data(k));
    assert.strictEqual(audits().length, 1);
    assert.deepStrictEqual([audits()[0].kind, audits()[0].action, audits()[0].before, audits()[0].after.amount, audits()[0].actor, audits()[0].version,
      audits()[0].target], ['invite_bonus_config', 'inviteBonusConfig', null, 10000, SA, 1, `incentive_programs/${ib.CONFIG_ID}`]);
    // ўзгаришсиз → changed:false, янги нусха/аудит йўқ
    const before = w.db._fingerprint();
    assert.deepStrictEqual((await w.setConfig({ testerIds: [A] }, 'такрор')).changed, false);
    assert.strictEqual(w.db._fingerprint(), before);
    // baseVersion зиддияти
    const cf = await w.fail('adminSetInviteBonusConfig', { config: cfgOf({ amount: 12000 }), reason: 'xxx', baseVersion: 0 }, SA);
    assert.deepStrictEqual([cf.code, cf.status, cf.details.version], ['CONFIG_VERSION_CONFLICT', 'failed-precondition', 1]);
    // текширув
    const noAmount = cfgOf(); delete noAmount.amount;
    assert.strictEqual((await w.fail('adminSetInviteBonusConfig', { config: noAmount, reason: 'xxx' }, SA)).code, 'VALIDATION_amount');
    assert.strictEqual((await w.fail('adminSetInviteBonusConfig', { config: cfgOf({ amount: 100.5 }), reason: 'xxx' }, SA)).code, 'VALIDATION_amount');
    assert.strictEqual((await w.fail('adminSetInviteBonusConfig', { config: cfgOf({ maxPerInviter: 0 }), reason: 'xxx' }, SA)).code, 'VALIDATION_maxPerInviter');
    assert.strictEqual((await w.fail('adminSetInviteBonusConfig', { config: cfgOf(), reason: 'x' }, SA)).code, 'VALIDATION_reason');
    assert.strictEqual((await w.fail('adminSetInviteBonusConfig', { reason: 'xxx' }, SA)).code, 'VALIDATION_config');
    assert.strictEqual(w.db._fingerprint(), before); // рад — ҳеч нарса ёзилмади
    // 2-ўзгариш: version 2, before/after, changedKeys; counters сақланади
    w.db._seed(`incentive_programs/${ib.CONFIG_ID}`, { ...w.db._data(`incentive_programs/${ib.CONFIG_ID}`),
      counters: { grantedAmount: 30000, grantedCount: 3, spentAmount: 0, expiredAmount: 0, revokedAmount: 0, forfeitedAmount: 0 } });
    const r2 = await w.setConfig({ testerIds: [A], amount: 15000, paused: true }, 'сумма оширилди');
    assert.deepStrictEqual([r2.changed, r2.version], [true, 2]);
    const a2 = audits().find((x) => x.version === 2);
    assert.deepStrictEqual([a2.before.amount, a2.after.amount, a2.before.paused, a2.after.paused, a2.changedKeys, a2.reason],
      [10000, 15000, false, true, ['amount', 'paused'], 'сумма оширилди']);
    assert.ok(w.db._data(`incentive_program_versions/${ib.CONFIG_ID}_v2`));
    assert.strictEqual(w.db._data(`incentive_programs/${ib.CONFIG_ID}`).counters.grantedAmount, 30000);
    const g = await w.call('adminGetInviteBonusConfig', {}, AD);
    assert.deepStrictEqual([g.exists, g.version, g.config.amount, g.config.paused, g.totals.rewardedInvitees, g.totals.grantedAmount, g.updatedBy, g.updatedAtMs],
      [true, 2, 15000, true, 3, 30000, '***0001', T0]);
    // лог: админ рақами тўлиқ эмас, тестерлар рўйхати логда йўқ
    assert.ok(w.logs.some((l) => l.includes('"action":"adminSetInviteBonusConfig"') && l.includes('"result":"changed"')));
    assert.ok(!w.logs.some((l) => /998\d{9}/.test(l)));
  });

  // ══════════ Ҳавола ══════════
  await check('L1 getMyInviteLink: телефон токени шарт; код бир марта яратилади; дастур ўчиқ — ҳавола бор, enabled:false', async () => {
    const w = world();
    w.addUser(A);
    assert.deepStrictEqual([(await w.fail('getMyInviteLink', {}, null)).code, (await w.fail('getMyInviteLink', {}, null)).status], ['PHONE_REQUIRED', 'unauthenticated']);
    // аноним сессия (auth бор, телефон йўқ) — рад
    let anon = null;
    try { await w.run(() => w.fns.getMyInviteLink.run({}, { auth: { uid: 'anon1', token: {} } })); } catch (e) { anon = e; }
    assert.deepStrictEqual([anon.code, anon.details.code], ['unauthenticated', 'PHONE_REQUIRED']);
    assert.strictEqual(w.db._paths(ib.CODES).length, 0);
    const r = await w.call('getMyInviteLink', {}, A);
    assert.deepStrictEqual(Object.keys(r).sort(), ['amount', 'code', 'enabled', 'maxPerInviter', 'ok', 'rewardedCount', 'url']);
    assert.ok(ib.CODE_RE.test(r.code));
    assert.deepStrictEqual([r.ok, r.url, r.enabled, r.amount, r.maxPerInviter, r.rewardedCount], [true, `${BASE}/r/${r.code}`, false, null, null, 0]);
    assert.ok(!r.code.includes(A.slice(-4)) && !r.url.includes(A));
    const codeDoc = w.db._data(`${ib.CODES}/${r.code}`);
    assert.deepStrictEqual([codeDoc.ownerKey, codeDoc.ownerAuthUid, codeDoc.createdAtMs], [A, `uid_${A}`, T0]);
    assert.deepStrictEqual([w.db._data(`${ib.OWNERS}/${A}`).code, w.db._data(`${ib.OWNERS}/${A}`).rewardedCount], [r.code, 0]);
    // иккинчи чақирув — ўша код, ёзув йўқ
    const fp = w.db._fingerprint();
    w.advance(DAY);
    const r2 = await w.call('getMyInviteLink', {}, A);
    assert.strictEqual(r2.code, r.code);
    assert.strictEqual(w.db._fingerprint(), fp);
    assert.strictEqual(w.db._paths(ib.CODES).length, 1);
    // эски 9 хонали users ҳужжати ва профилсиз ҳисоб ҳам ҳавола олади
    w.authUsers.set('+998903330001', { uid: 'uid_l', creationMs: T0 - DAY });
    w.db._seed('users/903330001', { role: 'user', districtId: 'gurlan' });
    assert.ok(ib.CODE_RE.test((await w.call('getMyInviteLink', {}, '998903330001')).code));
    assert.ok(w.db._data(`${ib.OWNERS}/998903330001`));
    assert.ok(ib.CODE_RE.test((await w.call('getMyInviteLink', {}, '998903330002')).code));
  });

  await check('L2 getMyInviteLink: параллел 2 чақирув — битта код; банд код — янгиси билан қайта уриниш', async () => {
    const w = world();
    w.addUser(A);
    const [r1, r2] = await Promise.all([w.call('getMyInviteLink', {}, A), w.call('getMyInviteLink', {}, A)]);
    assert.strictEqual(r1.code, r2.code);
    assert.strictEqual(w.db._paths(ib.CODES).length, 1);
    assert.strictEqual(w.db._data(`${ib.OWNERS}/${A}`).code, r1.code);
    // тўқнашув: биринчи тавсия этилган код банд → иккинчиси олинади
    const seq = ['aaaaaaaaaa', 'aaaaaaaaaa', 'bbbbbbbbbb'];
    const w2 = world({ newCode: () => seq.shift() });
    w2.addUser(A); w2.addUser(B);
    assert.strictEqual((await w2.call('getMyInviteLink', {}, A)).code, 'aaaaaaaaaa');
    assert.strictEqual((await w2.call('getMyInviteLink', {}, B)).code, 'bbbbbbbbbb');
    assert.strictEqual(w2.db._data(`${ib.CODES}/aaaaaaaaaa`).ownerKey, A);
    // ҳамма уриниш банд — хато (ёзув йўқ)
    const w3 = world({ newCode: () => 'cccccccccc' });
    w3.addUser(A); w3.addUser(B);
    await w3.call('getMyInviteLink', {}, A);
    const f = await w3.fail('getMyInviteLink', {}, B);
    assert.deepStrictEqual([f.code, f.status], ['INVITE_CODE_COLLISION', 'unavailable']);
    assert.strictEqual(w3.db._data(`${ib.OWNERS}/${B}`), undefined);
  });

  await check('L3 getMyInviteLink: enabled/amount/maxPerInviter — фақат дастур шу чақирувчи учун очиқ бўлса', async () => {
    const w = world();
    w.addUser(A); w.addUser(B, { districtId: 'urganch' });
    await w.setConfig({ stage: 'internal', testerIds: [A] });
    const a = await w.call('getMyInviteLink', {}, A);
    const b = await w.call('getMyInviteLink', {}, B);
    assert.deepStrictEqual([a.enabled, a.amount, a.maxPerInviter], [true, 10000, 20]);
    assert.deepStrictEqual([b.enabled, b.amount, b.maxPerInviter], [false, null, null]);
    await w.setConfig({ stage: 'pilot', pilotDistrictIds: ['urganch'] });
    assert.strictEqual((await w.call('getMyInviteLink', {}, A)).enabled, false);
    assert.strictEqual((await w.call('getMyInviteLink', {}, B)).enabled, true);
    await w.setConfig({ stage: 'public' });
    assert.strictEqual((await w.call('getMyInviteLink', {}, A)).enabled, true);
    await w.setConfig({ stage: 'public', paused: true });
    assert.deepStrictEqual([(await w.call('getMyInviteLink', {}, A)).enabled, (await w.call('getMyInviteLink', {}, A)).amount], [false, null]);
    await w.setConfig({ stage: 'off' });
    assert.strictEqual((await w.call('getMyInviteLink', {}, A)).enabled, false);
    assert.strictEqual((await w.call('getMyInviteLink', {}, A)).code, a.code);
  });

  // ══════════ Саҳифа ══════════
  await check('H1 /r/<code>: 200, кеш йўқ, 0 ўқиш; мавжуд ва номаълум код — бир хил саҳифа; нотўғри шакл — referrer йўқ', async () => {
    const w = world();
    w.addUser(A);
    const code = await w.link(A);
    const page = async (reqPath, lang) => {
      const res = { headers: {}, set(k, v) { this.headers[k] = v; return this; }, status(c) { this.code = c; return this; }, send(b) { this.body = b; return this; } };
      const reads = w.db._stats.reads;
      const fp = w.db._fingerprint();
      await w.run(() => w.api.handleInvitePage({ path: reqPath, get: (h) => (h === 'accept-language' ? lang : undefined) }, res));
      assert.strictEqual(w.db._stats.reads, reads); // база ўқилмайди
      assert.strictEqual(w.db._fingerprint(), fp);
      return res;
    };
    const known = await page(`/r/${code}`, 'uz-UZ');
    const unknown = await page('/r/zzzzzzzz99', 'uz-UZ');
    assert.deepStrictEqual([known.code, known.headers['Cache-Control'], known.headers['X-Robots-Tag']], [200, 'private, no-store', 'noindex']);
    assert.strictEqual(known.body.split(code).join('#'), unknown.body.split('zzzzzzzz99').join('#'));
    assert.ok(known.body.includes(`referrer=ava_ref%3D${code}`) && known.body.includes(`href="${APK}"`));
    assert.ok(!known.body.includes(A) && !known.body.includes('User 01'));
    const upper = await page(`/r/${code.toUpperCase()}/`, 'uz');
    assert.ok(upper.body.includes(`referrer=ava_ref%3D${code}`));
    const bad = await page('/r/not-a-code', 'ru-RU,ru;q=0.9');
    assert.ok(bad.code === 200 && !bad.body.includes('referrer=') && bad.body.includes('<html lang="ru">'));
    const empty = await page('/r/', 'uz');
    assert.ok(empty.code === 200 && !empty.body.includes('referrer='));
    assert.strictEqual(typeof w.fns.inviteBonusPage, 'function');
    assert.strictEqual((w.fns.inviteBonusPage.__trigger || {}).maxInstances, 20); // fnCaps.http
  });

  // ══════════ Даъво ва грант ══════════
  await check('G1 ижобий: иккаласи тасдиқланган → грант таклиф қилувчига (бутун сўм), журнал, ҳисоблагичлар, хабарнома; шахсий маълумот йўқ', async () => {
    const { w, code } = await scene({ inviter: { appLang: 'uz_Latn' } });
    const r = await w.call('claimInvite', { code, deviceFingerprintHash: 'ignored', fingerprint: { any: 'thing' } }, X);
    assert.deepStrictEqual(r, { ok: true, status: 'granted' });
    const gs = w.grants();
    assert.strictEqual(gs.length, 1);
    const g = gs[0];
    assert.ok(/^ava_invite_\d{15}$/.test(g.id) && /^[A-Za-z0-9_-]{2,60}_\d{9,15}$/.test(g.id)); // adminRevokeIncentiveGrant қолипи
    assert.deepStrictEqual([g.uid, g.personKey, g.programId, g.programKey, g.bonusKind, g.amount, g.remaining, g.buckets, g.maxOrderSharePct, g.scope,
      g.status, g.configVersion], [A, A, ib.CONFIG_ID, ib.CONFIG_ID, 'invite', 10000, 10000, { supermarket: 10000 }, 50, 'supermarket', 'active', 1]);
    assert.strictEqual(g.expiresAt.toMillis(), w.now() + 365 * DAY);
    assert.ok(Number.isSafeInteger(g.amount));
    assert.strictEqual(w.balance(A), 10000);
    assert.strictEqual(w.balance(X), 0); // таклиф қилинганга ҳеч нарса берилмайди
    const led = w.db._data(`incentive_ledger/grant_${g.id}`);
    assert.deepStrictEqual([led.type, led.uid, led.programId, led.grantId, led.amount, led.actor, led.configVersion],
      ['grant', A, ib.CONFIG_ID, g.id, 10000, 'system:invite_bonus', 1]);
    // грант ва журнални эгаси ўқий олади — уларда таклиф қилинганнинг рақами бўлмаслиги шарт
    assert.ok(!JSON.stringify(g).includes(X) && !JSON.stringify(led).includes(X) && !g.id.includes(X.slice(3)));
    const cl = w.claim(X);
    assert.deepStrictEqual([cl.status, cl.inviterKey, cl.inviteeKey, cl.code, cl.grantId, cl.amount, cl.configVersion, cl.deviceKey, cl.pendingReason],
      ['granted', A, X, code, g.id, 10000, 1, devKey(X), undefined]);
    assert.deepStrictEqual([w.db._data(`${ib.OWNERS}/${A}`).rewardedCount, w.db._data(`${ib.OWNERS}/${A}`).rewardedAmount], [1, 10000]);
    const prog = w.db._data(`incentive_programs/${ib.CONFIG_ID}`);
    assert.deepStrictEqual([prog.counters.grantedAmount, prog.counters.grantedCount, prog.version], [10000, 1, 1]);
    const dayDoc = w.db._data(`incentive_budget_days/${ib.CONFIG_ID}_${inc.tashkentDayKey(w.now())}`);
    assert.deepStrictEqual([dayDoc.programId, dayDoc.grantedAmount], [ib.CONFIG_ID, 10000]);
    const dc = w.db._data(`incentive_device_claims/${ib.GRANT_PREFIX}_${devKey(X)}`);
    assert.deepStrictEqual([dc.personKey, dc.programId, dc.keyVersion], [X, ib.GRANT_PREFIX, deviceKeys.KEY_VERSION]);
    assert.deepStrictEqual([w.db._data('incentive_region_budgets/_none').granted, w.db._data('incentive_region_budgets/_none').grantedCount], [10000, 1]);
    // хабарнома: таклиф қилувчига, унинг тилида, таклиф қилинган ҳақида маълумотсиз
    assert.strictEqual(w.notes.length, 1);
    const n = w.notes[0];
    assert.deepStrictEqual([n.userId, n.title, n.source, n.dataType, n.category], [A, 'Taklifingiz uçun bonus!', 'invite_bonus', 'invite_bonus', 'info']);
    assert.ok(n.body.includes('10 000') && n.body.includes('365') && !n.body.includes('{') && !n.body.includes(X) && !/hamyon/i.test(n.body));
    assert.strictEqual(convertText(n.body), n.body);
    const t = await w.call('adminGetInviteBonusConfig', {}, AD);
    assert.deepStrictEqual([t.totals.rewardedInvitees, t.totals.grantedAmount, t.totals.pendingClaims, t.totals.todayGrantedAmount], [1, 10000, 0, 10000]);
    assert.strictEqual((await w.call('getMyInviteLink', {}, A)).rewardedCount, 1);
  });

  await check('G2 ўзини ўзи таклиф қилиш — рад, ҳеч нарса ёзилмайди (шахс калити; эски 9 хонали users id; Auth uid)', async () => {
    const w = world();
    w.addUser(A, { createdMs: T0 - HOUR });
    await w.setConfig();
    const code = await w.link(A);
    w.advance(HOUR);
    const fp = w.db._fingerprint();
    const f = await w.fail('claimInvite', { code }, A);
    assert.deepStrictEqual([f.code, f.status, f.details.final], ['SELF_INVITE', 'failed-precondition', true]);
    assert.strictEqual(w.db._fingerprint(), fp);
    // код эгасининг Auth uid'и чақирувчиники билан бир хил (бошқа рақам токени) — рад
    w.addUser(X, { createdMs: w.now() });
    w.db._seed(`${ib.CODES}/${code}`, { ...w.db._data(`${ib.CODES}/${code}`), ownerAuthUid: `uid_${X}` });
    const fp2 = w.db._fingerprint();
    assert.strictEqual((await w.fail('claimInvite', { code }, X)).code, 'SELF_INVITE');
    assert.strictEqual(w.db._fingerprint(), fp2);
    assert.strictEqual(w.grants().length, 0);
  });

  await check('G3 эски ҳисоб — рад (NOT_NEW_USER); чегара: айнан ойна — ўтади, +1 с — рад; ойна админ қийматидан', async () => {
    // чегара: 72 соат айнан
    const ok = await scene({ invitee: {} });
    ok.w.setNow(ok.w.authUsers.get(`+${X}`).creationMs + 72 * HOUR);
    assert.strictEqual((await ok.w.call('claimInvite', { code: ok.code }, X)).status, 'granted');
    const late = await scene();
    late.w.setNow(late.w.authUsers.get(`+${X}`).creationMs + 72 * HOUR + 1000);
    const fp = late.w.db._fingerprint();
    const f = await late.w.fail('claimInvite', { code: late.code }, X);
    assert.deepStrictEqual([f.code, f.details.final], ['NOT_NEW_USER', true]);
    assert.strictEqual(late.w.db._fingerprint(), fp);
    // админ ойнани 1 соат қилди → 2 соатлик ҳисоб эски
    const short = await scene({ cfg: { newUserWindowHours: 1 } });
    short.w.advance(HOUR + 1000);
    assert.strictEqual((await short.w.fail('claimInvite', { code: short.code }, X)).code, 'NOT_NEW_USER');
    // Auth'дан вақтни олиб бўлмади — рад (қайта уриниш мумкин), ёзув йўқ
    const unk = await scene();
    unk.w.authUsers.delete(`+${X}`);
    const fp2 = unk.w.db._fingerprint();
    const u = await unk.w.fail('claimInvite', { code: unk.code }, X);
    assert.deepStrictEqual([u.code, u.status, u.details.final], ['ACCOUNT_AGE_UNKNOWN', 'unavailable', false]);
    assert.strictEqual(unk.w.db._fingerprint(), fp2);
  });

  await check('G4 ҳисоб код яратилишидан ОЛДИН очилган — рад (REGISTERED_BEFORE_INVITE), ёзув йўқ', async () => {
    const w = world();
    w.addUser(A);
    await w.setConfig();
    w.addUser(X, { createdMs: T0 - HOUR }); // X аввал рўйхатдан ўтган
    const code = await w.link(A); // код T0 да
    w.advance(HOUR);
    const fp = w.db._fingerprint();
    const f = await w.fail('claimInvite', { code }, X);
    assert.deepStrictEqual([f.code, f.details.final], ['REGISTERED_BEFORE_INVITE', true]);
    assert.strictEqual(w.db._fingerprint(), fp);
    // айнан бир сонияда — ҳам рад (қатъий «кейин»)
    w.addUser(Y, { createdMs: T0 });
    assert.strictEqual((await w.fail('claimInvite', { code }, Y)).code, 'REGISTERED_BEFORE_INVITE');
  });

  await check('G5 бир одам — умрда битта даъво: бошқа код билан такрор — рад (ALREADY_CLAIMED), иккинчи таклиф қилувчига ҳеч нарса', async () => {
    const { w, code } = await scene();
    w.addUser(B);
    w.setNow(T0 + 30 * 60000);
    const codeB = await w.link(B); // X рўйхатидан олдин яратилган
    w.setNow(T0 + 2 * HOUR);
    assert.strictEqual((await w.call('claimInvite', { code }, X)).status, 'granted');
    const fp = w.db._fingerprint();
    const f = await w.fail('claimInvite', { code: codeB }, X);
    assert.deepStrictEqual([f.code, f.status, f.details.final], ['ALREADY_CLAIMED', 'failed-precondition', true]);
    assert.strictEqual(w.db._fingerprint(), fp);
    assert.deepStrictEqual([w.grants().length, w.balance(A), w.balance(B)], [1, 10000, 0]);
    // кутаётган (pending) даъво ҳам боғлайди: Y тасдиқсиз A кодини ишлатди → B коди рад
    w.addUser(Y, { createdMs: T0 + HOUR, verified: false });
    assert.strictEqual((await w.call('claimInvite', { code }, Y)).status, 'pending');
    assert.strictEqual((await w.fail('claimInvite', { code: codeB }, Y)).code, 'ALREADY_CLAIMED');
  });

  await check('G6 қурилма: бир қурилма — битта даъво; таклиф қилувчининг қурилмаси; эски қурилма; бошқа шахс рўйхат бонуси; алиас йўқ', async () => {
    // (а) X даъво қилди, кейин ўша телефон Y рақамига ўтди (алиас/боғланиш кўчди, firstRegisteredAt сақланади)
    const s = await scene();
    assert.strictEqual((await s.w.call('claimInvite', { code: s.code }, X)).status, 'granted');
    s.w.addUser(Y, { createdMs: s.w.now(), device: X, deviceFirstMs: s.w.authUsers.get(`+${X}`).creationMs - 5000 });
    s.w.advance(HOUR);
    let fp = s.w.db._fingerprint();
    let f = await s.w.fail('claimInvite', { code: s.code }, Y);
    assert.deepStrictEqual([f.code, f.details.final], ['DEVICE_TAKEN', true]);
    assert.strictEqual(s.w.db._fingerprint(), fp);
    assert.deepStrictEqual([s.w.grants().length, s.w.balance(A)], [1, 10000]);
    // (б) таклиф қилинганнинг қурилмаси — таклиф қилувчиники
    const same = await scene({ invitee: { device: A, bind: false } });
    fp = same.w.db._fingerprint();
    f = await same.w.fail('claimInvite', { code: same.code }, X);
    assert.strictEqual(f.code, 'SAME_DEVICE_AS_INVITER');
    assert.strictEqual(same.w.db._fingerprint(), fp);
    // (в) қурилма AVA'да код яратилишидан олдин рўйхатдан ўтган (эски ҳисобга боғланган эди)
    const old = await scene({ invitee: { deviceFirstMs: T0 - 30 * DAY } });
    fp = old.w.db._fingerprint();
    assert.strictEqual((await old.w.fail('claimInvite', { code: old.code }, X)).code, 'DEVICE_NOT_NEW');
    assert.strictEqual(old.w.db._fingerprint(), fp);
    // (в2) код эски: қурилма коддан кейин, лекин шу ҳисобдан «ойна»дан кўпроқ олдин рўйхатдан ўтган
    const w2 = world();
    w2.addUser(A);
    await w2.setConfig();
    const code2 = await w2.link(A);
    w2.advance(40 * DAY);
    w2.addUser(X, { createdMs: w2.now(), deviceFirstMs: T0 + DAY });
    w2.advance(HOUR);
    assert.strictEqual((await w2.fail('claimInvite', { code: code2 }, X)).code, 'DEVICE_NOT_NEW');
    // (в3) боғланиш ҳужжатида биринчи рўйхат вақти йўқ (эски ёзув) ёки боғланиш бошқа рақамда — янги эмас
    const nof = await scene();
    nof.w.db._seed(`device_bindings/${devKey(X)}`, { phone: X, keyVersion: 2 });
    assert.strictEqual((await nof.w.fail('claimInvite', { code: nof.code }, X)).code, 'DEVICE_NOT_NEW');
    const oth = await scene();
    oth.w.db._seed(`device_bindings/${devKey(X)}`, { ...oth.w.db._data(`device_bindings/${devKey(X)}`), phone: Z });
    assert.strictEqual((await oth.w.fail('claimInvite', { code: oth.code }, X)).code, 'DEVICE_NOT_NEW');
    // (г) шу қурилмада бошқа шахс оилавий рўйхат бонусини олган
    const reg = await scene();
    reg.w.db._seed(`incentive_device_claims/${fb.REG_PREFIX}_${devKey(X)}`, { programId: fb.REG_PREFIX, personKey: Z, keyVersion: 2 });
    fp = reg.w.db._fingerprint();
    assert.strictEqual((await reg.w.fail('claimInvite', { code: reg.code }, X)).code, 'DEVICE_NOT_NEW');
    assert.strictEqual(reg.w.db._fingerprint(), fp);
    // ўзининг рўйхат бонуси даъвоси — тўсиқ эмас
    const own = await scene();
    own.w.db._seed(`incentive_device_claims/${fb.REG_PREFIX}_${devKey(X)}`, { programId: fb.REG_PREFIX, personKey: X, keyVersion: 2 });
    assert.strictEqual((await own.w.call('claimInvite', { code: own.code }, X)).status, 'granted');
    // (д) қурилма алиаси йўқ
    const nod = await scene({ invitee: { device: null } });
    fp = nod.w.db._fingerprint();
    f = await nod.w.fail('claimInvite', { code: nod.code }, X);
    assert.deepStrictEqual([f.code, f.details.final], ['NO_DEVICE', false]);
    assert.strictEqual(nod.w.db._fingerprint(), fp);
  });

  await check('G7 босқич ТАКЛИФ ҚИЛУВЧИ бўйича: off / рўйхатда йўқ — рад ва ҳеч нарса ёзилмайди; тестер таклиф қилувчи — грант', async () => {
    const off = await scene({ cfg: { stage: 'off' } });
    let fp = off.w.db._fingerprint();
    let f = await off.w.fail('claimInvite', { code: off.code }, X);
    assert.deepStrictEqual([f.code, f.status, f.details.final], ['PROGRAM_OFF', 'failed-precondition', false]);
    assert.strictEqual(off.w.db._fingerprint(), fp);
    assert.strictEqual(off.w.claim(X), undefined);
    assert.strictEqual(off.w.db._data(`incentive_device_claims/${ib.GRANT_PREFIX}_${devKey(X)}`), undefined);
    // конфиг умуман йўқ
    const none = await scene({ config: false });
    fp = none.w.db._fingerprint();
    assert.strictEqual((await none.w.fail('claimInvite', { code: none.code }, X)).code, 'PROGRAM_OFF');
    assert.strictEqual(none.w.db._fingerprint(), fp);
    // internal: таклиф қилинган тестер, таклиф қилувчи эмас — рад
    const notIn = await scene({ cfg: { stage: 'internal', testerIds: [X] } });
    fp = notIn.w.db._fingerprint();
    assert.strictEqual((await notIn.w.fail('claimInvite', { code: notIn.code }, X)).code, 'NOT_IN_STAGE');
    assert.strictEqual(notIn.w.db._fingerprint(), fp);
    // internal: таклиф қилувчи тестер (таклиф қилинган — йўқ) — грант
    const inS = await scene({ cfg: { stage: 'internal', testerIds: [A] } });
    assert.strictEqual((await inS.w.call('claimInvite', { code: inS.code }, X)).status, 'granted');
    // pilot: таклиф қилувчининг тумани
    const pil = await scene({ cfg: { stage: 'pilot', pilotDistrictIds: ['urganch'] }, inviter: { districtId: 'urganch' }, invitee: { districtId: 'xiva' } });
    assert.strictEqual((await pil.w.call('claimInvite', { code: pil.code }, X)).status, 'granted');
    const pilNo = await scene({ cfg: { stage: 'pilot', pilotDistrictIds: ['urganch'] }, inviter: { districtId: 'gurlan' }, invitee: { districtId: 'urganch' } });
    assert.strictEqual((await pilNo.w.fail('claimInvite', { code: pilNo.code }, X)).code, 'NOT_IN_STAGE');
  });

  await check('G8 бир кишига чеклов (maxPerInviter): етгач — грант йўқ (pending INVITER_CAP_REACHED); админ оширса — берилади', async () => {
    const { w, code } = await scene({ cfg: { maxPerInviter: 1 } });
    assert.strictEqual((await w.call('claimInvite', { code }, X)).status, 'granted');
    w.addUser(Y, { createdMs: w.now() - HOUR });
    const r = await w.call('claimInvite', { code }, Y);
    assert.deepStrictEqual(r, { ok: true, status: 'pending', reason: 'INVITER_CAP_REACHED' });
    assert.deepStrictEqual([w.grants().length, w.balance(A), w.db._data(`${ib.OWNERS}/${A}`).rewardedCount, w.notes.length], [1, 10000, 1, 1]);
    assert.deepStrictEqual([w.claim(Y).status, w.claim(Y).pendingReason], ['pending', 'INVITER_CAP_REACHED']);
    // такрор — ўша натижа, ёзув йўқ
    const fp = w.db._fingerprint();
    assert.deepStrictEqual(await w.call('claimInvite', { code }, Y), r);
    assert.strictEqual(w.db._fingerprint(), fp);
    assert.strictEqual((await w.call('adminGetInviteBonusConfig', {}, AD)).totals.pendingClaims, 1);
    await w.setConfig({ maxPerInviter: 2 }, 'чеклов оширилди');
    assert.deepStrictEqual(await w.call('claimInvite', { code }, Y), { ok: true, status: 'granted' });
    assert.deepStrictEqual([w.grants().length, w.balance(A), w.db._data(`${ib.OWNERS}/${A}`).rewardedCount, w.claim(Y).pendingReason], [2, 20000, 2, undefined]);
    assert.strictEqual(w.grants().find((g) => g.id === w.claim(Y).grantId).configVersion, 2);
  });

  await check('G9 бюджет: умумий тугаган — грант йўқ (BUDGET_EXHAUSTED); кунлик тугаган — эртага берилади (Тошкент куни)', async () => {
    // умумий: 15 000 бюджет, 10 000 дан — иккинчисига етмайди
    const t = await scene({ cfg: { budgetTotal: 15000 } });
    assert.strictEqual((await t.w.call('claimInvite', { code: t.code }, X)).status, 'granted');
    t.w.addUser(B);
    t.w.addUser(Y, { createdMs: t.w.now() - 30 * 60000 });
    t.w.setNow(T0 + 30 * 60000);
    const codeB = await t.w.link(B);
    t.w.setNow(T0 + 3 * HOUR);
    assert.deepStrictEqual(await t.w.call('claimInvite', { code: codeB }, Y), { ok: true, status: 'pending', reason: 'BUDGET_EXHAUSTED' });
    assert.deepStrictEqual([t.w.grants().length, t.w.balance(B), t.w.db._data(`incentive_programs/${ib.CONFIG_ID}`).counters.grantedAmount], [1, 0, 10000]);
    // айнан чегара: бюджет = 20 000 бўлса иккинчиси сиғади
    await t.w.setConfig({ budgetTotal: 20000 }, 'бюджет оширилди');
    assert.strictEqual((await t.w.call('claimInvite', { code: codeB }, Y)).status, 'granted');
    assert.deepStrictEqual([t.w.balance(B), t.w.db._data(`incentive_programs/${ib.CONFIG_ID}`).counters.grantedAmount], [10000, 20000]);
    // кунлик: кунига 10 000
    const d = await scene({ cfg: { budgetDaily: 10000 } });
    assert.strictEqual((await d.w.call('claimInvite', { code: d.code }, X)).status, 'granted');
    d.w.addUser(Y, { createdMs: d.w.now() - HOUR });
    assert.deepStrictEqual(await d.w.call('claimInvite', { code: d.code }, Y), { ok: true, status: 'pending', reason: 'DAILY_BUDGET_EXHAUSTED' });
    assert.deepStrictEqual([d.w.grants().length, d.w.balance(A)], [1, 10000]);
    d.w.advance(DAY); // эртаси кун (ҳисоб ҳали «ойна» ичида бўлиши шарт эмас — даъво ёзилган)
    assert.strictEqual((await d.w.call('claimInvite', { code: d.code }, Y)).status, 'granted');
    assert.deepStrictEqual([d.w.grants().length, d.w.balance(A)], [2, 20000]);
    assert.strictEqual(d.w.db._data(`incentive_budget_days/${ib.CONFIG_ID}_${inc.tashkentDayKey(d.w.now())}`).grantedAmount, 10000);
  });

  await check('G10 сумма киритилмаган — тўлов йўқ: рад (PROGRAM_NOT_CONFIGURED), ҳеч нарса ёзилмайди', async () => {
    const { w, code } = await scene({ config: false });
    w.db._seed(`incentive_programs/${ib.CONFIG_ID}`, { kind: ib.CONFIG_ID, key: ib.CONFIG_ID, version: 1, stage: 'public', maxPerInviter: 20,
      budgetTotal: 1000000, budgetDaily: 0, counters: {} });
    const fp = w.db._fingerprint();
    const f = await w.fail('claimInvite', { code }, X);
    assert.deepStrictEqual([f.code, f.details.final], ['PROGRAM_NOT_CONFIGURED', false]);
    assert.strictEqual(w.db._fingerprint(), fp);
    assert.deepStrictEqual([(await w.call('getMyInviteLink', {}, A)).enabled, (await w.call('getMyInviteLink', {}, A)).amount], [false, null]);
    assert.strictEqual((await w.call('adminGetInviteBonusConfig', {}, AD)).config.amount, null);
    // сумма бузуқ (float) — ҳам тўлов йўқ
    w.db._seed(`incentive_programs/${ib.CONFIG_ID}`, { ...w.db._data(`incentive_programs/${ib.CONFIG_ID}`), amount: 10000.5 });
    assert.strictEqual((await w.fail('claimInvite', { code }, X)).code, 'PROGRAM_NOT_CONFIGURED');
    assert.strictEqual(w.grants().length, 0);
  });

  await check('G11 таклиф қилинган тасдиқланмаган → pending; такрор — ўша натижа; тасдиқдан кейин қайта чақирув → грант (бир марта)', async () => {
    const { w, code } = await scene({ invitee: { verified: false } });
    const r = await w.call('claimInvite', { code }, X);
    assert.deepStrictEqual(r, { ok: true, status: 'pending', reason: 'INVITEE_NOT_VERIFIED' });
    assert.deepStrictEqual([w.grants().length, w.balance(A), w.notes.length], [0, 0, 0]);
    const cl = w.claim(X);
    assert.deepStrictEqual([cl.status, cl.pendingReason, cl.inviterKey, cl.code, cl.deviceKey, cl.inviteeRegisteredAtMs, cl.codeCreatedAtMs],
      ['pending', 'INVITEE_NOT_VERIFIED', A, code, devKey(X), T0 + HOUR, T0]);
    assert.ok(/^ava_invite_\d{15}$/.test(cl.grantId));
    assert.strictEqual(w.db._data(`incentive_device_claims/${ib.GRANT_PREFIX}_${devKey(X)}`).personKey, X);
    const fp = w.db._fingerprint();
    assert.deepStrictEqual(await w.call('claimInvite', { code }, X), r);
    assert.strictEqual(w.db._fingerprint(), fp);
    // «ойна» ўтиб кетгандан кейин ҳам (даъво янги пайтда ёзилган) тасдиқ → грант
    w.advance(10 * DAY);
    w.verify(X);
    assert.deepStrictEqual(await w.call('claimInvite', { code }, X), { ok: true, status: 'granted' });
    assert.deepStrictEqual([w.grants().length, w.grants()[0].id, w.balance(A), w.notes.length, w.claim(X).status], [1, cl.grantId, 10000, 1, 'granted']);
    assert.deepStrictEqual(await w.call('claimInvite', { code }, X), { ok: true, status: 'granted' });
    assert.deepStrictEqual([w.grants().length, w.balance(A), w.notes.length], [1, 10000, 1]);
    // профили ҳали йўқ таклиф қилинган — ҳам pending
    const np = await scene({ invitee: { profile: false } });
    assert.deepStrictEqual(await np.w.call('claimInvite', { code: np.code }, X), { ok: true, status: 'pending', reason: 'INVITEE_NOT_VERIFIED' });
  });

  await check('G12 рақам тасдиқланганда (trigger йўли, onPhoneVerified): ўз даъвоси ва таклиф қилганларининг даъволари берилади', async () => {
    // таклиф қилинган тасдиқланди
    const s = await scene({ invitee: { verified: false } });
    await s.w.call('claimInvite', { code: s.code }, X);
    assert.deepStrictEqual(await s.w.run(() => s.w.api.onPhoneVerified(X)), { checked: 1, granted: 0, failed: 0 }); // ҳали тасдиқланмаган
    s.w.verify(X);
    assert.deepStrictEqual(await s.w.run(() => s.w.api.onPhoneVerified(X)), { checked: 1, granted: 1, failed: 0 });
    assert.deepStrictEqual([s.w.grants().length, s.w.balance(A), s.w.notes.length], [1, 10000, 1]);
    assert.deepStrictEqual(await s.w.run(() => s.w.api.onPhoneVerified(X)), { checked: 0, granted: 0, failed: 0 }); // такрор — иш йўқ
    assert.deepStrictEqual([s.w.grants().length, s.w.balance(A)], [1, 10000]);
    // таклиф қилувчи тасдиқланмаган: икки даъво кутади → тасдиқланганда иккаласи берилади
    const v = await scene({ inviter: { verified: false } });
    v.w.addUser(Y, { createdMs: v.w.now() - HOUR });
    assert.deepStrictEqual(await v.w.call('claimInvite', { code: v.code }, X), { ok: true, status: 'pending', reason: 'INVITER_NOT_VERIFIED' });
    assert.deepStrictEqual(await v.w.call('claimInvite', { code: v.code }, Y), { ok: true, status: 'pending', reason: 'INVITER_NOT_VERIFIED' });
    assert.strictEqual(v.w.grants().length, 0);
    v.w.verify(A);
    assert.deepStrictEqual(await v.w.run(() => v.w.api.onPhoneVerified(A)), { checked: 2, granted: 2, failed: 0 });
    assert.deepStrictEqual([v.w.grants().length, v.w.balance(A), v.w.notes.length, v.w.claim(X).status, v.w.claim(Y).status], [2, 20000, 2, 'granted', 'granted']);
    // эски 9 хонали users id'си билан ҳам (trigger users ҳужжат id'сини беради)
    assert.deepStrictEqual(await v.w.run(() => v.w.api.onPhoneVerified(A.slice(3))), { checked: 0, granted: 0, failed: 0 });
    assert.deepStrictEqual(await v.w.run(() => v.w.api.onPhoneVerified('bad')), { checked: 0, granted: 0, failed: 0 });
  });

  await check('G13 такрор чақирув идемпотент: ўша натижа, битта грант, баланс бир марта, битта хабарнома', async () => {
    const { w, code } = await scene();
    const r1 = await w.call('claimInvite', { code }, X);
    const fp = w.db._fingerprint();
    const r2 = await w.call('claimInvite', { code }, X);
    const r3 = await w.call('claimInvite', { code: code.toUpperCase() }, X);
    assert.deepStrictEqual([r1, r2, r3], [{ ok: true, status: 'granted' }, { ok: true, status: 'granted' }, { ok: true, status: 'granted' }]);
    assert.strictEqual(w.db._fingerprint(), fp);
    assert.deepStrictEqual([w.grants().length, w.balance(A), w.notes.length, w.db._paths('incentive_ledger').length,
      w.db._data(`incentive_programs/${ib.CONFIG_ID}`).counters.grantedCount], [1, 10000, 1, 1, 1]);
  });

  await check('G14 параллел: бир одамнинг 2 та бир вақтдаги даъвоси → битта грант, иккаласига ўша натижа', async () => {
    const { w, code } = await scene();
    const retries = w.db._stats.txRetries;
    const [r1, r2] = await Promise.all([w.call('claimInvite', { code }, X), w.call('claimInvite', { code }, X)]);
    assert.deepStrictEqual([r1, r2], [{ ok: true, status: 'granted' }, { ok: true, status: 'granted' }]);
    assert.ok(w.db._stats.txRetries > retries, 'пойга ҳақиқатан бўлиши керак (транзакция қайта ишга тушган)');
    assert.deepStrictEqual([w.grants().length, w.balance(A), w.notes.length, w.db._paths('incentive_ledger').length,
      w.db._data(`${ib.OWNERS}/${A}`).rewardedCount, w.db._data(`incentive_programs/${ib.CONFIG_ID}`).counters.grantedAmount], [1, 10000, 1, 1, 1, 10000]);
    // 5 та параллел
    const s5 = await scene();
    const rs = await Promise.all([1, 2, 3, 4, 5].map(() => s5.w.call('claimInvite', { code: s5.code }, X)));
    assert.ok(rs.every((r) => r.ok && r.status === 'granted'));
    assert.deepStrictEqual([s5.w.grants().length, s5.w.balance(A), s5.w.notes.length], [1, 10000, 1]);
  });

  await check('G15 параллел: бир одам 2 хил код билан → битта ғолиб; 2 одам охирги ўрин/бюджет учун → битта грант', async () => {
    // бир одам, икки код
    const s = await scene();
    s.w.addUser(B);
    s.w.setNow(T0 + 30 * 60000);
    const codeB = await s.w.link(B);
    s.w.setNow(T0 + 2 * HOUR);
    const settled = await Promise.allSettled([s.w.call('claimInvite', { code: s.code }, X), s.w.call('claimInvite', { code: codeB }, X)]);
    const okN = settled.filter((x) => x.status === 'fulfilled');
    const bad = settled.filter((x) => x.status === 'rejected');
    assert.deepStrictEqual([okN.length, bad.length, bad[0].reason.details.code], [1, 1, 'ALREADY_CLAIMED']);
    assert.deepStrictEqual([s.w.grants().length, s.w.balance(A) + s.w.balance(B), s.w.notes.length], [1, 10000, 1]);
    // икки одам, чеклов 1
    const c = await scene({ cfg: { maxPerInviter: 1 } });
    c.w.addUser(Y, { createdMs: c.w.now() - HOUR });
    const two = await Promise.all([c.w.call('claimInvite', { code: c.code }, X), c.w.call('claimInvite', { code: c.code }, Y)]);
    assert.deepStrictEqual(two.map((r) => r.status).sort(), ['granted', 'pending']);
    assert.strictEqual(two.find((r) => r.status === 'pending').reason, 'INVITER_CAP_REACHED');
    assert.deepStrictEqual([c.w.grants().length, c.w.balance(A), c.w.db._data(`${ib.OWNERS}/${A}`).rewardedCount], [1, 10000, 1]);
    // икки таклиф қилувчи, умумий бюджет биттага етади
    const b = await scene({ cfg: { budgetTotal: 10000 } });
    b.w.addUser(B);
    b.w.setNow(T0 + 30 * 60000);
    const cB = await b.w.link(B);
    b.w.setNow(T0 + 2 * HOUR);
    b.w.addUser(Y, { createdMs: T0 + HOUR });
    const bb = await Promise.all([b.w.call('claimInvite', { code: b.code }, X), b.w.call('claimInvite', { code: cB }, Y)]);
    assert.deepStrictEqual(bb.map((r) => r.status).sort(), ['granted', 'pending']);
    assert.deepStrictEqual([b.w.grants().length, b.w.balance(A) + b.w.balance(B), b.w.db._data(`incentive_programs/${ib.CONFIG_ID}`).counters.grantedAmount],
      [1, 10000, 10000]);
  });

  await check('G16 тўхтатиш (paused): янги даъво — рад, ёзув йўқ; аввал ёзилган кутаётган даъво — тўхтаган пайтда берилмайди, кейин берилади', async () => {
    const p = await scene({ cfg: { paused: true } });
    const fp = p.w.db._fingerprint();
    const f = await p.w.fail('claimInvite', { code: p.code }, X);
    assert.deepStrictEqual([f.code, f.details.final], ['GRANTS_PAUSED', false]);
    assert.strictEqual(p.w.db._fingerprint(), fp);
    const s = await scene({ invitee: { verified: false } });
    await s.w.call('claimInvite', { code: s.code }, X);
    await s.w.setConfig({ paused: true }, 'тўхтатилди');
    s.w.verify(X);
    assert.deepStrictEqual(await s.w.call('claimInvite', { code: s.code }, X), { ok: true, status: 'pending', reason: 'GRANTS_PAUSED' });
    assert.deepStrictEqual([s.w.grants().length, s.w.balance(A), s.w.claim(X).pendingReason], [0, 0, 'GRANTS_PAUSED']);
    await s.w.setConfig({ paused: false }, 'давом эттирилди');
    assert.deepStrictEqual(await s.w.call('claimInvite', { code: s.code }, X), { ok: true, status: 'granted' });
    assert.deepStrictEqual([s.w.grants().length, s.w.balance(A)], [1, 10000]);
    // дастур ўчирилса ҳам кутаётган даъво берилмайди
    const o = await scene({ invitee: { verified: false } });
    await o.w.call('claimInvite', { code: o.code }, X);
    await o.w.setConfig({ stage: 'off' }, 'ўчирилди');
    o.w.verify(X);
    assert.deepStrictEqual(await o.w.call('claimInvite', { code: o.code }, X), { ok: true, status: 'pending', reason: 'PROGRAM_OFF' });
    assert.strictEqual(o.w.grants().length, 0);
  });

  await check('G17 код: нотўғри шакл / номаълум / эгаси йўқ — рад, ёзув йўқ; токенсиз — PHONE_REQUIRED', async () => {
    const { w, code } = await scene();
    const fp = w.db._fingerprint();
    for (const bad of [undefined, '', 'abc', 'abcdefghil', 12345, { a: 1 }]) {
      const f = await w.fail('claimInvite', { code: bad }, X);
      assert.deepStrictEqual([f.code, f.status, f.details.final], ['INVALID_CODE', 'invalid-argument', true], String(bad));
    }
    const u = await w.fail('claimInvite', { code: 'zzzzzzzz99' }, X);
    assert.deepStrictEqual([u.code, u.status, u.details.final], ['INVALID_CODE', 'invalid-argument', true]);
    assert.deepStrictEqual([(await w.fail('claimInvite', { code }, null)).code, (await w.fail('claimInvite', { code }, null)).status], ['PHONE_REQUIRED', 'unauthenticated']);
    assert.strictEqual((await w.fail('claimInvite', null, X)).code, 'INVALID_CODE');
    assert.strictEqual(w.db._fingerprint(), fp);
    // хабар матни 3 тилда
    assert.deepStrictEqual(Object.keys(u.details.messages).sort(), ['ru', 'uz_Cyrl', 'uz_Latn']);
    // таклиф қилувчининг users ҳужжати йўқ (ҳисоб ўчирилган)
    const g = await scene();
    const d = g.w.db._data(`users/${A}`);
    await g.w.db.doc(`users/${A}`).delete();
    const fp2 = g.w.db._fingerprint();
    const f = await g.w.fail('claimInvite', { code: g.code }, X);
    assert.deepStrictEqual([f.code, f.details.final], ['INVITER_NOT_FOUND', true]);
    assert.strictEqual(g.w.db._fingerprint(), fp2);
    assert.ok(d);
  });

  // ══════════ Кузатув, rules, двигател ══════════
  await check('O1 лог: module/action/result/errorCode, рақамлар ниқобланган (***1234), тўлиқ телефон ҳеч қаерда йўқ', async () => {
    const { w, code } = await scene({ invitee: { verified: false } });
    w.logs.length = 0;
    await w.call('claimInvite', { code }, X); // pending
    w.verify(X);
    await w.call('claimInvite', { code }, X); // granted
    await w.call('claimInvite', { code }, X); // duplicate
    await w.fail('claimInvite', { code: 'zzzzzzzz99' }, Y); // rejected
    await w.call('getMyInviteLink', {}, A);
    const rows = w.logs.map((l) => JSON.parse(l));
    assert.ok(rows.every((r) => r.module === 'invite_bonus' && r.action && r.result));
    const claims = rows.filter((r) => r.action === 'claimInvite');
    assert.deepStrictEqual(claims.map((r) => [r.result, r.errorCode, r.duplicate, r.amount]), [
      ['pending', 'INVITEE_NOT_VERIFIED', undefined, undefined], ['granted', undefined, undefined, 10000],
      ['granted', undefined, true, undefined], ['rejected', 'INVALID_CODE', undefined, undefined]]);
    assert.deepStrictEqual([claims[1].userId, claims[1].inviterId], [`***${X.slice(-4)}`, `***${A.slice(-4)}`]);
    assert.ok(claims.every((r) => Number.isFinite(r.durationMs)));
    assert.ok(!w.logs.some((l) => /\d{9,}/.test(l)), 'логда 9+ хонали рақам бўлмаслиги керак');
    assert.ok(!w.logs.some((l) => l.includes(code)));
  });

  await check('R1 firestore.rules: учта янги коллекция мижоз учун ёпиқ (ўқиш ҳам, ёзиш ҳам)', async () => {
    const rules = fs.readFileSync(path.join(__dirname, '..', '..', 'firestore.rules'), 'utf8').replace(/\r\n/g, '\n');
    for (const col of [ib.CODES, ib.OWNERS, ib.CLAIMS]) {
      const m = rules.match(new RegExp(`match /${col}/\\{\\w+\\} \\{\\n([^}]*)\\}`));
      assert.ok(m, `${col}: match блоки йўқ`);
      const body = m[1].split('\n').map((x) => x.trim()).filter(Boolean);
      assert.deepStrictEqual(body, ['allow get, list: if false;', 'allow write: if false;'], col);
      assert.strictEqual(rules.split(`match /${col}/`).length, 2, `${col}: фақат битта блок`);
    }
  });

  await check('I1 двигател билан мослик: махсус дастур (умумий claim/админ тегмайди), stageGate хулқи, грант сарф режасига киради', async () => {
    assert.ok(inc.SPECIAL_PROGRAM_IDS.includes(ib.CONFIG_ID) && inc.isSpecialProgram(ib.CONFIG_ID, null));
    assert.deepStrictEqual([...inc.SERVER_GRANTED_PROGRAM_IDS], [fb.CONFIG_ID, ib.CONFIG_ID]);
    assert.strictEqual(ib.CONFIG_ID, 'ava_invite_bonus');
    // stageGate = evaluateEligibility'нинг босқич қисми (аввалги хулқ)
    const el = (p, u, uid) => inc.evaluateEligibility({ audience: { newUsersSince: 1 }, ...p }, u, { nowMs: 10, uid, registeredMs: 5 });
    assert.deepStrictEqual([inc.stageGate({ stage: 'off' }, {}, { uid: A }), el({ stage: 'off' }, {}, A).code], ['PROGRAM_OFF', 'PROGRAM_OFF']);
    assert.deepStrictEqual([inc.stageGate({}, {}, { uid: A }), el({}, {}, A).code], ['PROGRAM_OFF', 'PROGRAM_OFF']);
    assert.deepStrictEqual([inc.stageGate({ stage: 'internal', internalPhones: [B] }, {}, { uid: A }), el({ stage: 'internal', internalPhones: [B] }, {}, A).code],
      ['NOT_IN_STAGE', 'NOT_IN_STAGE']);
    assert.deepStrictEqual([inc.stageGate({ stage: 'internal', internalPhones: [A] }, {}, { uid: A }), el({ stage: 'internal', internalPhones: [A] }, {}, A).ok], [null, true]);
    assert.deepStrictEqual([inc.stageGate({ stage: 'pilot', pilotDistrictIds: ['g'] }, { districtId: 'u' }, { uid: A }),
      el({ stage: 'pilot', pilotDistrictIds: ['g'] }, { districtId: 'u' }, A).code], ['NOT_IN_STAGE', 'NOT_IN_STAGE']);
    assert.deepStrictEqual([inc.stageGate({ stage: 'pilot', pilotDistrictIds: ['g'] }, { districtId: 'g' }, { uid: A }),
      el({ stage: 'pilot', pilotDistrictIds: ['g'] }, { districtId: 'g' }, A).ok], [null, true]);
    assert.deepStrictEqual([inc.stageGate({ stage: 'public' }, {}, { uid: A }), el({ stage: 'public' }, {}, A).ok], [null, true]);
    // берилган грант мавжуд сарф режасида ишлайди: Супермаркет қатори, буюртманинг 50%
    const { w, code } = await scene();
    await w.call('claimInvite', { code }, X);
    const g = w.grants()[0];
    const grant = { id: g.id, programId: g.programId, remaining: g.remaining, buckets: g.buckets, maxOrderSharePct: g.maxOrderSharePct,
      expiresAtMs: g.expiresAt.toMillis() };
    const plan = inc.computeIncentivePlan([grant], [{ category: 'supermarket', total: 12000 }], w.now());
    assert.deepStrictEqual([plan.total, plan.perGrant[0].grantId, plan.perGrant[0].programId], [6000, g.id, ib.CONFIG_ID]);
    assert.strictEqual(inc.computeIncentivePlan([grant], [{ category: 'oil', total: 12000 }], w.now()).total, 0);
    assert.strictEqual(inc.computeIncentivePlan([grant], [{ category: 'supermarket', total: 12000 }], g.expiresAt.toMillis() + 1).total, 0);
  });

  const failed = results.filter((x) => !x).length;
  console.log(`${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
