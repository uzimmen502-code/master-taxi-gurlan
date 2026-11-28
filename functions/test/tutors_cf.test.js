/**
 * «Ўқув марказлари ва репетиторлар» — callable'лар (ҲАҚИҚИЙ index.js + алоҳида инстанс сохта Telegram билан),
 * Firestore Emulator (эга 2026-11-28).
 *
 *   firebase emulators:exec --only firestore --project demo-tutors "node test/tutors_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
require('../../functions_demand/test/helpers/emulator_hooks').installEmulatorClosedTxRetry();
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-tutors';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index');
const admin = require('firebase-admin');
const functions = require('firebase-functions');
const tutors = require('../tutors');

const db = admin.firestore();
const ADMIN = '998915000001';
const T1 = '998912000001';
const T2 = '998912000002';
const VIEWER = '998913000001';
const BUCKET = 'demo-tutors.firebasestorage.app';
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, who) => fns[name].run(data, typeof who === 'string' ? ctxOf(who) : (who || {}));

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) { results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`); }
};
async function expectCode(promise, code) {
  await assert.rejects(promise, (e) => { assert.strictEqual((e.details && e.details.code) || e.message, code); return true; });
}
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : null; };
const photo = (owner) => `https://firebasestorage.googleapis.com/v0/b/${BUCKET}/o/${encodeURIComponent(`profiles/${owner}/tutor_1.jpg`)}?alt=media&token=x`;
const PROFILE = {
  fullName: 'Алиев Вали', photoUrl: '', subjects: ['math', 'physics'], titles: ['higher_category'], centerKind: 'independent',
  centerName: '', scope: 'district', districtId: 'gurlan', lessonMode: 'both',
  prices: { individualOnline: 40000, individualOffline: 50000, groupOffline: 20000 }, telegram: '', phone: '',
};

async function main() {
  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
  await db.doc(`users/${T1}`).set({ role: 'user' });
  await db.doc('geo_districts/gurlan').set({ regionId: 'xorazm' });
  await db.doc('geo_districts/urganch').set({ regionId: 'xorazm' });

  await check('C1 tutorSaveProfile: кирмаган — UNAUTHENTICATED; яроқсиз — код; йўқ туман — AREA_REQUIRED', async () => {
    await expectCode(call('tutorSaveProfile', { profile: PROFILE }), 'UNAUTHENTICATED');
    await expectCode(call('tutorSaveProfile', { profile: { ...PROFILE, subjects: [] } }, T1), 'SUBJECTS_REQUIRED');
    await expectCode(call('tutorSaveProfile', { profile: { ...PROFILE, districtId: 'nowhere' } }, T1), 'AREA_REQUIRED');
    await expectCode(call('tutorSaveProfile', { profile: { ...PROFILE, photoUrl: photo(T2) } }, T1), 'PHOTO_INVALID');
    assert.strictEqual(await get(`tutor_profiles/${T1}`), null);
  });

  await check('C2 биринчи сақлаш: профил + бепул 3 ой + оммавий карточка; Telegram/телефонсиз ҳам эълон қилинади', async () => {
    const r = await call('tutorSaveProfile', { profile: { ...PROFILE, photoUrl: photo(T1) } }, T1);
    assert.deepStrictEqual([r.ok, r.created, r.listed], [true, true, true]);
    const p = await get(`tutor_profiles/${T1}`);
    assert.strictEqual(p.adminState, 'active');
    assert.strictEqual(p.regionId, 'xorazm');
    assert.strictEqual(p.freeMonths, 3);
    const start = tutors.freePeriodOf(p.activatedAt.toMillis());
    assert.strictEqual(p.freeEndsOn, start.endKey);
    assert.strictEqual(p.freeUntil.toMillis(), start.freeUntilMs);
    assert.strictEqual(p.paidUntil, null);
    const c = await get(`tutor_cards/${T1}`);
    assert.ok(c.listKeys.includes('math|d:gurlan') && c.listKeys.includes('physics|on') && c.listKeys.includes('math|all'));
    assert.strictEqual(c.hasPhone, false);
    assert.strictEqual(c.telegram, null);
    assert.ok(!('freeUntil' in c) && !('phone' in c) && !('adminState' in c));
    assert.strictEqual(await get(`tutor_contacts/${T1}`), null);
    const ev = (await db.collection('tutor_events').where('tutorId', '==', T1).get()).docs.map((d) => d.data());
    assert.deepStrictEqual(ev.map((e) => e.type), ['created']);
  });

  await check('C3 қайта сақлаш: бепул давр ЎЗГАРМАЙДИ (телефонга бир марта); ҳодисада фақат майдон номлари', async () => {
    const before = await get(`tutor_profiles/${T1}`);
    const r = await call('tutorSaveProfile', { profile: { ...PROFILE, phone: '+998 90 111 22 33', centerKind: 'center', centerName: 'Билим' } }, T1);
    assert.deepStrictEqual([r.created, r.listed], [false, true]);
    const p = await get(`tutor_profiles/${T1}`);
    assert.strictEqual(p.freeUntil.toMillis(), before.freeUntil.toMillis());
    assert.strictEqual(p.activatedAt.toMillis(), before.activatedAt.toMillis());
    assert.strictEqual((await get(`tutor_contacts/${T1}`)).phone, '998901112233');
    assert.strictEqual((await get(`tutor_cards/${T1}`)).hasPhone, true);
    assert.strictEqual((await get(`tutor_cards/${T1}`)).photoUrl, '');
    const ev = (await db.collection('tutor_events').where('type', '==', 'updated').get()).docs.map((d) => d.data());
    assert.strictEqual(ev.length, 1);
    assert.deepStrictEqual(ev[0].fields.sort(), ['centerKind', 'centerName', 'phone', 'photoUrl'].sort());
    assert.ok(!JSON.stringify(ev[0]).includes('998901112233'));
    // Айнан бир хил маълумот — янги ҳодиса йўқ (идемпотент).
    await call('tutorSaveProfile', { profile: { ...PROFILE, phone: '+998 90 111 22 33', centerKind: 'center', centerName: 'Билим' } }, T1);
    assert.strictEqual((await db.collection('tutor_events').where('type', '==', 'updated').get()).size, 1);
    // Телефон олиб ташланди — контакт ўчади.
    await call('tutorSaveProfile', { profile: PROFILE }, T1);
    assert.strictEqual(await get(`tutor_contacts/${T1}`), null);
  });

  await check('C4 Telegram (бот токени йўқ): ҳавола сақланади, сон «аниқланмади» (null, 0 эмас), жадвал навбатида', async () => {
    const r = await call('tutorSaveProfile', { profile: { ...PROFILE, telegram: 't.me/math_ustoz' } }, T1);
    assert.strictEqual(r.tg.status, 'pending');
    const p = await get(`tutor_profiles/${T1}`);
    assert.deepStrictEqual(p.telegram, { kind: 'public', username: 'math_ustoz', url: 'https://t.me/math_ustoz' });
    assert.strictEqual(p.tg.subscribers, null);
    assert.ok(p.tgNextCheckAt.toMillis() > Date.now()); // эртага қайта
    const c = await get(`tutor_cards/${T1}`);
    assert.strictEqual(c.tg.subscribers, null);
    assert.strictEqual(c.telegram.url, 'https://t.me/math_ustoz');
  });

  // Сохта Telegram билан алоҳида инстанс (ўша эмулятор, ўша коллекциялар).
  let tgMode = 'ok';
  let tgCalls = 0;
  const fakeTg = async (token, method) => {
    tgCalls += 1;
    if (tgMode === 'down') { const e = new Error('Too Many Requests'); e.tgCode = 429; e.description = 'Too Many Requests'; throw e; }
    if (method === 'getChat') return { type: 'channel' };
    return 1532;
  };
  let clock = Date.now();
  const fx = {};
  const api = tutors.attachTutors(fx, {
    functions, db, admin, requireCallerRoles: async () => ADMIN,
    callerPhone: (c) => c.auth.token.phone_number.replace(/\D/g, ''), canonicalUid: (v) => v,
    tgCall: fakeTg, buckets: [BUCKET], nowMs: () => clock,
  });
  await db.doc('settings/tv_social').set({ telegramBotToken: 'test-token' });

  await check('C5 Telegram сон: канал → 1532; вақтинча хато — аввалги сон ва сана қолади; жадвал фақат муддати келганни', async () => {
    const r = await fx.tutorSaveProfile.run({ profile: { ...PROFILE, telegram: '@kanal_ustoz' } }, ctxOf(T2));
    assert.deepStrictEqual([r.tg.status, r.tg.subscribers], ['ok', 1532]);
    const c = await get(`tutor_cards/${T2}`);
    assert.strictEqual(c.tg.subscribers, 1532);
    const checked = c.tg.checkedAt.toMillis();
    // Муддати келмаган — жадвал тегмайди.
    tgCalls = 0;
    let res = await api.runTgRefresh(clock);
    assert.strictEqual(tgCalls, 0, JSON.stringify(res));
    // 15 кундан кейин Telegram ишламайди — сон қолади, эртага қайта.
    clock += 15 * 86400000 + 1000;
    tgMode = 'down';
    res = await api.runTgRefresh(clock);
    assert.ok(res.failed >= 1);
    const after = await get(`tutor_cards/${T2}`);
    assert.strictEqual(after.tg.subscribers, 1532);
    assert.strictEqual(after.tg.checkedAt.toMillis(), checked);
    const p = await get(`tutor_profiles/${T2}`);
    assert.ok(Math.abs(p.tgNextCheckAt.toMillis() - (clock + 86400000)) < 5000);
    // Эртасига тикланди — янги сана.
    clock += 86400000 + 1000;
    tgMode = 'ok';
    res = await api.runTgRefresh(clock);
    assert.ok(res.ok >= 1);
    assert.strictEqual((await get(`tutor_cards/${T2}`)).tg.checkedAt.toMillis(), clock);
    // Регрессия: ўша ҳавола билан қайта сақлаш сонни ТОЗАЛАМАЙДИ ва Telegram'га бормайди
    // (Firestore map калитлари алифбо тартибида қайтади — аввал ҳар сақлашда «ҳавола ўзгарди» чиқарди).
    tgCalls = 0;
    await fx.tutorSaveProfile.run({ profile: { ...PROFILE, fullName: 'Янги Исм', telegram: '@kanal_ustoz' } }, ctxOf(T2));
    assert.strictEqual(tgCalls, 0);
    assert.strictEqual((await get(`tutor_cards/${T2}`)).tg.subscribers, 1532);
    assert.strictEqual((await get(`tutor_profiles/${T2}`)).tg.subscribers, 1532);
  });

  await check('C6 tutorTrack: кунига бир фойдаланувчидан бир марта; эгаси ва меҳмон саналмайди; йўқ карточка — йўқ', async () => {
    assert.strictEqual((await call('tutorTrack', { tutorId: T1, kind: 'view' }, VIEWER)).counted, true);
    assert.strictEqual((await call('tutorTrack', { tutorId: T1, kind: 'view' }, VIEWER)).counted, false);
    assert.strictEqual((await call('tutorTrack', { tutorId: T1, kind: 'tg' }, VIEWER)).counted, true);
    assert.strictEqual((await call('tutorTrack', { tutorId: T1, kind: 'view' }, T1)).counted, false);
    assert.strictEqual((await call('tutorTrack', { tutorId: T1, kind: 'view' })).counted, false);
    assert.strictEqual((await call('tutorTrack', { tutorId: '998919999999', kind: 'view' }, VIEWER)).counted, false);
    await expectCode(call('tutorTrack', { tutorId: T1, kind: 'like' }, VIEWER), 'INVALID_REQUEST');
    const s = await get(`tutor_stats/${T1}`);
    assert.deepStrictEqual([s.views, s.tgClicks, s.phoneClicks], [1, 1, undefined]);
  });

  await check('C7 adminTutorSetState: фақат админ; яшириш — сабаб шарт, карточка ва контакт ўчади, маълумот сақланади, аудит', async () => {
    await call('tutorSaveProfile', { profile: { ...PROFILE, phone: '901112233' } }, T1);
    await expectCode(call('adminTutorSetState', { tutorId: T1, state: 'hidden', reason: 'тўлов йўқ' }, VIEWER), 'PERMISSION_DENIED');
    await expectCode(call('adminTutorSetState', { tutorId: T1, state: 'hidden', reason: '' }, ADMIN), 'REASON_REQUIRED');
    await expectCode(call('adminTutorSetState', { tutorId: '998910000000', state: 'hidden', reason: 'тўлов йўқ' }, ADMIN), 'TUTOR_NOT_FOUND');
    await expectCode(call('adminTutorSetState', { tutorId: T1, state: 'deleted', reason: 'x' }, ADMIN), 'INVALID_REQUEST');
    const r = await call('adminTutorSetState', { tutorId: T1, state: 'hidden', reason: 'тўлов йўқ' }, ADMIN);
    assert.deepStrictEqual([r.changed, r.listed], [true, false]);
    assert.strictEqual(await get(`tutor_cards/${T1}`), null);
    assert.strictEqual(await get(`tutor_contacts/${T1}`), null);
    const p = await get(`tutor_profiles/${T1}`);
    assert.deepStrictEqual([p.adminState, p.listed, p.fullName], ['hidden', false, 'Алиев Вали']);
    // Ўқитувчи кабинетида сақлай олади, лекин карточка яширин қолади (админ ҳолати ўзгармайди).
    const s = await call('tutorSaveProfile', { profile: { ...PROFILE, phone: '901112233', fullName: 'Алиев Вали Каримович' } }, T1);
    assert.strictEqual(s.listed, false);
    assert.strictEqual(await get(`tutor_cards/${T1}`), null);
    // Қайта ҳолат — идемпотент; фаоллаштириш — карточка қайтади.
    assert.strictEqual((await call('adminTutorSetState', { tutorId: T1, state: 'hidden', reason: 'тўлов йўқ' }, ADMIN)).changed, false);
    const a = await call('adminTutorSetState', { tutorId: T1, state: 'active' }, ADMIN);
    assert.deepStrictEqual([a.changed, a.listed], [true, true]);
    assert.strictEqual((await get(`tutor_cards/${T1}`)).fullName, 'Алиев Вали Каримович');
    assert.strictEqual((await get(`tutor_contacts/${T1}`)).phone, '998901112233');
    const audits = (await db.collection('admin_audit').where('kind', '==', 'tutor_state_set').get()).docs.map((d) => d.data());
    assert.deepStrictEqual(audits.map((x) => x.after).sort(), ['active', 'hidden']);
  });

  await check('C8 тўлов талаби ёқилса (кейинги босқич): давр тугаган профил сақланганда яширилади', async () => {
    await db.doc('tutor_config/main').set({ billingEnforced: true });
    await db.doc(`tutor_profiles/${T1}`).update({ freeUntil: admin.firestore.Timestamp.fromMillis(Date.now() - 1000) });
    const s = await call('tutorSaveProfile', { profile: PROFILE }, T1);
    assert.strictEqual(s.listed, false);
    assert.strictEqual(await get(`tutor_cards/${T1}`), null);
    await db.doc('tutor_config/main').set({ billingEnforced: false });
    assert.strictEqual((await call('tutorSaveProfile', { profile: PROFILE }, T1)).listed, true);
  });

  await check('C9 бир вақтда икки сақлаш — битта профил, битта "created" ҳодиса', async () => {
    const T3 = '998912000003';
    await Promise.all([
      call('tutorSaveProfile', { profile: PROFILE }, T3),
      call('tutorSaveProfile', { profile: { ...PROFILE, fullName: 'Бошқа Исм' } }, T3),
    ]);
    const ev = (await db.collection('tutor_events').where('tutorId', '==', T3).where('type', '==', 'created').get()).size;
    assert.strictEqual(ev, 1);
  });

  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
