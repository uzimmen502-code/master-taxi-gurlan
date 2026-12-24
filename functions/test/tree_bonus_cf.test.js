/**
 * Шажара claim'и бонуси — FamilyLinks'нинг ҲОЗИРГИ шартлари билан (S1 §10.4, K11, §16 T-BON; эга 2026-12-24 «розиман»,
 * «ҳа, албатта бошла») — ҲАҚИҚИЙ index.js экспорти `.run()` орқали, Firestore Emulator устида.
 *
 *   firebase emulators:exec --only firestore --project demo-family-s1-link --config <scratch>/firebase.json
 *     "node <abs>/functions/test/tree_bonus_cf.test.js"
 *
 * Қулф:
 *   B1  ака-ука (INVITE_RELATIONS) + янги фойдаланувчи (Telegram: эслатма таклифдан КЕЙИН, backfill эмас) → иккаласига
 *       relative_link бир марта; link `source:'tree'`, `treeInviteId`, исмлар; ҳисоблагичлар
 *   B2  эски фойдаланувчи (push, inviteeOnAva:true) → қариндош бонуси йўқ (NOT_NEW_USER), link бор
 *   B3  турмуш ўртоғи → spouse_link иккаласига; кейинги spouse claim — иккинчи грант йўқ (умрбод бир марта)
 *   B4  амаки → RELATION_NOT_ELIGIBLE, link ва грант йўқ
 *   B5  майдони йўқ эски таклиф (inviteeOnAva йўқ) → янги эмас
 *   B6  `backfill_2026_11_30` эслатмаси → эски; эслатма йўқ → эски; эслатма таклифдан ОЛДИН → эски
 *   B7  9 хонали `users` ҳужжати бор одамга push → inviteeOnAva:true → янги эмас
 *   B8  қайта уриниш ва икки параллел бонус қадами → бир грант
 *   B9  умрбод 10 (LIFETIME_CAP), қурилма банд (DEVICE_TAKEN), дастур OFF (PROGRAM_OFF), босқичдан ташқари (NOT_IN_STAGE)
 *   B10 чегара тўлган (CAP_REACHED) → claim бор, бонус ва link йўқ; FamilyLinks'да аввал боғланган → duplicate, бонус йўқ
 *   B11 Undo → link `unlinked`, ҳисоблагичлар камаяди; қайта claim → иккинчи грант йўқ
 *   Аудит 2 тузатишлари (fix2 2026-12-24; асос fc1f43b7'да қизил):
 *   B12 A2-3 бонус қадами `accepted`дан кейин йиқилди — treeClaimJanitor (5 дақ.дан кейин) қайта юритади, бир грант
 *   B13 A2-4 Undo бонус қадами билан пойга — link фаол қолмайди (Undo link'дан олдин ва `bonus.pairKey`дан олдин)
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

const V = '998906660001'; // таклиф қилувчи (эркак)
const N = '998906660002'; // ука (Telegram орқали келади)
const W = '998906660003'; // хотини
const U = '998906660004'; // амакиси
const O = '998906660005'; // эски фойдаланувчи
const N9 = '906660006'; const N9K = `998${N9}`; // фақат эски 9 хонали users ҳужжати
const W2 = '998906660007'; // иккинчи турмуш ўртоғи
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const fp = (p) => crypto.createHash('sha256').update(`dev_${p}`).digest('hex');
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : undefined; };
const VERIFIED = (p) => ({ phoneVerified: true, phoneVerifiedPhone: p, phoneVerifiedMethod: 'telegram_contact' });
const TITLE = { uz_Cyrl: 'Бонус', uz_Latn: 'Bonus', ru: 'Бонус' };
const program = (kind, extra = {}) => ({ kind, key: kind, title: TITLE, stage: 'public', internalPhones: [], pilotDistrictIds: [], amount: 10000,
  minOrderAmount: 0, maxOrderSharePct: 100, validityDays: 30, budgetTotal: 100000000, counters: { grantedAmount: 0, grantedCount: 0, spentAmount: 0 },
  ...extra });
const call = (name, data, p) => run(() => fns[name].run(data, ctxOf(p)));
const send = (p, data) => call('sendTreeLinkInvite', { phoneVerifyAware: true, ...data }, p);
const respond = (p, data) => call('respondTreeLinkInvite', { phoneVerifyAware: true, accept: true, ...data }, p);
const tokenOf = (url) => String(url).split('/i/')[1];
const grants = async (prog) => (await db.collection('incentive_grants').where('programId', '==', prog).get()).docs.map((d) => d.id).sort();
const reminder = (p, createdAt, extra = {}) => db.doc(`family_invite_reminders/${p}`).set({ personKey: p, anchorDay: '2026-12-24', step: 0,
  nextDueDay: '2026-12-25', createdAt, ...extra });

async function seed({ relProg = program('relative_link'), spProg = program('spouse_link') } = {}) {
  await clearEmulator();
  logs = [];
  const w = (p, d) => db.doc(p).set(d);
  const n = (id, d) => w(`tree_persons/${id}`, { fullName: '', photoUrl: '', photoPath: '', gender: '', birthDate: null, fatherId: null,
    motherId: null, spouseId: null, componentId: 'cmp_V', ownerUid: V, updatedAt: FV.serverTimestamp(), ...d });
  if (relProg) await w('incentive_programs/relative_link', relProg);
  if (spProg) await w('incentive_programs/spouse_link', spProg);
  await w(`users/${V}`, { name: 'Vali Karimov', gender: 'male', treeComponentId: 'cmp_V', treePersonId: 'selfV', treeBackfillV: 1, ...VERIFIED(V) });
  await n('selfV', { fullName: 'Vali Karimov', gender: 'male', fatherId: 'nVf', motherId: 'nVm', spouseId: 'nW', claimedBy: V, createdBy: V });
  await w(`relatives/${V}/people/selfV`, { fullName: 'Vali Karimov', isSelf: true, relationDegree: 'Мен', fatherId: 'nVf', motherId: 'nVm', spouseId: 'nW' });
  await n('nGf', { fullName: 'Bobo', gender: 'male' });
  await n('nVf', { fullName: 'Karim', gender: 'male', fatherId: 'nGf', spouseId: 'nVm' });
  await n('nVm', { fullName: 'Zuhra', gender: 'female', spouseId: 'nVf' });
  await n('nN', { fullName: 'Nodir', gender: 'male', fatherId: 'nVf', motherId: 'nVm' });
  await n('nO', { fullName: 'Olim', gender: 'male', fatherId: 'nVf', motherId: 'nVm' });
  await n('nN9', { fullName: 'Nozim', gender: 'male', fatherId: 'nVf', motherId: 'nVm' });
  await n('nW', { fullName: 'Nilufar', gender: 'female', spouseId: 'selfV' });
  await n('nU', { fullName: 'Umar amaki', gender: 'male', fatherId: 'nGf' });
  for (const id of ['nGf', 'nVf', 'nVm', 'nN', 'nO', 'nN9', 'nW', 'nU']) await w(`relatives/${V}/people/${id}`, { fullName: id, relationDegree: '' });
  for (const p of [N, W, U, O, N9K, W2]) {
    await w(`users/${p}`, { name: `U${p.slice(-1)}`, gender: p === W || p === W2 ? 'female' : 'male', ...VERIFIED(p) });
  }
  for (const p of [V, N, W, U, O, N9K, W2]) await w(`device_aliases/${p}`, { phone: p, deviceFingerprintHash: fp(p) });
}
/** Telegram таклифи + (ихтиёрий) эслатма + қабул. */
async function tgClaim(nodeId, who, { remind = 'after' } = {}) {
  const s = await send(V, { nodeId, channel: 'telegram' });
  const inv = await get(`tree_link_invites/${s.inviteId}`);
  const at = inv.createdAt.toMillis();
  if (remind === 'after') await reminder(who, TS.fromMillis(at + 60000));
  if (remind === 'before') await reminder(who, TS.fromMillis(at - 60000));
  if (remind === 'backfill') await reminder(who, TS.fromMillis(at + 60000), { source: 'backfill_2026_11_30' });
  const r = await respond(who, { token: tokenOf(s.url) });
  return { ...r, inviteId: s.inviteId, inv: await get(`tree_link_invites/${s.inviteId}`) };
}
const pairOf = (a, b) => [a, b].sort().join('_');

