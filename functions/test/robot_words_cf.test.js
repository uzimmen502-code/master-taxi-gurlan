/**
 * Робот тушунмаган сўзлар (эга 2026-12-23, robot158): robotReportUnknown, adminListRobotUnknownWords,
 * adminDismissRobotUnknownWord.
 *
 *   npx firebase emulators:exec --only firestore --project demo-robotw \
 *     "node functions/test/robot_words_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-robotw';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const crypto = require('crypto');
const fns = require('../index.js');
const admin = require('firebase-admin');
const rw = require('../robot_words');

const db = admin.firestore();
const ADMIN = '998901230001';
const USER = '998901230002';
const ctx = (p) => (p ? { auth: { uid: p, token: { phone_number: `+${p}` } } } : {});
const call = (name, data, p) => fns[name].run(data, ctx(p));
const sha1 = (s) => crypto.createHash('sha1').update(s, 'utf8').digest('hex');
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const col = () => db.collection(rw.COL);

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};
const rejects = async (p, code) => {
  try { await p; } catch (e) { assert.strictEqual(e.code, code, `code=${e.code}`); return e; }
  throw new Error(`rad kutilgan edi (${code})`);
};

(async () => {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${
    process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error('emulator clear');
  await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
  await db.doc(`users/${USER}`).set({ role: 'user' });

  await check('T1 соф: нормаллаштириш, 60 белги, PII, limit', async () => {
    assert.strictEqual(rw.normalizeWord('  Сигир   СОТАМАН \n'), 'сигир сотаман');
    assert.strictEqual(rw.normalizeWord('а'.repeat(80)).length, rw.WORD_MAX);
    assert.strictEqual(rw.normalizeWord(42), '');
    assert.strictEqual(rw.looksLikePii('тел 90 123 45 67'), true);
    assert.strictEqual(rw.looksLikePii('123456'), false); // 6 рақам — чегарадан паст
    assert.strictEqual(rw.looksLikePii('1234567'), true); // 7 — чегара
    assert.strictEqual(rw.looksLikePii('ali@mail'), true);
    assert.strictEqual(rw.looksLikePii('HTTPS://x.uz'), true);
    assert.strictEqual(rw.looksLikePii('WWW.x'), true);
    assert.strictEqual(rw.looksLikePii('нон 2 та'), false);
    assert.strictEqual(rw.clampLimit(undefined), 100);
    assert.strictEqual(rw.clampLimit(0), 1);
    assert.strictEqual(rw.clampLimit(999), 200);
  });

  await check('T2 меҳмон (auth йўқ) ёза олади; ҳужжат = sha1(norm), uid/телефон/IP йўқ', async () => {
    const r = await call('robotReportUnknown', { text: '  Ғалати   СЎЗ ' }, null);
    assert.deepStrictEqual(r, { ok: true });
    const id = sha1('ғалати сўз');
    const d = (await col().doc(id).get()).data();
    assert.strictEqual(d.word, 'ғалати сўз');
    assert.strictEqual(d.count, 1);
    assert.ok(d.firstAt && d.lastAt);
    assert.deepStrictEqual(Object.keys(d).sort(), ['count', 'firstAt', 'lastAt', 'word']);
  });

  await check('T3 ҳисоблагич ошади (кирувчи ҳам ёза олади); firstAt ўзгармайди; 1 с ичида такрор — ёзув йўқ', async () => {
    const id = sha1('ғалати сўз');
    const first = (await col().doc(id).get()).data().firstAt.toMillis();
    const thr = await call('robotReportUnknown', { text: 'ғалати сўз' }, USER);
    assert.deepStrictEqual(thr, { ok: true, throttled: true });
    assert.strictEqual((await col().doc(id).get()).data().count, 1);
    await sleep(rw.WRITE_MIN_GAP_MS + 150);
    assert.deepStrictEqual(await call('robotReportUnknown', { text: 'ҒАЛАТИ  сўз' }, USER), { ok: true });
    const d = (await col().doc(id).get()).data();
    assert.strictEqual(d.count, 2);
    assert.strictEqual(d.firstAt.toMillis(), first);
    assert.deepStrictEqual(Object.keys(d).sort(), ['count', 'firstAt', 'lastAt', 'word']);
  });

  await check('T4 PII ва бўш матн жимгина ташланади — ҳеч нарса ёзилмайди', async () => {
    const before = (await col().get()).size;
    for (const text of ['+998 90 123 45 67', 'ali@gmail.com', 'http://x.uz', 'www.x.uz', '   ', '', 123, null]) {
      assert.deepStrictEqual(await call('robotReportUnknown', { text }, null), { ok: true, dropped: true }, String(text));
    }
    assert.deepStrictEqual(await call('robotReportUnknown', null, null), { ok: true, dropped: true });
    assert.strictEqual((await col().get()).size, before);
  });

  await check('T5 админ эмас / меҳмон — list ва dismiss рад', async () => {
    await rejects(call('adminListRobotUnknownWords', {}, USER), 'permission-denied');
    await rejects(call('adminListRobotUnknownWords', {}, null), 'unauthenticated');
    await rejects(call('adminDismissRobotUnknownWord', { id: sha1('ғалати сўз') }, USER), 'permission-denied');
    await rejects(call('adminDismissRobotUnknownWord', { id: sha1('ғалати сўз') }, null), 'unauthenticated');
    assert.notStrictEqual((await col().doc(sha1('ғалати сўз')).get()).data().dismissed, true);
  });

  await check('T6 рўйхат: count камаювчи, lastAt ms, limit', async () => {
    const past = admin.firestore.Timestamp.fromMillis(Date.now() - 60000);
    await col().doc(sha1('кўп')).set({ word: 'кўп', count: 9, firstAt: past, lastAt: past });
    await col().doc(sha1('кам')).set({ word: 'кам', count: 1, firstAt: past, lastAt: past });
    const r = await call('adminListRobotUnknownWords', {}, ADMIN);
    assert.strictEqual(r.ok, true);
    assert.deepStrictEqual(r.items.map((x) => [x.word, x.count]), [['кўп', 9], ['ғалати сўз', 2], ['кам', 1]]);
    assert.strictEqual(r.items[0].id, sha1('кўп'));
    assert.strictEqual(typeof r.items[0].lastAt, 'number');
    const one = await call('adminListRobotUnknownWords', { limit: 1 }, ADMIN);
    assert.deepStrictEqual(one.items.map((x) => x.word), ['кўп']);
  });

  await check('T7 dismiss: рўйхатдан йўқолади, admin_audit 1 та; такрор — идемпотент; нотўғри id рад', async () => {
    const id = sha1('кўп');
    assert.deepStrictEqual(await call('adminDismissRobotUnknownWord', { id }, ADMIN), { ok: true });
    const d = (await col().doc(id).get()).data();
    assert.strictEqual(d.dismissed, true);
    assert.ok(d.dismissedAt);
    const r = await call('adminListRobotUnknownWords', { limit: 1 }, ADMIN);
    assert.deepStrictEqual(r.items.map((x) => x.word), ['ғалати сўз']); // limit 1 — рад этилган сўз ўрнини олмайди
    assert.deepStrictEqual(await call('adminDismissRobotUnknownWord', { id }, ADMIN), { ok: true, alreadyDismissed: true });
    const audit = (await db.collection('admin_audit').where('kind', '==', 'robot_unknown_word_dismiss').get()).docs.map((x) => x.data());
    assert.strictEqual(audit.length, 1);
    assert.strictEqual(audit[0].actor, ADMIN);
    assert.strictEqual(audit[0].target, `${rw.COL}/${id}`);
    await rejects(call('adminDismissRobotUnknownWord', { id: 'xyz' }, ADMIN), 'invalid-argument');
    await rejects(call('adminDismissRobotUnknownWord', { id: sha1('йўқ сўз') }, ADMIN), 'not-found');
  });

  await check('T8 рад этилган сўз қайта хабар қилинса — ҳисобланади, лекин рўйхатга қайтмайди', async () => {
    await call('robotReportUnknown', { text: 'кўп' }, null);
    const d = (await col().doc(sha1('кўп')).get()).data();
    assert.strictEqual(d.count, 10);
    assert.strictEqual(d.dismissed, true);
    const r = await call('adminListRobotUnknownWords', {}, ADMIN);
    assert.ok(!r.items.some((x) => x.word === 'кўп'));
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(results.length - passed ? 1 : 0);
})().catch((e) => { console.error('FATAL', e); process.exit(1); });
