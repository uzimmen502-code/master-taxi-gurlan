/**
 * «AVA оилавий бонус» — шажара «Ҳа, бу менман» йўли ЯНГИ двигател билан (эга 2026-12-24 D2/D3, SPEC §3.2, §14а) —
 * ҲАҚИҚИЙ index.js экспорти `.run()` орқали, Firestore Emulator устида. Конфиг йўқ/off ҳолати — tree_bonus_cf (эски двигател).
 *
 *   firebase emulators:exec --only firestore --project demo-family-bonus-tree --config <scratch>/firebase.json
 *     "node <abs>/functions/test/tree_family_bonus_cf.test.js"
 *
 * Қулф:
 *   F1  ака-ука — иккала томонга 10 000 (ordinal 1, configVersion, programId ava_family_bonus); эски фойдаланувчи (push,
 *       inviteeOnAva:true) ҳам олади — ким олдин рўйхатдан ўтгани аҳамиятсиз; ўзаро
 *   F2  бобо (2-қадам): V учун grandfather, G учун grandson; иккаласига
 *   F3  поғона 5 → 6: олдинги 4 та қариндош бонуси санаққа қўшилади (Q7) → 10 000, кейин 5 000
 *   F4  параллел икки тасдиқ (FamilyLinks йўли; relBonusCount 4) → V'га {10 000, 5 000}, иккинчи 10 000 йўқ
 *   F5  бир томон 60 ёш → ИККАЛАСИГА йўқ (AGE_OUT_OF_RANGE); 17 ёш (бугун) → ✔
 *   F6  туғилган санаси йўқ → waiting (AGE_UNKNOWN, 30 кун); сана киритилгач (onUserProfileReady) → иккаласига
 *   F7  жуфтликка бир марта: эски relative_link гранти бор жуфтлик → duplicate; spouse_link шу жуфтга → duplicate
 *   F8  тўхтатиш (grantsPaused) → GRANTS_PAUSED, иккаласига йўқ; амаки — RELATION_NOT_ELIGIBLE
 *   F9  муддати ўтган waiting → WAIT_EXPIRED (берилмайди)
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:19570';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-family-bonus-tree';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const crypto = require('crypto');
const fns = require('../index.js');
const admin = require('firebase-admin');
const fb = require('../family_bonus');

const db = admin.firestore();
const TS = admin.firestore.Timestamp;
const FV = admin.firestore.FieldValue;
const DAY = 86400000;

const results = [];
let logs = [];
const check = async (name, fn) => {
  try { await fn(); results.push(true); console.log(`PASS - ${name}`); } catch (e) {
    results.push(false); console.log(`FAIL - ${name} :: ${e && e.stack ? e.stack.split('\n').slice(0, 5).join(' | ') : e}`);
    if (process.env.FB_DEBUG) console.log(logs.slice(-15).join('\n'));
  }
};
async function clearEmulator() {
  const res = await fetch(`http://${process.env.FIRESTORE_EMULATOR_HOST}/emulator/v1/projects/${process.env.GCLOUD_PROJECT}/databases/(default)/documents`, { method: 'DELETE' });
  if (!res.ok) throw new Error(`emulator clear: HTTP ${res.status}`);
}
async function run(fn) {
  const orig = { log: console.log, warn: console.warn, error: console.error };
  const grab = (...a) => { logs.push(a.map((x) => (typeof x === 'string' ? x : JSON.stringify(x))).join(' ')); };
  console.log = grab; console.warn = grab; console.error = grab;
  try { return await fn(); } finally { Object.assign(console, orig); }
}

const V = '998906670001'; // таклиф қилувчи (эркак)
const N = '998906670002'; // ука
const W = '998906670003'; // хотини
const U = '998906670004'; // амакиси
const O = '998906670005'; // ука (эски фойдаланувчи)
const G = '998906670006'; // бобо (V'нинг отасининг отаси)
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const fp = (p) => crypto.createHash('sha256').update(`dev_${p}`).digest('hex');
const get = async (p) => { const s = await db.doc(p).get(); return s.exists ? s.data() : undefined; };
const VERIFIED = (p) => ({ phoneVerified: true, phoneVerifiedPhone: p, phoneVerifiedMethod: 'telegram_contact' });
function birthYearsAgo(years, dayShift = 0) {
  const d = new Date(Date.now() + 5 * 3600000);
  return new Date(Date.UTC(d.getUTCFullYear() - years, d.getUTCMonth(), d.getUTCDate() + dayShift)).toISOString().slice(0, 10);
}
const call = (name, data, p) => run(() => fns[name].run(data, ctxOf(p)));
const send = (p, data) => call('sendTreeLinkInvite', { phoneVerifyAware: true, ...data }, p);
const respond = (p, data) => call('respondTreeLinkInvite', { phoneVerifyAware: true, accept: true, ...data }, p);
const tokenOf = (url) => String(url).split('/i/')[1];
const pairOf = (a, b) => [a, b].sort().join('_');
const relGrant = (k, a, b) => get(`incentive_grants/relative_link_${k}_${pairOf(a, b)}`);

function storedConfig(over = {}) {
  const c = fb.defaultConfig(Date.now());
  const { registration, ...rest } = c;
  return {
    ...rest, stage: 'public', registration: { enabled: true, amount: registration.amount, registeredSince: TS.fromMillis(Date.now() - DAY) },
    kind: fb.CONFIG_ID, key: fb.CONFIG_ID, version: 7, grantsPaused: false, counters: { grantedAmount: 0, grantedCount: 0 }, ...over,
  };
}

async function seed({ cfg = storedConfig() } = {}) {
  await clearEmulator();
  logs = [];
  const w = (p, d) => db.doc(p).set(d);
  const n = (id, d) => w(`tree_persons/${id}`, { fullName: '', photoUrl: '', photoPath: '', gender: '', birthDate: null, fatherId: null,
    motherId: null, spouseId: null, componentId: 'cmp_V', ownerUid: V, updatedAt: FV.serverTimestamp(), ...d });
  if (cfg) await w(`incentive_programs/${fb.CONFIG_ID}`, cfg);
  await w(`users/${V}`, { name: 'Vali Karimov', gender: 'male', birthDate: birthYearsAgo(35), treeComponentId: 'cmp_V', treePersonId: 'selfV', treeBackfillV: 1, ...VERIFIED(V) });
  await n('selfV', { fullName: 'Vali Karimov', gender: 'male', fatherId: 'nVf', motherId: 'nVm', spouseId: 'nW', claimedBy: V, createdBy: V });
  await w(`relatives/${V}/people/selfV`, { fullName: 'Vali Karimov', isSelf: true, relationDegree: 'Мен', fatherId: 'nVf', motherId: 'nVm', spouseId: 'nW' });
  await n('nGf', { fullName: 'Bobo', gender: 'male' });
  await n('nVf', { fullName: 'Karim', gender: 'male', fatherId: 'nGf', spouseId: 'nVm' });
  await n('nVm', { fullName: 'Zuhra', gender: 'female', spouseId: 'nVf' });
  await n('nN', { fullName: 'Nodir', gender: 'male', fatherId: 'nVf', motherId: 'nVm' });
  await n('nO', { fullName: 'Olim', gender: 'male', fatherId: 'nVf', motherId: 'nVm' });
  await n('nW', { fullName: 'Nilufar', gender: 'female', spouseId: 'selfV' });
  await n('nU', { fullName: 'Umar amaki', gender: 'male', fatherId: 'nGf' });
  for (const id of ['nGf', 'nVf', 'nVm', 'nN', 'nO', 'nW', 'nU']) await w(`relatives/${V}/people/${id}`, { fullName: id, relationDegree: '' });
  for (const p of [N, W, U, O, G]) {
    await w(`users/${p}`, { name: `U${p.slice(-1)}`, gender: p === W ? 'female' : 'male', birthDate: birthYearsAgo(p === G ? 58 : 30), ...VERIFIED(p) });
  }
  for (const p of [V, N, W, U, O, G]) await w(`device_aliases/${p}`, { phone: p, deviceFingerprintHash: fp(p) });
}
async function tgClaim(nodeId, who) {
  const s = await send(V, { nodeId, channel: 'telegram' });
  const r = await respond(who, { token: tokenOf(s.url) });
  return { ...r, inviteId: s.inviteId, inv: await get(`tree_link_invites/${s.inviteId}`) };
}
async function profileWrite(id, patch) {
  const ref = db.doc(`users/${id}`);
  const before = await ref.get();
  await ref.set(patch, { merge: true });
  const after = await ref.get();
  await run(() => fns.onUserProfileReady.run({ before, after }, { params: { uid: id } }));
}

async function main() {
  await check('F1 aka-uka: ikkalasiga 10 000 (ordinal 1, configVersion 7); eski foydalanuvchi (push) ham oladi', async () => {
    await seed();
    const r = await tgClaim('nN', N);
    assert.deepStrictEqual([r.bonus.state, r.bonus.results.me, r.bonus.results.other], ['done', 'granted', 'granted'], JSON.stringify(r.bonus));
    const g = await relGrant(N, V, N);
    assert.deepStrictEqual([g.programId, g.bonusKind, g.amount, g.ordinal, g.configVersion, g.relation, g.buckets],
      [fb.CONFIG_ID, 'relative', 10000, 1, 7, 'brother', { supermarket: 10000 }]);
    assert.strictEqual((await relGrant(V, V, N)).amount, 10000);
    const s = await send(V, { nodeId: 'nO', toPhone: O });
    const r2 = await respond(O, { inviteId: s.inviteId });
    assert.deepStrictEqual([r2.bonus.results.me, r2.bonus.results.other], ['granted', 'granted'], JSON.stringify(r2.bonus));
    assert.strictEqual((await relGrant(V, V, O)).ordinal, 2);
    assert.strictEqual((await fb.readFamilyBonusCounters(db)).relative.grantedAmount, 40000);
    assert.strictEqual(((await get(`incentive_programs/${fb.CONFIG_ID}`)).counters || {}).relative, undefined, 'M2: конфигга ёзилмайди');
  });
  await check('F2 bobo (2-qadam): V uchun grandfather, G uchun grandson — ikkalasiga', async () => {
    await seed();
    await db.doc(`users/${V}`).set({ birthDate: birthYearsAgo(26) }, { merge: true }); // M3: бобо (58) ≥30 ёш катта
    const r = await tgClaim('nGf', G);
    assert.deepStrictEqual([r.inv.bonus.relation, r.bonus.results.me, r.bonus.results.other], ['grandfather', 'granted', 'granted'], JSON.stringify(r.bonus));
    const link = await get(`family_links/${pairOf(V, G)}`);
    assert.deepStrictEqual([link.rel[V], link.rel[G]], ['grandfather', 'grandson']);
    assert.deepStrictEqual([(await get(`family_link_state/${V}`)).grandparents, (await get(`family_link_state/${G}`)).grandchildren], [1, 1]);
    assert.strictEqual((await relGrant(G, V, G)).relation, 'grandson');
  });
  await check('F3 pog\'ona 5 -> 6: oldingi 4 ta sanaladi (Q7) -> 10 000, keyin 5 000', async () => {
    await seed();
    await db.doc(`family_link_state/${V}`).set({ relBonusCount: 4 });
    await tgClaim('nN', N);
    await tgClaim('nO', O);
    assert.deepStrictEqual([(await relGrant(V, V, N)).amount, (await relGrant(V, V, O)).amount], [10000, 5000]);
    assert.deepStrictEqual([(await relGrant(V, V, N)).ordinal, (await relGrant(V, V, O)).ordinal], [5, 6]);
    assert.strictEqual((await get(`family_link_state/${V}`)).relBonusCount, 6);
    assert.strictEqual((await relGrant(O, V, O)).amount, 10000, 'O uchun birinchi');
  });
  await check('F4 parallel ikki tasdiq (FamilyLinks, relBonusCount 4) -> V ga {10 000, 5 000}, ikkinchi 10 000 yo\'q', async () => {
    // Шажарада бир оиланинг claim'лари ижара билан кетма-кет (tree_claim) — параллел грант пойгаси FamilyLinks йўлида.
    await seed();
    await db.doc(`family_link_state/${V}`).set({ relBonusCount: 4 });
    const iN = await call('inviteRelative', { phone: `+${N}`, relation: 'brother', name: 'Nodir' }, V);
    const iO = await call('inviteRelative', { phone: `+${O}`, relation: 'brother', name: 'Olim' }, V);
    const raw = (who, inviteId) => fns.respondRelativeInvite.run({ inviteId, accept: true }, ctxOf(who));
    const rs = await run(() => Promise.all([raw(N, iN.inviteId), raw(O, iO.inviteId)]));
    assert.deepStrictEqual(rs.map((x) => x.bonus), ['granted', 'granted']);
    const am = [(await relGrant(V, V, N)).amount, (await relGrant(V, V, O)).amount].sort();
    assert.deepStrictEqual(am, [10000, 5000].sort());
    assert.strictEqual((await get(`users/${V}`)).incentiveBalance, 15000);
    assert.strictEqual((await get(`family_link_state/${V}`)).relBonusCount, 6);
  });
  await check('F5 bir tomon 60 yosh -> ikkalasiga yo\'q; 17 yosh bugun -> bor', async () => {
    await seed();
    await db.doc(`users/${N}`).set({ birthDate: birthYearsAgo(60) }, { merge: true });
    const r = await tgClaim('nN', N);
    assert.deepStrictEqual([r.bonus.state, r.bonus.results.me, r.bonus.results.other, r.inv.bonus.results.me], ['done', 'skip', 'skip', 'skip']);
    assert.strictEqual(await relGrant(V, V, N), undefined);
    assert.ok(logs.some((l) => l.includes('AGE_OUT_OF_RANGE')));
    await db.doc(`users/${O}`).set({ birthDate: birthYearsAgo(17) }, { merge: true });
    const r2 = await tgClaim('nO', O);
    assert.deepStrictEqual([r2.bonus.results.me, r2.bonus.results.other], ['granted', 'granted']);
  });
  await check('F6 tug\'ilgan sana yo\'q -> waiting (30 kun); sana kiritilgach -> ikkalasiga', async () => {
    await seed();
    await db.doc(`users/${N}`).update({ birthDate: FV.delete() });
    const r = await tgClaim('nN', N);
    assert.deepStrictEqual([r.bonus.state, r.inv.bonus.state, r.inv.bonus.code], ['waiting', 'waiting', 'AGE_UNKNOWN'], JSON.stringify(r.inv.bonus));
    assert.ok(Math.abs(r.inv.bonus.until.toMillis() - (Date.now() + 30 * DAY)) < 120000);
    assert.strictEqual((await get(`family_links/${pairOf(V, N)}`)).status, 'active');
    await profileWrite(N, { birthDate: birthYearsAgo(25) });
    const inv = await get(`tree_link_invites/${r.inviteId}`);
    assert.deepStrictEqual([inv.bonus.state, inv.bonus.results.me, inv.bonus.results.other], ['done', 'granted', 'granted'], JSON.stringify(inv.bonus));
    assert.strictEqual((await relGrant(V, V, N)).amount, 10000);
  });
  await check('F7 juftlikka bir marta: eski relative_link granti -> duplicate; spouse_link shu juftga -> duplicate', async () => {
    await seed();
    await db.doc(`incentive_grants/relative_link_${V}_${pairOf(V, N)}`).set({ uid: V, programId: 'relative_link', amount: 10000, status: 'spent' });
    const r = await tgClaim('nN', N);
    assert.deepStrictEqual([r.bonus.results.me, r.bonus.results.other], ['granted', 'duplicate']);
    await db.doc(`incentive_grants/spouse_link_${W}`).set({ uid: W, programId: 'spouse_link', amount: 10000, status: 'active', pairKey: pairOf(V, W) });
    const r2 = await tgClaim('nW', W);
    assert.deepStrictEqual([r2.bonus.results.me, r2.bonus.results.other], ['duplicate', 'granted'], JSON.stringify(r2.bonus));
    // қайта уриниш (janitor) — иккинчи грант йўқ
    await db.doc(`tree_link_invites/${r.inviteId}`).set({ bonus: { state: 'pending' }, respondedAt: TS.fromMillis(Date.now() - 10 * 60000) }, { merge: true });
    await run(() => fns.treeClaimJanitor.run({}));
    assert.strictEqual((await db.collection('incentive_ledger').where('grantId', '==', `relative_link_${N}_${pairOf(V, N)}`).get()).size, 1);
  });
  await check('F8 to\'xtatish -> GRANTS_PAUSED (ikkalasiga yo\'q); amaki -> RELATION_NOT_ELIGIBLE', async () => {
    await seed({ cfg: storedConfig({ grantsPaused: true }) });
    const r = await tgClaim('nN', N);
    assert.deepStrictEqual([r.bonus.results.me, r.bonus.results.other], ['skip', 'skip']);
    assert.ok(logs.some((l) => l.includes('GRANTS_PAUSED')));
    await seed();
    const r2 = await tgClaim('nU', U);
    assert.deepStrictEqual([r2.bonus.state, r2.bonus.code], ['skipped', 'RELATION_NOT_ELIGIBLE']);
  });
  await check('F9 muddati o\'tgan waiting -> WAIT_EXPIRED', async () => {
    await seed();
    await db.doc(`users/${N}`).update({ birthDate: FV.delete() });
    const r = await tgClaim('nN', N);
    await db.doc(`tree_link_invites/${r.inviteId}`).set({ bonus: { until: TS.fromMillis(Date.now() - 1000) } }, { merge: true });
    await profileWrite(N, { birthDate: birthYearsAgo(25) });
    const inv = await get(`tree_link_invites/${r.inviteId}`);
    assert.deepStrictEqual([inv.bonus.state, inv.bonus.code], ['skipped', 'WAIT_EXPIRED']);
    assert.strictEqual(await relGrant(V, V, N), undefined);
  });

  // M3 (эга 2026-12-25): ота/она ≥15 ёш, бобо/буви ≥30 ёш катта (жуфтликнинг иккала йўналиши); акс ҳолда бонус йўқ,
  // боғланиш қолади. Ака-ука/турмуш ўртоғи — ўзгармайди.
  await check('F10 M3 bobo 29 yosh 364 kun katta -> ikkalasiga yo\'q (AGE_GAP_IMPLAUSIBLE), link qoladi; 30 yosh -> bor', async () => {
    await seed();
    await db.doc(`users/${V}`).set({ birthDate: birthYearsAgo(28, -1) }, { merge: true }); // G (58) V туғилганда 29 ёш 364 кунлик эди
    const r = await tgClaim('nGf', G); // G: 58 → фарқ 29 йил 364 кун
    assert.deepStrictEqual([r.bonus.state, r.bonus.results.me, r.bonus.results.other], ['done', 'skip', 'skip'], JSON.stringify(r.bonus));
    assert.strictEqual(await relGrant(G, V, G), undefined);
    assert.ok(logs.some((l) => l.includes('AGE_GAP_IMPLAUSIBLE')), 'лог коди');
    assert.strictEqual((await get(`family_links/${pairOf(V, G)}`)).status, 'active', 'боғланиш қолади');
    await seed();
    await db.doc(`users/${V}`).set({ birthDate: birthYearsAgo(28) }, { merge: true }); // фарқ роппа-роса 30
    const r2 = await tgClaim('nGf', G);
    assert.deepStrictEqual([r2.bonus.results.me, r2.bonus.results.other], ['granted', 'granted'], JSON.stringify(r2.bonus));
  });
  await check('F11 M3 ota 14 yosh katta -> yo\'q (link qoladi); 15 -> bor; aka-uka yosh farqi tekshirilmaydi', async () => {
    const F = '998906670007';
    const seedF = async (fatherYears) => {
      await seed();
      await db.doc(`users/${V}`).set({ birthDate: birthYearsAgo(25) }, { merge: true });
      await db.doc(`users/${F}`).set({ name: 'Karim', gender: 'male', birthDate: birthYearsAgo(fatherYears), ...VERIFIED(F) });
      await db.doc(`device_aliases/${F}`).set({ phone: F, deviceFingerprintHash: fp(F) });
    };
    await seedF(39);
    const r = await tgClaim('nVf', F);
    assert.deepStrictEqual([r.inv.bonus.relation, r.bonus.results.me, r.bonus.results.other], ['father', 'skip', 'skip'], JSON.stringify(r.bonus));
    assert.strictEqual((await get(`family_links/${pairOf(V, F)}`)).status, 'active');
    assert.strictEqual(await relGrant(V, V, F), undefined);
    await seedF(40);
    const r2 = await tgClaim('nVf', F);
    assert.deepStrictEqual([r2.bonus.results.me, r2.bonus.results.other], ['granted', 'granted'], JSON.stringify(r2.bonus));
    assert.strictEqual((await relGrant(F, V, F)).relation, 'son');
    await seed();
    await db.doc(`users/${N}`).set({ birthDate: birthYearsAgo(17) }, { merge: true }); // V 35, ука 17 — фарқ 18, текширилмайди
    const r3 = await tgClaim('nN', N);
    assert.deepStrictEqual([r3.bonus.results.me, r3.bonus.results.other], ['granted', 'granted']);
  });

  // M9: бир томон гранти хатоси — қайта уринилади (family_bonus_retries, treeClaimJanitor), иккинчи грант йўқ.
  await check('F12 M9 bir tomon xatosi -> retry hujjati; janitor qayta urinadi -> granted, ikkinchi grant/hisob yo\'q', async () => {
    await seed();
    const gidN = `relative_link_${N}_${pairOf(V, N)}`;
    await db.doc(`incentive_ledger/grant_${gidN}`).set({ blocker: true }); // N томонининг t.create'и йиқилади
    const r = await tgClaim('nN', N);
    assert.deepStrictEqual([r.bonus.results.me, r.bonus.results.other], ['error', 'granted'], JSON.stringify(r.bonus));
    const rid = `rel_${pairOf(V, N)}`;
    let rd = await get(`family_bonus_retries/${rid}`);
    assert.ok(rd, 'retry ҳужжати');
    assert.deepStrictEqual([rd.kind, rd.attempts, rd.state, rd.pairKey], ['relative', 0, 'pending', pairOf(V, N)]);
    assert.ok(!JSON.stringify(rd).includes('+998'));
    // муддати етмаган — тегилмайди
    await run(() => fns.treeClaimJanitor.run({}));
    assert.strictEqual((await get(`family_bonus_retries/${rid}`)).attempts, 0);
    await db.doc(`incentive_ledger/grant_${gidN}`).delete();
    await db.doc(`family_bonus_retries/${rid}`).update({ nextAtMs: 0 });
    await run(() => fns.treeClaimJanitor.run({}));
    assert.strictEqual(await get(`family_bonus_retries/${rid}`), undefined, 'муваффақиятдан кейин ўчади');
    assert.strictEqual((await relGrant(N, V, N)).amount, 10000);
    assert.strictEqual((await db.collection('incentive_grants').where('uid', '==', V).get()).size, 1, 'V га иккинчи грант йўқ');
    assert.deepStrictEqual([(await get(`users/${V}`)).incentiveBalance, (await get(`family_link_state/${V}`)).relBonusCount], [10000, 1]);
  });
  await check('F13 M9 doimiy xato -> FAMILY_BONUS_RETRY_MAX urinishdan keyin gave_up (log), janitor boshqa o\'qimaydi', async () => {
    await seed();
    await db.doc(`incentive_ledger/grant_relative_link_${N}_${pairOf(V, N)}`).set({ blocker: true });
    await tgClaim('nN', N);
    const rid = `rel_${pairOf(V, N)}`;
    for (let i = 0; i < fb.FAMILY_BONUS_RETRY_MAX; i++) {
      await db.doc(`family_bonus_retries/${rid}`).update({ nextAtMs: 0 });
      await run(() => fns.treeClaimJanitor.run({}));
    }
    let rd = await get(`family_bonus_retries/${rid}`);
    assert.deepStrictEqual([rd.state, rd.attempts], ['pending', fb.FAMILY_BONUS_RETRY_MAX]);
    await db.doc(`family_bonus_retries/${rid}`).update({ nextAtMs: 0 });
    logs = [];
    await run(() => fns.treeClaimJanitor.run({}));
    rd = await get(`family_bonus_retries/${rid}`);
    assert.strictEqual(rd.state, 'gave_up');
    assert.ok(logs.some((l) => l.includes('FAMILY_BONUS_RETRY_GAVE_UP')), 'лог');
    assert.ok(rd.nextAtMs > Date.now() + 365 * DAY, 'энди танланмайди');
    assert.strictEqual(await relGrant(N, V, N), undefined);
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(passed === results.length ? 0 : 1);
}
main().catch((e) => { console.error(e); process.exit(1); });
