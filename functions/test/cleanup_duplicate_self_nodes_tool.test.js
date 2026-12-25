/**
 * Иккиланган «Мен» тугунларини тозалаш воситаси (tools/cleanup_duplicate_self_nodes.js; эга 2026-12-25 «160 дан олдин
 * тузат») — Firestore Emulator устида; ҲАҚИҚИЙ триггерлар ва callable'лар `.run()` орқали.
 *
 *   firebase emulators:exec --only firestore --project demo-dupself --config <cfg> "node test/cleanup_duplicate_self_nodes_tool.test.js"
 *
 * Қулф:
 *   C1 DRY RUN — 0 ёзув (ҳамма ҳужжатлар updateTime ўзгармайди), backup/аудит йўқ, режа: ўчириладиган ва қолдириладиганлар
 *   C2 --apply — фақат нусха (тугун + isSelf ёзув + туғилган кун индекси) ўчади; ҳақиқий «Мен», users, бошқа одамлар
 *      ТЕГИЛМАЙДИ; ўз туғилган куни индекси нусхани кўрсатса — ҳақиқий «Мен»га кўчади; backup, аудит, прогресс; қайта юриш — 0
 *   C3 рад этиш ҳолатлари (ҳар бири сабаб коди билан, ёзувсиз): боғланиш, ишора (тугун/ёзув), комплект, бегона яратган,
 *      таклиф, расм, redirect, ноаниқ кўрсаткич, claim, ўз маълумоти, вафот белгиси, индекс санаси, қиймат фақат нусхада
 *      (ҳақиқий «Мен»да бўш); эскирган-тегилмаган ва ҳақиқий «Мен»да янги қиймат бор — ўчади
 *   C4 --verify (0 камчилик) → --restore DRY (0 ёзув) → --restore --apply (айнан аввалги ҳолат) → verify камчиликни кўради
 *   C5 ўчиришдан кейинги триггерлар зарарсиз (ҳақиқий «Мен» ва индекс бутун, тарихга ёзув йўқ); индекс кўчирилмаса — триггер
 *      ўз туғилган куни индексини ўчириб юборарди (нима учун восита кўчиради)
 *   C6 қулфлар: --project мажбурий; production'да --apply фақат --confirm-production <project> билан
 *   C7 пойга: скандан кейин users.treePersonId ўзгарса — рад (SELF_POINTER_CHANGED); ўчирилгани қайта сўралса — gone
 *   C8 ҳақиқий шакл: ensureMyTree яратган «Мен» + нусха → оила кўринишида «боғланмаган» қатор; тозалашдан кейин йўқ,
 *      ensureMyTree/getFamilyView ўша «Мен»ни қайтаради
 *   C9 эски тур (тугунда claimedBy бўш, isSelf ёзуви бор, ҳақиқий «Мен» билан бир вақтда яратилган) — топилади ва ўчади;
 *      боғланиши бор / бошқа вақтда яратилган / эгаси бошқа — рад; оддий қариндош (isSelf эмас) ҳеч қачон номзод эмас;
 *      ҳақиқий «Мен»да claimedBy бўш бўлса ҳам (ownerUid = ўзи) ишлайди; verify ва restore иккала тур учун
 *   «Профил устун» қоидаси (C3 ичида): нусха кейин тегилган бўлса ҳам, профилда қиймат бор ва ҳақиқий «Мен» шу қийматда
 *      (ёки бўш) — ўчади; профилда бўш / исмсиз профил / ҳақиқий «Мен» профилга тенг эмас — ЎЧИРИЛМАЙДИ
 *   C10 --merge: нусханинг боғланишлари ва унга ишоралар (тугун + шахсий ёзув) ҳақиқий «Мен»га кўчади, redirect, нусха
 *      ўчади; сукутда (--merge'сиз) аввалги рад кодлари ва 0 ёзув; рад ҳолатлари; триггерлар зарарсиз; verify;
 *      restore айнан аввалги ҳолат; кейин фойдаланувчи ўзгартирган майдон қайтарилмайди
 *   C11 --merge натижаси сервердаги `mergeTreePersons` натижаси билан бир хил (тугунлар, шахсий ёзувлар, redirect, оила
 *      кўриниши); бирлаштиришгача нусха ва унга уланганлар «боғланмаган», кейин — йўқ
 */
'use strict';
const assert = require('assert');
const fs = require('fs');
const path = require('path');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-dupself';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');
const PROJECT = process.env.GCLOUD_PROJECT;

const fns = require('../index.js');
const admin = require('firebase-admin');
const tool = require('../tools/cleanup_duplicate_self_nodes');

const db = admin.firestore();
const TS = admin.firestore.Timestamp;
const deps = tool.makeDeps(PROJECT, { admin });
const BACKUP_DIR = path.join(__dirname, '..', 'tools', 'backup');

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 6).join(' | ') : e}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
const quiet = async (fn) => {
  const orig = console.log; const origWarn = console.warn;
  console.log = () => {}; console.warn = () => {};
  try { return await fn(); } finally { console.log = orig; console.warn = origWarn; }
};
function cleanFiles() {
  if (!fs.existsSync(BACKUP_DIR)) return;
  for (const f of fs.readdirSync(BACKUP_DIR)) if (f.startsWith(`dupself_${PROJECT}`)) fs.unlinkSync(path.join(BACKUP_DIR, f));
}
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });

/** Ҳамма тегишли ҳужжатлар: йўл → updateTime (ёзув бўлса ўзгаради). */
const TOP = ['users', 'tree_persons', 'tree_redirects', 'tree_link_invites', 'tree_history', 'holiday_self_birthday_index',
  'holiday_birthday_index', 'admin_audit'];
async function stamp() {
  const out = {};
  const snaps = await Promise.all([...TOP.map((c) => db.collection(c).get()), db.collectionGroup('people').get(), db.collectionGroup('photos').get()]);
  for (const s of snaps) for (const d of s.docs) out[d.ref.path] = d.updateTime.valueOf();
  return out;
}
const T0 = Date.UTC(2026, 7, 14, 9, 0, 0);
const at = (ms) => TS.fromMillis(ms);
const BIRTH = at(Date.UTC(1990, 2, 12));

/**
 * Ҳақиқий «Мен» (S) + нусха (D) — production'да кўрилган шакл: D ҳақиқийсидан ≤2 с олдин яратилган, майдонлари бир хил.
 * [o]: dup=false (нусхасиз); nodeD/recD/nodeS/recS/user — устидан ёзиладиган майдонлар.
 */
