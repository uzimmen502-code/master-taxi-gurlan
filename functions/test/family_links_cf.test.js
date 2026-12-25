/**
 * Оила боғланиши (эга 2026-11-28) — callable'лар, Firestore Emulator, маҳаллий attach (вақт/хабар DI).
 *   firebase emulators:exec --only firestore --project demo-family "node functions/test/family_links_cf.test.js"
 */
'use strict';
const assert = require('assert');

process.env.FIRESTORE_EMULATOR_HOST = process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080';
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || 'demo-family';
process.env.FUNCTIONS_EMULATOR = 'true';
if (!/^demo-/.test(process.env.GCLOUD_PROJECT)) throw new Error('demo-* loyiha kerak');

const admin = require('firebase-admin');
const functions = require('firebase-functions');
const fl = require('../family_links');

if (!admin.apps.length) admin.initializeApp({ projectId: process.env.GCLOUD_PROJECT });
const db = admin.firestore();
const HttpsError = functions.https.HttpsError;

const ADMIN = '998915000001';
const A = '998912000001'; // таклиф қилувчи (эркак)
const B9 = '912000002'; const B = `998${B9}`; // фақат эски 9 хонали users ҳужжати
const C = '998912000003';
const D = '998912000004';
const E = '998912000005';
const F = '998912000006';
const G = '998912000007';
const H = '998912000008'; // AVA'да йўқ (кейин қўшилади)
const crypto = require('crypto');
const fp = (p) => crypto.createHash('sha256').update(`dev_${p}`).digest('hex');
const ctxOf = (p) => ({ auth: { uid: `uid_${p}`, token: { phone_number: `+${p}` } } });
const N = { uz_Cyrl: 'Дастур', uz_Latn: 'Dastur', ru: 'Программа' };

let fakeNow = Date.UTC(2026, 10, 28, 6);
const sent = [];
const local = {};
const api = fl.attachFamilyLinks(local, {
  functions, db, admin, nowMs: () => fakeNow,
  callerPhone: (c) => String(c.auth.token.phone_number || '').replace(/\D/g, ''),
  canonicalUid: (v) => { const d = String(v).replace(/\D/g, ''); return d.length === 9 ? `998${d}` : d; },
  requireCallerRoles: async (c) => { if (!c || !c.auth) throw new HttpsError('unauthenticated', 'x'); if (c.auth.token.phone_number !== `+${ADMIN}`) throw new HttpsError('permission-denied', 'x'); return ADMIN; },
  notifyUserInApp: async (m) => { sent.push(m); },
});
const call = (name, data, who) => local[name].run(data, ctxOf(who));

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
const get = async (p) => (await db.doc(p).get()).data();
const self = async (owner) => (await db.collection(`relatives/${owner}/people`).where('isSelf', '==', true).get()).docs[0].data();
const program = (extra = {}) => ({ title: N, stage: 'internal', internalPhones: [A, B, C, D, E, F, G, H], pilotDistrictIds: [], amount: 10000, minOrderAmount: 0, maxOrderSharePct: 100, validityDays: 30, budgetTotal: 1000000, ...extra });

