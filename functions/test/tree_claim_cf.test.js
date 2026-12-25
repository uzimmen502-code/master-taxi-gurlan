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
 *   C17 placeholder / вафот этган / бегона оила тугунига таклиф — рад
 *   Аудит тузатишлари (fixer 2026-12-24; асос 1f8ffcf2'да қизил):
 *   C18 F1 бир одам икки таклифни параллел очади — биттаси TREE_CLAIM_IN_PROGRESS (компонент ижараси), оила бўлинмайди
 *   C19 F1 икки claimer бир оилани икки томонга — биттаси рад; T2'да «Мен» ўзгарган — TREE_CLAIM_SELF_CHANGED
 *   C20 F2 қайта белгилаш аввал users; осилган claim'ни treeClaimJanitor якунлайди; --verify stuckClaims
 *   C21 F3 катта оилада аъзоларнинг шахсий рўйхатлари тўлиқ ўқилмайди (collectionGroup), ҳаволалар барибир X'га
 *   C22 F4 claimer «Мен»идаги бегона оила ҳаволаси X'га ўтмайди ва бонус муносабатини ўзгартирмайди
 *   C23 F5 Undo claim X исми/суратини ва таклиф қилувчининг CRM исмини қайтаради
 *   Аудит 2 тузатишлари (fix2 2026-12-24; асос fc1f43b7'да қизил):
 *   C24 A2-1 бошланган claim'даги X/S: deleteRelativePerson, mergeTreePersons (X ва claimer'нинг S'и), вафот, Undo —
 *       TREE_CLAIM_IN_PROGRESS; триггер ўчириши тугунни қолдиради (эгалик олинади); claim кейин тугайди
 *   C29 A2-1 mergeTreePersons ўқишдан кейин X'га claim қулфи тушса — биринчи batch йиқилади (TREE_STALE), X ўчмайди
 *   C25 A2-1 тугай олмайдиган claim бекор: X йўқ — оилалар қайтади, ижаралар бўшайди, `cancelled` + тарих `claim_abort`;
 *       «Мен» ўзгарган — таклиф `pending`, кейин жорий «Мен» билан ўтади
 *   C26 A2-1 janitor doc id тартибида саҳифалайди (25 та янги claiming эскисини яширмайди)
 *   C27 A2-2/A2-6 claim ойнасида X бошқа ҳисобга уланган / вафот этган — T2 ёзмайди, claim бекор
 *   C28 A2-5 эскирган режа қайта тузилганда таклиф юборувчи тасдиғи қайта текширилади
 *   C30 R1 (2026-12-25; эга «ҳа, 3 та уриниш ва хабарни қўш») janitor уриниш чегараси: 3 тадан кейин бекор (reopen),
 *       даъвогарга 1 та хабар (ўз тилида; таклиф қилувчига йўқ), 4-тикда ўқилмайди; қайта claim ўтади
 *   C31 R1 T2'дан кейинги claim чегарада `gaveUp` — бошқа давом эттирилмайди, «қайта босинг» хабари ЙЎҚ
 *   C32 автоматик (familylinks) улаш чегарада `queued`га қайтади — фойдаланувчига хабар ЙЎҚ (у ҳеч нарса босмаган)
 *   C33 шу таклифда иккинчи марта чегарага етса — янги ҳодиса, янги хабар (uz_Latn; тилсиз — uz_Cyrl)
 *   C34 хабар ўрни (`takeGaveUpNotice`) — ҳодисага битта: бир вақтда 3 чақирувдан фақат биттаси олади; такрор, бошқа
 *       сабаб, `queued`/`claiming` — олмайди
 *   Ёзув тўсиғи (эга 2026-12-25 «шу версияда қил»; пойга: олдинга юриш ↔ бекор қилиш ↔ бекор қилиш):
 *   C35 олдинга юриш ўртасида (ҳар batch олдидан) бошқа ижрочи claim'ни бекор қилса — олдинга юриш тўхтайди ва ҲЕЧ НАРСА
 *       ёзмайди: оилалар, ҳаволалар, ижара/қулф аввалгидек, таклиф `pending` (ортиқча `claim` йўқ); қайта claim ўтади
 *   C36 бекор қилувчи ўртасида бошқаси бекорни тугатиб, янги claim тўлиқ ўтса — эски бекор қилувчи тўхтайди (янги
 *       claim'ни қайтариб юбормайди, оила бўлинмайди)
 *   C37 таклифни зарарсиз бошқа ёзув янгиласа (масалан janitor санағи) — олдинга юриш қайта уриниб тугатади
 *   C38 таклиф тинимсиз янгиланса — чекланган уриниш, TREE_CLAIM_IN_PROGRESS; claim давом эттирилади (кейин ўтади)
 *   C39 чегарадаги `gaveUp` белгиси фақат ҳали `claiming` ва T2 ўтган claim'га қўйилади (очиқ таклифда ортиқча `claim` йўқ)
 *   C40 эски ижрочи якуний қадам (T2) олдида турганда claim бекор қилиниб ЯНГИ уриниш бошланса — эски ижрочи янги
 *       уринишни якунламайди (кўчириш тугамаган оила «қабул қилинди» бўлиб қолмайди)
 *   C41 ютқазган бекор қилувчининг охирги ёзуви (шахсий рўйхат ҳаволалари) ҳам тўсиқ остида — янги claim ёзганини бузмайди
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

  // ════════════════════ Аудит топилмалари (fixer, 2026-12-24) ════════════════════
  const N2 = '998905550005'; // N оиласи аъзоси (cmp_N, ўз ҳисоби бор)
  /// Ҳар фойдаланувчининг users.treeComponentId'си унинг «Мен» тугуни компонентига тенг (оила бўлинмаган).
  async function assertNoSplit(uids, tag) {
    for (const u of uids) {
      const us = await get(`users/${u}`);
      const self = await get(`tree_persons/${us.treePersonId}`);
      assert.ok(self, `${tag}: ${u} «Мен» tuguni yo'q (${us.treePersonId})`);
      assert.strictEqual(self.componentId, us.treeComponentId, `${tag}: ${u} oila bo'lindi`);
    }
    const nC = (await get(`users/${N}`)).treeComponentId;
    for (const id of ['nNf', 'nNs']) assert.strictEqual((await get(`tree_persons/${id}`)).componentId, nC, `${tag}: ${id} N oilasidan ajraldi`);
    assert.strictEqual((await db.collection('tree_persons').where('claimedBy', '==', N).get()).size, 1, `${tag}: N bitta tugunda`);
  }
  /// Биринчи batch commit'ни (биринчи claim'нинг қайта белгилаши — ижара `started`) ушлаб туради: иккинчи claim шу
  /// оралиқда T1'га етади (пойга детерминистик).
  async function withSlowFirstBatch(invIds, fn) {
    const proto = admin.firestore.WriteBatch.prototype;
    const orig = proto.commit;
    let first = true;
    proto.commit = async function commit(...a) {
      if (first) {
        const st = await Promise.all(invIds.map(async (id) => ((await db.doc(`tree_link_invites/${id}`).get()).data() || {}).status));
        if (st.includes('claiming')) { first = false; await new Promise((r) => setTimeout(r, 1500)); }
      }
      return orig.apply(this, a);
    };
    try { return await fn(); } finally { proto.commit = orig; }
  }
  async function seedR2() {
    // R оиласида N учун ҳам ёзув (nRn) — бир одамга икки оиладан таклиф.
    await db.doc('tree_persons/nRn').set({ fullName: 'Nodir R', gender: 'male', ownerUid: R, createdBy: R, componentId: 'cmp_R',
      fatherId: null, motherId: null, spouseId: null, updatedAt: FV.serverTimestamp() });
    await db.doc(`relatives/${R}/people/nRn`).set({ fullName: 'Nodir R', gender: 'male', relationDegree: 'Дўст' });
  }

  await check('C18 (F1) bitta odam ikki taklifni bir vaqtda ochadi - bittasi TREE_CLAIM_IN_PROGRESS, oila bo\'linmaydi; keyin ikkinchisi ham o\'tadi', async () => {
    await seed();
    await seedR2();
    const a = await send(V, { nodeId: 'nN', toPhone: N });
    const b = await send(R, { nodeId: 'nRn', toPhone: N });
    const prev = await peopleState();
    const out = await withSlowFirstBatch([a.inviteId, b.inviteId], () => run(() => Promise.allSettled([
      fns.respondTreeLinkInvite.run({ inviteId: a.inviteId, accept: true, phoneVerifyAware: true }, ctxOf(N)),
      fns.respondTreeLinkInvite.run({ inviteId: b.inviteId, accept: true, phoneVerifyAware: true }, ctxOf(N)),
    ])));
    await drain(prev);
    const ok = out.filter((o) => o.status === 'fulfilled');
    assert.strictEqual(ok.length, 1, JSON.stringify(out.map((o) => (o.status === 'rejected' ? o.reason.details || o.reason.message : o.value))));
    const bad = out.find((o) => o.status === 'rejected');
    assert.strictEqual(bad.reason.details.code, 'TREE_CLAIM_IN_PROGRESS', bad.reason.message);
    await assertNoSplit([V, M, N, R], 'parallel');
    // Ютқазган таклиф кейин (кетма-кет) ўтади — оила яна бўлинмайди.
    const loser = out[0].status === 'rejected' ? a : b;
    const r = await respond(N, { inviteId: loser.inviteId });
    assert.strictEqual(r.status, 'accepted');
    await assertNoSplit([V, M, N, R], 'ketma-ket');
    assert.strictEqual((await db.collection('tree_claim_leases').get()).size, 0, 'ijaralar bo\'shatildi');
  });

  await check('C19 (F1) ikki xil claimer bir oilani ikki tomonga ko\'chiradi - bittasi TREE_CLAIM_IN_PROGRESS; T2: «Мен» o\'zgargan - TREE_CLAIM_SELF_CHANGED', async () => {
    await seed();
    await db.doc(`users/${N2}`).set({ name: 'Nodirbek', phone: `+${N2}`, gender: 'male', treeComponentId: 'cmp_N', treePersonId: 'selfN2',
      treeBackfillV: 1, ...VERIFIED(N2) });
    await db.doc('tree_persons/selfN2').set({ fullName: 'Nodirbek', gender: 'male', fatherId: 'selfN', claimedBy: N2, ownerUid: N2, createdBy: N2,
      componentId: 'cmp_N', motherId: null, spouseId: null, updatedAt: FV.serverTimestamp() });
    await db.doc(`relatives/${N2}/people/selfN2`).set({ fullName: 'Nodirbek', isSelf: true, relationDegree: 'Мен', fatherId: 'selfN' });
    await db.doc('tree_persons/nRx').set({ fullName: 'Nodirbek R', gender: 'male', ownerUid: R, createdBy: R, componentId: 'cmp_R',
      fatherId: null, motherId: null, spouseId: null, updatedAt: FV.serverTimestamp() });
    const a = await send(V, { nodeId: 'nN', toPhone: N });
    const b = await send(R, { nodeId: 'nRx', toPhone: N2 });
    const prev = await peopleState();
    const out = await withSlowFirstBatch([a.inviteId, b.inviteId], () => run(() => Promise.allSettled([
      fns.respondTreeLinkInvite.run({ inviteId: a.inviteId, accept: true, phoneVerifyAware: true }, ctxOf(N)),
      fns.respondTreeLinkInvite.run({ inviteId: b.inviteId, accept: true, phoneVerifyAware: true }, ctxOf(N2)),
    ])));
    await drain(prev);
    assert.strictEqual(out.filter((o) => o.status === 'fulfilled').length, 1,
      JSON.stringify(out.map((o) => (o.status === 'rejected' ? o.reason.details || o.reason.message : o.value))));
    assert.strictEqual(out.find((o) => o.status === 'rejected').reason.details.code, 'TREE_CLAIM_IN_PROGRESS');
    await assertNoSplit([V, M, N, N2, R], 'ikki claimer');
    const loserInv = out[0].status === 'rejected' ? a.inviteId : b.inviteId;
    const loserUid = out[0].status === 'rejected' ? N : N2;
    await respond(loserUid, { inviteId: loserInv });
    await assertNoSplit([V, M, N, N2, R], 'ikki claimer, keyin');
    // T2 ҳимояси: узилган claim (step 4), орада чақирувчининг «Мен»и бошқа тугунга ўтган — ёзилмайди.
    await seed();
    const c = await send(V, { nodeId: 'nN', toPhone: N });
    await db.doc(`tree_link_invites/${c.inviteId}`).set({ status: 'claiming', claim: { uid: N, survivorId: 'nN', victimId: 'selfN_eski',
      cX: 'cmp_V', cB: 'cmp_N', absorbed: 'cmp_N', target: 'cmp_V', members: [N], step: 4, moved: [], users: [], hist: [], histLocked: [],
      refs: [], personalRefs: [], redirects: [] } }, { merge: true });
    await db.doc('tree_persons/nN').set({ claimLock: { inviteId: c.inviteId, uid: N, until: TS.fromMillis(Date.now() + 60000), started: true } },
      { merge: true });
    await expectCode(respond(N, { inviteId: c.inviteId }), 'TREE_CLAIM_SELF_CHANGED');
    assert.strictEqual((await get('tree_persons/nN')).claimedBy, undefined);
    assert.strictEqual((await get(`users/${N}`)).treePersonId, 'selfN');
  });

  await check('C20 (F2) qayta belgilash avval users\'ni ko\'chiradi; osilib qolgan claim\'ni treeClaimJanitor yakunlaydi; yangisiga tegmaydi; --verify ro\'yxati', async () => {
    const tool = require('../tools/migrate_family_links_to_tree');
    const deps = tool.makeDeps(process.env.GCLOUD_PROJECT, { admin });
    // (а) узилиш: қайта белгилашнинг 2-бўлагида — users аллақачон мақсадда (тугунлар кейин).
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    const proto = admin.firestore.WriteBatch.prototype;
    const orig = proto.commit;
    let n = 0;
    // Қайта белгилаш batch'лари санаймиз (claiming; ижара йўқ ёки `started` — «бошланди» белгисининг batch'и санамайди).
    proto.commit = async function commit(...a) {
      const st = ((await db.doc(`tree_link_invites/${s.inviteId}`).get()).data() || {}).status;
      const ls = (await db.doc('tree_claim_leases/cmp_V').get()).data();
      if (st === 'claiming' && (!ls || ls.started === true)) { n += 1; if (n === 2) throw new Error('crash'); }
      return orig.apply(this, a);
    };
    let crashed = false;
    try { await run(() => fns.respondTreeLinkInvite.run({ inviteId: s.inviteId, accept: true, phoneVerifyAware: true }, ctxOf(N))); } catch (e) { crashed = true; }
    proto.commit = orig;
    assert.ok(crashed, 'uzilish');
    assert.strictEqual((await get(`users/${N}`)).treeComponentId, 'cmp_V', 'users avval ko\'chdi');
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).status, 'claiming');
    // (б) --verify осилиб қолганни кўрсатади (муддат ўтгач); janitor — фақат эскиларини.
    await run(() => fns.treeClaimJanitor.run({}));
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).status, 'claiming', 'yangi claim\'ga tegilmadi');
    await db.doc(`tree_link_invites/${s.inviteId}`).set({ claimStartedAt: TS.fromMillis(Date.now() - 40 * 60000) }, { merge: true });
    const v1 = await run(() => tool.runVerify(deps, { project: process.env.GCLOUD_PROJECT }));
    assert.strictEqual(v1.stuckClaims, 1, JSON.stringify(v1));
    await pump(() => run(() => fns.treeClaimJanitor.run({})));
    const inv = await get(`tree_link_invites/${s.inviteId}`);
    assert.deepStrictEqual([inv.status, (await get('tree_persons/nN')).claimedBy], ['accepted', N]);
    assert.notStrictEqual((inv.bonus || {}).state, 'pending', 'bonus qadami ham yurdi');
    await assertNoSplit([V, M, N], 'janitor');
    assert.strictEqual((await run(() => tool.runVerify(deps, { project: process.env.GCLOUD_PROJECT }))).stuckClaims, 0);
  });

  await check('C21 (F3) katta oiladagi claimer: a\'zolarning shaxsiy ro\'yxatlari to\'liq o\'qilmaydi; S havolalari baribir X\'ga o\'tadi', async () => {
    await seed();
    const mem = [];
    for (let i = 0; i < 8; i += 1) {
      const p = `99890555010${i}`;
      mem.push(p);
      await db.doc(`users/${p}`).set({ name: `Azo ${i}`, treeComponentId: 'cmp_N', treePersonId: `selfA${i}`, treeBackfillV: 1 });
      const b = db.batch();
      for (let j = 0; j < 15; j += 1) b.set(db.doc(`relatives/${p}/people/p${j}`), { fullName: `Odam ${j}`, relationDegree: 'Дўст' });
      await b.commit();
    }
    await db.doc(`relatives/${mem[0]}/people/pN`).set({ fullName: 'Nodir', relationDegree: 'Ака', spouseId: null, fatherId: null });
    await db.doc(`relatives/${mem[0]}/people/pNs`).set({ fullName: 'Nodirning o\'g\'li', relationDegree: 'Жиян', fatherId: 'selfN' });
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    const proto = admin.firestore.Query.prototype;
    const orig = proto.get;
    let peopleRead = 0;
    proto.get = async function get2(...a) {
      const snap = await orig.apply(this, a);
      for (const d of snap.docs) if (d.ref.parent.id === 'people') peopleRead += 1;
      return snap;
    };
    try { await run(() => fns.respondTreeLinkInvite.run({ inviteId: s.inviteId, accept: true, phoneVerifyAware: true }, ctxOf(N))); } finally { proto.get = orig; }
    assert.ok(peopleRead < 20, `shaxsiy ro'yxat o'qishlari: ${peopleRead}`);
    assert.strictEqual((await get(`relatives/${mem[0]}/people/pNs`)).fatherId, 'nN', 'a\'zo ro\'yxatidagi S havolasi X\'ga');
    assert.strictEqual((await get(`relatives/${N}/people/nNs`)).fatherId, 'nN');
  });

  await check('C22 (F4) claimer o\'z «Мен»iga bergan begona oila havolasi (spouseId = taklif qiluvchi) X\'ga o\'tmaydi va bonus munosabatini o\'zgartirmaydi', async () => {
    await seed();
    await db.doc('tree_persons/nC').set({ fullName: 'Nodir C', gender: 'male', ownerUid: V, createdBy: V, componentId: 'cmp_V',
      fatherId: null, motherId: null, spouseId: null, updatedAt: FV.serverTimestamp() });
    await db.doc(`relatives/${V}/people/nC`).set({ fullName: 'Nodir C', gender: 'male', relationDegree: 'Амакивачча' });
    await db.doc('tree_persons/selfN').set({ spouseId: 'selfV' }, { merge: true });
    const s = await send(V, { nodeId: 'nC', toPhone: N });
    const r = await respond(N, { inviteId: s.inviteId });
    assert.strictEqual(r.personId, 'nC');
    const x = await get('tree_persons/nC');
    assert.strictEqual(x.spouseId || null, null, 'begona havola X\'ga o\'tmadi');
    assert.strictEqual(x.fatherId, 'nNf', 'o\'z oilasidagi havola (ota) o\'tdi');
    const inv = await get(`tree_link_invites/${s.inviteId}`);
    assert.notStrictEqual((inv.bonus || {}).relation, 'spouse', JSON.stringify(inv.bonus));
    assert.strictEqual((inv.bonus || {}).state, 'skipped');
    assert.strictEqual((await db.collection('incentive_grants').get()).size, 0);
  });

  await check('C23 (F5) Undo claim X\'ning ismi/rasmini va taklif qiluvchining CRM ismini qaytaradi', async () => {
    await seed();
    await db.doc(`users/${N}`).set({ photoUrl: 'https://x/n.jpg' }, { merge: true });
    await db.doc(`relatives/${V}/people/nN`).set({ firstName: 'Nodir', lastName: 'Karimov', photoUrl: '' }, { merge: true });
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    await respond(N, { inviteId: s.inviteId });
    const mid = await get('tree_persons/nN');
    assert.deepStrictEqual([mid.fullName, mid.photoUrl], ['Nodir', 'https://x/n.jpg'], 'profil X\'ga o\'tdi');
    assert.strictEqual((await get(`relatives/${V}/people/nN`)).fullName, 'Nodir');
    const [h] = (await db.collection('tree_history').where('type', '==', 'claim').get()).docs;
    await call('undoTreeOperation', { historyId: h.id }, V);
    const x = await get('tree_persons/nN');
    assert.deepStrictEqual([x.fullName, x.photoUrl || ''], ['Nodir Karimov', ''], JSON.stringify(x));
    const crm = await get(`relatives/${V}/people/nN`);
    assert.deepStrictEqual([crm.fullName, crm.firstName, crm.lastName, crm.photoUrl || '', crm.notes], ['Nodir Karimov', 'Nodir', 'Karimov', '', 'V izohi']);
  });

  // ── Аудит 2 тузатишлари (fix2 2026-12-24; асос fc1f43b7'да қизил) ──
  /// claim'ни қайта белгилашнинг [nth]-batch'ида узади (1 — ҳеч нарса кўчмаган; 2 — users кўчган; 3 — тугунлар ҳам).
  /// Қулф ва ижаралар `started` бўлиб қолади (бошланган claim).
  async function crashClaim(inviteId, who, nth) {
    const proto = admin.firestore.WriteBatch.prototype;
    const orig = proto.commit;
    let n = 0;
    proto.commit = async function commit(...a) {
      const st = ((await db.doc(`tree_link_invites/${inviteId}`).get()).data() || {}).status;
      const ls = (await db.doc('tree_claim_leases/cmp_V').get()).data();
      if (st === 'claiming' && (!ls || ls.started === true)) { n += 1; if (n === nth) throw new Error('crash'); }
      return orig.apply(this, a);
    };
    let crashed = false;
    try { await run(() => fns.respondTreeLinkInvite.run({ inviteId, accept: true, phoneVerifyAware: true }, ctxOf(who))); } catch (e) {
      crashed = e.message === 'crash';
    } finally { proto.commit = orig; }
    assert.ok(crashed, 'uzilish');
    assert.strictEqual((await get(`tree_link_invites/${inviteId}`)).status, 'claiming');
    assert.strictEqual(((await get('tree_persons/nN')).claimLock || {}).started, true, 'boshlangan qulf');
  }

  await check('C24 (A2-1) boshlangan claim davomida X/S o\'chirilmaydi, birlashtirilmaydi, vafot belgilanmaydi (TREE_CLAIM_IN_PROGRESS); trigger o\'chirishi tugunni qoldiradi; claim keyin tugaydi', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    await crashClaim(s.inviteId, N, 1);
    await expectCode(call('deleteRelativePerson', { personId: 'nN' }, V), 'TREE_CLAIM_IN_PROGRESS');
    assert.ok(await get(`relatives/${V}/people/nN`), 'shaxsiy yozuv joyida (rad oldin)');
    await expectCode(call('mergeTreePersons', { keepId: 'nVf', mergeId: 'nN' }, V), 'TREE_CLAIM_IN_PROGRESS');
    await expectCode(call('mergeTreePersons', { keepId: 'nN', mergeId: 'nVm' }, V), 'TREE_CLAIM_IN_PROGRESS');
    // Claimer ўз «Мен»ини (S) бошқа тугунга қўшиб юбора олмайди (оила ижарада).
    await expectCode(call('mergeTreePersons', { keepId: 'nNf', mergeId: 'selfN', phoneVerifyAware: true }, N), 'TREE_CLAIM_IN_PROGRESS');
    await expectCode(call('setTreePersonDeceased', { opId: 'op_c24_dead_0001', nodeId: 'nN', isDeceased: true }, M), 'TREE_CLAIM_IN_PROGRESS');
    await expectCode(call('undoTreeOperation', { historyId: 'hN1' }, N), 'TREE_CLAIM_IN_PROGRESS');
    // Эски илова рўйхатдан тўғридан-тўғри ўчирди (триггер) — тугун ўчмайди (фақат эгалик олинади), claim давом этади.
    await pump(() => db.doc(`relatives/${V}/people/nN`).delete());
    const x0 = await get('tree_persons/nN');
    assert.ok(x0, 'trigger X\'ni o\'chirmadi');
    assert.strictEqual(x0.ownerUid, undefined, 'egalik olindi');
    assert.deepStrictEqual([(await get(`users/${N}`)).treePersonId, !!(await get('tree_persons/selfN'))], ['selfN', true]);
    const r = await respond(N, { inviteId: s.inviteId });
    assert.deepStrictEqual([r.status, r.personId], ['accepted', 'nN']);
    assert.strictEqual((await get('tree_persons/nN')).claimedBy, N);
    await assertNoSplit([V, M, N], 'C24');
    assert.strictEqual((await db.collection('tree_claim_leases').get()).size, 0);
  });

  await check('C29 (A2-1) mergeTreePersons o\'qishdan keyin claim boshlansa (X\'ga qulf tushsa) - birinchi batch yiqiladi (TREE_STALE), X o\'chmaydi', async () => {
    await seed();
    const proto = admin.firestore.WriteBatch.prototype;
    const orig = proto.commit;
    let fired = false;
    proto.commit = async function commit(...a) {
      if (!fired) {
        fired = true;
        await db.doc('tree_persons/nN').set({ claimLock: { inviteId: 'inv_poyga', uid: N, until: TS.fromMillis(Date.now() + 60000), started: false } },
          { merge: true });
      }
      return orig.apply(this, a);
    };
    try {
      await expectCode(call('mergeTreePersons', { keepId: 'nVf', mergeId: 'nN' }, V), 'TREE_STALE');
    } finally { proto.commit = orig; }
    assert.ok(await get('tree_persons/nN'), 'X joyida');
    assert.strictEqual(await get('tree_redirects/nN'), undefined);
    assert.strictEqual((await get(`relatives/${V}/people/nN`)).fullName, 'Nodir Karimov', 'shaxsiy yozuv joyida');
  });

  await check('C25 (A2-1) tugay olmaydigan claim bekor bo\'ladi: X yo\'q -> oilalar qaytadi, ijaralar bo\'shaydi, taklif cancelled, tarix; «Мен» o\'zgargan -> taklif pending, keyin qayta o\'tadi', async () => {
    await seed();
    await seedR2();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    await crashClaim(s.inviteId, N, 3); // users ва тугунлар кўчган, тарих кўчмаган
    assert.strictEqual((await get('tree_persons/nNf')).componentId, 'cmp_V', 'tugunlar ko\'chgan');
    await db.doc('tree_persons/nN').delete(); // эски йўл / пойга: X ўчиб кетган
    await expectCode(respond(N, { inviteId: s.inviteId }), 'TREE_NODE_NOT_FOUND');
    const inv = await get(`tree_link_invites/${s.inviteId}`);
    assert.deepStrictEqual([inv.status, inv.cancelledReason, (inv.claimAbort || {}).code], ['cancelled', 'claim_aborted', 'TREE_NODE_NOT_FOUND']);
    for (const id of ['selfN', 'nNf', 'nNs']) assert.strictEqual((await get(`tree_persons/${id}`)).componentId, 'cmp_N', id);
    assert.strictEqual((await get('tree_history/hN1')).componentId, 'cmp_N');
    assert.deepStrictEqual([(await get(`users/${N}`)).treeComponentId, (await get(`users/${N}`)).treePersonId], ['cmp_N', 'selfN']);
    assert.strictEqual((await db.collection('tree_claim_leases').get()).size, 0, 'ijaralar bo\'shadi');
    const ab = (await db.collection('tree_history').where('type', '==', 'claim_abort').get()).docs.map((d) => d.data());
    assert.ok(ab.length >= 1 && ab.every((h) => h.undoable === false), JSON.stringify(ab));
    // Иккала оила ҳам блокланмаган: N бошқа таклифни олади.
    const b = await send(R, { nodeId: 'nRn', toPhone: N });
    assert.strictEqual((await respond(N, { inviteId: b.inviteId })).status, 'accepted');
    // «Мен» ўзгарган (эски маълумот / пойга: S бошқа тугунга бирлаштирилган — S ўчган, redirect S → nNf, nNf энди N'ники):
    // claim бекор, таклиф pending; кейин жорий «Мен» билан қайта ўтади.
    await seed();
    const c = await send(V, { nodeId: 'nN', toPhone: N });
    await crashClaim(c.inviteId, N, 2);
    await db.doc('tree_persons/nNf').set({ claimedBy: N }, { merge: true });
    await db.doc('tree_redirects/selfN').set({ to: 'nNf' });
    await db.doc('tree_persons/selfN').delete();
    await db.doc(`users/${N}`).set({ treePersonId: 'nNf' }, { merge: true });
    await expectCode(respond(N, { inviteId: c.inviteId }), 'TREE_CLAIM_SELF_CHANGED');
    const ci = await get(`tree_link_invites/${c.inviteId}`);
    assert.deepStrictEqual([ci.status, ci.claim, (ci.claimAbort || {}).code], ['pending', undefined, 'TREE_CLAIM_SELF_CHANGED']);
    assert.strictEqual((await get('tree_persons/nN')).claimLock, undefined, 'qulf olindi');
    assert.strictEqual((await get(`users/${N}`)).treeComponentId, 'cmp_N', 'users qaytdi');
    assert.strictEqual((await db.collection('tree_claim_leases').get()).size, 0);
    assert.strictEqual((await respond(N, { inviteId: c.inviteId })).personId, 'nN');
    assert.strictEqual((await db.collection('tree_persons').where('claimedBy', '==', N).get()).size, 1, 'N bitta tugunda');
    assert.deepStrictEqual([(await get(`users/${N}`)).treePersonId, (await get('tree_persons/nNs')).componentId], ['nN', 'cmp_V']);
  });

  await check('C26 (A2-1) janitor tartibli va sahifalab o\'qiydi: 25 ta yangi claiming\'dan keyingi eskisi ham davom ettiriladi', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    await crashClaim(s.inviteId, N, 1);
    await db.doc(`tree_link_invites/${s.inviteId}`).set({ claimStartedAt: TS.fromMillis(Date.now() - 40 * 60000) }, { merge: true });
    const b = db.batch();
    for (let i = 0; i < 25; i += 1) {
      b.set(db.doc(`tree_link_invites/000_${String(i).padStart(2, '0')}`), { status: 'claiming', channel: 'push', claimStartedAt: TS.now(),
        claim: { uid: 'uid_yangi', step: 2 } });
    }
    await b.commit();
    await pump(() => run(() => fns.treeClaimJanitor.run({})));
    assert.deepStrictEqual([(await get(`tree_link_invites/${s.inviteId}`)).status, (await get('tree_persons/nN')).claimedBy], ['accepted', N]);
    assert.strictEqual((await get('tree_link_invites/000_00')).status, 'claiming', 'yangisiga tegilmadi');
  });

  await check('C27 (A2-2, A2-6) claim oynasida X boshqaga o\'tgan / vafot etgan -> T2 ikkinchi claim qilmaydi (TREE_ALREADY_CLAIMED / TREE_NODE_DECEASED), claim bekor', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    await crashClaim(s.inviteId, N, 2);
    await db.doc('tree_persons/nN').set({ claimedBy: R }, { merge: true }); // эски йўл / пойга: X бошқа ҳисобга уланди
    await expectCode(respond(N, { inviteId: s.inviteId }), 'TREE_ALREADY_CLAIMED');
    assert.strictEqual((await get('tree_persons/nN')).claimedBy, R, 'ikkinchi claim yo\'q');
    assert.strictEqual((await db.collection('tree_persons').where('claimedBy', '==', N).get()).size, 1);
    assert.deepStrictEqual([(await get(`users/${N}`)).treePersonId, (await get(`users/${N}`)).treeComponentId], ['selfN', 'cmp_N']);
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).status, 'cancelled');
    assert.strictEqual((await db.collection('tree_claim_leases').get()).size, 0);
    await seed();
    const d = await send(V, { nodeId: 'nN', toPhone: N });
    await crashClaim(d.inviteId, N, 2);
    await db.doc('tree_persons/nN').set({ isDeceased: true }, { merge: true });
    await expectCode(respond(N, { inviteId: d.inviteId }), 'TREE_NODE_DECEASED');
    assert.strictEqual((await get('tree_persons/nN')).claimedBy, undefined);
    assert.strictEqual((await get(`tree_link_invites/${d.inviteId}`)).status, 'cancelled');
  });

  await check('C28 (A2-5) eskirgan reja qayta tuzilganda taklif yuboruvchi tasdig\'i qayta tekshiriladi', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    await db.doc(`tree_link_invites/${s.inviteId}`).set({ status: 'claiming', claim: { uid: N, survivorId: 'nN', victimId: 'selfN',
      cX: 'cmp_V', cB: 'cmp_ESKI', absorbed: 'cmp_ESKI', target: 'cmp_V', members: [], step: 2, moved: [], users: [], hist: [], histLocked: [],
      refs: [], personalRefs: [], redirects: [] } }, { merge: true });
    await db.doc('tree_persons/nN').set({ claimLock: { inviteId: s.inviteId, uid: N, until: TS.fromMillis(Date.now() + 60000), started: false } },
      { merge: true });
    await db.doc(`users/${V}`).set({ phoneVerified: false }, { merge: true });
    await expectCode(respond(N, { inviteId: s.inviteId }), 'TREE_INVITER_NOT_VERIFIED');
    assert.strictEqual((await get('tree_persons/nN')).claimedBy, undefined);
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).status, 'pending');
  });

  /// «Уланиш амалга ошмади, қайта босинг» хабарлари ([p] учун, «Хабарлар»да) — матнда тугма номи ВА сабаб бор.
  const gaveUpNews = async (p) => (await db.collection('admin_news').where('targetUserId', '==', p).get()).docs.map((d) => d.data())
    .filter((x) => /Да, это я|Ha, bu menman|Ҳа, бу менман/.test(x.body) && /Не удалось|amalga oşmadi|амалга ошмади/.test(x.body));
  const MAX = require('../tree_claim').CLAIM_RESUME_ATTEMPTS_MAX;
  /// [inviteId] claim'и [who] номидан 1-batch'да узилади ва чегарадан бир уриниш олдинга қўйилади; кейинги janitor тики
  /// давом эттира олмайди → чегара. [patch] — тикдан олдин таклифга қўшимча майдонлар.
  async function giveUpCycle(inviteId, who, { patch = {} } = {}) {
    await crashClaim(inviteId, who, 1);
    const iRef = db.doc(`tree_link_invites/${inviteId}`);
    await iRef.set({ claimStartedAt: TS.fromMillis(Date.now() - 40 * 60000), claim: { resumeAttempts: MAX - 1 }, ...patch }, { merge: true });
    const proto = admin.firestore.WriteBatch.prototype;
    const orig = proto.commit;
    proto.commit = async function commit(...a) {
      const v = (await iRef.get()).data() || {};
      if (v.status === 'claiming' && !(v.claim || {}).aborting) throw new Error('boom');
      return orig.apply(this, a);
    };
    try { logs = []; await run(() => fns.treeClaimJanitor.run({})); } finally { proto.commit = orig; }
  }

  await check('C30 (R1; ega 2026-12-25 «3 ta urinish va xabar») doim yiqiladigan osilgan claim: janitor 3 urinishdan keyin bekor qiladi (oilalar qaytadi, taklif pending), da\'vogarga 1 ta xabar, 4-tikda o\'qimaydi; foydalanuvchi qayta claim qila oladi', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    await crashClaim(s.inviteId, N, 1);
    const iRef = db.doc(`tree_link_invites/${s.inviteId}`);
    await iRef.set({ claimStartedAt: TS.fromMillis(Date.now() - 40 * 60000) }, { merge: true });
    const proto = admin.firestore.WriteBatch.prototype;
    const orig = proto.commit;
    // Давом эттириш ҳар доим йиқилади (бекор қилиш — `aborting` белгисидан кейин — ўтади).
    proto.commit = async function commit(...a) {
      const v = (await iRef.get()).data() || {};
      if (v.status === 'claiming' && !(v.claim || {}).aborting) throw new Error('boom');
      return orig.apply(this, a);
    };
    try {
      assert.strictEqual(MAX, 3, 'ega 2026-12-25: 3 ta urinish');
      for (let k = 1; k <= 2; k += 1) {
        await run(() => fns.treeClaimJanitor.run({}));
        const v = await get(`tree_link_invites/${s.inviteId}`);
        assert.deepStrictEqual([v.status, v.claim.resumeAttempts], ['claiming', k], `tik ${k}`);
      }
      assert.strictEqual((await gaveUpNews(N)).length, 0, 'chegaradan oldin (2 urinish) xabar yo\'q');
      logs = [];
      await run(() => fns.treeClaimJanitor.run({}));
    } finally { proto.commit = orig; }
    const inv = await get(`tree_link_invites/${s.inviteId}`);
    assert.deepStrictEqual([inv.status, inv.claim, (inv.claimAbort || {}).code], ['pending', undefined, 'TREE_CLAIM_GAVE_UP'], JSON.stringify(inv));
    assert.strictEqual((await get('tree_persons/nN')).claimLock, undefined, 'qulf olindi');
    assert.strictEqual((await get(`users/${N}`)).treeComponentId, 'cmp_N', 'users qaytdi');
    assert.strictEqual((await db.collection('tree_claim_leases').get()).size, 0);
    const gl = logs.filter((l) => l.includes('TREE_CLAIM_GAVE_UP'));
    assert.ok(gl.some((l) => l.includes('gave_up_aborted') && l.includes(s.inviteId) && l.includes('"attempts":3') && l.includes('"notify":true')), gl.join('\n'));
    assert.ok(gl.every((l) => !l.includes(N)), 'logda telefon yo\'q');
    assert.ok(gl.filter((l) => l.includes('gave_up_')).every((l) => !l.includes(N.slice(-4))), 'gave_up logida telefon dumi ham yo\'q');
    // Даъвогарга (N: ru) битта хабар — «Хабарлар» + push; таклиф қилувчи оилага (V, M) бундай хабар йўқ.
    const n1 = await gaveUpNews(N);
    assert.strictEqual(n1.length, 1, JSON.stringify(n1));
    assert.ok(/Не удалось/.test(n1[0].body) && /Да, это я/.test(n1[0].body) && n1[0].source === 'tree_link_invite', JSON.stringify(n1[0]));
    assert.ok(!`${n1[0].title} ${n1[0].body}`.includes(N.slice(-9)), 'xabar matnida telefon yo\'q');
    assert.strictEqual((await gaveUpNews(V)).length + (await gaveUpNews(M)).length, 0, 'taklif qiluvchi oilaga xabar yo\'q');
    assert.ok(ms(inv.claimAbort.noticeAt) >= ms(inv.claimAbort.at), 'xabar belgisi');
    // 4-tik: janitor бу таклифни ўқимайди.
    const qp = admin.firestore.Query.prototype;
    const qOrig = qp.get;
    const seen = [];
    qp.get = async function get2(...a) { const snap = await qOrig.apply(this, a); snap.docs.forEach((d) => seen.push(d.id)); return snap; };
    try { await run(() => fns.treeClaimJanitor.run({})); } finally { qp.get = qOrig; }
    assert.ok(!seen.includes(s.inviteId), '4-tikda o\'qildi');
    assert.strictEqual((await gaveUpNews(N)).length, 1, 'xabar takrorlanmadi');
    // Фойдаланувчи «Ҳа, бу менман»ни қайта босади — ўтади.
    assert.strictEqual((await respond(N, { inviteId: s.inviteId })).personId, 'nN');
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).status, 'accepted');
    await assertNoSplit([V, M, N], 'R1');
  });

  await check('C31 (R1) T2 o\'tgan (bekor qilib bo\'lmaydigan) claim chegarada gaveUp belgisi oladi va janitor uni boshqa davom ettirmaydi', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    const iRef = db.doc(`tree_link_invites/${s.inviteId}`);
    await iRef.set({ status: 'claiming', claimStartedAt: TS.fromMillis(Date.now() - 40 * 60000),
      claim: { uid: N, survivorId: 'nN', victimId: 'selfN', step: 5, resumeAttempts: 2 } }, { merge: true });
    const tc = require('../tree_claim');
    assert.strictEqual(tc.CLAIM_RESUME_ATTEMPTS_MAX, 3);
    // SELF қадамидан кейинги якуний ёзув (`accepted`) ҳар доим йиқилсин.
    const dp = admin.firestore.DocumentReference.prototype;
    const origSet = dp.set;
    dp.set = function set2(data, ...a) {
      if (this.path === iRef.path && data && data.status === 'accepted') return Promise.reject(new Error('boom'));
      return origSet.call(this, data, ...a);
    };
    try {
      logs = [];
      await run(() => fns.treeClaimJanitor.run({}));
      const v = await get(`tree_link_invites/${s.inviteId}`);
      assert.deepStrictEqual([v.status, v.claim.resumeAttempts, v.claim.gaveUp], ['claiming', 3, true], JSON.stringify(v));
      assert.ok(logs.some((l) => l.includes('gave_up_stuck_after_t2') && l.includes('TREE_CLAIM_GAVE_UP')), logs.join('\n'));
      await run(() => fns.treeClaimJanitor.run({}));
      assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).claim.resumeAttempts, 3, 'qayta olinmadi');
      // Қайтариб бўлмайди — «қайта босинг» хабари нотўғри бўларди: хабар йўқ (фақат лог, қўлда кўриш).
      assert.strictEqual((await gaveUpNews(N)).length, 0, 'T2 dan keyin xabar yo\'q');
      assert.ok(logs.filter((l) => l.includes('gave_up_')).every((l) => l.includes('"notify":false')), logs.join('\n'));
    } finally { dp.set = origSet; }
  });

  await check('C32 avtomatik (familylinks) ulash chegarada `queued`ga qaytadi — foydalanuvchiga xabar yo\'q', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    await giveUpCycle(s.inviteId, N, { patch: { channel: 'familylinks' } });
    const inv = await get(`tree_link_invites/${s.inviteId}`);
    assert.deepStrictEqual([inv.status, inv.claim, inv.claimAbort.code, inv.claimAbort.noticeAt], ['queued', undefined, 'TREE_CLAIM_GAVE_UP', undefined], JSON.stringify(inv));
    assert.strictEqual((await gaveUpNews(N)).length, 0);
    assert.ok(logs.some((l) => l.includes('gave_up_aborted') && l.includes('"notify":false')), logs.join('\n'));
  });

  await check('C33 shu taklifda ikkinchi marta chegaraga yetsa — yangi hodisa, yangi xabar (uz_Latn; tilsiz — uz_Cyrl)', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    await giveUpCycle(s.inviteId, N);
    assert.strictEqual((await gaveUpNews(N)).length, 1);
    await db.doc(`users/${N}`).set({ appLang: 'uz_Latn' }, { merge: true });
    await giveUpCycle(s.inviteId, N);
    let ns = await gaveUpNews(N);
    assert.strictEqual(ns.length, 2, JSON.stringify(ns));
    assert.ok(ns.some((x) => /ulaniş amalga oşmadi/.test(x.body) && /Ha, bu menman/.test(x.body) && /şajarasi/.test(x.title)), JSON.stringify(ns));
    await db.doc(`users/${N}`).set({ appLang: admin.firestore.FieldValue.delete() }, { merge: true });
    await giveUpCycle(s.inviteId, N);
    ns = await gaveUpNews(N);
    assert.strictEqual(ns.length, 3, JSON.stringify(ns));
    assert.ok(ns.some((x) => /уланиш амалга ошмади/.test(x.body) && /Ҳа, бу менман/.test(x.body)), JSON.stringify(ns));
    // Учинчи бекордан кейин ҳам таклиф очиқ — claim ўтади.
    assert.strictEqual((await respond(N, { inviteId: s.inviteId })).personId, 'nN');
    await assertNoSplit([V, M, N], 'C33');
  });

  await check('C34 xabar o\'rni (takeGaveUpNotice) hodisaga bitta: bir vaqtda 3 chaqiruvdan faqat bittasi oladi; takror, boshqa sabab, queued/claiming — olmaydi', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    await giveUpCycle(s.inviteId, N);
    const iRef = db.doc(`tree_link_invites/${s.inviteId}`);
    const core = require('../tree_core').makeTreeCore({ db, admin, functions: require('firebase-functions'),
      canonicalUid: (x) => String(x || '').replace(/\D/g, ''), isUserProfileReady: () => true });
    // Шу ҳодиса учун хабар janitor'да олинган — такрор олинмайди.
    assert.strictEqual(await core.takeGaveUpNotice(iRef), false, 'takror');
    // Ўрин бўш ҳолатда (юборилмаган деб фараз қилинг) бир вақтда 3 чақирув — фақат биттаси олади.
    await iRef.set({ claimAbort: { noticeAt: admin.firestore.FieldValue.delete() } }, { merge: true });
    const got = await Promise.all([core.takeGaveUpNotice(iRef), core.takeGaveUpNotice(iRef), core.takeGaveUpNotice(iRef)]);
    assert.deepStrictEqual(got.filter(Boolean).length, 1, JSON.stringify(got));
    assert.strictEqual(await core.takeGaveUpNotice(iRef), false);
    // Бошқа сабабли бекор, автоматик навбат (`queued`), давом этаётган claim, йўқ ҳужжат — хабар ўрни берилмайди.
    const open = { claimAbort: { noticeAt: admin.firestore.FieldValue.delete() } };
    await iRef.set({ ...open, claimAbort: { ...open.claimAbort, code: 'TREE_CLAIM_SELF_CHANGED' } }, { merge: true });
    assert.strictEqual(await core.takeGaveUpNotice(iRef), false, 'boshqa sabab');
    await iRef.set({ status: 'queued', claimAbort: { code: 'TREE_CLAIM_GAVE_UP' } }, { merge: true });
    assert.strictEqual(await core.takeGaveUpNotice(iRef), false, 'queued');
    await iRef.set({ status: 'claiming', claim: { uid: N } }, { merge: true });
    assert.strictEqual(await core.takeGaveUpNotice(iRef), false, 'claiming');
    await iRef.set({ status: 'pending' }, { merge: true });
    assert.strictEqual(await core.takeGaveUpNotice(iRef), false, 'pending, lekin claim bor');
    assert.strictEqual(await core.takeGaveUpNotice(db.doc('tree_link_invites/yoq_hujjat')), false, 'hujjat yo\'q');
    assert.strictEqual((await get('tree_link_invites/yoq_hujjat')), undefined, 'yo\'q hujjat yaratilmadi');
    assert.strictEqual((await gaveUpNews(N)).length, 1, 'xabar bitta');
  });

  // ── Ёзув тўсиғи (эга 2026-12-25 «шу версияда қил») ──
  /// Оила ҳолати сурати: тугунлар (оила, ҳаволалар, эга, қулф), users, шахсий рўйхат ҳаволалари, redirect'лар, ижаралар.
  async function treeState() {
    const pick = (d, ks) => Object.fromEntries(ks.map((k) => [k, d[k] === undefined ? null : d[k]]));
    const out = {};
    for (const d of (await db.collection('tree_persons').get()).docs) {
      const x = d.data();
      out[`p/${d.id}`] = { ...pick(x, ['componentId', 'fatherId', 'motherId', 'spouseId', 'claimedBy']), lock: !!x.claimLock };
    }
    for (const u of [V, M, N, R]) out[`u/${u}`] = pick((await get(`users/${u}`)) || {}, ['treeComponentId', 'treePersonId']);
    for (const d of (await db.collectionGroup('people').get()).docs) out[`r/${d.ref.path}`] = pick(d.data(), ['fatherId', 'motherId', 'spouseId', 'isSelf']);
    for (const d of (await db.collection('tree_redirects').get()).docs) out[`rd/${d.id}`] = d.data().to;
    out.leases = (await db.collection('tree_claim_leases').get()).size;
    return out;
  }
  /// claim юраётганда (`claiming`, [when] шарти) ҳар ёзув юборилишидан ОЛДИН [onCommit](k) чақирилади (k = 1, 2, …);
  /// [onCommit] ичидаги ёзувлар тўғридан-тўғри ўтади (қайта кирмайди).
  async function withCommitHook(iRef, when, onCommit, fn) {
    const proto = admin.firestore.WriteBatch.prototype;
    const orig = proto.commit;
    let k = 0;
    let busy = false;
    proto.commit = async function commit(...a) {
      if (!busy) {
        const v = (await iRef.get()).data() || {};
        if (v.status === 'claiming' && when(v.claim || {})) {
          k += 1;
          busy = true;
          try { await onCommit(k); } finally { busy = false; }
        }
      }
      return orig.apply(this, a);
    };
    try { return await fn(); } finally { proto.commit = orig; }
  }
  const respondRaw = (p, inviteId) => fns.respondTreeLinkInvite.run({ inviteId, accept: true, phoneVerifyAware: true }, ctxOf(p));
  const codeOf = (e) => (e && e.details && e.details.code) || (e && e.message) || '';

  await check('C35 (ega 2026-12-25) oldinga yurish o\'rtasida boshqa ijrochi claim\'ni bekor qilsa — oldinga yurish to\'xtaydi va hech narsa yozmaydi: oilalar/havolalar/ijara avvalgidek, taklif pending (ortiqcha claim yo\'q), qayta claim o\'tadi', async () => {
    let stopped = 0;
    for (let nth = 1; nth <= 12; nth += 1) {
      await seed();
      const s = await send(V, { nodeId: 'nN', toPhone: N });
      const iRef = db.doc(`tree_link_invites/${s.inviteId}`);
      const before = await treeState();
      let fired = false;
      let err = null;
      try {
        await withCommitHook(iRef, (c) => !c.aborting, async (k) => {
          if (k !== nth) return;
          fired = true;
          // «Бошқа ижрочи»: janitor чегараси — claimCore'сиз тўлиқ бекор қилади (оилалар қайтади, таклиф қайта очилади).
          await iRef.set({ claimStartedAt: TS.fromMillis(Date.now() - 40 * 60000), claim: { resumeAttempts: MAX } }, { merge: true });
          await fns.treeClaimJanitor.run({});
        }, () => pump(() => run(() => respondRaw(N, s.inviteId))));
      } catch (e) { err = e; }
      const inv = await get(`tree_link_invites/${s.inviteId}`);
      if (!fired || inv.status === 'accepted') {
        // Олдинга юриш шу нуқтагача тугаган ёки T2'дан ўтган (бекор қилиб бўлмайди) — claim тўлиқ ўтган бўлиши шарт.
        assert.strictEqual(err, null, `nth ${nth}: ${codeOf(err)}`);
        assert.strictEqual(inv.status, 'accepted', `nth ${nth}`);
        await assertNoSplit([V, M, N], `C35/${nth}/accepted`);
        continue;
      }
      stopped += 1;
      assert.strictEqual(codeOf(err), 'TREE_CLAIM_IN_PROGRESS', `nth ${nth}: ${codeOf(err)}`);
      assert.deepStrictEqual([inv.status, inv.claim, (inv.claimAbort || {}).code], ['pending', undefined, 'TREE_CLAIM_GAVE_UP'], `nth ${nth}: ${JSON.stringify(inv)}`);
      assert.deepStrictEqual(await treeState(), before, `nth ${nth}: holat avvalgidek emas`);
      assert.strictEqual((await gaveUpNews(N)).length, 1, `nth ${nth}: xabar`);
      assert.strictEqual((await respond(N, { inviteId: s.inviteId })).personId, 'nN', `nth ${nth}: qayta claim`);
      await assertNoSplit([V, M, N], `C35/${nth}`);
    }
    assert.ok(stopped >= 6, `kamida 6 nuqtada to'xtatildi: ${stopped}`);
  });

  await check('C36 (ega 2026-12-25) bekor qiluvchi o\'rtasida boshqasi bekorni tugatib, yangi claim to\'liq o\'tsa — eski bekor qiluvchi to\'xtaydi: yangi claim qaytarilmaydi, oila bo\'linmaydi', async () => {
    for (const nth of [2, 3]) {
      await seed();
      const s = await send(V, { nodeId: 'nN', toPhone: N });
      const iRef = db.doc(`tree_link_invites/${s.inviteId}`);
      await crashClaim(s.inviteId, N, nth); // 2 — users кўчган; 3 — тугунлар ҳам
      await iRef.set({ claimStartedAt: TS.fromMillis(Date.now() - 40 * 60000), claim: { resumeAttempts: MAX } }, { merge: true });
      let joined = '';
      let again = null;
      await pump(() => withCommitHook(iRef, (c) => !!c.aborting, async (k) => {
        if (k !== 1) return;
        // Эски бекор қилувчининг (janitor) биринчи қайтариш ёзувидан олдин: фойдаланувчи қайта босади — бекорни тугатади
        // (хато кўради), яна босади — янги claim тўлиқ ўтади.
        try { await respondRaw(N, s.inviteId); } catch (e) { joined = codeOf(e); }
        again = await respondRaw(N, s.inviteId);
      }, () => run(() => fns.treeClaimJanitor.run({}))));
      assert.strictEqual(joined, 'TREE_CLAIM_GAVE_UP', `nth ${nth}: ${joined}`);
      assert.deepStrictEqual([again && again.status, again && again.personId], ['accepted', 'nN'], `nth ${nth}`);
      const inv = await get(`tree_link_invites/${s.inviteId}`);
      assert.strictEqual(inv.status, 'accepted', `nth ${nth}: ${JSON.stringify(inv)}`);
      assert.strictEqual((await get(`users/${N}`)).treeComponentId, 'cmp_V', `nth ${nth}: N users qaytarib yuborildi`);
      for (const id of ['nN', 'nNf', 'nNs']) assert.strictEqual((await get(`tree_persons/${id}`)).componentId, 'cmp_V', `nth ${nth}: ${id}`);
      assert.strictEqual((await get('tree_persons/nNs')).fatherId, 'nN', `nth ${nth}: nNs.fatherId`);
      assert.strictEqual((await db.collection('tree_claim_leases').get()).size, 0, `nth ${nth}: ijara`);
      await assertNoSplit([V, M, N], `C36/${nth}`);
    }
  });

  await check('C37 taklifni zararsiz boshqa yozuv yangilasa (janitor sanog\'i kabi) — oldinga yurish qayta urinib tugatadi', async () => {
    for (const nth of [1, 2, 3, 4, 6, 7, 8]) {
      await seed();
      const s = await send(V, { nodeId: 'nN', toPhone: N });
      const iRef = db.doc(`tree_link_invites/${s.inviteId}`);
      const r = await withCommitHook(iRef, (c) => !c.aborting, async (k) => {
        if (k === nth) await iRef.set({ claim: { resumeAttempts: 1 } }, { merge: true });
      }, () => pump(() => run(() => respondRaw(N, s.inviteId))));
      assert.deepStrictEqual([r.status, r.personId], ['accepted', 'nN'], `nth ${nth}`);
      const inv = await get(`tree_link_invites/${s.inviteId}`);
      assert.deepStrictEqual([inv.status, inv.claim.step], ['accepted', 6], `nth ${nth}`);
      assert.strictEqual((await db.collection('tree_claim_leases').get()).size, 0, `nth ${nth}`);
      await assertNoSplit([V, M, N], `C37/${nth}`);
    }
  });

  await check('C38 taklif tinimsiz yangilansa — cheklangan urinish, TREE_CLAIM_IN_PROGRESS (3 tilda); claim davom ettiriladi va keyin o\'tadi', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    const iRef = db.doc(`tree_link_invites/${s.inviteId}`);
    let bumps = 0;
    await expectCode(withCommitHook(iRef, (c) => !c.aborting, async () => {
      bumps += 1;
      await iRef.set({ claim: { resumeAttempts: bumps } }, { merge: true });
    }, () => run(() => respondRaw(N, s.inviteId))), 'TREE_CLAIM_IN_PROGRESS');
    assert.ok(bumps >= 2 && bumps <= 8, `urinishlar cheklangan: ${bumps}`);
    const mid = await get(`tree_link_invites/${s.inviteId}`);
    assert.deepStrictEqual([mid.status, mid.claim.uid, mid.claim.aborting], ['claiming', N, undefined], JSON.stringify(mid));
    assert.strictEqual((await get(`users/${N}`)).treeComponentId, 'cmp_N', 'hech narsa ko\'chmagan');
    assert.strictEqual((await respond(N, { inviteId: s.inviteId })).personId, 'nN');
    await assertNoSplit([V, M, N], 'C38');
  });

  await check('C39 chegaradagi gaveUp belgisi faqat hali claiming va T2 o\'tgan claim\'ga qo\'yiladi — ochiq taklifda ortiqcha claim paydo bo\'lmaydi', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    const iRef = db.doc(`tree_link_invites/${s.inviteId}`);
    await crashClaim(s.inviteId, N, 1);
    await iRef.set({ claimStartedAt: TS.fromMillis(Date.now() - 40 * 60000), claim: { resumeAttempts: MAX } }, { merge: true });
    // Janitor claim'ни ўқигандан кейин, бекор қилиш белгисидан ОЛДИН фойдаланувчи claim'ни ўзи тугатади (accepted).
    const tp = admin.firestore.Firestore.prototype;
    const origTx = tp.runTransaction;
    let n = 0;
    let done = null;
    tp.runTransaction = async function rt(...a) {
      n += 1;
      // 1 — уриниш санағи; 2 — бекор қилиш белгиси (шу транзакциядан олдин claim якунланади).
      if (n === 2) { tp.runTransaction = origTx; done = await respondRaw(N, s.inviteId); }
      return origTx.apply(this, a);
    };
    try { await pump(() => run(() => fns.treeClaimJanitor.run({}))); } finally { tp.runTransaction = origTx; }
    assert.deepStrictEqual([done && done.status, done && done.personId], ['accepted', 'nN']);
    const inv = await get(`tree_link_invites/${s.inviteId}`);
    assert.deepStrictEqual([inv.status, inv.claim.step, inv.claim.gaveUp], ['accepted', 6, undefined], JSON.stringify(inv.claim));
    assert.strictEqual((await gaveUpNews(N)).length, 0, 'muvaffaqiyatli claim\'ga «qayta bosing» xabari yo\'q');
    await assertNoSplit([V, M, N], 'C39');
  });

  /// Транзакция ҳуки: claim `claiming` ва қадам T2 (4) бўлган биринчи транзакциядан ОЛДИН [onT2] бир марта чақирилади
  /// ([onT2] ичидаги транзакциялар тўғридан-тўғри ўтади).
  async function withT2Hook(iRef, onT2, fn) {
    const proto = admin.firestore.Firestore.prototype;
    const orig = proto.runTransaction;
    let fired = false;
    let busy = false;
    proto.runTransaction = async function rt(...a) {
      if (!busy && !fired) {
        const v = (await iRef.get()).data() || {};
        if (v.status === 'claiming' && (v.claim || {}).step === 4 && !(v.claim || {}).aborting) {
          fired = true;
          busy = true;
          try { await onT2(); } finally { busy = false; }
        }
      }
      return orig.apply(this, a);
    };
    try { return await fn(); } finally { proto.runTransaction = orig; }
  }

  await check('C40 eski ijrochi yakuniy qadam (T2) oldida turganda claim bekor qilinib YANGI urinish boshlansa — eski ijrochi yangi urinishni yakunlamaydi (ko\'chirish tugamagan oila «qabul qilindi» bo\'lmaydi)', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', toPhone: N });
    const iRef = db.doc(`tree_link_invites/${s.inviteId}`);
    let fired = false;
    let err = null;
    try {
      await withT2Hook(iRef, async () => {
        fired = true;
        // Эски ижрочи T2 транзакциясини бошлашидан олдин: janitor чегараси claim'ни бекор қилади, фойдаланувчи қайта
        // босади — ЯНГИ уриниш T1'дан ўтиб, биринчи кўчириш бўлагида узилади (ҳеч нарса кўчмаган, `claiming`).
        await iRef.set({ claimStartedAt: TS.fromMillis(Date.now() - 40 * 60000), claim: { resumeAttempts: MAX } }, { merge: true });
        await fns.treeClaimJanitor.run({});
        assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).status, 'pending', 'bekor qilindi');
        await crashClaim(s.inviteId, N, 1);
      }, () => pump(() => run(() => respondRaw(N, s.inviteId))));
    } catch (e) { err = e; }
    assert.ok(fired, 'T2 nuqtasi');
    assert.strictEqual(codeOf(err), 'TREE_CLAIM_IN_PROGRESS', `eski ijrochi to'xtashi kerak edi: ${codeOf(err) || 'xato yo\'q'}`);
    const mid = await get(`tree_link_invites/${s.inviteId}`);
    assert.deepStrictEqual([mid.status, mid.claim.step, mid.claim.aborting], ['claiming', 2, undefined], JSON.stringify(mid.claim));
    assert.strictEqual((await get('tree_persons/nN')).claimedBy || null, null, 'yangi urinish hali yakunlanmagan');
    assert.strictEqual((await get(`users/${N}`)).treeComponentId, 'cmp_N');
    assert.strictEqual((await respond(N, { inviteId: s.inviteId })).personId, 'nN');
    await assertNoSplit([V, M, N], 'C40');
  });

  await check('C41 yutqazgan bekor qiluvchining oxirgi yozuvi (shaxsiy ro\'yxat havolalari) ham to\'siq ostida — yangi claim yozganini buzmaydi', async () => {
    /// Claim ҳамма ҳаволаларни ёзиб бўлгач (T2 олдида) узилади; janitor чегараси бекор қилади. [onCommit](k) — бекор
    /// қилувчининг k-ёзувидан олдин. Қайтаради: бекор қилувчи ёзувлари сони ва таклиф id.
    const scenario = async (onCommit) => {
      await seed();
      const s = await send(V, { nodeId: 'nN', toPhone: N });
      const iRef = db.doc(`tree_link_invites/${s.inviteId}`);
      let crashed = false;
      try {
        await withT2Hook(iRef, async () => { throw new Error('crash'); }, () => run(() => respondRaw(N, s.inviteId)));
      } catch (e) { crashed = e.message === 'crash'; }
      assert.ok(crashed, 'T2 oldida uzilish');
      const c = (await get(`tree_link_invites/${s.inviteId}`)).claim;
      assert.deepStrictEqual(c.personalRefs, [{ ownerUid: N, personId: 'nNs', fields: ['fatherId'] }], JSON.stringify(c.personalRefs));
      assert.strictEqual((await get(`relatives/${N}/people/nNs`)).fatherId, 'nN', 'shaxsiy havola yozilgan');
      await iRef.set({ claimStartedAt: TS.fromMillis(Date.now() - 40 * 60000), claim: { resumeAttempts: MAX } }, { merge: true });
      let total = 0;
      await pump(() => withCommitHook(iRef, (cc) => !!cc.aborting, async (k) => { total = k; await onCommit(k, s.inviteId); },
        () => run(() => fns.treeClaimJanitor.run({}))));
      return { total, inviteId: s.inviteId };
    };
    // 1) Ўлчов: аралашувсиз бекор — ёзувлар сони; ҳамма нарса (шахсий ҳавола ҳам) қайтган.
    const dry = await scenario(async () => {});
    assert.ok(dry.total >= 3, `bekor qiluvchi yozuvlari: ${dry.total}`);
    assert.strictEqual((await get(`tree_link_invites/${dry.inviteId}`)).status, 'pending');
    assert.strictEqual((await get(`relatives/${N}/people/nNs`)).fatherId, 'selfN', 'shaxsiy havola qaytgan');
    // 2) Бекор қилувчининг ОХИРГИ ёзувидан олдин: фойдаланувчи бекорни тугатади (хато), яна босади — янги claim тўлиқ ўтади.
    let joined = '';
    let again = null;
    const real = await scenario(async (k, inviteId) => {
      if (k !== dry.total) return;
      try { await respondRaw(N, inviteId); } catch (e) { joined = codeOf(e); }
      again = await respondRaw(N, inviteId);
    });
    assert.strictEqual(joined, 'TREE_CLAIM_GAVE_UP', joined);
    assert.deepStrictEqual([again && again.status, again && again.personId], ['accepted', 'nN']);
    assert.strictEqual((await get(`tree_link_invites/${real.inviteId}`)).status, 'accepted');
    assert.strictEqual((await get(`relatives/${N}/people/nNs`)).fatherId, 'nN', 'yangi claim yozgan shaxsiy havola buzildi');
    assert.strictEqual((await get('tree_persons/nNs')).fatherId, 'nN');
    await assertNoSplit([V, M, N], 'C41');
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
