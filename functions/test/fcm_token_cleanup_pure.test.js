/**
 * Ўлик FCM токенини тозалаш (эга 2026-12-14 «қўш») — классификатор ва «ҳеч қачон throw йўқ», эмуляторсиз.
 *   node test/fcm_token_cleanup_pure.test.js
 *
 * Хато объектлари — firebase-admin 11.11.1 нинг ЎЗ `FirebaseMessagingError.fromServerError` и орқали
 * (сервер коди → клиент коди харитаси ҳақиқий): `UNREGISTERED`/`NOT_FOUND` → not-registered,
 * `INVALID_ARGUMENT` → invalid-argument (ўлик ЭМАС), `UNAVAILABLE` → server-unavailable ва ҳ.к.
 */
'use strict';
const assert = require('assert');
const path = require('path');
const c = require('../fcm_token_cleanup');

// `firebase-admin/lib/utils/error` — package "exports"да йўқ, шунинг учун мутлақ йўл.
const { FirebaseMessagingError } = require(path.join(path.dirname(require.resolve('firebase-admin')), 'utils', 'error.js'));
const srv = (code, msg) => FirebaseMessagingError.fromServerError(code, msg || 'm');

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};

async function main() {
  await check('P1 ўлик: фақат registration-token-not-registered ва invalid-registration-token (ҳақиқий SDK хатолари)', () => {
    assert.deepStrictEqual([...c.DEAD_TOKEN_CODES].sort(), ['messaging/invalid-registration-token', 'messaging/registration-token-not-registered']);
    for (const code of ['UNREGISTERED', 'NOT_FOUND', 'NotRegistered', 'InvalidRegistration']) {
      const e = srv(code);
      assert.strictEqual(c.classifyFcmError(e), 'dead', `${code} -> ${e.code}`);
      assert.strictEqual(c.isDeadTokenError(e), true);
    }
  });

  await check('P2 вақтинча (ўчирилмайди): invalid-argument, unavailable, internal, quota, third-party-auth, mismatched-credential, unknown', () => {
    const codes = ['INVALID_ARGUMENT', 'InvalidParameters', 'UNAVAILABLE', 'INTERNAL', 'QUOTA_EXCEEDED', 'RESOURCE_EXHAUSTED',
      'THIRD_PARTY_AUTH_ERROR', 'APNS_AUTH_ERROR', 'SENDER_ID_MISMATCH', 'PERMISSION_DENIED', 'UNSPECIFIED_ERROR', 'MessageTooBig', 'XYZ'];
    for (const code of codes) {
      const e = srv(code, 'The registration token is not a valid FCM registration token');
      assert.strictEqual(c.classifyFcmError(e), 'transient', `${code} -> ${e.code}`);
    }
    // invalid-argument: SDK фақат код + матн беради (тузилмали «токен» белгиси йўқ) — матнда «token» бўлса ҳам ўлик эмас.
    assert.strictEqual(srv('INVALID_ARGUMENT').code, 'messaging/invalid-argument');
    assert.deepStrictEqual(Object.keys(srv('INVALID_ARGUMENT')).sort(), ['codePrefix', 'errorInfo']);
  });

  await check('P3 чегара: хато йўқ → none; оддий Error / Firestore рақамли коди / префикссиз код → transient', () => {
    assert.strictEqual(c.classifyFcmError(null), 'none');
    assert.strictEqual(c.classifyFcmError(undefined), 'none');
    assert.strictEqual(c.classifyFcmError(new Error('fcm down')), 'transient');
    assert.strictEqual(c.classifyFcmError(Object.assign(new Error('x'), { code: 5 })), 'transient');
    assert.strictEqual(c.classifyFcmError({ code: 'registration-token-not-registered' }), 'transient');
    assert.strictEqual(c.classifyFcmError({ code: 'MESSAGING/REGISTRATION-TOKEN-NOT-REGISTERED' }), 'transient');
    // `errorInfo.code` йўли (getter бўлмаган объект ҳам)
    assert.strictEqual(c.classifyFcmError({ errorInfo: { code: 'messaging/invalid-registration-token' } }), 'dead');
    assert.strictEqual(c.fcmErrorCode({ code: { nested: true } }), '');
  });

  // Ёзув бўлмаслиги керак бўлган ҳолатлар учун: `runTransaction` чақирилса — тест йиқилади.
  const noWriteDb = { runTransaction: () => { throw new Error('runTransaction chaqirilmasligi kerak'); } };
  const FieldValue = { delete: () => 'DEL' };
  const sink = () => { const lines = []; return { lines, logger: { log: (s) => lines.push(s), error: (s) => lines.push(s) } }; };
  const ref = (p) => ({ path: p, id: p.split('/').pop(), parent: { id: p.split('/')[0] } });

  await check('P4 transient → skipped_transient, базага тегилмайди; хато йўқ → none', async () => {
    const { lines, logger } = sink();
    const api = c.createFcmTokenCleanup({ db: noWriteDb, FieldValue, logger });
    const tok = 'A'.repeat(150) + 'tok123';
    assert.strictEqual(await api.afterSendError(srv('UNAVAILABLE'), { token: tok, refs: [ref('users/998901234567')], source: 's' }), 'skipped_transient');
    assert.strictEqual(await api.afterSendError(null, { token: tok, refs: [ref('users/998901234567')] }), 'none');
    const o = JSON.parse(lines[0]);
    assert.deepStrictEqual([o.action, o.result, o.errorCode, o.userIdTail, o.tokenTail], ['fcmTokenCleanup', 'skipped_transient', 'messaging/server-unavailable', '4567', 'tok123']);
    assert.ok(!lines.join('\n').includes(tok) && !lines.join('\n').includes('998901234567'), 'to\'liq token/telefon logda yo\'q');
  });

  await check('P5 sendEach: responses ↔ targets узунлиги мос келмаса — ҲЕЧ НАРСА ўчирилмайди; responses йўқ — жим', async () => {
    const { lines, logger } = sink();
    const api = c.createFcmTokenCleanup({ db: noWriteDb, FieldValue, logger });
    const resp = { responses: [{ success: false, error: srv('UNREGISTERED') }, { success: true }] };
    const sum = await api.afterSendEach(resp, [{ token: 't1', refs: [ref('users/1')] }], { source: 's' });
    assert.strictEqual(sum.removed, 0);
    assert.ok(JSON.parse(lines[0]).errorCode === 'FCM_CLEANUP_TARGETS_MISMATCH', lines[0]);
    assert.deepStrictEqual(await api.afterSendEach({ successCount: 2 }, [], {}), { failed: 0, dead: 0, removed: 0, notCurrent: 0, notFound: 0, skippedTransient: 0, cleanupFailed: 0 });
    assert.strictEqual((await api.afterSendEach(undefined, undefined)).removed, 0);
  });

  await check('P6 тозалашнинг ўзи йиқилса — throw йўқ (cleanup_failed), логда хабар матни/йўл йўқ', async () => {
    const { lines, logger } = sink();
    const failingDb = { runTransaction: async () => { const e = new Error('5 NOT_FOUND: no entity users/998901234567'); e.code = 5; throw e; } };
    const api = c.createFcmTokenCleanup({ db: failingDb, FieldValue, logger });
    assert.strictEqual(await api.afterSendError(srv('UNREGISTERED'), { token: 'x'.repeat(40) + 'abcdef', refs: [ref('users/998901234567')] }), 'cleanup_failed');
    const sum = await api.afterSendEach({ responses: [{ success: false, error: srv('UNREGISTERED') }] }, [{ token: 'y'.repeat(30), refs: [ref('users/998901234568')] }]);
    assert.strictEqual(sum.cleanupFailed, 1);
    const all = lines.join('\n');
    assert.ok(!all.includes('998901234567') && !all.includes('no entity'), all);
    assert.ok(lines.some((s) => JSON.parse(s).cause === '5'), all);
    // logger ўзи йиқилса ҳам — throw йўқ
    const api2 = c.createFcmTokenCleanup({ db: noWriteDb, FieldValue, logger: { log: () => { throw new Error('log'); }, error: () => { throw new Error('log'); } } });
    assert.strictEqual(await api2.afterSendError(srv('UNAVAILABLE'), { token: 't', refs: [] }), 'skipped_transient');
  });

  await check('P7 ўлик, лекин refs/token йўқ → not_found, базага тегилмайди', async () => {
    const api = c.createFcmTokenCleanup({ db: noWriteDb, FieldValue, logger: sink().logger });
    assert.strictEqual(await api.afterSendError(srv('UNREGISTERED'), { token: 't', refs: [] }), 'not_found');
    assert.strictEqual(await api.afterSendError(srv('UNREGISTERED'), { token: '', refs: [ref('users/1')] }), 'not_found');
    assert.strictEqual(await api.afterSendError(srv('UNREGISTERED'), { token: 't', refs: [null, undefined, {}] }), 'not_found');
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