async function main() {
  await clearEmulator();
  await db.doc(`users/${ADMIN}`).set({ role: 'admin' });
  await db.doc(`users/${A}`).set({ role: 'user', name: 'Ali Valiyev', gender: 'male', birthDate: '1990-07-10', districtId: 'gurlan', appLang: 'uz_Cyrl', phone: 'secret-A' });
  await db.doc(`users/${B9}`).set({ role: 'user', name: 'Malika', gender: 'female', birthDate: '12.12.1992', appLang: 'uz_Latn', address: 'maxfiy' });
  for (const [p, g] of [[C, 'female'], [D, 'male'], [E, 'female'], [F, 'male'], [G, 'female']]) await db.doc(`users/${p}`).set({ role: 'user', name: `U${p.slice(-1)}`, gender: g });
  // «AVA бонус» (эга 2026-11-30): қариндош бонуси қурилма бўйича — ҳар бир шахснинг ўз қурилмаси.
  for (const p of [A, B, C, D, E, F, G, H]) await db.doc(`device_aliases/${p}`).set({ phone: p, deviceFingerprintHash: fp(p) });
  await db.doc(`relatives/${A}/people/me`).set({ fullName: 'Ali', isSelf: true, spouseId: null });
  await db.doc(`relatives/${B}/people/me`).set({ fullName: 'Malika', isSelf: true, spouseId: null });

  await check('K1 админ: дастур валидацияси, audit; бошқа фойдаланувчи — рад; эски 3→10k дастури формаси қабул қилинмайди', async () => {
    await expectCode(call('adminUpsertFamilyBonusProgram', { programId: 'spouse_link', program: program({ amount: 0 }) }, ADMIN), 'PROGRAM_INVALID');
    await expectCode(call('adminUpsertFamilyBonusProgram', { programId: 'relatives_birthdays', program: program() }, ADMIN), 'PROGRAM_INVALID');
    await expectCode(call('adminUpsertFamilyBonusProgram', { programId: 'spouse_link', program: program() }, A), 'PERMISSION_DENIED');
    const r = await call('adminUpsertFamilyBonusProgram', { programId: 'spouse_link', program: program(), reason: 'test' }, ADMIN);
    assert.deepStrictEqual([r.ok, r.changed], [true, true]);
    assert.strictEqual((await call('adminUpsertFamilyBonusProgram', { programId: 'spouse_link', program: program() }, ADMIN)).changed, false);
    const au = (await db.collection('admin_audit').where('programKind', '==', 'spouse_link').get()).docs;
    assert.strictEqual(au.length, 1);
    const g = await call('adminGetFamilyBonusPrograms', {}, ADMIN);
    assert.deepStrictEqual([g.programs.spouse_link.amount, g.programs.relative_link], [10000, null]);
  });

  await check('K2 турмуш ўртоғи таклифи: эски 9 хонали ҳисобга хабар (таклиф қилувчининг ЎЗ исми); рўйхатда шахс + «Мен».spouseId; такрор — идемпотент', async () => {
    sent.length = 0;
    const r = await call('inviteSpouse', { name: 'Malika', birthDate: '1992-12-12', phone: '+998 91 200 00 02' }, A);
    assert.deepStrictEqual([r.inviteId, r.duplicate, r.onAva], [`${A}_${B}`, false, true]);
    assert.strictEqual(sent.length, 1);
    assert.deepStrictEqual([sent[0].userId, sent[0].source, sent[0].extraData.inviteId], [B9, 'family_invite', r.inviteId]);
    assert.ok(sent[0].body.startsWith('Ali Valiyev sizni turmuş örtoği deb körsatdi'), sent[0].body);
    const inv = await get(`family_invites/${r.inviteId}`);
    assert.deepStrictEqual([inv.status, inv.reverse, inv.toUid], ['pending', 'spouse', B9]);
    const p = await get(`relatives/${A}/people/${inv.personId}`);
    assert.deepStrictEqual([p.fullName, p.phone, p.isSelf], ['Malika', `+${B}`, false]);
    assert.strictEqual((await self(A)).spouseId, inv.personId);
    const again = await call('inviteSpouse', { name: 'Malika', birthDate: '1992-12-12', phone: B9 }, A);
    assert.strictEqual(again.duplicate, true);
    assert.strictEqual(sent.length, 1, 'такрор хабар йўқ');
    await expectCode(call('inviteSpouse', { name: 'X', birthDate: '1992-12-12', phone: A }, A), 'SELF_INVITE');
    await expectCode(call('inviteSpouse', { name: 'X', phone: C }, A), 'INVALID_REQUEST');
    await expectCode(call('inviteSpouse', { name: 'X', birthDate: '1992-12-12', phone: '123' }, A), 'PHONE_INVALID');
  });

  await check('K3 бегона жавоб бера олмайди; B қабул қилади → ўзаро боғланиш, ҲАР ИККИСИГА 10 000 (эски ҳисобга uid=9 хонали), хабар; махфийлик', async () => {
    await expectCode(call('respondSpouseInvite', { inviteId: `${A}_${B}`, accept: true }, C), 'INVITE_NOT_FOUND');
    sent.length = 0;
    const r = await call('respondSpouseInvite', { inviteId: `${A}_${B}`, accept: true }, B);
    assert.deepStrictEqual([r.result, r.bonus], ['accepted', 'granted']);
    const link = await get(`family_links/${A}_${B}`);
    assert.deepStrictEqual([link.status, link.kind, link.rel[A], link.rel[B]], ['active', 'spouse', 'spouse', 'spouse']);
    assert.strictEqual((await get(`family_link_state/${A}`)).spousePair, `${A}_${B}`);
    const ga = await get(`incentive_grants/spouse_link_${A}`);
    const gb = await get(`incentive_grants/spouse_link_${B}`);
    assert.deepStrictEqual([ga.uid, ga.amount, ga.buckets, gb.uid, gb.personKey], [A, 10000, { supermarket: 10000 }, B9, B]);
    assert.strictEqual((await get(`users/${B9}`)).incentiveBalance, 10000);
    assert.strictEqual(await get(`users/${B}`), undefined, 'канон ҳужжат яратилмади');
    const bonus = sent.filter((m) => m.source === 'family_bonus');
    assert.strictEqual(bonus.length, 2);
    assert.ok(bonus.find((m) => m.userId === A).body.includes('10 000 сўм AVA бонуси') && bonus.find((m) => m.userId === A).body.includes('30 кун'));
    assert.ok(sent.some((m) => m.source === 'family_link' && m.userId === A));
    // Махфийлик: B рўйхатида A — фақат исм ва туғилган кун (телефон/манзил йўқ). Ёзув id'си тасодифий (олдиндан билиб
    // бўладиган `link_<тел>_<тел>` эмас — шарҳ 2026-12-24), `linkPairKey` бўйича топилади.
    const pbDocs = (await db.collection(`relatives/${B}/people`).where('linkPairKey', '==', `${A}_${B}`).get()).docs;
    assert.strictEqual(pbDocs.length, 1);
    assert.ok(!pbDocs[0].id.startsWith('link_'), pbDocs[0].id);
    const pb = pbDocs[0].data();
    assert.deepStrictEqual([pb.fullName, pb.phone, pb.address], ['Ali Valiyev', '', '']);
    assert.strictEqual(new Date(pb.birthDate.toMillis() + 5 * 3600000).toISOString().slice(0, 10), '1990-07-10');
    assert.strictEqual((await self(B)).spouseId, pbDocs[0].id);
    assert.strictEqual((await call('respondSpouseInvite', { inviteId: `${A}_${B}`, accept: true }, B)).result, 'duplicate');
    assert.strictEqual((await get(`users/${B9}`)).incentiveBalance, 10000, 'қайта бонус йўқ');
  });

  await check('K4 битта фаол турмуш ўртоғи: A янги таклиф — SPOUSE_EXISTS; C→A таклифи қабулда — SPOUSE_TAKEN', async () => {
    await expectCode(call('inviteSpouse', { name: 'C', birthDate: '1990-01-01', phone: C }, A), 'SPOUSE_EXISTS');
    const r = await call('inviteSpouse', { name: 'Ali', birthDate: '1990-07-10', phone: A }, C);
    await expectCode(call('respondSpouseInvite', { inviteId: r.inviteId, accept: true }, A), 'SPOUSE_TAKEN');
    assert.strictEqual((await call('respondSpouseInvite', { inviteId: r.inviteId, accept: false }, A)).result, 'declined');
    await expectCode(call('respondSpouseInvite', { inviteId: r.inviteId, accept: true }, A), 'INVITE_CLOSED');
  });

  await check('K5 ажратиш (исталган томон): бонус қайтарилмайди; «Мен».spouseId тозаланади; қайта боғланса — қайта бонус ЙЎҚ', async () => {
    const r = await call('unlinkSpouse', {}, B);
    assert.strictEqual(r.result, 'unlinked');
    assert.strictEqual((await get(`family_links/${A}_${B}`)).status, 'unlinked');
    assert.strictEqual((await get(`family_link_state/${A}`)).spousePair, null);
    assert.strictEqual((await self(B)).spouseId, null);
    assert.strictEqual((await get(`incentive_grants/spouse_link_${A}`)).status, 'active');
    await expectCode(call('unlinkSpouse', {}, B), 'LINK_NOT_FOUND');
    fakeNow += 86400000;
    const inv = await call('inviteSpouse', { name: 'Malika', birthDate: '1992-12-12', phone: B }, A);
    sent.length = 0;
    const acc = await call('respondSpouseInvite', { inviteId: inv.inviteId, accept: true }, B);
    assert.deepStrictEqual([acc.result, acc.bonus], ['accepted', 'duplicate']);
    // Қайта боғланишда B рўйхатида такрор ёзув пайдо бўлмайди (аввалгиси linkPairKey бўйича қайта ишлатилади).
    const again = (await db.collection(`relatives/${B}/people`).where('linkPairKey', '==', `${A}_${B}`).get()).docs;
    assert.strictEqual(again.length, 1);
    assert.strictEqual((await self(B)).spouseId, again[0].id);
    assert.strictEqual(sent.filter((m) => m.source === 'family_bonus').length, 0);
    assert.strictEqual((await get('incentive_programs/spouse_link')).counters.grantedCount, 2);
  });

  await check('K6 кунлик чегара: турмуш ўртоғи таклифи 3/кун', async () => {
    fakeNow += 86400000;
    for (const p of [D, E, F]) await call('inviteSpouse', { name: 'X', birthDate: '1990-01-01', phone: p }, C);
    await expectCode(call('inviteSpouse', { name: 'X', birthDate: '1990-01-01', phone: G }, C), 'RATE_LIMITED');
  });

  await check('K7 қариндош: ота (таклиф пайтида AVA\'да БОР) → қабул — боғланади, бонус ЙЎҚ (эга 2026-11-30: фақат янги фойдаланувчи); чегара; ажратиш/қайта', async () => {
    await call('adminUpsertFamilyBonusProgram', { programId: 'relative_link', program: program({ amount: 5000, maxParents: 1, maxSiblings: 1 }) }, ADMIN);
    await expectCode(call('inviteRelative', { name: 'X', phone: D, relation: 'uncle' }, A), 'INVALID_REQUEST');
    await expectCode(call('inviteRelative', { name: 'X', phone: D, relation: 'spouse' }, A), 'INVALID_REQUEST');
    const r = await call('inviteRelative', { name: 'Ota', phone: D, relation: 'father', birthDate: '1960-03-01' }, A);
    const inv = await get(`family_invites/${r.inviteId}`);
    assert.strictEqual(inv.reverse, 'son', 'A эркак');
    const acc = await call('respondRelativeInvite', { inviteId: r.inviteId, accept: true }, D);
    assert.deepStrictEqual([acc.result, acc.bonus], ['accepted', 'skip']);
    const pair = `${A}_${D}`;
    assert.strictEqual(await get(`incentive_grants/relative_link_${A}_${pair}`), undefined);
    assert.strictEqual(await get(`incentive_grants/relative_link_${D}_${pair}`), undefined);
    assert.deepStrictEqual([(await get(`family_link_state/${A}`)).parents, (await get(`family_link_state/${D}`)).children], [1, 1]);
    // Чегара: ота-она ≤1 (дастурдан) — таклифда рад.
    await expectCode(call('inviteRelative', { name: 'Ona', phone: E, relation: 'mother' }, A), 'CAP_REACHED');
    await call('unlinkRelative', { pairKey: pair }, D);
    assert.strictEqual((await get(`family_link_state/${A}`)).parents, 0);
    const r2 = await call('inviteRelative', { name: 'Ota', phone: D, relation: 'father' }, A);
    assert.strictEqual((await call('respondRelativeInvite', { inviteId: r2.inviteId, accept: true }, D)).bonus, 'skip');
  });

  await check('K8 чегара қабул пайтида ҳам: ака-ука ≤1 — иккинчиси (бошқа томон таклифи) рад', async () => {
    const r1 = await call('inviteRelative', { name: 'Uka', phone: F, relation: 'brother' }, A);
    await call('respondRelativeInvite', { inviteId: r1.inviteId, accept: true }, F);
    const r2 = await call('inviteRelative', { name: 'Aka', phone: A, relation: 'brother' }, G); // G (аёл) → A учун G — singil
    await expectCode(call('respondRelativeInvite', { inviteId: r2.inviteId, accept: true }, A), 'CAP_REACHED');
  });

  await check('K9 AVA\'да йўқ рақам: хабар йўқ, эслатма учун шахс; қўшилгач кирувчи таклифни кўради ва қабулда бонус олади', async () => {
    sent.length = 0;
    const r = await call('inviteRelative', { name: 'Opa', phone: H, relation: 'sister', birthDate: '1985-05-05' }, C);
    assert.strictEqual(r.onAva, false);
    assert.strictEqual(sent.length, 0);
    const inv = await get(`family_invites/${r.inviteId}`);
    assert.ok((await get(`relatives/${C}/people/${inv.personId}`)).birthDate);
    await db.doc(`users/${H}`).set({ role: 'user', name: 'H', gender: 'female' });
    const mine = await call('getMyFamilyLinks', {}, H);
    assert.deepStrictEqual(mine.incoming.map((x) => [x.inviteId, x.relation, x.fromName]), [[r.inviteId, 'sister', 'U3']]);
    assert.deepStrictEqual([mine.programs.relative.active, mine.programs.relative.amount, mine.programs.spouse.amount], [true, 5000, 10000]);
    assert.strictEqual((await call('respondRelativeInvite', { inviteId: r.inviteId, accept: true }, H)).bonus, 'granted');
    const pair = [C, H].sort().join('_');
    assert.strictEqual((await get(`incentive_grants/relative_link_${C}_${pair}`)).amount, 5000, 'таклиф қилганга ҳам — дарров (б вариант)');
    assert.strictEqual((await get(`family_link_state/${H}`)).relBonusCount, 1);
    // 2026-12-06: da'vo qurilma KALITI bo'yicha (alias xom bo'lsa ham kalitga keltiriladi).
    assert.strictEqual((await get(`incentive_device_claims/relative_link_${require('../device_binding_keys').bindingKeyOf(fp(H))}`)).personKey, H);
  });

  await check('K10 getMyFamilyLinks: боғланишлар (менга нисбатан ким), чиқувчи таклифлар; дастур OFF — бонус йўқ', async () => {
    const mine = await call('getMyFamilyLinks', {}, A);
    const spouse = mine.links.find((l) => l.kind === 'spouse');
    assert.deepStrictEqual([spouse.relation, spouse.name], ['spouse', 'Malika']);
    assert.ok(mine.links.some((l) => l.relation === 'father'));
    assert.ok(mine.outgoing.length >= 3);
    await call('adminUpsertFamilyBonusProgram', { programId: 'relative_link', program: program({ amount: 5000, stage: 'off' }) }, ADMIN);
    const r = await call('inviteRelative', { name: 'Ona', phone: E, relation: 'mother' }, G);
    assert.strictEqual((await call('respondRelativeInvite', { inviteId: r.inviteId, accept: true }, E)).bonus, 'skip');
    assert.strictEqual((await call('getMyFamilyLinks', {}, E)).programs.relative.active, false);
  });

  // ── «AVA бонус» (эга 2026-11-30) ──
  const X = '998913000001';
  const NEW = ['998913000011', '998913000012', '998913000013', '998913000014', '998913000015'];
  const invite = async (to) => (await call('inviteRelative', { name: 'Bola', phone: to, relation: 'son' }, X)).inviteId;
  const join = async (p, device) => {
    await db.doc(`users/${p}`).set({ role: 'user', name: `N${p.slice(-2)}`, gender: 'male', regionId: 'xorazm', districtId: 'gurlan' });
    if (device) await db.doc(`device_aliases/${p}`).set({ phone: p, deviceFingerprintHash: device });
  };
  const pairOf = (p) => [X, p].sort().join('_');

  await check('K11 умр бўйи чегара (maxBonusLinks): 2 тадан кейин таклиф қилганга бонус йўқ, янги одамга — бор; вилоят бюджети ҳисобланади', async () => {
    await call('adminUpsertFamilyBonusProgram', { programId: 'relative_link', program: program({ amount: 5000, internalPhones: [X, ...NEW], maxBonusLinks: 2, validityDays: 365 }) }, ADMIN);
    await db.doc(`users/${X}`).set({ role: 'user', name: 'X', gender: 'male', regionId: 'xorazm', districtId: 'gurlan' });
    await db.doc(`device_aliases/${X}`).set({ phone: X, deviceFingerprintHash: fp(X) });
    for (const p of NEW.slice(0, 3)) {
      const id = await invite(p);
      await join(p, fp(p));
      assert.strictEqual((await call('respondRelativeInvite', { inviteId: id, accept: true }, p)).bonus, 'granted', p);
    }
    const mine = (await db.collection('incentive_grants').where('personKey', '==', X).get()).size;
    assert.strictEqual(mine, 2, 'таклиф қилганга 2 та (чегара)');
    assert.strictEqual((await get(`family_link_state/${X}`)).relBonusCount, 2);
    assert.strictEqual(await get(`incentive_grants/relative_link_${X}_${pairOf(NEW[2])}`), undefined);
    assert.strictEqual((await get(`incentive_grants/relative_link_${NEW[2]}_${pairOf(NEW[2])}`)).expiresAt.toMillis() - fakeNow, 365 * 86400000);
    assert.strictEqual((await get('incentive_region_budgets/xorazm')).granted, 5 * 5000, 'X 2 та + 3 та янги');
    // Узиб қайта боғлаш ҳам бермайди.
    await call('unlinkRelative', { pairKey: pairOf(NEW[0]) }, X);
    const again = await invite(NEW[0]);
    assert.strictEqual((await call('respondRelativeInvite', { inviteId: again, accept: true }, NEW[0])).bonus, 'skip', 'аввал AVA\'да бор эди');
  });

  await check('K12 битта қурилма — битта шахс: бошқа одамнинг қурилмасидаги янги ҳисоб бонус олмайди; қурилмасиз — йўқ', async () => {
    await call('adminUpsertFamilyBonusProgram', { programId: 'relative_link', program: program({ amount: 5000, internalPhones: [X, ...NEW], maxBonusLinks: 10 }) }, ADMIN);
    const id4 = await invite(NEW[3]);
    await join(NEW[3], fp(NEW[1])); // NEW[1] нинг қурилмаси
    assert.strictEqual((await call('respondRelativeInvite', { inviteId: id4, accept: true }, NEW[3])).bonus, 'skip');
    assert.strictEqual(await get(`incentive_grants/relative_link_${NEW[3]}_${pairOf(NEW[3])}`), undefined);
    const id5 = await invite(NEW[4]);
    await join(NEW[4], null);
    assert.strictEqual((await call('respondRelativeInvite', { inviteId: id5, accept: true }, NEW[4])).bonus, 'skip');
  });

  await check('K13 вилоят бюджети тугаса — бонус йўқ (REGION_BUDGET_EXHAUSTED), боғланиш бўлади', async () => {
    const Y = '998913000021'; const Z = '998913000022';
    await call('adminUpsertFamilyBonusProgram', { programId: 'relative_link', program: program({ amount: 5000, internalPhones: [Y, Z] }) }, ADMIN);
    await db.doc(`users/${Y}`).set({ role: 'user', name: 'Y', gender: 'female', regionId: 'navoiy' });
    await db.doc(`device_aliases/${Y}`).set({ phone: Y, deviceFingerprintHash: fp(Y) });
    await db.doc('incentive_region_budgets/navoiy').set({ budget: 4000, granted: 0 });
    const id = (await call('inviteRelative', { name: 'Qiz', phone: Z, relation: 'daughter' }, Y)).inviteId;
    await db.doc(`users/${Z}`).set({ role: 'user', name: 'Z', gender: 'female', regionId: 'navoiy' });
    await db.doc(`device_aliases/${Z}`).set({ phone: Z, deviceFingerprintHash: fp(Z) });
    const r = await call('respondRelativeInvite', { inviteId: id, accept: true }, Z);
    assert.deepStrictEqual([r.result, r.bonus], ['accepted', 'skip']);
    assert.strictEqual((await get('incentive_region_budgets/navoiy')).granted, 0);
  });

  await check('K14 эслатмалар (эга 2026-11-30): 1, 3, 5, 7, 10-кун; кунига биттадан; қариндош боғлангач тўхтайди; дастур OFF — юборилмайди', async () => {
    const P = '998914000001'; const Q = '998914000002';
    await call('adminUpsertFamilyBonusProgram', { programId: 'relative_link', program: program({ amount: 5000, internalPhones: [P, Q] }) }, ADMIN);
    for (const p of [P, Q]) await db.doc(`users/${p}`).set({ role: 'user', name: p.slice(-2), districtId: 'gurlan' });
    const day0 = Date.UTC(2026, 11, 1, 6);
    assert.strictEqual((await api.enrollInviteReminder(P, day0)).result, 'enrolled');
    assert.strictEqual((await api.enrollInviteReminder(P, day0)).result, 'duplicate');
    await api.enrollInviteReminder(Q, day0);
    const D = 86400000;
    const sentTo = (p) => sent.filter((m) => m.source === 'family_invite_reminder' && m.userId === p).length;
    sent.length = 0;
    assert.strictEqual((await api.runInviteReminders(day0)).sent, 0, 'ўша куни — йўқ');
    for (const [day, expectP] of [[1, 1], [2, 1], [3, 2], [5, 3], [5, 3], [7, 4], [10, 5], [11, 5], [20, 5]]) {
      await api.runInviteReminders(day0 + day * D);
      assert.strictEqual(sentTo(P), expectP, `P кун ${day}`);
    }
    assert.strictEqual((await get(`family_invite_reminders/${P}`)).nextDueDay, '9999-12-31');
    const m = sent.find((x) => x.userId === P && x.source === 'family_invite_reminder');
    assert.ok(m.title.includes('Яқинларингизни') && m.body.includes('5 000') && m.body.includes('10 кишигача'), m.body);
    // Q ҳам худди шундай — 5 та. Z: қариндоши аллақачон боғланган — юборилмайди, тугайди.
    assert.strictEqual(sentTo(Q), 5);
    const Z = '998914000003';
    await db.doc(`users/${Z}`).set({ role: 'user', name: 'Z' });
    await api.enrollInviteReminder(Z, day0);
    await db.doc(`family_link_state/${Z}`).set({ parents: 1 });
    await api.runInviteReminders(day0 + D);
    assert.strictEqual(sentTo(Z), 0);
    assert.strictEqual((await get(`family_invite_reminders/${Z}`)).doneReason, 'linked');
    // Дастур OFF.
    const W = '998914000004';
    await db.doc(`users/${W}`).set({ role: 'user', name: 'W' });
    await api.enrollInviteReminder(W, day0);
    await call('adminUpsertFamilyBonusProgram', { programId: 'relative_link', program: program({ amount: 5000, stage: 'off' }) }, ADMIN);
    assert.strictEqual((await api.runInviteReminders(day0 + D)).reason, 'PROGRAM_OFF');
    assert.strictEqual(sentTo(W), 0);
  });

  // 1-тўлқин (эга 2026-12-14): 60 с timeout — эслатмалар энди параллел (≤ 8), вақт бюджети, timeout 300 с.
  await check('K15 эслатмалар параллел (≤ 8), ҳар бирига 1 хабар; такрор юриш — 0; бюджет тугаса — deferred, эртага юборилади; timeout 300 с', async () => {
    assert.strictEqual(local.familyInviteRemindersDaily.__endpoint.timeoutSeconds, 300);
    assert.strictEqual(fl.INVITE_REMINDER_CONCURRENCY, 8);
    let inflight = 0; let maxInflight = 0; const got = [];
    const local2 = {};
    const api2 = fl.attachFamilyLinks(local2, {
      functions, db, admin, nowMs: () => fakeNow,
      callerPhone: () => '', canonicalUid: (v) => String(v), requireCallerRoles: async () => ADMIN,
      notifyUserInApp: async (m) => {
        inflight++; maxInflight = Math.max(maxInflight, inflight);
        await new Promise((r) => setTimeout(r, 40));
        inflight--; got.push(m.userId);
      },
    });
    const D1 = 86400000;
    const people = Array.from({ length: 20 }, (_, i) => `998916${100000 + i}`);
    const day0 = Date.UTC(2027, 0, 1, 6);
    await call('adminUpsertFamilyBonusProgram', { programId: 'relative_link', program: program({ amount: 5000, internalPhones: people }) }, ADMIN);
    for (const p of people) {
      await db.doc(`users/${p}`).set({ role: 'user', name: p.slice(-2), districtId: 'gurlan' });
      await api2.enrollInviteReminder(p, day0);
    }
    const r1 = await api2.runInviteReminders(day0 + D1);
    assert.deepStrictEqual([r1.sent, r1.failed, r1.deferred], [20, 0, 0]);
    assert.strictEqual(new Set(got).size, 20, 'ҳар бирига битта');
    assert.ok(maxInflight >= 2 && maxInflight <= 8, `параллеллик ${maxInflight}`);
    // Ўша куни такрор (retry/иккинчи юриш) — транзакция хабардан ОЛДИН: иккинчи хабар йўқ.
    const r2 = await api2.runInviteReminders(day0 + D1);
    assert.strictEqual(r2.sent, 0);
    assert.strictEqual(got.length, 20);
    // Бюджет 0 — ҳеч бири бошланмайди, ҳужжатлар ўзгармайди; кейинги юриш (3-кун) юборади.
    got.length = 0;
    const r3 = await api2.runInviteReminders(day0 + 3 * D1, 500, { budgetMs: 0 });
    assert.deepStrictEqual([r3.sent, r3.scanned], [0, 0]);
    assert.ok(r3.deferred >= 20, `deferred ${r3.deferred}`);
    assert.strictEqual((await get(`family_invite_reminders/${people[0]}`)).step, 1);
    maxInflight = 0;
    const r4 = await api2.runInviteReminders(day0 + 3 * D1, 500, { concurrency: 3 });
    assert.strictEqual(r4.sent, 20);
    assert.ok(maxInflight >= 2 && maxInflight <= 3, `параллеллик ${maxInflight}`);
    // Битта эслатма хатоси (бузуқ ҳужжат id → users сўрови ташлайди) бошқаларини тўхтатмайди.
    await db.doc('family_invite_reminders/abc').set({ personKey: 'x', step: 0, nextDueDay: '2027-01-01', anchorDay: '2027-01-01' });
    const r5 = await api2.runInviteReminders(day0 + 5 * D1);
    assert.deepStrictEqual([r5.sent, r5.failed], [20, 1]);
    // Иккита юриш БИР ВАҚТДА (retry/устма-уст тик): транзакция хабардан олдин — жами 20, 40 эмас.
    got.length = 0;
    const [ra, rb] = await Promise.all([api2.runInviteReminders(day0 + 7 * D1), api2.runInviteReminders(day0 + 7 * D1)]);
    assert.strictEqual(ra.sent + rb.sent, 20, `${ra.sent}+${rb.sent}`);
    assert.strictEqual(new Set(got).size, 20);
    assert.strictEqual(got.length, 20);
  });

  // L10 (REVIEW_pre_C): rollback'дан кейин эски двигател — янги двигателда турмуш ўртоғи бонусини олган одам
  // (`relative_link_<pk>_<pairKey>`) эски `spouse_link_<pk>` ни ҳам олмасин.
  await check('K16 L10 yangi dvigatelda shu juft uchun grant bor -> eski spouse_link duplicate; ikkinchi tomon — oladi', async () => {
    const S1 = '998912000071'; const S2 = '998912000072';
    const pk = [S1, S2].sort().join('_');
    await db.doc('incentive_programs/spouse_link').update({ internalPhones: admin.firestore.FieldValue.arrayUnion(S1, S2) });
    await db.doc(`users/${S1}`).set({ role: 'user', name: 'Sardor', gender: 'male', birthDate: '1990-01-01' });
    await db.doc(`users/${S2}`).set({ role: 'user', name: 'Sevara', gender: 'female', birthDate: '1992-01-01' });
    for (const p of [S1, S2]) await db.doc(`device_aliases/${p}`).set({ phone: p, deviceFingerprintHash: fp(p) });
    await db.doc(`incentive_grants/relative_link_${S2}_${pk}`).set({ uid: S2, programId: 'ava_family_bonus', bonusKind: 'relative', relation: 'spouse', pairKey: pk, amount: 10000, status: 'active' });
    await call('inviteSpouse', { name: 'Sevara', birthDate: '1992-01-01', phone: S2 }, S1);
    const r = await call('respondSpouseInvite', { inviteId: `${S1}_${S2}`, accept: true }, S2);
    assert.deepStrictEqual([r.result, r.bonus], ['accepted', 'duplicate']);
    assert.strictEqual(await get(`incentive_grants/spouse_link_${S2}`), undefined);
    assert.strictEqual((await get(`incentive_grants/spouse_link_${S1}`)).amount, 10000);
  });

  const passed = results.filter(Boolean).length;
  console.log(`\n${passed} passed, ${results.length - passed} failed`);
  process.exit(passed === results.length ? 0 : 1);
}

main().catch((e) => { console.error(e); process.exit(1); });