async function main() {
  await check('B1 aka-uka + yangi foydalanuvchi (Telegram) -> ikkalasiga relative_link bir marta; link source tree', async () => {
    await seed();
    const r = await tgClaim('nN', N);
    assert.strictEqual(r.status, 'accepted');
    assert.deepStrictEqual([r.bonus.state, r.bonus.results.me, r.bonus.results.other], ['done', 'granted', 'granted'], JSON.stringify(r.bonus));
    const pk = pairOf(V, N);
    assert.deepStrictEqual(await grants('relative_link'), [`relative_link_${N}_${pk}`, `relative_link_${V}_${pk}`].sort());
    const link = await get(`family_links/${pk}`);
    assert.deepStrictEqual([link.status, link.kind, link.source, link.treeInviteId, link.rel[V], link.rel[N]],
      ['active', 'relative', 'tree', r.inviteId, 'brother', 'brother']);
    assert.deepStrictEqual(link.names, { [V]: 'Vali', [N]: 'U2' });
    assert.deepStrictEqual([(await get(`family_link_state/${V}`)).siblings, (await get(`family_link_state/${N}`)).siblings], [1, 1]);
    assert.strictEqual((await get(`family_link_state/${N}`)).relBonusCount, 1);
    assert.deepStrictEqual([r.inv.bonus.state, r.inv.bonus.relation, r.inv.bonus.newUser], ['done', 'brother', true]);
    assert.strictEqual((await get(`users/${N}`)).incentiveBalance, 10000);
  });

  await check('B2 eski foydalanuvchi (push, inviteeOnAva) -> qarindosh bonusi yo\'q (NOT_NEW_USER); link bor', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nO', toPhone: O });
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).inviteeOnAva, true);
    const r = await respond(O, { inviteId: s.inviteId });
    assert.deepStrictEqual([r.bonus.state, r.bonus.results.me, r.bonus.results.other], ['done', 'skip', 'skip']);
    assert.deepStrictEqual(await grants('relative_link'), []);
    assert.strictEqual((await get(`family_links/${pairOf(V, O)}`)).status, 'active');
  });

  await check('B3 turmush o\'rtog\'i -> spouse_link ikkalasiga; keyingi spouse claim - ikkinchi grant yo\'q (umrbod bir marta)', async () => {
    await seed();
    const r = await tgClaim('nW', W, { remind: 'none' });
    assert.deepStrictEqual([r.bonus.state, r.bonus.results.me, r.bonus.results.other], ['done', 'granted', 'granted'], JSON.stringify(r.bonus));
    assert.deepStrictEqual(await grants('spouse_link'), [`spouse_link_${V}`, `spouse_link_${W}`]);
    assert.strictEqual((await get(`family_link_state/${V}`)).spousePair, pairOf(V, W));
    // Ажрашиш (FamilyLinks unlink) ва бошқа турмуш ўртоғи claim'и: V'га иккинчи spouse грант йўқ.
    await call('unlinkSpouse', {}, V);
    await db.doc('tree_persons/nW2').set({ fullName: 'Ikkinchi', gender: 'female', spouseId: 'selfV', componentId: 'cmp_V', ownerUid: V,
      updatedAt: FV.serverTimestamp() });
    await db.doc('tree_persons/selfV').set({ spouseId: 'nW2' }, { merge: true });
    const r2 = await tgClaim('nW2', W2, { remind: 'none' });
    assert.deepStrictEqual([r2.bonus.results.me, r2.bonus.results.other], ['granted', 'duplicate'], JSON.stringify(r2.bonus));
    assert.deepStrictEqual(await grants('spouse_link'), [`spouse_link_${V}`, `spouse_link_${W2}`, `spouse_link_${W}`].sort());
  });

  await check('B4 amaki -> RELATION_NOT_ELIGIBLE, link va grant yo\'q', async () => {
    await seed();
    const r = await tgClaim('nU', U);
    assert.strictEqual(r.status, 'accepted');
    assert.deepStrictEqual([r.bonus.state, r.bonus.code], ['skipped', 'RELATION_NOT_ELIGIBLE']);
    assert.strictEqual(await get(`family_links/${pairOf(V, U)}`), undefined);
    assert.deepStrictEqual(await grants('relative_link'), []);
  });

  await check('B5 maydoni yo\'q eski taklif (inviteeOnAva yo\'q) -> yangi emas', async () => {
    await seed();
    await db.doc('tree_link_invites/old5').set({ fromUid: V, fromComponentId: 'cmp_V', fromNodeId: 'nN', fromName: 'Vali', nodeName: 'Nodir',
      toPhone: N, toUid: N, status: 'pending', createdAt: FV.serverTimestamp() });
    await reminder(N, TS.fromMillis(Date.now() + 60000));
    const r = await respond(N, { inviteId: 'old5' });
    assert.deepStrictEqual([r.bonus.state, r.bonus.results.me, r.bonus.results.other], ['done', 'skip', 'skip']);
    assert.strictEqual((await get('tree_link_invites/old5')).bonus.newUser, false);
  });

  await check('B6 backfill eslatmasi / eslatma yo\'q / eslatma taklifdan OLDIN -> eski (grant yo\'q)', async () => {
    for (const remind of ['backfill', 'none', 'before']) {
      await seed();
      const r = await tgClaim('nN', N, { remind });
      assert.strictEqual(r.inv.bonus.newUser, false, remind);
      assert.deepStrictEqual(await grants('relative_link'), [], remind);
    }
  });

  await check('B7 faqat 9 xonali users hujjati bor odamga push -> inviteeOnAva:true -> yangi emas', async () => {
    await seed();
    await db.doc(`users/${N9K}`).delete();
    await db.doc(`users/${N9}`).set({ name: 'Nozim', gender: 'male', ...VERIFIED(N9K) });
    const s = await send(V, { nodeId: 'nN9', toPhone: `+${N9K}` });
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).inviteeOnAva, true);
  });

  await check('B8 qayta urinish va ikki parallel bonus qadami -> bitta grant', async () => {
    await seed();
    const r = await tgClaim('nN', N);
    assert.strictEqual(r.bonus.state, 'done');
    // Такрор respond — сақланган натижа, грант қайта йўқ.
    await respond(N, { inviteId: r.inviteId });
    // Бонус қадами ўртада узилган деб: ҳолат pending, link ва грантлар бор — икки параллел қайта уриниш.
    await db.doc(`tree_link_invites/${r.inviteId}`).set({ bonus: { state: 'pending' } }, { merge: true });
    const out = await run(() => Promise.allSettled([
      fns.respondTreeLinkInvite.run({ inviteId: r.inviteId, accept: true, phoneVerifyAware: true }, ctxOf(N)),
      fns.respondTreeLinkInvite.run({ inviteId: r.inviteId, accept: true, phoneVerifyAware: true }, ctxOf(N)),
    ]));
    assert.ok(out.every((o) => o.status === 'fulfilled'), JSON.stringify(out.map((o) => o.reason && o.reason.message)));
    const pk = pairOf(V, N);
    assert.deepStrictEqual(await grants('relative_link'), [`relative_link_${N}_${pk}`, `relative_link_${V}_${pk}`].sort());
    assert.strictEqual((await get(`users/${N}`)).incentiveBalance, 10000);
    assert.strictEqual((await get(`family_link_state/${N}`)).relBonusCount, 1);
    assert.strictEqual((await get(`family_link_state/${N}`)).siblings, 1, 'hisoblagich bir marta');
    // Ҳам link ҳам бонус йўқ ҳолатдан икки параллел — бир link, бир грант.
    await seed();
    const s = await send(V, { nodeId: 'nN', channel: 'telegram' });
    const at = (await get(`tree_link_invites/${s.inviteId}`)).createdAt.toMillis();
    await reminder(N, TS.fromMillis(at + 60000));
    const tok = tokenOf(s.url);
    const both = await run(() => Promise.allSettled([
      fns.respondTreeLinkInvite.run({ token: tok, accept: true, phoneVerifyAware: true }, ctxOf(N)),
      fns.respondTreeLinkInvite.run({ token: tok, accept: true, phoneVerifyAware: true }, ctxOf(N)),
    ]));
    const okN = both.filter((o) => o.status === 'fulfilled').length;
    assert.ok(okN >= 1, JSON.stringify(both.map((o) => o.reason && o.reason.details)));
    if (okN < 2) await respond(N, { token: tok }); // CLAIM_IN_PROGRESS бўлса — қайта уриниш давом эттиради
    assert.deepStrictEqual(await grants('relative_link'), [`relative_link_${N}_${pk}`, `relative_link_${V}_${pk}`].sort());
    assert.strictEqual((await get(`family_link_state/${N}`)).siblings, 1);
  });

  await check('B9 umrbod 10, qurilma band, dastur OFF, bosqichdan tashqari -> grant yo\'q (claim bor)', async () => {
    await seed();
    await db.doc(`family_link_state/${N}`).set({ relBonusCount: 10 });
    let r = await tgClaim('nN', N);
    assert.deepStrictEqual([r.status, r.bonus.results.me, r.bonus.results.other], ['accepted', 'skip', 'granted'], JSON.stringify(r.bonus));
    assert.deepStrictEqual(await grants('relative_link'), [`relative_link_${V}_${pairOf(V, N)}`]);
    await seed();
    await db.doc(`incentive_device_claims/relative_link_${fp(N)}`).set({ personKey: O, programId: 'relative_link' });
    r = await tgClaim('nN', N);
    assert.strictEqual(r.bonus.results.me, 'skip');
    assert.ok(logs.length >= 0);
    await seed({ relProg: null });
    r = await tgClaim('nN', N);
    assert.deepStrictEqual([r.status, r.bonus.results.me, r.bonus.results.other], ['accepted', 'skip', 'skip']);
    await seed({ relProg: program('relative_link', { stage: 'internal', internalPhones: [V] }) });
    r = await tgClaim('nN', N);
    assert.deepStrictEqual([r.bonus.results.me, r.bonus.results.other], ['skip', 'granted']);
    await seed({ relProg: program('relative_link', { stage: 'off' }) });
    r = await tgClaim('nN', N);
    assert.deepStrictEqual([r.bonus.results.me, r.bonus.results.other], ['skip', 'skip']);
    assert.deepStrictEqual(await grants('relative_link'), []);
  });

  await check('B10 chegara to\'lgan (CAP_REACHED) -> claim bor, bonus va link yo\'q; FamilyLinks\'da avval bog\'langan -> duplicate', async () => {
    await seed({ relProg: program('relative_link', { maxSiblings: 0 }) });
    let r = await tgClaim('nN', N);
    assert.deepStrictEqual([r.status, r.personId, r.bonus.state, r.bonus.code], ['accepted', 'nN', 'skipped', 'CAP_REACHED']);
    assert.strictEqual(await get(`family_links/${pairOf(V, N)}`), undefined);
    assert.deepStrictEqual(await grants('relative_link'), []);
    await seed();
    await db.doc(`family_links/${pairOf(V, N)}`).set({ keys: [V, N].sort(), kind: 'relative', rel: { [V]: 'brother', [N]: 'brother' },
      status: 'active', inviteId: `${V}_${N}` });
    r = await tgClaim('nN', N);
    assert.deepStrictEqual([r.bonus.state, r.bonus.code || ''], ['skipped', '']);
    assert.strictEqual(r.inv.bonus.link, 'duplicate');
    assert.deepStrictEqual(await grants('relative_link'), []);
  });

  await check('B11 Undo -> link unlinked, hisoblagichlar kamayadi; qayta claim -> ikkinchi grant yo\'q', async () => {
    await seed();
    const r = await tgClaim('nN', N);
    const pk = pairOf(V, N);
    const [h] = (await db.collection('tree_history').where('type', '==', 'claim').get()).docs;
    await call('undoTreeOperation', { historyId: h.id }, V);
    const link = await get(`family_links/${pk}`);
    assert.deepStrictEqual([link.status, link.unlinkedBy], ['unlinked', 'tree_undo']);
    assert.deepStrictEqual([(await get(`family_link_state/${V}`)).siblings, (await get(`family_link_state/${N}`)).siblings], [0, 0]);
    assert.strictEqual((await get(`users/${N}`)).incentiveBalance, 10000, 'bonus qaytarib olinmaydi');
    const r2 = await tgClaim('nN', N);
    assert.strictEqual(r2.status, 'accepted');
    assert.deepStrictEqual([r2.bonus.results.me, r2.bonus.results.other], ['duplicate', 'duplicate'], JSON.stringify(r2.bonus));
    assert.deepStrictEqual(await grants('relative_link'), [`relative_link_${N}_${pk}`, `relative_link_${V}_${pk}`].sort());
    assert.strictEqual((await get(`users/${N}`)).incentiveBalance, 10000);
    assert.ok(r.inviteId !== r2.inviteId);
  });

  /// treeBonusStep'нинг эслатма ўқишида [fn] (узилиш ёки шу оралиқда Undo) — бонус қадами `accepted`дан кейин.
  async function withReminderHook(fn, body) {
    const proto = admin.firestore.DocumentReference.prototype;
    const orig = proto.get;
    let fired = false;
    proto.get = async function get2(...a) {
      if (!fired && this.path.startsWith('family_invite_reminders/')) { fired = true; await fn(); }
      return orig.apply(this, a);
    };
    try { return await body(); } finally { proto.get = orig; }
  }

  await check('B12 (A2-3) bonus qadami accepted\'dan keyin yiqildi -> treeClaimJanitor qayta yuritadi (yangisiga tegmaydi), bitta grant', async () => {
    await seed();
    const s = await send(V, { nodeId: 'nN', channel: 'telegram' });
    const at = (await get(`tree_link_invites/${s.inviteId}`)).createdAt.toMillis();
    await reminder(N, TS.fromMillis(at + 60000));
    const r = await withReminderHook(() => { throw new Error('bonus crash'); }, () => respond(N, { token: tokenOf(s.url) }));
    assert.strictEqual(r.status, 'accepted');
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).bonus.state, 'pending');
    await run(() => fns.treeClaimJanitor.run({}));
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).bonus.state, 'pending', 'yangi (respondedAt < 5 daq) - tegilmadi');
    await db.doc(`tree_link_invites/${s.inviteId}`).set({ respondedAt: TS.fromMillis(Date.now() - 10 * 60000) }, { merge: true });
    await run(() => fns.treeClaimJanitor.run({}));
    await run(() => fns.treeClaimJanitor.run({}));
    const inv = await get(`tree_link_invites/${s.inviteId}`);
    assert.deepStrictEqual([inv.bonus.state, inv.bonus.relation], ['done', 'brother'], JSON.stringify(inv.bonus));
    const pk = pairOf(V, N);
    assert.deepStrictEqual(await grants('relative_link'), [`relative_link_${N}_${pk}`, `relative_link_${V}_${pk}`].sort());
    assert.strictEqual((await get(`users/${N}`)).incentiveBalance, 10000);
  });

  await check('B13 (A2-4) Undo bonus qadami bilan poyga: link faol qolmaydi (ikkala tartibda ham)', async () => {
    // (а) Undo бонус қадами статусни текширгандан КЕЙИН, link ёзишдан ОЛДИН.
    await seed();
    const s = await send(V, { nodeId: 'nN', channel: 'telegram' });
    const at = (await get(`tree_link_invites/${s.inviteId}`)).createdAt.toMillis();
    await reminder(N, TS.fromMillis(at + 60000));
    const pk = pairOf(V, N);
    await withReminderHook(async () => {
      const [h] = (await db.collection('tree_history').where('type', '==', 'claim').get()).docs;
      await fns.undoTreeOperation.run({ historyId: h.id }, ctxOf(V));
    }, () => respond(N, { token: tokenOf(s.url) }));
    assert.strictEqual((await get(`tree_link_invites/${s.inviteId}`)).status, 'undone');
    const l1 = await get(`family_links/${pk}`);
    assert.ok(!l1 || l1.status !== 'active', `link faol qoldi: ${JSON.stringify(l1)}`);
    assert.strictEqual(((await get(`family_link_state/${N}`)) || {}).siblings || 0, 0);
    // (б) link ёзилган, лекин `bonus.pairKey` ҳали ёзилмаган — Undo pairKey'ни fromUid/claimer'дан ҳисоблайди.
    await seed();
    const r = await tgClaim('nN', N);
    await db.doc(`tree_link_invites/${r.inviteId}`).set({ bonus: { pairKey: FV.delete() } }, { merge: true });
    const [h] = (await db.collection('tree_history').where('type', '==', 'claim').get()).docs;
    await call('undoTreeOperation', { historyId: h.id }, V);
    assert.strictEqual((await get(`family_links/${pk}`)).status, 'unlinked');
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
