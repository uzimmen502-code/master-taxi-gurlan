/**
 * S5 «AVA оилавий тармоғи» — робот (9–10-босқич) ва тасдиқ хулосаси (эга 2026-12-24 §17а-7/8/9/10/11, §17б CONFIRMED).
 * Маҳаллий attach (сохта вақт, хабарлар йиғилади) + ҲАҚИҚИЙ index.js callable'лари (хабар, тасдиқ, getMyDigest).
 *
 *   firebase emulators:exec --only firestore --project demo-family-s5 --config <scratch>/firebase.json
 *     "node <abs>/functions/test/family_robot_cf.test.js"
 *
 * Қулф:
 *   R1 туғилган кун жадвали: D-7 — фақат 1-даража push; 2–3-даража йўқ; D-3 — 1 ва 2; D-1 — 1 ва 3; D0 — 1,2,3 push, 4-даража карточка
 *   R2 09:00 гача push йўқ (режа бор); 09:00 — одамга БИТТА push; тик ×3 — қўшимча push йўқ
 *   R3 маросим 3/1/0 ҳамма олувчига (муаллифга эмас), D-2 — йўқ; таъзия — хотиржам (эмодзисиз, calm)
 *   R4 режадан кейин маросим бекор — push фазасида банд ташланади, push йўқ
 *   R5 bdMode off — push йўқ, карточка бор (getMyDigest.family); bdDayOf:false — D0 push йўқ
 *   R6 19:30 хулоса: 19:15 — йўқ; 19:30 — муаллифга битта; такрор — йўқ; 19:30 дан кейинги тасдиқ — эртага
 *   R7 D-5 саватча: робот public → holiday D-5 REPLACED_BY_ROBOT ва роботда basket банди; pilot → holiday эскидек
 *   R8 флаглар OFF — тик 1 ўқиш, ҳеч нарса ёзилмайди; компонент маркери — кунига бир марта
 *   R9 эски кун ҳужжатлари (expireAt ўтган) тозаланади
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19580';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-family-s5';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index.js');
const admin = require('firebase-admin');
const functions = require('firebase-functions/v1');
const fnCaps = require('../function_caps');
const h = require('../holiday');
const Cfg = require('../family_config');

const fcm = [];
Object.defineProperty(admin, 'messaging', { configurable: true, value: () => ({ send: async (m) => { fcm.push(m); return 'stub'; } }) });
const db = admin.firestore();
const FV = admin.firestore.FieldValue;
const TS = admin.firestore.Timestamp;

const canonicalUid = (v) => { const d = String(v).replace(/\D/g, ''); return d.length === 9 ? `998${d}` : d; };
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const call = (name, data, p) => fns[name].run(data, ctxOf(p));

// Маҳаллий attach: сохта вақт, хабарлар йиғилади.
let fakeNow = Date.now();
const notes = [];
const treeCore = require('../tree_core').makeTreeCore({ db, admin, functions, canonicalUid, isUserProfileReady: async () => true, phoneGate: null });
const local = {};
const cfgApi = Cfg.attachFamilyConfig(local, { functions, db, admin, requireCallerRoles: async () => '0', callerUid: () => '0' });
const robot = require('../family_robot').attachFamilyRobot(local, {
  functions, db, admin, fnCaps, treeCore, canonicalUid, cfgApi, nowMs: () => fakeNow,
  notifyUserInApp: async (m) => { notes.push(m); },
});
const hol = h.attachHoliday({}, {
  functions, db, admin, nowMs: () => fakeNow, canonicalUid,
  callerPhone: (c) => String(c.auth.token.phone_number || '').replace(/\D/g, ''),
  requireCallerRoles: async () => '0', notifyUserInApp: async (m) => { notes.push({ ...m, holiday: true }); },
});

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 4).join(' | ') : e}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const TZ = 5 * 3600000;
const at = (key, hh, mm = 0) => h.startOfKeyMs(key) + (hh * 60 + mm) * 60000;
const birthMs = (key) => h.startOfKeyMs(key); // клиент маҳаллий ярим тун (Тошкент)
const TODAY = '2027-03-10';

// Оила: P (туғилган кун эгаси, AVA'сиз ҳам бўлиши мумкин) — ўғли S (1), набираси G (2), жияни N (3), амакиваччаси K (4).
const PHONES = { P: '998903460001', S: '998903460002', G: '998903460003', N: '998903460004', K: '998903460005', B: '998903460006', A: '998903460007' };
async function seed(pBirthKey, settingsExtra = {}) {
  await clearEmulator();
  notes.length = 0;
  fcm.length = 0;
  const node = (id, d) => db.doc(`tree_persons/${id}`).set({
    fullName: '', gender: 'male', fatherId: null, motherId: null, spouseId: null, componentId: 'cmp_P', updatedAt: FV.serverTimestamp(), ...d,
  });
  const user = (p, self) => db.doc(`users/${p}`).set({ phone: `+${p}`, name: self, treeComponentId: 'cmp_P', treePersonId: `n${self}`, appLang: 'uz_Cyrl', fcmToken: `t${p}` });
  for (const [k, p] of Object.entries(PHONES)) await user(p, k);
  await node('nGF', { fullName: 'Bobo' });
  await node('nP', { fullName: 'Pirmat Aka', fatherId: 'nGF', birthDate: TS.fromMillis(birthMs(pBirthKey)), claimedBy: PHONES.P });
  await node('nB', { fullName: 'Botir', fatherId: 'nGF', claimedBy: PHONES.B }); // ака-ука (2)
  await node('nS', { fullName: 'Sobir', fatherId: 'nP', claimedBy: PHONES.S });
  await node('nG', { fullName: 'Gulom', fatherId: 'nS', claimedBy: PHONES.G });
  await node('nN', { fullName: 'Nodir', fatherId: 'nB', claimedBy: PHONES.N });
  await node('nK', { fullName: 'Karim', fatherId: 'nN', claimedBy: PHONES.K }); // P'дан: жиянининг ўғли (4)
  await node('nA', { fullName: 'Anvar', componentId: 'cmp_A', claimedBy: PHONES.A });
  // Индекс (эски «Саналар» нусхаси орқали — holiday.onRelativeBirthdayIndex шаклида).
  await db.doc(`${h.BD_INDEX}/${PHONES.S}_nP`).set({ ownerId: PHONES.S, personId: 'nP', md: pBirthKey.slice(5) });
  await db.doc('settings/family_network').set({
    stages: { messages: 'public', albums: 'public', robotBirthdays: 'public', robotCeremonies: 'public' }, internalPhones: [], pilotDistrictIds: [],
    ...settingsExtra,
  });
}
const daily = async (p, key = TODAY) => ((await db.doc(`family_robot_daily/${key}_${p}`).get()).data() || null);
const pushOf = (p) => notes.filter((n) => n.userId === p && n.source === 'family_robot');

async function main() {
  const levels = async (d) => {
    await seed(h.addDays(TODAY, d));
    fakeNow = at(TODAY, 1);
    await robot.runFamilyRobot();
    const out = {};
    for (const k of ['S', 'B', 'G', 'N', 'K']) { const x = await daily(PHONES[k]); out[k] = x ? x.items.map((i) => `${i.level}:${i.push ? 'P' : 'c'}`).join(',') : '-'; }
    return out;
  };
  await check('R1 туғилган кун жадвали D-7/D-3/D-1/D0 даражалар бўйича', async () => {
    // S(1) B(2) G(2: набира) N(3: жиян) K(4)
    assert.deepStrictEqual(await levels(7), { S: '1:P', B: '-', G: '-', N: '-', K: '-' });
    assert.deepStrictEqual(await levels(3), { S: '1:P', B: '2:P', G: '2:P', N: '-', K: '-' });
    assert.deepStrictEqual(await levels(1), { S: '1:P', B: '-', G: '-', N: '3:P', K: '-' });
    assert.deepStrictEqual(await levels(0), { S: '1:P', B: '2:P', G: '2:P', N: '3:P', K: '4:c' });
    const s = await daily(PHONES.S);
    assert.strictEqual(s.items[0].code, 'father');
    assert.strictEqual(s.items[0].name, 'Pirmat');
    assert.strictEqual(s.items[0].turning, 0);
    assert.deepStrictEqual(await levels(2), { S: '-', B: '-', G: '-', N: '-', K: '-' });
  });

  await check('R2 09:00 гача push йўқ; 09:00 — одамга битта; тик ×3 — қўшимча йўқ; K (4) — push йўқ', async () => {
    await seed(TODAY);
    fakeNow = at(TODAY, 8, 45);
    await robot.runFamilyRobot();
    assert.strictEqual(notes.length, 0);
    fakeNow = at(TODAY, 9, 0);
    for (let i = 0; i < 3; i++) await robot.runFamilyRobot();
    for (const k of ['S', 'B', 'G', 'N']) assert.strictEqual(pushOf(PHONES[k]).length, 1, k);
    assert.strictEqual(pushOf(PHONES.K).length, 0);
    const p = pushOf(PHONES.S)[0];
    assert.strictEqual(p.title, '🎂 Бугун Pirmatнинг туғилган куни');
    assert.deepStrictEqual([p.screen, p.tab, p.newsDocId], ['relatives', 'robot', `family_robot_${PHONES.S}`]);
    assert.strictEqual((await daily(PHONES.S)).pushState, 'sent');
    fakeNow = at(TODAY, 12, 0);
    await robot.runFamilyRobot();
    assert.strictEqual(notes.length, 4);
  });

  const sendMsg = async (type, dayOffset, who = PHONES.S) => {
    const r = await call('sendFamilyMessage', {
      opId: `op-${type}-${dayOffset}-${Math.random().toString(36).slice(2, 8)}`, type, title: type === 'condolence' ? 'Марҳум бобомиз' : 'Тўй',
      eventAtMs: at(h.addDays(TODAY, dayOffset), 18), timeKnown: true, sides: ['close', 'father', 'mother', 'spouse', 'other'],
    }, who);
    const jobs = await db.collection('family_notify_jobs').where('messageId', '==', r.messageId).get();
    for (const j of jobs.docs) await fns.onFamilyNotifyJob.run(null, { params: { jobId: j.id } });
    return r.messageId;
  };
  await check('R3 маросим 3/1/0 ҳамма олувчига (муаллифга эмас), D-2 — йўқ; таъзия — хотиржам', async () => {
    await seed('2000-01-01');
    // Хабар callable'и ҳозирги вақтни текширади (eventAt −1 кун…+2 йил) — TODAY келажакда.
    const m3 = await sendMsg('wedding', 3);
    const m2 = await sendMsg('gathering', 2);
    const mc = await sendMsg('condolence', 1);
    fakeNow = at(TODAY, 9, 0);
    await robot.runFamilyRobot();
    const s = await daily(PHONES.S);
    assert.strictEqual(s, null, 'муаллифга маросим эслатмаси');
    const g = await daily(PHONES.G);
    assert.deepStrictEqual(g.items.map((i) => `${i.k}:${i.messageId}:${i.daysLeft}:${i.calm}`).sort(),
      [`cer:${m3}:3:false`, `cer:${mc}:1:true`].sort());
    assert.ok(!g.items.some((i) => i.messageId === m2));
    const p = pushOf(PHONES.G);
    assert.strictEqual(p.length, 1);
    assert.strictEqual(p[0].title, 'AVA робот: бугунги оилавий эслатмалар');
    // Фақат таъзия бўлган одам — хотиржам матн (эмодзисиз).
    const txt = require('../family_robot').robotPushText([g.items.find((i) => i.calm)], 'uz_Cyrl');
    assert.strictEqual(txt.title, 'Марҳум бобомиз');
    assert.ok(!/[🎂🎉📅]/u.test(txt.title + txt.body));
  });

  await check('R4 режадан кейин маросим бекор — push фазасида банд ташланади, push йўқ', async () => {
    await seed('2000-01-01');
    const m = await sendMsg('wedding', 1);
    fakeNow = at(TODAY, 1);
    await robot.runFamilyRobot();
    assert.ok((await daily(PHONES.G)).items.length === 1);
    await call('cancelFamilyMessage', { opId: `cancel-${m}`, messageId: m }, PHONES.S);
    fakeNow = at(TODAY, 9, 15);
    await robot.runFamilyRobot();
    assert.strictEqual(pushOf(PHONES.G).length, 0);
    const g = await daily(PHONES.G);
    assert.deepStrictEqual([g.pushState, g.items.length], ['skipped', 0]);
  });

  await check('R5 bdMode off — push йўқ, карточка бор (getMyDigest.family); bdDayOf:false — D0 push йўқ', async () => {
    await seed(TODAY);
    await db.doc(`family_settings/${PHONES.S}`).set({ bdMode: 'off' });
    await db.doc(`family_settings/${PHONES.B}`).set({ bdDayOf: false });
    fakeNow = at(TODAY, 9, 0);
    await robot.runFamilyRobot();
    assert.strictEqual(pushOf(PHONES.S).length, 0);
    assert.strictEqual(pushOf(PHONES.B).length, 0);
    assert.strictEqual(pushOf(PHONES.G).length, 1);
    const fam = await require('../family_robot').familyDigestFor(db, PHONES.S, fakeNow);
    assert.deepStrictEqual(fam.items.map((i) => [i.k, i.nodeId, i.push]), [['bd', 'nP', false]]);
  });

  await check('R6 19:30 хулоса: 19:15 — йўқ; 19:30 — муаллифга битта; такрор — йўқ', async () => {
    await seed('2000-01-01');
    const m = await sendMsg('wedding', 5);
    await call('confirmFamilyMessage', { messageId: m }, PHONES.G);
    await call('confirmFamilyMessage', { messageId: m }, PHONES.N);
    const dig = (await db.collection('family_confirm_digest').get()).docs.map((d) => d.data());
    assert.strictEqual(dig.length, 1);
    const day = dig[0].day;
    notes.length = 0;
    fakeNow = at(day, 19, 15);
    await robot.runFamilyRobot();
    assert.strictEqual(notes.length, 0);
    fakeNow = at(day, 19, 30);
    await robot.runFamilyRobot();
    await robot.runFamilyRobot();
    const s = notes.filter((n) => n.source === 'family_confirm');
    assert.strictEqual(s.length, 1);
    assert.strictEqual(s[0].userId, PHONES.S);
    assert.strictEqual(s[0].body, 'Бугун 2 киши тасдиқлади: Тўй');
    assert.strictEqual(s[0].newsDocId, `family_confirm_${PHONES.S}`);
  });

  await check('R7 D-5: робот public → holiday REPLACED_BY_ROBOT ва роботда basket банди; pilot → holiday эскидек', async () => {
    await seed(h.addDays(TODAY, 5));
    await db.doc('holiday_occasions/birthday').set({ id: 'birthday', kind: 'birthday', stage: 'public', remindDaysBefore: 5,
      names: { uz_Cyrl: 'Туғилган кун', uz_Latn: 'Tuğilgan kun', ru: 'День рождения' }, order: 1 });
    fakeNow = at(TODAY, 10, 0);
    const hr = await hol.runHolidayRemindersAll();
    assert.strictEqual(hr.birthdays.reason, 'REPLACED_BY_ROBOT');
    await robot.runFamilyRobot();
    const s = await daily(PHONES.S);
    assert.deepStrictEqual(s.items.map((i) => [i.daysLeft, i.basket, i.push]), [[5, true, true]]);
    const k = await daily(PHONES.K);
    assert.ok(!k || !k.items.some((i) => i.push), 'K (4) basket push');
    await db.doc('settings/family_network').set({ stages: { messages: 'public', albums: 'off', robotBirthdays: 'pilot', robotCeremonies: 'off' },
      internalPhones: [PHONES.S], pilotDistrictIds: [] });
    const hr2 = await hol.runHolidayRemindersAll();
    assert.notStrictEqual(hr2.birthdays.reason, 'REPLACED_BY_ROBOT');
  });

  await check('R8 флаглар OFF — ҳеч нарса ёзилмайди; компонент маркери кунига бир марта', async () => {
    await seed(TODAY, { stages: { messages: 'off', albums: 'off', robotBirthdays: 'off', robotCeremonies: 'off' } });
    fakeNow = at(TODAY, 9, 0);
    const r = await robot.runFamilyRobot();
    assert.strictEqual(r.reason, 'OFF');
    assert.strictEqual((await db.collection('family_robot_daily').get()).size, 0);
    await db.doc('settings/family_network').set({ stages: { messages: 'off', albums: 'off', robotBirthdays: 'public', robotCeremonies: 'off' }, internalPhones: [], pilotDistrictIds: [] });
    const a = await robot.runFamilyRobot();
    assert.strictEqual(a.components, 1);
    await db.doc(`family_robot_runs/${TODAY}`).update({ planDone: false, phase: 'bd0', cursor: null });
    const b = await robot.runFamilyRobot();
    assert.strictEqual(b.components, 0, 'маркер қайта ишлатилмади');
    assert.strictEqual(pushOf(PHONES.S).length, 1);
  });

  await check('R9 эски кун ҳужжатлари тозаланади', async () => {
    const old = h.addDays(TODAY, -5);
    await db.doc(`family_robot_daily/${old}_${PHONES.S}`).set({ uid: PHONES.S, date: old, items: [], pushState: 'sent', expireAt: TS.fromMillis(at(old, 0) + 3 * 86400000) });
    const r = await robot.runFamilyRobot();
    assert.ok(r.cleaned >= 1);
    assert.strictEqual((await db.doc(`family_robot_daily/${old}_${PHONES.S}`).get()).exists, false);
  });

  await check('R10 getMyDigest.family (ҳақиқий callable) — бугунги робот бандлари; waiting.birthdays ўзгармаган', async () => {
    await seed(h.addDays(h.dateKeyOf(Date.now()), 0));
    fakeNow = Date.now();
    const today = h.dateKeyOf(fakeNow);
    await db.doc(`family_robot_daily/${today}_${PHONES.S}`).set({ uid: PHONES.S, date: today, items: [{ k: 'bd', key: 'bd_nP', nodeId: 'nP', name: 'Pirmat', daysLeft: 0, level: 1, push: true }], pushState: 'sent' });
    const r = await call('getMyDigest', {}, PHONES.S);
    assert.ok(r.family && r.family.items.length === 1, JSON.stringify(r).slice(0, 300));
    assert.strictEqual(r.family.items[0].nodeId, 'nP');
  });

  await check('R11 (M4) битта оила доим хато берса — қолганлар ишланади, режа тугайди, push кетади; 3 уринишдан кейин ташланади', async () => {
    await seed(TODAY);
    // Хато берадиган компонент (индекс бўйича биринчи келади).
    await db.doc('tree_persons/nX').set({ fullName: 'Xato', componentId: 'cmp_X', birthDate: TS.fromMillis(birthMs(TODAY)), updatedAt: FV.serverTimestamp() });
    await db.doc(`${h.BD_INDEX}/000_nX`).set({ ownerId: '000', personId: 'nX', md: TODAY.slice(5) });
    const badCore = { ...treeCore, loadComponentView: async (cid, o) => { if (cid === 'cmp_X') throw new Error('boom'); return treeCore.loadComponentView(cid, o); } };
    const bad = require('../family_robot').attachFamilyRobot({}, {
      functions, db, admin, fnCaps, treeCore: badCore, canonicalUid, cfgApi, nowMs: () => fakeNow, notifyUserInApp: async (m) => { notes.push(m); },
    });
    fakeNow = at(TODAY, 9, 0);
    const r = await bad.runFamilyRobot();
    assert.strictEqual(r.planDone, true, JSON.stringify(r));
    assert.strictEqual(r.failed, 2, 'режада 1 + retry фазасида 1');
    assert.strictEqual(pushOf(PHONES.S).length, 1);
    const mk = (await db.doc(`family_robot_marks/${TODAY}_c_cmp_X`).get()).data();
    assert.deepStrictEqual([mk.state, mk.attempts, mk.errorCode], ['failed', 2, 'FAMILY_ROBOT_ITEM_FAILED']);
    // Кейинги тик: қайта уриниш (retry), 3-чидан кейин ташланади — тик ҳар доим тугайди.
    await db.doc(`family_robot_runs/${TODAY}`).update({ planDone: false, phase: 'retry', cursor: null });
    const r3 = await bad.runFamilyRobot();
    assert.strictEqual(r3.planDone, true);
    const mk3 = (await db.doc(`family_robot_marks/${TODAY}_c_cmp_X`).get()).data();
    assert.deepStrictEqual([mk3.state, mk3.attempts, mk3.gaveUp], ['done', 3, true]);
    assert.strictEqual(pushOf(PHONES.S).length, 1, 'қўшимча push йўқ');
  });

  await check('R12 (L1) эрталаб туғилган кунлар ўчирилса (phase bd*) — тик хатосиз маросимга ўтади', async () => {
    await seed('2000-01-01');
    const m = await sendMsg('wedding', 1);
    await db.doc(`family_robot_runs/${TODAY}`).set({ phase: 'bd1', cursor: 'zzz', date: TODAY });
    await db.doc('settings/family_network').set({ stages: { messages: 'public', albums: 'off', robotBirthdays: 'off', robotCeremonies: 'public' }, internalPhones: [], pilotDistrictIds: [] });
    fakeNow = at(TODAY, 9, 0);
    const r = await robot.runFamilyRobot();
    assert.strictEqual(r.planDone, true);
    assert.ok((await daily(PHONES.G)).items.some((i) => i.messageId === m));
  });

  await check('R13 (L2/L3) тозалаш саҳифалаб (200 дан ортиқ) ва тасдиқ хулосаси / тугаган тарқатиш ишлари ҳам', async () => {
    await seed('2000-01-01');
    const old = h.addDays(TODAY, -5);
    const exp = TS.fromMillis(at(old, 0) + 3 * 86400000);
    for (let i = 0; i < 250; i += 50) {
      const b = db.batch();
      for (let k = i; k < i + 50; k++) b.set(db.doc(`family_robot_daily/${old}_x${String(k).padStart(4, '0')}`), { uid: `x${k}`, date: old, items: [], pushState: 'sent', expireAt: exp });
      await b.commit();
    }
    await db.doc(`family_confirm_digest/${old}_${PHONES.S}`).set({ uid: PHONES.S, day: old, state: 'sent', expireAt: exp });
    await db.doc('family_notify_jobs/mOld_v1').set({ messageId: 'mOld', version: 1, state: 'done', expireAt: exp, leaseUntil: TS.fromMillis(0) });
    fakeNow = at(TODAY, 13, 0); // режа/push ойнасидан ташқари — фақат тозалаш
    const r = await robot.runFamilyRobot();
    assert.ok(r.cleaned >= 252, `cleaned ${r.cleaned}`);
    assert.strictEqual((await db.collection('family_robot_daily').where('date', '==', old).get()).size, 0);
    assert.strictEqual((await db.doc(`family_confirm_digest/${old}_${PHONES.S}`).get()).exists, false);
    assert.strictEqual((await db.doc('family_notify_jobs/mOld_v1').get()).exists, false);
    // Тугаган иш ўзи `expireAt` олади (L2): янги хабар ишлагач.
    const mid = await sendMsg('wedding', 3);
    const j = (await db.doc(`family_notify_jobs/${mid}_v1`).get()).data();
    assert.ok(j.state === 'done' && j.expireAt && j.expireAt.toMillis() > Date.now(), JSON.stringify(j).slice(0, 200));
  });

  await check('R14 (L4) админ levelOffsets га 10 кун қўшса — режада бор (0/1/3/7 дан ташқари ҳам)', async () => {
    await seed(h.addDays(TODAY, 10), { levelOffsets: { 1: [10, 7, 3, 1, 0], 2: [3, 0], 3: [1, 0], 4: [0] } });
    fakeNow = at(TODAY, 1);
    await robot.runFamilyRobot();
    const sd = await daily(PHONES.S);
    assert.ok(sd && sd.items.some((i) => i.daysLeft === 10 && i.push), JSON.stringify(sd));
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed}/${results.length} passed`);
  process.exit(passed === results.length ? 0 : 1);
}
main().catch((e) => { console.error(e); process.exit(1); });