async function seedUser(U, o = {}) {
  const S = `S_${U}`; const D = `D_${U}`;
  const cmp = `cmp_${U}`;
  const node = (createdMs) => ({ fullName: `Ism ${U.slice(-3)}`, photoUrl: '', photoPath: '', gender: 'male', birthDate: BIRTH,
    fatherId: null, motherId: null, spouseId: null, claimedBy: U, ownerUid: U, componentId: cmp, createdBy: U,
    createdAt: at(createdMs), updatedAt: at(createdMs + 1000) });
  const rec = (createdMs) => ({ fullName: `Ism ${U.slice(-3)}`, photoUrl: '', gender: 'male', birthDate: BIRTH, phone: `+${U}`,
    address: '', relationDegree: 'Мен', isSelf: true, createdAt: at(createdMs + 500), updatedAt: at(createdMs + 500) });
  const b = db.batch();
  b.set(db.doc(`users/${U}`), { name: `Ism ${U.slice(-3)}`, phone: `+${U}`, gender: 'male', treeComponentId: cmp, treePersonId: S, ...(o.user || {}) });
  b.set(db.doc(`tree_persons/${S}`), { ...node(T0 + 2000), ...(o.nodeS || {}) });
  b.set(db.doc(`relatives/${U}/people/${S}`), { ...rec(T0 + 2000), ...(o.recS || {}) });
  if (o.dup !== false) {
    b.set(db.doc(`tree_persons/${D}`), { ...node(T0), ...(o.nodeD || {}) });
    b.set(db.doc(`relatives/${U}/people/${D}`), { ...rec(T0), ...(o.recD || {}) });
  }
  await b.commit();
  return { U, S, D };
}
const exists = async (p) => (await db.doc(p).get()).exists;
const dataOf = async (p) => (await db.doc(p).get()).data();
const run = (args = {}) => quiet(() => tool.runClean(deps, { project: PROJECT, ...args }));
const rowOf = (r, U) => r.rows.filter((x) => x.uid === U);

const DAY = 24 * 3600 * 1000;
/** Эски тур нусха (2026-07 коди): тугунда claimedBy йўқ. */
const unclaim = (id) => db.doc(`tree_persons/${id}`).update({ claimedBy: admin.firestore.FieldValue.delete() });
/** Қариндош: тугун + шу одамнинг шахсий ёзуви (боғланишлар иккаласида бир хил). [o.node] — тугун устидан; [o.rec]=false — ёзувсиз. */
async function addRel(U, id, links = {}, o = {}) {
  await db.doc(`tree_persons/${id}`).set({ fullName: 'Qarindosh', photoUrl: '', gender: 'male', birthDate: null, fatherId: null, motherId: null,
    spouseId: null, ownerUid: U, createdBy: U, componentId: `cmp_${U}`, createdAt: at(T0 + 5000), updatedAt: at(T0 + 5000), ...links, ...(o.node || {}) });
  if (o.rec !== false) {
    await db.doc(`relatives/${U}/people/${id}`).set({ fullName: 'Qarindosh', gender: 'male', relationDegree: 'Қариндош', fatherId: null, motherId: null,
      spouseId: null, ...links, createdAt: at(T0 + 5000), updatedAt: at(T0 + 5000) });
  }
}
const noStamp = (d) => { const x = { ...(d || {}) }; delete x.updatedAt; return x; };

const A = '998903000001'; const B = '998903000002'; const C = '998903000003'; const E = '998903000004';
async function seedBase() {
  await clearEmulator();
  cleanFiles();
  const a = await seedUser(A);
  const b = await seedUser(B, { recD: { notes: 'Ўзим ёзган изоҳ' } }); // нусхада ўз маълумоти — тегилмайди
  const c = await seedUser(C, { dup: false });
  const e = await seedUser(E);
  await db.doc(`holiday_self_birthday_index/${E}`).set({ ownerId: E, personId: e.D, md: '03-12', updatedAt: at(T0) });
  await db.doc(`holiday_birthday_index/${E}_${e.D}`).set({ ownerId: E, personId: e.D, md: '03-12', updatedAt: at(T0) });
  return { a, b, c, e };
}

