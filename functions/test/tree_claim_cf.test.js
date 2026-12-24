/**
 * Шажара: ягона улаш йўли — «Таклиф юбориш» (AVA push / Telegram) ва «Ҳа, бу менман» claim'и (S1 §10.1-10.3, §11, §16
 * T-CLM, T-PAGE; §22а-1, §22а-3; эга 2026-12-24 «розиман», «ҳа, албатта бошла») — ҲАҚИҚИЙ index.js экспорти `.run()`
 * орқали, Firestore Emulator устида; триггерлар ([drain]) каскад тинчигунча эмуляция қилинади.
 *
 *   firebase emulators:exec --only firestore --project demo-family-s1-link --config <scratch>/firebase.json
 *     "node <abs>/functions/test/tree_claim_cf.test.js"
 *
 * Қулф:
 *   C1  оила АЪЗОСИ (эгаси эмас) push таклифи; X омон қолади (S ўчади + redirect); таклиф қилувчининг CRM ва альбоми
 *       қолади; «Мен» X'га кўчади (isSelf битта); кичик компонент ютилади (тугунлар, users, тарих); conflicts; эски жавоб
 *       шакли; push 3 тилда (appLang)
 *   C2  Telegram: токен фақат sha256 (doc `t_<hex>`), 7 кун, URL `/i/<token>`; getTreeInvite — фақат биринчи исмлар;
 *       treeInvitePage — исм, Play referrer `ava_inv=`, `private, no-store`, телефон/фамилия ЙЎҚ; токен билан қабул;
 *       иккинчи одам — TREE_INVITE_TAKEN
 *   C3  икки параллел claim (бир токен) — биттаси ютади
 *   C4  муддати ўтган — TREE_INVITE_EXPIRED + `expired`; саҳифа — умумий
 *   C5  рақамга боғланган ҳавола: бегона — TREE_INVITE_NOT_FOR_YOU; бегонанинг «рад»и ҳолатни ўзгартирмайди
 *   C6  PHONE_NOT_VERIFIED (claimer) — қабул рад, рад этиш тасдиқсиз ўтади
 *   C7  Q7: таклиф юборувчи тасдиқламаган — юбориш рад; эски таклифни қабул — TREE_INVITER_NOT_VERIFIED
 *   C8  TREE_ALREADY_IN_FAMILY (юборишда ва қабулда; selfId/nodeId)
 *   C9  эскирган `fromComponentId` ва redirect қилинган `fromNodeId` — ЖОРИЙ тугун/компонент
 *   C10 эскирган таклиф (§22а-3): таклиф қилувчи энди бу оилада эмас — TREE_INVITE_NOT_FOUND + `cancelled`
 *   C11 катта компонент claimer'ники — таклиф қилувчи оиласи ютилади (тескари йўналиш), кеш нусха ўчади
 *   C12 узилган claim (claiming, step 2) — respondTreeLinkInvite ва ensureMyTree давом эттиради
 *   C13 Undo claim — ҳаммаси қайтади (S, «Мен», компонентлар, users, тарих, таклиф undone)
 *   C14 claimLock: бошқа таклиф бошлаган claim — TREE_CLAIM_IN_PROGRESS; бошқа одам олган тугун — TREE_ALREADY_CLAIMED
 *   C15 §22а-1а: merge орқали ҳисоб кўчиши — тасдиқланмаган рақам рад
 *   C16 бегона inviteId билан getTreeInvite — TREE_INVITE_NOT_FOUND
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19530';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-family-s1-link';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const crypto = require('crypto');
const fns = require('../index.js');
const admin = require('firebase-admin');

const db = admin.firestore();
const TS = admin.firestore.Timestamp;
const FV = admin.firestore.FieldValue;

const results = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 5).join(' | ') : e}`);
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
let logs = [];
async function run(fn) {
  const orig = { log: console.log, warn: console.warn, error: console.error };
  const grab = (...a) => { logs.push(a.map((x) => (typeof x === 'string' ? x : JSON.stringify(x))).join(' ')); };
  console.log = grab; console.warn = grab; console.error = grab;
  try { return await fn(); } finally { Object.assign(console, orig); }
}

const V = '998905550001'; // таклиф қилувчи оила боши (cmp_V)
const M = '998905550002'; // шу оила аъзоси (эгаси эмас)
const N = '998905550003'; // таклиф қилинган (ўз оиласи cmp_N: «Мен» + отаси)
const R = '998905550004'; // бегона (ўз оиласи cmp_R)
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const day = (s) => TS.fromDate(new Date(`${s}T00:00:00Z`));
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : undefined; };
const ms = (t) => (t && typeof t.toMillis === 'function' ? t.toMillis() : t);
const snapOf = (d, id) => ({ exists: d != null, id, data: () => d });
const VERIFIED = (p) => ({ phoneVerified: true, phoneVerifiedPhone: p, phoneVerifiedMethod: 'telegram_contact' });
async function expectCode(promise, code) {
  let err = null;
  try { await promise; } catch (e) { err = e; }
  assert.ok(err, `${code} kutilgan edi, xato yo'q`);
  assert.strictEqual((err.details && err.details.code) || err.message, code, `kod: ${err.message} ${JSON.stringify(err.details || {})}`);
  if (err.details && err.details.messages) {
    for (const l of ['uz_Cyrl', 'uz_Latn', 'ru']) assert.ok(String(err.details.messages[l] || '').length > 3, `${code} ${l} matni yo'q`);
  }
  return err;
}

// ── Триггер эмуляцияси (tree_family_cf каби) ──
const MAX_ROUNDS = 6;
async function peopleState() {
  const snap = await db.collectionGroup('people').get();
  const m = new Map();
  for (const d of snap.docs) {
    if (!/^relatives\/[^/]+\/people\/[^/]+$/.test(d.ref.path)) continue;
    m.set(d.ref.path, { data: d.data(), ut: d.updateTime.toMillis() * 1e6 + (d.updateTime.nanoseconds % 1e6) });
  }
  return m;
}
async function drain(prev) {
  let rounds = 0;
  let before = prev;
  for (;;) {
    const cur = await peopleState();
    const changed = [];
    for (const [p, v] of cur) { const o = before.get(p); if (!o || o.ut !== v.ut) changed.push([p, o || null, v]); }
    for (const [p, o] of before) if (!cur.has(p)) changed.push([p, o, null]);
    if (!changed.length) return rounds;
    rounds += 1;
    if (rounds > MAX_ROUNDS) throw new Error(`trigger sikli: ${changed.map((c) => c[0]).join(', ')}`);
    for (const [p, o, v] of changed) {
      const [, uid, , pid] = p.split('/');
      const change = { before: snapOf(o ? o.data : null, pid), after: snapOf(v ? v.data : null, pid) };
      await run(() => fns.onRelativePersonWrite.run(change, { params: { uid, pid } }));
      await run(() => fns.onRelativeBirthdayIndex.run(change, { params: { ownerId: uid, personId: pid } }));
    }
    before = cur;
  }
}
async function pump(action) {
  const prev = await peopleState();
  const result = await action();
  await drain(prev);
  return result;
}
const call = (name, data, p) => pump(() => run(() => fns[name].run(data, ctxOf(p))));
const send = (p, data) => call('sendTreeLinkInvite', { phoneVerifyAware: true, ...data }, p);
const respond = (p, data) => call('respondTreeLinkInvite', { phoneVerifyAware: true, accept: true, ...data }, p);
const tokenOf = (url) => String(url).split('/i/')[1];
const hashDoc = (token) => `t_${crypto.createHash('sha256').update(token).digest('hex')}`;
const selfCount = async (uid) => (await db.collection(`relatives/${uid}/people`).where('isSelf', '==', true).get()).size;

async function page(token, lang = 'uz') {
  const out = { status: 0, headers: {}, body: '' };
  const res = {
    set(k, v) { out.headers[k.toLowerCase()] = v; return this; },
    status(c) { out.status = c; return this; },
    send(b) { out.body = String(b); return this; },
  };
  const req = { path: `/i/${token}`, query: {}, get: (h) => (h.toLowerCase() === 'accept-language' ? (lang === 'ru' ? 'ru-RU' : 'uz') : '') };
  await run(() => fns.treeInvitePage(req, res));
  return out;
}

async function seed() {
  await clearEmulator();
  logs = [];
  const w = (p, d) => db.doc(p).set(d);
  const n = (id, d) => w(`tree_persons/${id}`, { fullName: '', photoUrl: '', photoPath: '', gender: '', birthDate: null, fatherId: null,
    motherId: null, spouseId: null, updatedAt: FV.serverTimestamp(), ...d });
  // V оиласи (cmp_V): V («Мен»), отаси, онаси, N учун ёзув (nN — CRM + альбом), M (ўз ҳисоби).
  await w(`users/${V}`, { name: 'Vali Karimov', phone: `+${V}`, gender: 'male', birthDate: '1990-05-05', appLang: 'uz_Cyrl',
    treeComponentId: 'cmp_V', treePersonId: 'selfV', treeBackfillV: 1, ...VERIFIED(V) });
  await n('selfV', { fullName: 'Vali Karimov', gender: 'male', birthDate: day('1990-05-05'), fatherId: 'nVf', motherId: 'nVm',
    claimedBy: V, ownerUid: V, createdBy: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/selfV`, { fullName: 'Vali Karimov', isSelf: true, relationDegree: 'Мен', gender: 'male',
    birthDate: day('1990-05-05'), fatherId: 'nVf', motherId: 'nVm' });
  await n('nVf', { fullName: 'Karim Valiyev', gender: 'male', spouseId: 'nVm', ownerUid: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/nVf`, { fullName: 'Karim Valiyev', gender: 'male', relationDegree: 'Ота', spouseId: 'nVm' });
  await n('nVm', { fullName: 'Zuhra Karimova', gender: 'female', spouseId: 'nVf', ownerUid: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/nVm`, { fullName: 'Zuhra Karimova', gender: 'female', relationDegree: 'Она', spouseId: 'nVf' });
  await n('nN', { fullName: 'Nodir Karimov', gender: 'male', birthDate: day('1995-07-07'), fatherId: 'nVf', motherId: 'nVm',
    ownerUid: V, componentId: 'cmp_V' });
  await w(`relatives/${V}/people/nN`, { fullName: 'Nodir Karimov', gender: 'male', relationDegree: 'Ука', phone: `+${N}`,
    notes: 'V izohi', birthDate: day('1995-07-07'), fatherId: 'nVf', motherId: 'nVm' });
  await w(`relatives/${V}/people/nN/photos/ph1`, { url: 'https://x/ph1.jpg', createdAt: FV.serverTimestamp() });
  await w(`users/${M}`, { name: 'Malika Karimova', phone: `+${M}`, gender: 'female', appLang: 'uz_Latn', treeComponentId: 'cmp_V',
    treePersonId: 'selfM', treeBackfillV: 1, ...VERIFIED(M) });
  await n('selfM', { fullName: 'Malika Karimova', gender: 'female', fatherId: 'nVf', motherId: 'nVm', claimedBy: M, ownerUid: M,
    createdBy: M, componentId: 'cmp_V' });
  await w(`relatives/${M}/people/selfM`, { fullName: 'Malika Karimova', isSelf: true, relationDegree: 'Мен', fatherId: 'nVf', motherId: 'nVm' });
  // N оиласи (cmp_N): «Мен» + отаси (N'нинг ўз ёзуви, бошқа одам — конфликт).
  await w(`users/${N}`, { name: 'Nodir', phone: `+${N}`, gender: 'male', appLang: 'ru', treeComponentId: 'cmp_N', treePersonId: 'selfN',
    treeBackfillV: 1, ...VERIFIED(N) });
  await n('selfN', { fullName: 'Nodir', gender: 'male', fatherId: 'nNf', claimedBy: N, ownerUid: N, createdBy: N, componentId: 'cmp_N' });
  await w(`relatives/${N}/people/selfN`, { fullName: 'Nodir', isSelf: true, relationDegree: 'Мен', gender: 'male', fatherId: 'nNf',
    phone: `+${N}`, notes: 'mening izohim' });
  await n('nNf', { fullName: 'Nodirning otasi', gender: 'male', ownerUid: N, componentId: 'cmp_N' });
  await w(`relatives/${N}/people/nNf`, { fullName: 'Nodirning otasi', gender: 'male', relationDegree: 'Ота', notes: 'N izohi' });
  await n('nNs', { fullName: 'Nodirning o\'g\'li', gender: 'male', fatherId: 'selfN', ownerUid: N, componentId: 'cmp_N' });
  await w(`relatives/${N}/people/nNs`, { fullName: 'Nodirning o\'g\'li', gender: 'male', relationDegree: 'Ўғил', fatherId: 'selfN' });
  await db.collection('tree_history').doc('hN1').set({ type: 'merge', componentId: 'cmp_N', actorUid: N, summary: 'x', data: {},
    undone: false, createdAt: FV.serverTimestamp() });
  // R — бегона (ўз оиласи cmp_R).
  await w(`users/${R}`, { name: 'Rustam', phone: `+${R}`, gender: 'male', treeComponentId: 'cmp_R', treePersonId: 'selfR',
    treeBackfillV: 1, ...VERIFIED(R) });
  await n('selfR', { fullName: 'Rustam', gender: 'male', claimedBy: R, ownerUid: R, createdBy: R, componentId: 'cmp_R' });
  await w(`relatives/${R}/people/selfR`, { fullName: 'Rustam', isSelf: true, relationDegree: 'Мен' });
}

async function main() {
  await check('C1 a\'zo (egasi emas) push taklifi -> «Ha, bu menman»: X omon qoladi, CRM/albom qoladi, «Мен» ko\'chadi, kichik komponent yutiladi', async () => {
    await seed();
    const s = await send(M, { nodeId: 'nN', toPhone: `+${N}` });
    assert.strictEqual(s.ok, true);
    assert.ok(s.inviteId);
    const inv = await get(`tree_link_invites/${s.inviteId}`);
    assert.deepStrictEqual([inv.channel, inv.fromUid, inv.toUid, inv.status, inv.inviteeOnAva, inv.fromFirstName, inv.nodeFirstName],
      ['ava', M, N, 'pending', true, 'Malika', 'Nodir']);
    assert.strictEqual(inv.relationCode, 'brother', `relationCode ${inv.relationCode}`);
    // Push — қабул қилувчи тилида (N: ru).
    const news = (await db.collection('admin_news').where('targetUserId', '==', N).get()).docs.map((d) => d.data());
    assert.ok(news.some((x) => /Семейное древо/.test(x.title) && /Malika/.test(x.body)), JSON.stringify(news));
    // Такрор — эски шакл.
    assert.strictEqual((await send(M, { nodeId: 'nN', toPhone: N })).alreadySent, true);
    const r = await respond(N, { inviteId: s.inviteId });
    assert.deepStrictEqual([r.ok, r.status, r.componentId, r.personId], [true, 'accepted', 'cmp_V', 'nN']);
    assert.ok(Array.isArray(r.conflicts) && r.conflicts.some((c) => c.field === 'fatherId'), JSON.stringify(r.conflicts));
    const x = await get('tree_persons/nN');
    assert.deepStrictEqual([x.claimedBy, x.ownerUid, x.componentId, x.fatherId, x.claimLock], [N, V, 'cmp_V', 'nVf', undefined]);
    assert.strictEqual(x.fullName, 'Nodir', 'profil ismi (syncSelf)');
    assert.strictEqual(await get('tree_persons/selfN'), undefined);
    assert.strictEqual((await get('tree_redirects/selfN')).to, 'nN');
    // Таклиф қилувчининг CRM ёзуви ва альбоми.
    const crm = await get(`relatives/${V}/people/nN`);
    assert.deepStrictEqual([crm.notes, crm.phone], ['V izohi', `+${N}`]);
    assert.ok(await get(`relatives/${V}/people/nN/photos/ph1`));
    // «Мен» кўчди: X'да, isSelf битта, CRM майдонлари сақланди.
    const me = await get(`relatives/${N}/people/nN`);
    assert.deepStrictEqual([me.isSelf, me.notes, ms(me.birthDate)], [true, 'mening izohim', ms(day('1995-07-07'))]);
    // Профилда сана йўқ — X'даги (қариндош киритган) сана ўчмайди (PROPOSED, data integrity).
    assert.strictEqual(ms(x.birthDate), ms(day('1995-07-07')));
    assert.strictEqual(await get(`relatives/${N}/people/selfN`), undefined);
    assert.strictEqual(await selfCount(N), 1);
    // Кичик компонент (cmp_N) ютилди; S'га ҳаволалар X'га.
    assert.deepStrictEqual([(await get('tree_persons/nNf')).componentId, (await get('tree_persons/nNs')).componentId], ['cmp_V', 'cmp_V']);
    assert.strictEqual((await get('tree_persons/nNs')).fatherId, 'nN');
    assert.strictEqual((await get(`relatives/${N}/people/nNs`)).fatherId, 'nN');
    const u = await get(`users/${N}`);
    assert.deepStrictEqual([u.treePersonId, u.treeComponentId], ['nN', 'cmp_V']);
    assert.strictEqual((await get('tree_history/hN1')).componentId, 'cmp_V', 'tarix qayta belgilandi');
    assert.strictEqual((await get('tree_history/hN1')).undoable, false, 'komponentga bog\'liq legacy merge -> undoable:false');
    const claimH = (await db.collection('tree_history').where('type', '==', 'claim').get()).docs;
    assert.strictEqual(claimH.length, 1);
    assert.deepStrictEqual([claimH[0].data().componentId, claimH[0].data().v, claimH[0].data().undoable], ['cmp_V', 2, true]);
    assert.ok(!JSON.stringify(claimH[0].data().changes).includes(N), 'tarix changes\'da telefon yo\'q');
    const done = await get(`tree_link_invites/${s.inviteId}`);
    assert.deepStrictEqual([done.status, done.mergedInto, done.claim.step], ['accepted', 'nN', 6]);
    // Таклиф қилувчига (M) хабар — uz_Latn.
    const mNews = (await db.collection('admin_news').where('targetUserId', '==', M).get()).docs.map((d) => d.data());
    assert.ok(mNews.some((y) => /örnini oldi/.test(y.body)), JSON.stringify(mNews));
    // Такрор чақирув — идемпотент (сақланган натижа).
    const again = await respond(N, { inviteId: s.inviteId });
    assert.deepStrictEqual([again.status, again.personId], ['accepted', 'nN']);
    assert.ok(!logs.some((l) => /\d{12}/.test(l) && l.includes('"module":"tree"') && l.includes('respondTreeLinkInvite')), 'log telefonsiz');
  });

  await check('C2 Telegram: token faqat sha256, 7 kun; getTreeInvite/treeInvitePage faqat birinchi ism; token bilan qabul; ikkinchisi TREE_INVITE_TAKEN', async () => {
    await seed();
    const t0 = Date.now();
    const s = await send(V, { nodeId: 'nN', channel: 'telegram' });
    const token = tokenOf(s.url);
    assert.ok(/^[A-Za-z0-9_-]{32}$/.test(token), s.url);
    assert.ok(s.url.startsWith('https://master-taxi-gurlan.web.app/i/'), s.url);
    assert.strictEqual(s.inviteId, hashDoc(token));
    assert.ok(Math.abs(s.expiresAtMs - (t0 + 7 * 86400000)) < 60000);
    const inv = await get(`tree_link_invites/${s.inviteId}`);
    assert.ok(!JSON.stringify(inv).includes(token), 'token saqlanmaydi');
    assert.deepStrictEqual([inv.channel, inv.toUid, inv.toPhone, inv.status], ['telegram', null, null, 'pending']);
    const p = await run(() => fns.getTreeInvite.run({ token }, ctxOf(N)));
    assert.deepStrictEqual([p.inviterFirstName, p.nodeFirstName, p.status, p.channel, p.boundToOtherPhone, p.alreadyInFamily],
      ['Vali', 'Nodir', 'pending', 'telegram', false, false]);
    assert.ok(!JSON.stringify(p).match(new RegExp(`${V}|${N}|Karimov|birth|photo`, 'i')), JSON.stringify(p));
    const pg = await page(token);
    assert.strictEqual(pg.status, 200);
    assert.strictEqual(pg.headers['cache-control'], 'private, no-store');
    assert.ok(pg.body.includes('Vali сизни AVA оила шажарасига таклиф қилмоқда'), pg.body.slice(0, 300));
    assert.ok(pg.body.includes(`referrer=ava_inv%3D${token}`), 'Play referrer');
    assert.ok(!/Karimov|998905|Nodir/.test(pg.body), 'familiya/telefon/tugun ismi yo\'q');
    const ru = await page(token, 'ru');
    assert.ok(ru.body.includes('Vali приглашает вас в семейное древо AVA'));
    const r = await respond(N, { token });
    assert.deepStrictEqual([r.status, r.personId], ['accepted', 'nN']);
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).toUid, N);
    await expectCode(respond(R, { token }), 'TREE_INVITE_TAKEN');
    const gone = await page(token);
    assert.ok(!gone.body.includes('Vali'), 'ishlatilgan havola - umumiy sahifa');
    assert.ok(!gone.body.includes('ava_inv'));
    await expectCode(respond(N, { token: 'x'.repeat(32) }), 'TREE_INVITE_NOT_FOUND');
  });

  await check('C3 ikki parallel claim (bitta token) - bittasi yutadi', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', channel: 'telegram' });
    const token = tokenOf(s.url);
    const prev = await peopleState();
    const out = await run(() => Promise.allSettled([
      fns.respondTreeLinkInvite.run({ token, accept: true, phoneVerifyAware: true }, ctxOf(N)),
      fns.respondTreeLinkInvite.run({ token, accept: true, phoneVerifyAware: true }, ctxOf(R)),
    ]));
    await drain(prev);
    const ok = out.filter((o) => o.status === 'fulfilled');
    const bad = out.filter((o) => o.status === 'rejected');
    assert.strictEqual(ok.length, 1, JSON.stringify(out.map((o) => o.status === 'rejected' ? o.reason.details : o.value)));
    assert.ok(['TREE_INVITE_TAKEN', 'TREE_CLAIM_IN_PROGRESS'].includes(bad[0].reason.details.code), bad[0].reason.message);
    const x = await get('tree_persons/nN');
    assert.ok([N, R].includes(x.claimedBy));
    assert.strictEqual(x.claimLock, undefined);
    const winner = x.claimedBy;
    const loser = winner === N ? R : N;
    assert.strictEqual((await get(`users/${winner}`)).treePersonId, 'nN');
    assert.notStrictEqual((await get(`users/${loser}`)).treePersonId, 'nN');
  });

  await check('C4 muddati o\'tgan - TREE_INVITE_EXPIRED + expired; preview expired; sahifa umumiy', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', channel: 'telegram' });
    const token = tokenOf(s.url);
    await db.doc(`tree_link_invites/${s.inviteId}`).set({ expiresAt: TS.fromMillis(Date.now() - 1000) }, { merge: true });
    assert.strictEqual((await run(() => fns.getTreeInvite.run({ token }, ctxOf(N)))).status, 'expired');
    assert.ok(!(await page(token)).body.includes('Vali'));
    await expectCode(respond(N, { token }), 'TREE_INVITE_EXPIRED');
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).status, 'expired');
    assert.strictEqual((await get('tree_persons/nN')).claimedBy, undefined);
    assert.strictEqual((await get(`users/${N}`)).treeComponentId, 'cmp_N');
  });

  await check('C5 raqamga bog\'langan havola: begona - TREE_INVITE_NOT_FOR_YOU; begonaning radi holatni o\'zgartirmaydi; egasining radi - declined', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', channel: 'telegram', toPhone: N });
    const token = tokenOf(s.url);
    assert.strictEqual((await run(() => fns.getTreeInvite.run({ token }, ctxOf(R)))).boundToOtherPhone, true);
    await expectCode(respond(R, { token }), 'TREE_INVITE_NOT_FOR_YOU');
    const d1 = await call('respondTreeLinkInvite', { token, accept: false }, R);
    assert.strictEqual(d1.status, 'pending');
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).status, 'pending');
    const d2 = await call('respondTreeLinkInvite', { token, accept: false }, N);
    assert.strictEqual(d2.status, 'declined');
  });

  await check('C6 PHONE_NOT_VERIFIED (claimer): qabul rad, taklif pending; rad etish tasdiqsiz o\'tadi', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    await db.doc(`users/${N}`).set({ phoneVerified: false }, { merge: true });
    await expectCode(respond(N, { inviteId: s.inviteId }), 'PHONE_NOT_VERIFIED');
    const legacy = await expectCode(call('respondTreeLinkInvite', { inviteId: s.inviteId, accept: true }, N), 'ENDPOINT_RETIRED');
    assert.strictEqual(legacy.details.reason, 'PHONE_NOT_VERIFIED');
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).status, 'pending');
    assert.strictEqual((await call('respondTreeLinkInvite', { inviteId: s.inviteId, accept: false }, N)).status, 'declined');
  });

  await check('C7 Q7: yuboruvchi tasdiqlamagan - yuborish rad; eski taklifni qabul - TREE_INVITER_NOT_VERIFIED (chegara: tasdiqlagach o\'tadi)', async () => {
    await seed();
    await db.doc(`users/${V}`).set({ phoneVerified: false }, { merge: true });
    await expectCode(send(V, { nodeId: 'nN', toPhone: N }), 'PHONE_NOT_VERIFIED');
    await expectCode(call('sendTreeLinkInvite', { nodeId: 'nN', toPhone: N }, V), 'ENDPOINT_RETIRED');
    assert.strictEqual((await db.collection('tree_link_invites').get()).size, 0);
    await db.doc('tree_link_invites/old1').set({ fromUid: V, fromComponentId: 'cmp_V', fromNodeId: 'nN', fromName: 'Vali Karimov',
      nodeName: 'Nodir', toPhone: N, toUid: N, status: 'pending' });
    await expectCode(respond(N, { inviteId: 'old1' }), 'TREE_INVITER_NOT_VERIFIED');
    assert.strictEqual((await get('tree_link_invites/old1')).status, 'pending');
    await db.doc(`users/${V}`).set(VERIFIED(V), { merge: true });
    assert.strictEqual((await respond(N, { inviteId: 'old1' })).personId, 'nN');
  });

  await check('C8 TREE_ALREADY_IN_FAMILY: yuborishda (M allaqachon oilada) va qabulda (selfId/nodeId)', async () => {
    await seed();
    await expectCode(send(V, { nodeId: 'nN', toPhone: M }), 'TREE_ALREADY_IN_FAMILY');
    const s = await send(V, { nodeId: 'nN', channel: 'telegram' });
    const e = await expectCode(respond(M, { token: tokenOf(s.url) }), 'TREE_ALREADY_IN_FAMILY');
    assert.deepStrictEqual([e.details.selfId, e.details.nodeId], ['selfM', 'nN']);
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).status, 'pending');
    assert.strictEqual((await get('tree_persons/nN')).claimedBy, undefined);
  });

  await check('C9 eskirgan fromComponentId va redirect qilingan fromNodeId - JORIY tugun va komponent', async () => {
    await seed();
    await db.doc('tree_redirects/nOld').set({ to: 'nN' });
    await db.doc('tree_link_invites/inv9').set({ fromUid: V, fromComponentId: 'cmp_ESKI', fromNodeId: 'nOld', fromName: 'Vali',
      nodeName: 'Nodir', toPhone: N, toUid: N, status: 'pending', channel: 'ava' });
    const r = await respond(N, { inviteId: 'inv9' });
    assert.deepStrictEqual([r.componentId, r.personId], ['cmp_V', 'nN']);
    assert.strictEqual(await get('tree_persons/cmp_ESKI'), undefined);
    assert.strictEqual((await db.collection('tree_persons').where('componentId', '==', 'cmp_ESKI').get()).size, 0);
  });

  await check('C10 eskirgan taklif (§22а-3): taklif qiluvchi endi bu oilada emas - TREE_INVITE_NOT_FOUND + cancelled', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    await db.doc(`users/${V}`).set({ treeComponentId: 'cmp_BOSHQA' }, { merge: true });
    await expectCode(respond(N, { inviteId: s.inviteId }), 'TREE_INVITE_NOT_FOUND');
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).status, 'cancelled');
    assert.strictEqual((await get('tree_persons/nN')).claimedBy, undefined);
  });

  await check('C11 claimer oilasi katta - taklif qiluvchi oilasi yutiladi (teskari), kesh nusxa o\'chadi, tarix ko\'chadi', async () => {
    await seed();
    for (let i = 0; i < 8; i += 1) {
      await db.doc(`tree_persons/nNx${i}`).set({ fullName: `Q${i}`, gender: 'male', ownerUid: N, componentId: 'cmp_N', fatherId: 'nNf',
        updatedAt: FV.serverTimestamp() });
    }
    await db.doc('tree_history/hV1').set({ type: 'edit', componentId: 'cmp_V', actorUid: V, summary: 'x', data: {}, undone: false });
    await run(() => fns.getFamilyView.run({}, ctxOf(V)));
    assert.ok(await get('tree_components/cmp_V'), 'kesh bor edi');
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    const r = await respond(N, { inviteId: s.inviteId });
    assert.strictEqual(r.componentId, 'cmp_N');
    for (const id of ['selfV', 'nVf', 'nVm', 'nN', 'selfM']) assert.strictEqual((await get(`tree_persons/${id}`)).componentId, 'cmp_N', id);
    for (const u of [V, M, N]) assert.strictEqual((await get(`users/${u}`)).treeComponentId, 'cmp_N', u);
    assert.strictEqual((await get('tree_history/hV1')).componentId, 'cmp_N');
    assert.strictEqual((await get('tree_history/hV1')).undoable, undefined, 'edit - komponentga bog\'liq emas');
    assert.strictEqual(await get('tree_components/cmp_V'), undefined, 'yutilgan kesh o\'chdi');
    const v = await run(() => fns.getFamilyView.run({}, ctxOf(V)));
    assert.ok(v.rows.some((x) => x.id === 'nN' && x.code === 'younger_brother'), JSON.stringify(v.rows.map((x) => [x.id, x.code])));
  });

  await check('C12 uzilgan claim (claiming, step 2) - respondTreeLinkInvite va ensureMyTree davom ettiradi', async () => {
    for (const via of ['respond', 'ensure']) {
      await seed();
      const s = await send(V, { nodeId: 'nN', toPhone: N });
      // T1 ўтган, қайта белгилаш бошланмаган (сессия узилди): режа + қулф.
      await db.doc(`tree_link_invites/${s.inviteId}`).set({ status: 'claiming', claim: { uid: N, survivorId: 'nN', victimId: 'selfN',
        cX: 'cmp_V', cB: 'cmp_N', absorbed: 'cmp_N', target: 'cmp_V', members: [N], step: 2, moved: [], users: [], hist: [], histLocked: [],
        refs: [], personalRefs: [], redirects: [] } }, { merge: true });
      await db.doc('tree_persons/nN').set({ claimLock: { inviteId: s.inviteId, uid: N, until: TS.fromMillis(Date.now() - 1000), started: true } },
        { merge: true });
      // Бошқа одам бошланган (started) қулфни ола олмайди.
      const s2 = await send(V, { nodeId: 'nN', channel: 'telegram' });
      await expectCode(respond(R, { token: tokenOf(s2.url) }), 'TREE_CLAIM_IN_PROGRESS');
      if (via === 'respond') {
        const r = await respond(N, { inviteId: s.inviteId });
        assert.deepStrictEqual([r.status, r.personId], ['accepted', 'nN']);
      } else {
        const r = await call('ensureMyTree', {}, N);
        assert.deepStrictEqual([r.componentId, r.personId], ['cmp_V', 'nN']);
      }
      assert.deepStrictEqual([(await get('tree_persons/nN')).claimedBy, (await get('tree_persons/nNf')).componentId], [N, 'cmp_V'], via);
      assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).status, 'accepted', via);
      assert.strictEqual((await get(`tree_link_invites/${s2.inviteId}`)).status, 'cancelled', `${via}: shu tugundan boshqa taklif`);
      assert.strictEqual(await selfCount(N), 1, via);
    }
  });

  await check('C13 Undo claim - hammasi qaytadi (S, «Мен», komponentlar, users, tarix, taklif undone); keyin qayta claim mumkin', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    await respond(N, { inviteId: s.inviteId });
    const [h] = (await db.collection('tree_history').where('type', '==', 'claim').get()).docs;
    await call('undoTreeOperation', { historyId: h.id }, V);
    const x = await get('tree_persons/nN');
    assert.deepStrictEqual([x.claimedBy, x.ownerUid, x.componentId, x.fatherId], [undefined, V, 'cmp_V', 'nVf']);
    const sN = await get('tree_persons/selfN');
    assert.deepStrictEqual([sN.claimedBy, sN.componentId, sN.fatherId], [N, 'cmp_N', 'nNf']);
    assert.strictEqual(await get('tree_redirects/selfN'), undefined);
    for (const id of ['nNf', 'nNs']) assert.strictEqual((await get(`tree_persons/${id}`)).componentId, 'cmp_N', id);
    assert.strictEqual((await get('tree_persons/nNs')).fatherId, 'selfN');
    assert.strictEqual((await get(`relatives/${N}/people/nNs`)).fatherId, 'selfN');
    const u = await get(`users/${N}`);
    assert.deepStrictEqual([u.treePersonId, u.treeComponentId], ['selfN', 'cmp_N']);
    const me = await get(`relatives/${N}/people/selfN`);
    assert.deepStrictEqual([me.isSelf, me.notes], [true, 'mening izohim']);
    assert.strictEqual(await get(`relatives/${N}/people/nN`), undefined);
    assert.strictEqual(await selfCount(N), 1);
    assert.ok(await get(`relatives/${V}/people/nN`), 'V CRM joyida');
    const hN1 = await get('tree_history/hN1');
    assert.deepStrictEqual([hN1.componentId, hN1.undoable], ['cmp_N', undefined]);
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).status, 'undone');
    assert.strictEqual((await get(`tree_history/${h.id}`)).undone, true);
    // Қайта юборилиб, қайта олинади.
    const s2 = await send(V, { nodeId: 'nN', toPhone: N });
    assert.strictEqual((await respond(N, { inviteId: s2.inviteId })).personId, 'nN');
  });

  await check('C14 TREE_ALREADY_CLAIMED (boshqa odam olgan); undo: X keyin boshqaga o\'tgan - TREE_CLAIMED_LOCKED', async () => {
    await seed();
    await db.doc('tree_persons/nN').set({ claimedBy: R }, { merge: true });
    await db.doc('tree_link_invites/i14').set({ fromUid: V, fromNodeId: 'nN', fromName: 'Vali', nodeName: 'Nodir', toPhone: N, toUid: N,
      status: 'pending', channel: 'ava' });
    await expectCode(respond(N, { inviteId: 'i14' }), 'TREE_ALREADY_CLAIMED');
    await db.doc('tree_persons/nN').set({ claimedBy: FV.delete() }, { merge: true });
    await respond(N, { inviteId: 'i14' });
    const [h] = (await db.collection('tree_history').where('type', '==', 'claim').get()).docs;
    await db.doc('tree_persons/nN').set({ claimedBy: R }, { merge: true });
    await expectCode(call('undoTreeOperation', { historyId: h.id }, V), 'TREE_CLAIMED_LOCKED');
    assert.strictEqual((await get(`tree_history/${h.id}`)).undone, false);
  });

  await check('C15 §22а-1а: merge orqali hisob ko\'chishi - tasdiqlanmagan raqam rad; tasdiqlangan - o\'tadi', async () => {
    await seed();
    await db.doc(`users/${M}`).set({ phoneVerified: false }, { merge: true });
    await db.doc('tree_persons/nMdup').set({ fullName: 'Malika', gender: 'female', ownerUid: V, componentId: 'cmp_V', updatedAt: FV.serverTimestamp() });
    await expectCode(call('mergeTreePersons', { keepId: 'nMdup', mergeId: 'selfM', phoneVerifyAware: true }, M), 'PHONE_NOT_VERIFIED');
    assert.ok(await get('tree_persons/selfM'));
    // Ҳисоб кўчмайдиган бирлаштириш (keep — ўз «Мен»и) — тасдиқсиз ҳам эскидек.
    await call('mergeTreePersons', { keepId: 'selfM', mergeId: 'nMdup' }, M);
    assert.strictEqual(await get('tree_persons/nMdup'), undefined);
    await db.doc('tree_persons/nMdup2').set({ fullName: 'Malika', gender: 'female', ownerUid: V, componentId: 'cmp_V', updatedAt: FV.serverTimestamp() });
    await db.doc(`users/${M}`).set(VERIFIED(M), { merge: true });
    await call('mergeTreePersons', { keepId: 'nMdup2', mergeId: 'selfM' }, M);
    assert.strictEqual((await get('tree_persons/nMdup2')).claimedBy, M);
  });

  await check('C16 begona inviteId bilan getTreeInvite - TREE_INVITE_NOT_FOUND; ega o\'qiydi', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    await expectCode(run(() => fns.getTreeInvite.run({ inviteId: s.inviteId }, ctxOf(R))), 'TREE_INVITE_NOT_FOUND');
    const p = await run(() => fns.getTreeInvite.run({ inviteId: s.inviteId }, ctxOf(N)));
    assert.deepStrictEqual([p.inviterFirstName, p.channel, p.relationCode], ['Vali', 'ava', 'younger_brother']);
    assert.strictEqual((await run(() => fns.getTreeInvite.run({ inviteId: s.inviteId }, ctxOf(V)))).status, 'pending');
  });

  await check('C17 placeholder va vafot etgan tugunga yuborib bo\'lmaydi; begona oila tuguniga - rad', async () => {
    await seed();
    await db.doc('tree_persons/nPh').set({ fullName: '', gender: 'male', isPlaceholder: true, componentId: 'cmp_V', updatedAt: FV.serverTimestamp() });
    await expectCode(send(V, { nodeId: 'nPh', channel: 'telegram' }), 'TREE_PLACEHOLDER_INVITE');
    await db.doc('tree_persons/nVf').set({ isDeceased: true }, { merge: true });
    await expectCode(send(V, { nodeId: 'nVf', channel: 'telegram' }), 'TREE_NODE_DECEASED');
    const e = await expectCode(send(R, { nodeId: 'nN', channel: 'telegram' }), 'sizniki emas');
    assert.strictEqual(e.code, 'permission-denied');
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
