/**
 * Шажара: профилдаги туғилган сана «Мен» тугунига ва ёзувига ЕТИБ БОРИШИ шарт (эга 2026-12-25 «Алоҳида вазифани тузат,
 * янги фойдаланувчилар бундай хатога йўл қўймасинлар»). ҲАҚИҚИЙ index.js экспортлари `.run()` орқали, Firestore Emulator.
 *
 *   firebase emulators:exec --only firestore --project demo-treebirth --config <cfg> "node test/tree_profile_birthdate_cf.test.js"
 *
 * Symptom (production, 2026-12-25 фақат-ўқиш текшируви): 90 фойдаланувчидан 43 тасида `users.birthDate` бор
 * («КК.ОО.ЙЙЙЙ»), лекин шажарадаги «Мен»да туғилган сана БЎШ → ўз туғилган куни индекси (`holiday_self_birthday_index`)
 * яратилмайди → ўз туғилган куни эслатмаси/табриги ва оила роботининг туғилган кун режаси бу одамни кўрмайди.
 * Root cause: фойдаланувчи хатоси ЭМАС. Илова санани доим «КК.ОО.ЙЙЙЙ» матн шаклида ёзади (онбординг ва профил экрани;
 * lib/core/utils/formatters.dart `parseBirthDate` иккала шаклни текширади; 2026-12-17 дан янги рўйхатда сана мажбурий),
 * сервернинг бонус/ёш қисми ҳам шу шаклни ўқийди (incentives.parseBirthDate), лекин шажара ядроси:
 *   (1) tree_core.parseBirthDateValue фақат Timestamp ва 'ЙЙЙЙ-ОО-КК' ни ўқирди → профил санаси `null` бўлиб қоларди
 *       (одатдаги тартиб: аввал исм ёзилади → «Мен» санасиз яратилади → сана кейин ёзилади, лекин ўқилмайди);
 *   (2) «Мен» биринчи марта яратилаётганда профилда сана аллақачон бўлса (ensureSelfNode), матн тугунга ва «Мен»
 *       ёзувига ХОМ ҳолда («15.05.1990» сатри) ёзиларди — илова эса у ерда Timestamp кутади (RelativePerson.fromDoc).
 * Fix: (1) parseBirthDateValue матн саналарни умумий қатъий ўқувчи (incentives.parseBirthDate) орқали ўқийди;
 * (2) тугун ва «Мен» ёзувига фақат Timestamp ёки null ёзилади (эски хом матн кейинги синхронда тўғриланади).
 * Алоҳида миграция шарт эмас: мавжуд фойдаланувчида сана кейинги `ensureMyTree` ёки профил ёзувида тўлади.
 *
 * Қулф:
 *   B1 (хато) янги фойдаланувчи, профилда «15.05.1990» → «Мен» тугуни ва ёзувида 1990-05-15; триггер ўз туғилган куни
 *      индексини яратади (md 05-15)
 *   B2 бир хонали кун/ой («5.3.1990») ва эски 'ЙЙЙЙ-ОО-КК' шакли ҳам ўқилади (аввалги хулқ сақланган)
 *   B3 мавжуд фойдаланувчи («Мен» аввал санасиз яратилган) — кейинги чақирувда сана тўлади; учинчи чақирув ҳеч нарса ёзмайди
 *   B4 ўқиб бўлмайдиган сана (йўқ кун, бошқа ажратгич, 2 хонали йил, матн) → сана ёзилмайди ВА тугундаги мавжуд сана ўчмайди
 *   B5 соф: parseBirthDateValue жадвали (Timestamp ўзи, _seconds, иккала матн шакли, нотўғрилар); treeDateSame матн
 *      шакли билан ҳам ишлайди
 *   B6 эски код қолдирган хом матн: (а) тугун+ёзувда «15.05.1990» сатри, профилда ҳам шу → иккаласи Timestamp;
 *      (б) ўқиб бўлмайдиган сатр → иккаласи null; (в) тугунда ўқиладиган сатр, профилда сана йўқ → сана сақланади,
 *      Timestamp'га келтирилади
 *   B7 профил ҳали тайёр эмас (исм йўқ), сана бор: тугун яратилади, санаси Timestamp (хом сатр эмас); «Мен» ёзуви йўқ
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-treebirth';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const fns = require('../index.js');
const admin = require('firebase-admin');
const { core } = require('../tools/migrate_family_links_to_tree').makeDeps(process.env.GCLOUD_PROJECT, { admin });

const db = admin.firestore();
const TS = admin.firestore.Timestamp;

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e.stack || e.message}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const quiet = async (fn) => {
  const orig = console.log; const origWarn = console.warn;
  console.log = () => {}; console.warn = () => {};
  try { return await fn(); } finally { console.log = orig; console.warn = origWarn; }
};
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const ensure = (p) => quiet(() => fns.ensureMyTree.run({}, ctxOf(p)));
const utcDay = (y, m, d) => Date.UTC(y, m - 1, d);
const msOf = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : v == null ? null : `not a timestamp: ${JSON.stringify(v)}`);
const u = (n) => `9989080000${String(n).padStart(2, '0')}`;
const profile = (U, birthDate) => db.doc(`users/${U}`).set({ name: 'Dilnoza Karimova', phone: `+${U}`, gender: 'female',
  ...(birthDate === undefined ? {} : { birthDate }) });
/** «Мен» тугуни ва ёзувидаги туғилган сана (мс ёки null). */
async function selfBirth(U) {
  const S = String(((await db.doc(`users/${U}`).get()).data() || {}).treePersonId || '');
  const [node, rec] = await db.getAll(db.doc(`tree_persons/${S}`), db.doc(`relatives/${U}/people/${S}`));
  assert.ok(node.exists && rec.exists, '«Мен» тугуни ва ёзуви бўлиши керак');
  return { S, node: msOf((node.data() || {}).birthDate), rec: msOf((rec.data() || {}).birthDate), nodeRef: node.ref, recRef: rec.ref };
}
async function stamp() {
  const out = {};
  const snaps = await Promise.all([db.collection('users').get(), db.collection('tree_persons').get(), db.collectionGroup('people').get()]);
  for (const s of snaps) for (const d of s.docs) out[d.ref.path] = d.updateTime.valueOf();
  return out;
}