async function main() {
  await check('C1 DRY RUN - 0 yozuv, reja: 2 o\'chiriladi, 1 qoladi', async () => {
    const { a, b, e } = await seedBase();
    const before = await stamp();
    const r = await run();
    assert.deepStrictEqual(await stamp(), before, 'DRY RUN ҳеч нарса ёзмаслиги керак');
    assert.strictEqual(r.apply, false);
    assert.deepStrictEqual(r.scan, { nodes: 7, claimers: 4, users: 4, usersWithDuplicates: 3, candidates: 3 });
    assert.deepStrictEqual(r.byType, { claimed: 2 });
    assert.deepStrictEqual(r.byStatus, { delete: 2, skip: 1 });
    assert.deepStrictEqual(r.byCode, { DUP_HAS_OWN_DATA: 1 });
    assert.deepStrictEqual(r.byReason, { identical: 2 });
    assert.deepStrictEqual(rowOf(r, A).map((x) => [x.dupId, x.selfId, x.status]), [[a.D, a.S, 'delete']]);
    assert.deepStrictEqual(rowOf(r, B)[0].fields, ['notes']);
    assert.strictEqual(rowOf(r, B)[0].dupId, b.D);
    assert.strictEqual(rowOf(r, E)[0].selfIndexMoved, true);
    assert.strictEqual(rowOf(r, E)[0].birthdayIndex, true);
    assert.strictEqual(rowOf(r, E)[0].dupId, e.D);
    assert.strictEqual(r.backupFile, '');
    assert.strictEqual((await db.collection('admin_audit').get()).size, 0);
    assert.ok(!fs.existsSync(BACKUP_DIR) || !fs.readdirSync(BACKUP_DIR).some((f) => f.startsWith(`dupself_${PROJECT}`)), 'DRY RUN файл ёзмайди');
  });

  await check('C2 --apply - faqat nusxa o\'chadi; haqiqiy «Men», users, boshqalar tegilmaydi; backup + audit; qayta yurish 0', async () => {
    const { a, b, c, e } = await seedBase();
    const before = await stamp();
    const r = await run({ apply: true });
    const after = await stamp();
    assert.deepStrictEqual(r.byStatus, { deleted: 2, skip: 1 });
    // Ўчганлар — айнан шулар:
    const gone = Object.keys(before).filter((p) => !(p in after)).sort();
    assert.deepStrictEqual(gone, [`holiday_birthday_index/${E}_${e.D}`, `relatives/${A}/people/${a.D}`, `relatives/${E}/people/${e.D}`,
      `tree_persons/${a.D}`, `tree_persons/${e.D}`].sort());
    // Ўзгарганлар — фақат E'нинг ўз туғилган куни индекси; янги — фақат аудит ҳужжати:
    const changed = Object.keys(after).filter((p) => p in before && after[p] !== before[p]);
    assert.deepStrictEqual(changed, [`holiday_self_birthday_index/${E}`]);
    assert.deepStrictEqual(Object.keys(after).filter((p) => !(p in before)), [`admin_audit/tree_dup_self_${r.runId}`]);
    const idx = await dataOf(`holiday_self_birthday_index/${E}`);
    assert.strictEqual(idx.personId, e.S);
    assert.strictEqual(idx.md, '03-12');
    // Ҳақиқий «Мен» ва қолганлар — жойида:
    for (const p of [`tree_persons/${a.S}`, `relatives/${A}/people/${a.S}`, `tree_persons/${b.D}`, `relatives/${B}/people/${b.D}`,
      `tree_persons/${c.S}`, `users/${A}`]) assert.ok(await exists(p), p);
    assert.strictEqual((await dataOf(`users/${A}`)).treePersonId, a.S);
    // Backup: ҳар ўчган/ўзгарган ҳужжатнинг before-image'и
    assert.ok(r.backupFile && fs.existsSync(r.backupFile));
    const lines = fs.readFileSync(r.backupFile, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l));
    assert.deepStrictEqual(lines.map((l) => l.path).sort(), [...gone, `holiday_self_birthday_index/${E}`].sort());
    assert.strictEqual(lines.find((l) => l.path === `holiday_self_birthday_index/${E}`).data.personId, e.D);
    assert.strictEqual(lines.find((l) => l.path === `tree_persons/${a.D}`).data.claimedBy, A);
    // Аудит (бир юриш — бир ҳужжат) ва прогресс
    const audit = await dataOf(`admin_audit/tree_dup_self_${r.runId}`);
    assert.strictEqual(audit.kind, tool.AUDIT_KIND);
    assert.strictEqual(audit.deleted, 2);
    assert.deepStrictEqual(audit.rows.map((x) => [x.uid, x.dupId, x.selfId, x.why]).sort(), [[A, a.D, a.S, 'identical'], [E, e.D, e.S, 'identical']]);
    const prog = JSON.parse(fs.readFileSync(path.join(BACKUP_DIR, `dupself_${PROJECT}.progress.json`), 'utf8'));
    assert.strictEqual(prog.runId, r.runId);
    assert.strictEqual(prog.processed, 3);
    // Қайта юриш: фақат қолдирилган номзод, янги ўчириш йўқ
    const mid = await stamp();
    const again = await run({ apply: true });
    assert.deepStrictEqual(again.byStatus, { skip: 1 });
    assert.deepStrictEqual(await stamp(), mid);
    assert.strictEqual(again.backupFile, '');
  });

  await check('C3 rad etish holatlari (sabab kodi bilan, yozuvsiz); eskirgan-tegilmagan nusxa o\'chadi', async () => {
    await clearEmulator();
    cleanFiles();
    const day = 24 * 3600 * 1000;
    const u = (n) => `9989040000${String(n).padStart(2, '0')}`;
    const want = {};
    await seedUser(u(1), { nodeD: { spouseId: 'X1' } }); want[u(1)] = 'DUP_HAS_LINKS';
    const k2 = await seedUser(u(2)); await db.doc('tree_persons/K2').set({ fullName: 'Bola', fatherId: k2.D, ownerUid: u(2), componentId: `cmp_${u(2)}` });
    want[u(2)] = 'DUP_REFERENCED';
    const k3 = await seedUser(u(3)); await db.doc('relatives/998909999999/people/Q3').set({ fullName: 'Qarindosh', motherId: k3.D });
    want[u(3)] = 'DUP_REFERENCED';
    await seedUser(u(4), { nodeD: { componentId: 'cmp_OTHER' } }); want[u(4)] = 'COMPONENT_DIFFERS';
    await seedUser(u(5), { nodeD: { createdBy: '998909999998' } }); want[u(5)] = 'DUP_NOT_OWN';
    const k6 = await seedUser(u(6)); await db.doc('tree_link_invites/I6').set({ fromNodeId: k6.D, fromUid: u(6), status: 'declined' });
    want[u(6)] = 'DUP_IN_INVITE';
    const k7 = await seedUser(u(7)); await db.doc(`relatives/${u(7)}/people/${k7.D}/photos/P1`).set({ url: 'x' });
    want[u(7)] = 'DUP_HAS_PHOTOS';
    const k8 = await seedUser(u(8)); await db.doc('tree_redirects/OLD8').set({ to: k8.D });
    want[u(8)] = 'DUP_REDIRECT';
    await seedUser(u(9), { user: { treePersonId: '' } }); want[u(9)] = 'SELF_POINTER_UNCLEAR'; // иккала тугун ҳам номзод — иккаласи рад
    await seedUser(u(10)); await db.doc('tree_link_invites/I10').set({ toUid: u(10), status: 'claiming', fromNodeId: 'X10' });
    want[u(10)] = 'CLAIM_IN_PROGRESS';
    await seedUser(u(11), { nodeD: { fullName: 'Boshqa Ism', updatedAt: at(T0 + day) }, recD: { fullName: 'Boshqa Ism' }, user: { name: 'Uchinchi Ism' } });
    want[u(11)] = 'DUP_HAS_OWN_DATA'; // фарқ бор, кейин тегилган ВА ҳақиқий «Мен» профилга тенг эмас
    await seedUser(u(12), { nodeD: { isDeceased: true } }); want[u(12)] = 'DUP_HAS_OWN_DATA';
    const k13 = await seedUser(u(13), { nodeD: { birthDate: at(Date.UTC(1991, 0, 1)) }, recD: { birthDate: at(Date.UTC(1991, 0, 1)) } });
    await db.doc(`holiday_self_birthday_index/${u(13)}`).set({ ownerId: u(13), personId: k13.D, md: '01-01' });
    want[u(13)] = 'SELF_BIRTHDAY_INDEX_MISMATCH';
    await seedUser(u(14), { nodeD: { claimLock: { inviteId: 'I14', started: true } } }); want[u(14)] = 'CLAIM_IN_PROGRESS';
    await seedUser(u(15), { recD: { isSelf: false } }); want[u(15)] = 'REC_NOT_SELF';
    // Қиймат фақат нусхада (ҳақиқий «Мен»да бўш) — ягона нусха бўлиши мумкин: тегилмаган бўлса ҳам ЎЧИРИЛМАЙДИ
    await seedUser(u(16), { nodeS: { birthDate: null }, recS: { birthDate: null } }); want[u(16)] = 'DUP_HAS_OWN_DATA';
    await seedUser(u(17), { nodeD: { photoUrl: 'https://x/old.jpg' }, recD: { photoUrl: 'https://x/old.jpg' } }); want[u(17)] = 'DUP_HAS_OWN_DATA';
    // «Профил устун» чегаралари — ЎЧИРИЛМАЙДИ: исмсиз профил (ўрнини босар «Мен» ҳақиқий исмни ўчирмасин); профилда манзил бўш
    await seedUser(u(18), { user: { name: '' }, nodeS: { fullName: 'Мен' }, recS: { fullName: 'Мен' },
      nodeD: { fullName: 'Haqiqiy Ism', updatedAt: at(T0 + day) }, recD: { fullName: 'Haqiqiy Ism' } }); want[u(18)] = 'DUP_HAS_OWN_DATA';
    await seedUser(u(19), { nodeD: { updatedAt: at(T0 + day) }, recD: { address: 'Faqat nusxadagi manzil' } }); want[u(19)] = 'DUP_HAS_OWN_DATA';
    // Ижобий («профил устун», production 2026-12-25): нусха кейин тегилган, лекин ҳақиқий «Мен» профил билан бир хил → ўчади
    const ok2 = await seedUser(u(21), { nodeD: { fullName: 'Eski Ism', birthDate: at(Date.UTC(1989, 4, 5)), updatedAt: at(T0 + day) },
      recD: { fullName: 'Eski Ism', birthDate: at(Date.UTC(1989, 4, 5)), address: 'Eski manzil' },
      recS: { address: 'Yangi, manzil' }, user: { address: { mfy: 'Yangi', street: 'manzil' }, birthDate: '1990-03-12' } });
    // Ижобий (production'даги ҳолат): сана фақат нусхада, ҳақиқий «Мен»да бўш — лекин профилда сана бор (матн «КК.ОО.ЙЙЙЙ»,
    // сервер бу шаклни ўқимайди) → нусхадаги сана ягона эмас, ўчади
    const ok3 = await seedUser(u(22), { nodeS: { birthDate: null }, recS: { birthDate: null }, user: { birthDate: '05.11.1988' } });
    // Ижобий: эскирган профил нусхаси (исм/расм/манзил кейин ЯНГИЛАНГАН — ҳақиқий «Мен»да янги қиймат бор), D яратилгандан
    // кейин тегилмаган → ўчади
    const ok = await seedUser(u(20), { nodeD: { fullName: 'Eski Ism', photoUrl: 'https://x/old.jpg' },
      recD: { fullName: 'Eski Ism', photoUrl: 'https://x/old.jpg', address: 'Eski manzil' },
      nodeS: { photoUrl: 'https://x/new.jpg' }, recS: { photoUrl: 'https://x/new.jpg', address: 'Yangi manzil' } });

    const before = await stamp();
    const dry = await run();
    assert.deepStrictEqual(await stamp(), before);
    for (const [uid, code] of Object.entries(want)) {
      const rows = rowOf(dry, uid);
      assert.ok(rows.length >= 1 && rows.every((x) => x.status === 'skip' && x.code === code),
        `${uid.slice(-2)}: кутилган ${code}, чиқди ${JSON.stringify(rows.map((x) => [x.status, x.code]))}`);
    }
    assert.strictEqual(rowOf(dry, u(9)).length, 2);
    assert.deepStrictEqual(rowOf(dry, u(11))[0].fields, ['fullName']);
    assert.strictEqual(rowOf(dry, u(11))[0].untouched, false);
    assert.deepStrictEqual(rowOf(dry, u(12))[0].fields, ['isDeceased']);
    assert.deepStrictEqual([rowOf(dry, u(16))[0].fields, rowOf(dry, u(16))[0].missingInSelf, rowOf(dry, u(16))[0].untouched], [['birthDate'], ['birthDate'], true]);
    assert.deepStrictEqual(rowOf(dry, u(17))[0].missingInSelf, ['photoUrl']);
    assert.deepStrictEqual([rowOf(dry, u(20))[0].status, rowOf(dry, u(20))[0].reason, rowOf(dry, u(20))[0].fields],
      ['delete', 'stale_profile', ['address', 'fullName', 'photoUrl']]);

    assert.deepStrictEqual([rowOf(dry, u(18))[0].fields, rowOf(dry, u(19))[0].fields], [['fullName'], ['address']]);
    assert.deepStrictEqual([rowOf(dry, u(21))[0].status, rowOf(dry, u(21))[0].reason, rowOf(dry, u(21))[0].fields],
      ['delete', 'stale_vs_profile', ['address', 'birthDate', 'fullName']]);
    assert.deepStrictEqual([rowOf(dry, u(22))[0].status, rowOf(dry, u(22))[0].reason, rowOf(dry, u(22))[0].fields], ['delete', 'stale_vs_profile', ['birthDate']]);

    const r = await run({ apply: true });
    assert.deepStrictEqual(r.byStatus, { skip: Object.keys(want).length + 1, deleted: 3 });
    assert.deepStrictEqual(r.byReason, { stale_vs_profile: 2, stale_profile: 1 });
    const after = await stamp();
    assert.deepStrictEqual(Object.keys(before).filter((p) => !(p in after)).sort(),
      [ok, ok2, ok3].flatMap((k) => [`relatives/${k.U}/people/${k.D}`, `tree_persons/${k.D}`]).sort());
    assert.strictEqual((await dataOf(`tree_persons/${ok3.S}`)).birthDate, null, 'ҳақиқий «Мен»га нусхадан ҳеч нарса кўчмайди');
    assert.deepStrictEqual(Object.keys(after).filter((p) => p in before && after[p] !== before[p]), [], 'рад этилганларга тегилмаган');
    assert.strictEqual((await dataOf(`tree_persons/${ok.S}`)).fullName, `Ism ${u(20).slice(-3)}`);
  });

  await check('C4 --verify 0 kamchilik; --restore DRY 0 yozuv; --restore --apply avvalgi holat; verify kamchilikni ko\'radi', async () => {
    const { a, e } = await seedBase();
    const paths = [`tree_persons/${a.D}`, `relatives/${A}/people/${a.D}`, `tree_persons/${e.D}`, `relatives/${E}/people/${e.D}`,
      `holiday_birthday_index/${E}_${e.D}`, `holiday_self_birthday_index/${E}`];
    const orig = {};
    for (const p of paths) orig[p] = await dataOf(p);
    const r = await run({ apply: true });
    const v = await quiet(() => tool.runVerify(deps, { project: PROJECT, backup: r.backupFile }));
    assert.deepStrictEqual([v.checked, v.bad, v.wouldDelete, v.skipped], [2, 0, 0, 1]);

    const mid = await stamp();
    const dry = await quiet(() => tool.runRestore(deps, { project: PROJECT, restore: r.backupFile }));
    assert.deepStrictEqual(dry, { docs: 6, applied: 0, kept: 0 });
    assert.deepStrictEqual(await stamp(), mid, 'restore DRY ёзмайди');

    const done = await quiet(() => tool.runRestore(deps, { project: PROJECT, restore: r.backupFile, apply: true }));
    assert.deepStrictEqual(done, { docs: 6, applied: 6, kept: 0 });
    for (const p of paths) assert.deepStrictEqual(await dataOf(p), orig[p], `${p} айнан тикланиши керак`);
    assert.strictEqual((await dataOf(`holiday_self_birthday_index/${E}`)).personId, e.D);
    const v2 = await quiet(() => tool.runVerify(deps, { project: PROJECT, backup: r.backupFile }));
    assert.deepStrictEqual([v2.checked, v2.bad, v2.wouldDelete], [2, 2, 2]);
    // Мавжуд ҳужжат устидан ёзилмайди (иккинчи марта тиклаш — фақат индекс):
    const twice = await quiet(() => tool.runRestore(deps, { project: PROJECT, restore: r.backupFile, apply: true }));
    assert.deepStrictEqual(twice, { docs: 6, applied: 1, kept: 5 });
    // Тиклангандан кейин қайта тозалаш мумкин:
    assert.deepStrictEqual((await run({ apply: true })).byStatus, { deleted: 2, skip: 1 });
  });

  await check('C5 o\'chirishdan keyingi triggerlar zararsiz; indeks ko\'chirilmasa trigger o\'z tug\'ilgan kuni indeksini o\'chirardi', async () => {
    const { e } = await seedBase();
    const recRef = db.doc(`relatives/${E}/people/${e.D}`);
    const beforeSnap = await recRef.get();
    await run({ apply: true });
    const afterSnap = await recRef.get();
    assert.strictEqual(afterSnap.exists, false);
    const st = await stamp();
    await quiet(() => fns.onRelativePersonWrite.run({ before: beforeSnap, after: afterSnap }, { params: { uid: E, pid: e.D } }));
    await quiet(() => fns.onRelativeBirthdayIndex.run({ before: beforeSnap, after: afterSnap }, { params: { ownerId: E, personId: e.D } }));
    assert.deepStrictEqual(await stamp(), st, 'триггерлар ҳеч нарса ёзмаслиги керак');
    assert.strictEqual((await dataOf(`holiday_self_birthday_index/${E}`)).personId, e.S);
    assert.strictEqual((await db.collection('tree_history').get()).size, 0);

    // Назорат: индекс кўчирилмасдан ёзув ўчса — триггер фойдаланувчининг ўз туғилган куни индексини ўчиради.
    const X = '998903000009';
    const x = await seedUser(X);
    await db.doc(`holiday_self_birthday_index/${X}`).set({ ownerId: X, personId: x.D, md: '03-12' });
    const xRef = db.doc(`relatives/${X}/people/${x.D}`);
    const xb = await xRef.get();
    await xRef.delete();
    const xa = await xRef.get();
    await quiet(() => fns.onRelativeBirthdayIndex.run({ before: xb, after: xa }, { params: { ownerId: X, personId: x.D } }));
    assert.strictEqual(await exists(`holiday_self_birthday_index/${X}`), false);
  });

  await check('C6 qulflar: --project majburiy; production --apply faqat --confirm-production bilan', async () => {
    assert.throws(() => tool.assertWriteAllowed({ project: '' }, {}), /--project majburiy/);
    assert.throws(() => tool.assertWriteAllowed({ project: 'p', apply: true }, {}), /confirm-production/);
    assert.throws(() => tool.assertWriteAllowed({ project: 'p', apply: true, confirmProduction: 'other' }, {}), /confirm-production/);
    assert.throws(() => tool.assertWriteAllowed({ project: 'p', apply: true, restore: 'f.ndjson' }, {}), /confirm-production/);
    assert.strictEqual(tool.assertWriteAllowed({ project: 'p', apply: true, confirmProduction: 'p' }, {}), true);
    assert.strictEqual(tool.assertWriteAllowed({ project: 'p' }, {}), false);
    assert.strictEqual(tool.assertWriteAllowed({ project: 'p', apply: true, verify: true }, {}), false);
    assert.strictEqual(tool.assertWriteAllowed({ project: 'demo-x', apply: true }, { FIRESTORE_EMULATOR_HOST: '127.0.0.1:1' }), true);
    const a = tool.parseArgs(['--project', 'p', '--apply', '--limit', '5', '--confirm-production', 'p', '--uid', '998901234567']);
    assert.deepStrictEqual([a.project, a.apply, a.limit, a.confirmProduction, a.uid, a.verify], ['p', true, 5, 'p', '998901234567', false]);
  });

  await check('C7 poyga: skandan keyin users.treePersonId o\'zgarsa rad; o\'chirilgani qayta so\'ralsa gone; --limit va --uid', async () => {
    const { a, e } = await seedBase();
    const scan = await tool.scanCandidates(deps);
    const candA = scan.candidates.find((x) => x.uid === A);
    await db.doc(`users/${A}`).set({ treePersonId: a.D }, { merge: true }); // скан ва ўчириш орасида ўзгарди
    const before = await stamp();
    const r = await quiet(() => tool.cleanOne(deps, candA, { apply: true, runId: 'race' }));
    assert.deepStrictEqual([r.status, r.code], ['skip', 'SELF_POINTER_CHANGED']);
    assert.deepStrictEqual(await stamp(), before);
    // --uid: фақат шу одам; --limit: биринчи N номзод
    const only = await run({ apply: true, uid: E });
    assert.deepStrictEqual([only.total, only.byStatus], [1, { deleted: 1 }]);
    assert.strictEqual(await exists(`tree_persons/${e.D}`), false);
    const gone = await quiet(() => tool.cleanOne(deps, { uid: E, dupId: e.D, selfId: e.S }, { apply: true, runId: 'race' }));
    assert.deepStrictEqual([gone.status, gone.code], ['gone', 'DUP_MISSING']);
    const lim = await run({ limit: 1 });
    assert.strictEqual(lim.total, 1);
  });

  await check('C8 haqiqiy shakl: ensureMyTree «Men»i + nusxa -> «bog\'lanmagan» qator; tozalashdan keyin yo\'q', async () => {
    await clearEmulator();
    cleanFiles();
    const U = '998903000050';
    await db.doc(`users/${U}`).set({ name: 'Dilshod Rahimov', phone: `+${U}`, gender: 'male', birthDate: BIRTH });
    const first = await quiet(() => fns.ensureMyTree.run({}, ctxOf(U)));
    const S = first.personId;
    // Пойга қолдирган нусха: ўша майдонлар, бошқа id, бир неча сония олдин.
    const node = await dataOf(`tree_persons/${S}`); const rec = await dataOf(`relatives/${U}/people/${S}`);
    const tN = node.createdAt.toMillis(); const D = 'DUPauto0000000000001';
    await db.doc(`tree_persons/${D}`).set({ ...node, createdAt: at(tN - 1500), updatedAt: at(tN - 1000) });
    await db.doc(`relatives/${U}/people/${D}`).set({ ...rec, createdAt: at(tN - 1200), updatedAt: at(tN - 1200) });
    const view1 = await quiet(() => fns.getFamilyView.run({}, ctxOf(U)));
    assert.deepStrictEqual(view1.rows.filter((x) => x.id === D).map((x) => x.code), ['unlinked'], 'нусха оила кўринишида «боғланмаган» бўлиб чиқади');

    const r = await run({ apply: true });
    assert.deepStrictEqual([r.byStatus, r.byReason], [{ deleted: 1 }, { identical: 1 }]);
    const view2 = await quiet(() => fns.getFamilyView.run({}, ctxOf(U)));
    assert.strictEqual(view2.selfId, S);
    assert.deepStrictEqual(view2.rows.filter((x) => x.code === 'unlinked'), []);
    assert.deepStrictEqual(view2.rows.filter((x) => x.isSelf).map((x) => x.id), [S]);
    const again = await quiet(() => fns.ensureMyTree.run({}, ctxOf(U)));
    assert.strictEqual(again.personId, S);
    assert.strictEqual((await db.collection('tree_persons').where('claimedBy', '==', U).get()).size, 1);
    assert.strictEqual((await db.collection(`relatives/${U}/people`).where('isSelf', '==', true).get()).size, 1);
    const v = await quiet(() => tool.runVerify(deps, { project: PROJECT, backup: r.backupFile }));
    assert.deepStrictEqual([v.checked, v.bad, v.remaining], [1, 0, 0]);

    // Эски тур (тугунда claimedBy бўш) ҳам оила кўринишида «боғланмаган» бўлиб чиқади ва тозаланади.
    const D2 = 'DUPold00000000000002';
    const node2 = { ...node, createdAt: at(tN - 900), updatedAt: at(tN - 800) };
    delete node2.claimedBy;
    await db.doc(`tree_persons/${D2}`).set(node2);
    await db.doc(`relatives/${U}/people/${D2}`).set({ ...rec, createdAt: at(tN - 900), updatedAt: at(tN - 900) });
    const view3 = await quiet(() => fns.getFamilyView.run({}, ctxOf(U)));
    assert.deepStrictEqual(view3.rows.filter((x) => x.id === D2).map((x) => x.code), ['unlinked'], 'эски тур нусха ҳам «боғланмаган» бўлиб чиқади');
    const r2 = await run({ apply: true });
    assert.deepStrictEqual([r2.byStatus, r2.byType], [{ deleted: 1 }, { unclaimed: 1 }]);
    const view4 = await quiet(() => fns.getFamilyView.run({}, ctxOf(U)));
    assert.deepStrictEqual(view4.rows.filter((x) => x.code === 'unlinked'), []);
    assert.deepStrictEqual(view4.rows.filter((x) => x.isSelf).map((x) => x.id), [S]);
  });

  await check('C9 eski tur (claimedBy bo\'sh): topiladi va o\'chadi; oddiy qarindosh nomzod emas; rad holatlari; verify/restore', async () => {
    await clearEmulator();
    cleanFiles();
    const day = 24 * 3600 * 1000;
    const u = (n) => `9989050000${String(n).padStart(2, '0')}`;
    /** Ҳақиқий «Мен» шаклидаги қўшимча тугун + ёзув. [unclaimed] — тугунда claimedBy йўқ (2026-07 коди қолдирган шакл). */
    const addExtra = async (U, id, { unclaimed = true, node = {}, rec = {}, createdMs = T0 } = {}) => {
      const n = { ...(await dataOf(`tree_persons/S_${U}`)), createdAt: at(createdMs), updatedAt: at(createdMs + 1000), ...node };
      if (unclaimed) delete n.claimedBy;
      const r = { ...(await dataOf(`relatives/${U}/people/S_${U}`)), createdAt: at(createdMs + 500), updatedAt: at(createdMs + 500), ...rec };
      await db.doc(`tree_persons/${id}`).set(n);
      await db.doc(`relatives/${U}/people/${id}`).set(r);
    };
    await seedUser(u(1), { dup: false }); await addExtra(u(1), 'E1');                                   // ўчади
    await seedUser(u(2), { dup: false }); await addExtra(u(2), 'E2', { node: { spouseId: 'X2' } });      // боғланиш
    await seedUser(u(3), { dup: false }); await addExtra(u(3), 'E3', { createdMs: T0 - day });           // бошқа вақтда яратилган
    await seedUser(u(4), { dup: false });                                                               // оддий қариндош — номзод эмас
    await db.doc('tree_persons/R4').set({ fullName: 'Aka', gender: 'male', ownerUid: u(4), createdBy: u(4), componentId: `cmp_${u(4)}`,
      fatherId: null, motherId: null, spouseId: null, createdAt: at(T0 + 2000), updatedAt: at(T0 + 2000) });
    await db.doc(`relatives/${u(4)}/people/R4`).set({ fullName: 'Aka', gender: 'male', relationDegree: 'Ака', createdAt: at(T0 + 2000) });
    await seedUser(u(5), { dup: false }); await addExtra(u(5), 'E5');                                   // ҳақиқий «Мен»да ҳам claimedBy йўқ
    { const sN = await dataOf(`tree_persons/S_${u(5)}`); delete sN.claimedBy; await db.doc(`tree_persons/S_${u(5)}`).set(sN); }
    await seedUser(u(6), { dup: false, nodeS: { claimedBy: '998909999997' } }); await addExtra(u(6), 'E6'); // «Мен»ни бошқа одам эгаллаган
    const k7 = await seedUser(u(7)); await addExtra(u(7), 'E7');                                         // иккала тур бирга
    await seedUser(u(8), { dup: false }); await addExtra(u(8), 'E8', { node: { ownerUid: '998909999996' } }); // эгаси бошқа

    const before = await stamp();
    const dry = await run();
    assert.deepStrictEqual(await stamp(), before);
    const got = Object.fromEntries(dry.rows.map((x) => [x.dupId, [x.uid, x.status, x.code || x.type]]));
    assert.deepStrictEqual(got, {
      E1: [u(1), 'delete', 'unclaimed'], E2: [u(2), 'skip', 'DUP_HAS_LINKS'], E3: [u(3), 'skip', 'UNCLAIMED_NOT_RACE'],
      E5: [u(5), 'delete', 'unclaimed'], E6: [u(6), 'skip', 'SELF_NOT_CLAIMED'], E7: [u(7), 'delete', 'unclaimed'],
      [k7.D]: [u(7), 'delete', 'claimed'], E8: [u(8), 'skip', 'DUP_NOT_OWN'],
    });
    assert.strictEqual(rowOf(dry, u(4)).length, 0, 'оддий қариндош номзод эмас');
    assert.deepStrictEqual([dry.scan.users, dry.scan.usersWithDuplicates, dry.scan.candidates], [8, 7, 8]);

    const paths = ['E1', 'E5', 'E7', k7.D].flatMap((id) => {
      const U = id === 'E1' ? u(1) : id === 'E5' ? u(5) : u(7);
      return [`tree_persons/${id}`, `relatives/${U}/people/${id}`];
    });
    const orig = {};
    for (const p of paths) orig[p] = await dataOf(p);
    const r = await run({ apply: true });
    assert.deepStrictEqual([r.byStatus, r.byType], [{ deleted: 4, skip: 4 }, { unclaimed: 3, claimed: 1 }]);
    const after = await stamp();
    assert.deepStrictEqual(Object.keys(before).filter((p) => !(p in after)).sort(), [...paths].sort());
    assert.deepStrictEqual(Object.keys(after).filter((p) => p in before && after[p] !== before[p]), [], 'қолганларга тегилмаган');
    assert.ok(await exists('tree_persons/R4') && await exists(`relatives/${u(4)}/people/R4`));
    const audit = await dataOf(`admin_audit/tree_dup_self_${r.runId}`);
    assert.deepStrictEqual(audit.rows.map((x) => [x.dupId, x.type]).sort(), [['E1', 'unclaimed'], ['E5', 'unclaimed'], ['E7', 'unclaimed'], [k7.D, 'claimed']].sort());
    const v = await quiet(() => tool.runVerify(deps, { project: PROJECT, backup: r.backupFile }));
    assert.deepStrictEqual([v.checked, v.bad, v.wouldDelete, v.skipped], [4, 0, 0, 4]);
    const done = await quiet(() => tool.runRestore(deps, { project: PROJECT, restore: r.backupFile, apply: true }));
    assert.deepStrictEqual(done, { docs: 8, applied: 8, kept: 0 });
    for (const p of paths) assert.deepStrictEqual(await dataOf(p), orig[p], `${p} айнан тикланиши керак`);
    assert.strictEqual('claimedBy' in (await dataOf('tree_persons/E1')), false);
  });

  await check('C10 --merge: bog\'lanishlar haqiqiy «Men»ga ko\'chadi, nusxa o\'chadi; sukutda rad; rad holatlari; triggerlar; verify/restore', async () => {
    await clearEmulator();
    cleanFiles();
    const u = (n) => `9989060000${String(n).padStart(2, '0')}`;
    // 1) production'даги ҳолат: фарзандлар (она) ва турмуш ўртоғи НУСХАга уланган; ҳақиқий «Мен»да ҳеч ким йўқ (эски тур)
    const m1 = await seedUser(u(1)); await unclaim(m1.D);
    for (const k of ['K1a', 'K1b', 'K1c']) await addRel(u(1), k, { motherId: m1.D, fatherId: 'W1' });
    await addRel(u(1), 'W1', { spouseId: m1.D });
    // 2) production'даги ҳолат: отаси НУСХАга уланган; нусханинг исм/манзили эскирган (кейин тегилган, профил = ҳақиқий «Мен»)
    const m2 = await seedUser(u(2), { nodeD: { fatherId: 'F2', fullName: 'Eski Ism', updatedAt: at(T0 + DAY) },
      recD: { fatherId: 'F2', fullName: 'Eski Ism', address: 'Eski manzil' }, recS: { address: 'Yangi manzil' }, user: { address: 'Yangi manzil' } });
    await unclaim(m2.D); await addRel(u(2), 'F2');
    // Рад: боғланишлар зид; ишора бошқа оиладан; ишора бошқа одамнинг ёзувидан; «Мен» тугунининг эгаси бошқа; нишон йўқ; ёзув ≠ тугун
    const m3 = await seedUser(u(3), { nodeD: { fatherId: 'F3' }, recD: { fatherId: 'F3' }, nodeS: { fatherId: 'G3' }, recS: { fatherId: 'G3' } });
    await addRel(u(3), 'F3'); await addRel(u(3), 'G3');
    const m4 = await seedUser(u(4)); await addRel(u(4), 'K4', { motherId: m4.D }, { node: { componentId: 'cmp_OTHER' }, rec: false });
    const m5 = await seedUser(u(5)); await db.doc('relatives/998909999995/people/Q5').set({ fullName: 'Qarindosh', motherId: m5.D });
    const m6 = await seedUser(u(6), { nodeS: { ownerUid: '998909999994' }, nodeD: { spouseId: 'W6' }, recD: { spouseId: 'W6' } });
    await addRel(u(6), 'W6', { spouseId: m6.D });
    // 7) янги тур нусха (claimedBy = ўзи) ҳам бирлашади: турмуш ўртоғи икки томонлама уланган
    const m7 = await seedUser(u(7), { nodeD: { spouseId: 'W7' }, recD: { spouseId: 'W7' } }); await addRel(u(7), 'W7', { spouseId: m7.D });
    const m8 = await seedUser(u(8), { nodeD: { fatherId: 'NOPE8' }, recD: { fatherId: 'NOPE8' } });
    const m9 = await seedUser(u(9), { nodeD: { fatherId: 'F9' }, recD: { fatherId: 'X9' } }); await addRel(u(9), 'F9');
    const m10 = await seedUser(u(10)); // боғланишсиз оддий нусха — --merge билан ҳам шунчаки ўчади

    const before = await stamp();
    const view = (r) => Object.fromEntries(r.rows.map((x) => [x.dupId, x.status === 'skip' ? x.code : [x.status, x.type, x.links || null, x.referrers || 0, x.records || 0]]));
    // Сукутда (--merge'сиз) — аввалги рад кодлари, ҳеч нарса ёзилмайди.
    assert.deepStrictEqual(view(await run()), {
      [m1.D]: 'DUP_REFERENCED', [m2.D]: 'DUP_HAS_LINKS', [m3.D]: 'DUP_HAS_LINKS', [m4.D]: 'DUP_REFERENCED', [m5.D]: 'DUP_REFERENCED',
      [m6.D]: 'DUP_HAS_LINKS', [m7.D]: 'DUP_HAS_LINKS', [m8.D]: 'DUP_HAS_LINKS', [m9.D]: 'DUP_HAS_LINKS', [m10.D]: ['delete', 'claimed', null, 0, 0],
    });
    const dry = await run({ merge: true });
    assert.deepStrictEqual(await stamp(), before, 'DRY RUN (--merge) ҳеч нарса ёзмаслиги керак');
    assert.deepStrictEqual(view(dry), {
      [m1.D]: ['merge', 'unclaimed', [], 4, 4], [m2.D]: ['merge', 'unclaimed', ['fatherId'], 0, 0], [m3.D]: 'MERGE_LINK_CONFLICT',
      [m4.D]: 'MERGE_REF_OTHER_COMPONENT', [m5.D]: 'MERGE_REF_FOREIGN_RECORD', [m6.D]: 'MERGE_SELF_SHARED',
      [m7.D]: ['merge', 'claimed', ['spouseId'], 1, 1], [m8.D]: 'MERGE_LINK_TARGET_BAD', [m9.D]: 'MERGE_RECORD_LINK_MISMATCH',
      [m10.D]: ['delete', 'claimed', null, 0, 0],
    });
    assert.strictEqual(rowOf(dry, u(2))[0].reason, 'stale_vs_profile');

    const gone = [m1, m2, m7, m10].flatMap((k) => [`tree_persons/${k.D}`, `relatives/${k.U}/people/${k.D}`]);
    const both = (U, id) => [`tree_persons/${id}`, `relatives/${U}/people/${id}`];
    const changed = [...['K1a', 'K1b', 'K1c', 'W1'].flatMap((id) => both(u(1), id)), ...both(u(2), m2.S), ...both(u(7), m7.S), ...both(u(7), 'W7')];
    const redirects = [m1, m2, m7].map((k) => `tree_redirects/${k.D}`);
    const orig = {}; const snapB = {};
    for (const p of [...gone, ...changed]) { snapB[p] = await db.doc(p).get(); orig[p] = snapB[p].data(); }

    const r = await run({ apply: true, merge: true });
    assert.deepStrictEqual([r.byStatus, r.byType], [{ merged: 3, deleted: 1, skip: 6 }, { unclaimed: 2, claimed: 2 }]);
    const after = await stamp();
    assert.deepStrictEqual(Object.keys(before).filter((p) => !(p in after)).sort(), [...gone].sort(), 'фақат нусхалар ўчади');
    assert.deepStrictEqual(Object.keys(after).filter((p) => p in before && after[p] !== before[p]).sort(), [...changed].sort(), 'фақат шу ҳужжатлар ўзгаради');
    assert.deepStrictEqual(Object.keys(after).filter((p) => !(p in before)).sort(), [...redirects, `admin_audit/tree_dup_self_${r.runId}`].sort());
    for (const k of [m1, m2, m7]) assert.strictEqual((await dataOf(`tree_redirects/${k.D}`)).to, k.S);
    // 1) фарзандлар ва турмуш ўртоғи энди ҳақиқий «Мен»да (тугун ҳам, шахсий ёзув ҳам); қолган майдонлари ўша
    for (const id of ['K1a', 'K1b', 'K1c']) {
      for (const p of both(u(1), id)) assert.deepStrictEqual(noStamp(await dataOf(p)), { ...noStamp(orig[p]), motherId: m1.S }, p);
    }
    for (const p of both(u(1), 'W1')) assert.deepStrictEqual(noStamp(await dataOf(p)), { ...noStamp(orig[p]), spouseId: m1.S }, p);
    // 2) ота ҳақиқий «Мен»га кўчди; унинг исми/манзили ўзгармади (нусханинг эскирган қийматлари кўчмайди)
    for (const p of both(u(2), m2.S)) assert.deepStrictEqual(noStamp(await dataOf(p)), { ...noStamp(orig[p]), fatherId: 'F2' }, p);
    // 7) турмуш ўртоғи икки томонлама
    for (const p of both(u(7), m7.S)) assert.deepStrictEqual(noStamp(await dataOf(p)), { ...noStamp(orig[p]), spouseId: 'W7' }, p);
    for (const p of both(u(7), 'W7')) assert.deepStrictEqual(noStamp(await dataOf(p)), { ...noStamp(orig[p]), spouseId: m7.S }, p);
    const audit = await dataOf(`admin_audit/tree_dup_self_${r.runId}`);
    assert.deepStrictEqual([audit.merged, audit.deleted, audit.kind], [3, 1, tool.AUDIT_KIND]);
    assert.deepStrictEqual(audit.rows.filter((x) => x.action === 'merge').map((x) => [x.dupId, x.selfId, x.links, x.referrers, x.records]).sort(),
      [[m1.D, m1.S, [], 4, 4], [m2.D, m2.S, ['fatherId'], 0, 0], [m7.D, m7.S, ['spouseId'], 1, 1]].sort());
    assert.strictEqual((await db.collection('tree_history').get()).size, 0);

    // Триггерлар (production'да шу ёзувлардан кейин ишлайди) — ҳеч нарса ёзмайди: тугунлар аллақачон шу ҳолатда, redirect бор.
    const st = await stamp();
    for (const p of [...gone, ...changed].filter((x) => x.startsWith('relatives/'))) {
      const [, uid, , pid] = p.split('/');
      const afterSnap = await db.doc(p).get();
      await quiet(() => fns.onRelativePersonWrite.run({ before: snapB[p], after: afterSnap }, { params: { uid, pid } }));
      if (!afterSnap.exists) await quiet(() => fns.onRelativeBirthdayIndex.run({ before: snapB[p], after: afterSnap }, { params: { ownerId: uid, personId: pid } }));
    }
    assert.deepStrictEqual(await stamp(), st, 'триггерлар ҳеч нарса ёзмаслиги керак');

    const v = await quiet(() => tool.runVerify(deps, { project: PROJECT, backup: r.backupFile, merge: true }));
    assert.deepStrictEqual([v.checked, v.bad, v.wouldDelete, v.wouldMerge, v.skipped, v.mergeDocs], [4, 0, 0, 0, 6, changed.length + redirects.length]);

    // Қайтариш: айнан аввалги ҳолат (ўзгарган ҳужжатларда фақат updatedAt янги), redirect'лар йўқ.
    const docs = gone.length + changed.length + redirects.length;
    assert.deepStrictEqual(await quiet(() => tool.runRestore(deps, { project: PROJECT, restore: r.backupFile })), { docs, applied: 0, kept: 0 });
    assert.deepStrictEqual(await stamp(), st, 'restore DRY ёзмайди');
    assert.deepStrictEqual(await quiet(() => tool.runRestore(deps, { project: PROJECT, restore: r.backupFile, apply: true })), { docs, applied: docs, kept: 0 });
    for (const p of gone) assert.deepStrictEqual(await dataOf(p), orig[p], `${p} айнан тикланиши керак`);
    for (const p of changed) assert.deepStrictEqual(noStamp(await dataOf(p)), noStamp(orig[p]), `${p} аввалги ҳолатга`);
    for (const p of redirects) assert.strictEqual(await exists(p), false);
    assert.deepStrictEqual(view(await run({ merge: true })), view(dry), 'тиклангандан кейин режа ўша');

    // Қайта бирлаштириш; кейин фойдаланувчи бир боғланишни ўзгартирган — қайтаришда шу майдонга тегилмайди.
    const r2 = await run({ apply: true, merge: true });
    assert.deepStrictEqual(r2.byStatus, { merged: 3, deleted: 1, skip: 6 });
    await db.doc('tree_persons/K1a').update({ motherId: 'BOSHQA' });
    assert.deepStrictEqual(await quiet(() => tool.runRestore(deps, { project: PROJECT, restore: r2.backupFile, apply: true })), { docs, applied: docs - 1, kept: 1 });
    assert.strictEqual((await dataOf('tree_persons/K1a')).motherId, 'BOSHQA');
    assert.strictEqual((await dataOf('tree_persons/K1b')).motherId, m1.D);
  });

  await check('C11 --merge natijasi serverdagi mergeTreePersons bilan bir xil; oila ko\'rinishi tuzaladi', async () => {
    await clearEmulator();
    cleanFiles();
    const P = '998907000001'; const Q = '998907000002'; // P — сервер бирлаштиради, Q — восита
    const build = async (U) => {
      const k = await seedUser(U, { nodeD: { fatherId: `F_${U}` }, recD: { fatherId: `F_${U}` } });
      await unclaim(k.D);
      await addRel(U, `F_${U}`);
      for (const c of ['a', 'b']) await addRel(U, `K${c}_${U}`, { motherId: k.D, fatherId: `W_${U}` });
      await addRel(U, `W_${U}`, { spouseId: k.D });
      return k;
    };
    const norm = (U, v) => JSON.parse(JSON.stringify(v).split(`Ism ${U.slice(-3)}`).join('Ism').split(U).join('<U>'));
    const dump = async (U) => {
      const out = {};
      const add = (d) => { out[d.ref.path] = noStamp(d.data()); };
      (await db.collection('tree_persons').where('componentId', '==', `cmp_${U}`).get()).docs.forEach(add);
      (await db.collection(`relatives/${U}/people`).get()).docs.forEach(add);
      const red = await db.doc(`tree_redirects/D_${U}`).get();
      out[red.ref.path] = red.exists ? { to: red.data().to } : null;
      return norm(U, out);
    };
    const rowsOf = async (U) => norm(U, (await quiet(() => fns.getFamilyView.run({}, ctxOf(U)))).rows.map((x) => [x.id, x.code, !!x.isSelf]).sort());
    const p = await build(P); const q = await build(Q);
    const [viewP0, viewQ0] = [await rowsOf(P), await rowsOf(Q)];
    assert.deepStrictEqual(viewQ0, viewP0);
    assert.deepStrictEqual(viewQ0.filter((x) => x[1] === 'unlinked').map((x) => x[0]).sort(), ['D_<U>', 'F_<U>', 'Ka_<U>', 'Kb_<U>', 'W_<U>'],
      'бирлаштиришгача нусха ва унга уланганлар «боғланмаган»');
    assert.deepStrictEqual(await dump(Q), await dump(P), 'бошланғич ҳолат бир хил');

    await quiet(() => fns.mergeTreePersons.run({ keepId: p.S, mergeId: p.D }, ctxOf(P)));
    const r = await run({ apply: true, merge: true, uid: Q });
    assert.deepStrictEqual([r.byStatus, r.rows[0].links, r.rows[0].referrers, r.rows[0].records], [{ merged: 1 }, ['fatherId'], 3, 3]);
    const dQ = await dump(Q);
    assert.deepStrictEqual(dQ, await dump(P), 'восита натижаси = сервердаги бирлаштириш натижаси');
    assert.deepStrictEqual([dQ['tree_persons/D_<U>'], dQ['relatives/<U>/people/D_<U>'], dQ['tree_redirects/D_<U>']], [undefined, undefined, { to: 'S_<U>' }]);
    const viewQ = await rowsOf(Q);
    assert.deepStrictEqual(viewQ, await rowsOf(P), 'оила кўриниши ҳам бир хил');
    assert.deepStrictEqual(viewQ.filter((x) => x[1] === 'unlinked'), [], '«боғланмаган» қолмайди');
    assert.deepStrictEqual(viewQ.filter((x) => x[2]).map((x) => x[0]), ['S_<U>']);
    assert.strictEqual(viewQ.length, 5);
    const again = await quiet(() => fns.ensureMyTree.run({}, ctxOf(Q)));
    assert.strictEqual(again.personId, q.S);
    assert.deepStrictEqual(await dump(Q), dQ, 'ensureMyTree бирлаштирилган ҳолатни ўзгартирмайди');
    const v = await quiet(() => tool.runVerify(deps, { project: PROJECT, backup: r.backupFile, merge: true, uid: Q }));
    assert.deepStrictEqual([v.checked, v.bad, v.remaining], [1, 0, 0]);
  });

  await clearEmulator();
  cleanFiles();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => { console.error(e); process.exit(1); });