async function main() {
  await check('B1 (xato) profilda «15.05.1990» -> «Men» tuguni va yozuvida sana bor; o\'z tug\'ilgan kuni indeksi yaratiladi', async () => {
    await clearEmulator();
    await profile(u(1), '15.05.1990');
    await ensure(u(1));
    const b = await selfBirth(u(1));
    assert.deepStrictEqual([b.node, b.rec], [utcDay(1990, 5, 15), utcDay(1990, 5, 15)], 'профил санаси «Мен»га етиб бориши керак');
    // Фойдаланувчи кўрадиган оқибат: «Мен» ёзуви ёзилганда триггер ўз туғилган куни индексини яратади.
    const before = await db.doc(`relatives/${u(1)}/people/NOPE`).get(); // мавжуд эмас — «ёзув яратилди» ҳодисаси
    const after = await b.recRef.get();
    await quiet(() => fns.onRelativeBirthdayIndex.run({ before, after }, { params: { ownerId: u(1), personId: b.S } }));
    const idx = (await db.doc(`holiday_self_birthday_index/${u(1)}`).get()).data();
    assert.deepStrictEqual([idx && idx.md, idx && idx.personId], ['05-15', b.S]);
  });

  await check('B2 bir xonali kun/oy va eski YYYY-MM-DD shakli ham o\'qiladi', async () => {
    await clearEmulator();
    await profile(u(2), '5.3.1990');
    await profile(u(3), '1990-05-15');
    await profile(u(4), TS.fromMillis(utcDay(1988, 11, 5) - 5 * 3600 * 1000)); // эски шакл: қурилма вақтида ярим тун
    for (const n of [2, 3, 4]) await ensure(u(n));
    assert.deepStrictEqual((await selfBirth(u(2))).node, utcDay(1990, 3, 5));
    assert.deepStrictEqual((await selfBirth(u(3))).node, utcDay(1990, 5, 15));
    assert.deepStrictEqual((await selfBirth(u(4))).node, utcDay(1988, 11, 5) - 5 * 3600 * 1000, 'Timestamp ўзгаришсиз ўтади');
  });

  await check('B3 mavjud foydalanuvchi («Men» sanasiz yaratilgan): keyingi chaqiruvda sana to\'ladi, keyin yozuv yo\'q', async () => {
    await clearEmulator();
    await profile(u(5));
    await ensure(u(5));
    const b0 = await selfBirth(u(5));
    assert.deepStrictEqual([b0.node, b0.rec], [null, null]);
    await db.doc(`users/${u(5)}`).update({ birthDate: '07.09.1985' }); // профил экрани шундай ёзади
    await ensure(u(5));
    const b1 = await selfBirth(u(5));
    assert.deepStrictEqual([b1.S, b1.node, b1.rec], [b0.S, utcDay(1985, 9, 7), utcDay(1985, 9, 7)]);
    const st = await stamp();
    await ensure(u(5));
    assert.deepStrictEqual(await stamp(), st, 'сана жойида — такрор чақирув ҳеч нарса ёзмайди');
  });

  await check('B4 o\'qib bo\'lmaydigan sana yozilmaydi va tugundagi mavjud sana o\'chmaydi', async () => {
    await clearEmulator();
    const bad = ['31.02.1990', '15/05/1990', '15.05.90', 'kecha', '00.00.0000', '1990-13-40x'];
    for (let i = 0; i < bad.length; i += 1) { await profile(u(10 + i), bad[i]); await ensure(u(10 + i)); }
    for (let i = 0; i < bad.length; i += 1) {
      const b = await selfBirth(u(10 + i));
      assert.deepStrictEqual([b.node, b.rec], [null, null], `«${bad[i]}» сана эмас`);
    }
    // Тугунда сана бор (масалан, қариндош киритган), профилдаги қиймат ўқилмайди → мавжуд сана сақланади.
    const keep = await selfBirth(u(10));
    const have = TS.fromMillis(utcDay(1979, 1, 2));
    await keep.nodeRef.update({ birthDate: have });
    await keep.recRef.update({ birthDate: have });
    await ensure(u(10));
    const after = await selfBirth(u(10));
    assert.deepStrictEqual([after.node, after.rec], [utcDay(1979, 1, 2), utcDay(1979, 1, 2)]);
  });

  await check('B5 sof: parseBirthDateValue jadvali va treeDateSame', async () => {
    const p = (v) => msOf(core.parseBirthDateValue(v));
    const t = TS.fromMillis(utcDay(1990, 5, 15) - 5 * 3600 * 1000);
    assert.strictEqual(core.parseBirthDateValue(t), t, 'Timestamp — ўзи');
    assert.deepStrictEqual([p({ _seconds: utcDay(1990, 5, 15) / 1000 }), p('1990-05-15'), p('15.05.1990'), p(' 5.3.1990 '), p('29.02.2000')],
      [utcDay(1990, 5, 15), utcDay(1990, 5, 15), utcDay(1990, 5, 15), utcDay(1990, 3, 5), utcDay(2000, 2, 29)]);
    for (const v of [null, undefined, '', '29.02.1990', '31.04.1990', '32.01.1990', '15.13.1990', '15-05-1990', '15.05.90', '1990.05.15', 'abc']) {
      assert.strictEqual(core.parseBirthDateValue(v), null, `«${v}» → null`);
    }
    assert.strictEqual(core.treeDateSame('15.05.1990', t), true, 'профил матни ва эски илова Timestamp\'и — бир кун');
    assert.strictEqual(core.treeDateSame('15.05.1990', '1990-05-15'), true);
    assert.strictEqual(core.treeDateSame('15.05.1990', '16.05.1990'), false);
    assert.strictEqual(core.profileSelfFields({ name: 'Ali', birthDate: '15.05.1990' }).birthDate.toMillis(), utcDay(1990, 5, 15));
  });

  await check('B6 eski kod qoldirgan xom matn sana to\'g\'rilanadi: Timestamp yoki null, satr qolmaydi', async () => {
    await clearEmulator();
    const legacy = async (n, profileBirth, stored) => {
      await profile(u(n));
      await ensure(u(n));
      const b = await selfBirth(u(n));
      await b.nodeRef.update({ birthDate: stored }); // эски ensureSelfNode шундай ёзарди
      await b.recRef.update({ birthDate: stored });
      if (profileBirth !== undefined) await db.doc(`users/${u(n)}`).update({ birthDate: profileBirth });
      await ensure(u(n));
      const after = await selfBirth(u(n));
      return [after.node, after.rec];
    };
    assert.deepStrictEqual(await legacy(30, '15.05.1990', '15.05.1990'), [utcDay(1990, 5, 15), utcDay(1990, 5, 15)], '(а)');
    assert.deepStrictEqual(await legacy(31, '31.02.1990', '31.02.1990'), [null, null], '(б)');
    assert.deepStrictEqual(await legacy(32, undefined, '15.05.1990'), [utcDay(1990, 5, 15), utcDay(1990, 5, 15)], '(в)');
    const st = await stamp();
    for (const n of [30, 31, 32]) await ensure(u(n));
    assert.deepStrictEqual(await stamp(), st, 'тўғрилангандан кейин такрор чақирув ҳеч нарса ёзмайди');
  });

  await check('B7 profil hali tayyor emas (ism yo\'q), sana bor: tugunga xom satr yozilmaydi', async () => {
    await clearEmulator();
    await db.doc(`users/${u(40)}`).set({ name: '', phone: `+${u(40)}`, birthDate: '15.05.1990' });
    await ensure(u(40));
    const S = String(((await db.doc(`users/${u(40)}`).get()).data() || {}).treePersonId || '');
    const [node, rec] = await db.getAll(db.doc(`tree_persons/${S}`), db.doc(`relatives/${u(40)}/people/${S}`));
    assert.strictEqual(node.exists, true);
    assert.strictEqual(msOf(node.data().birthDate), utcDay(1990, 5, 15), 'тугунда Timestamp бўлиши керак');
    assert.strictEqual(rec.exists, false, 'исмсиз профилда «Мен» ёзуви яратилмайди (аввалги хулқ)');
  });

  await clearEmulator();
  const failed = results.filter((x) => !x).length;
  console.log(`${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
