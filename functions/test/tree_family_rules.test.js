/**
 * S1 «AVA оилавий тармоғи» — rules ва индекс (спец §14, тест §16; эга 2026-12-24 «розиман», «ҳа, албатта бошла»).
 *
 * 1) `relatives/{uid}/people/{id}` — шахсий ёзувдаги СЕРВЕР майдонлари: тугундан нусха (`isDeceased`, `deathDate`,
 *    `deathYear`, `birthYear`) ва FamilyLinks жуфти калити (`linkPairKey`). Фақат Cloud Functions (Admin SDK) ёзади.
 *    Тешик (асос rules 2dbcbc5c): клиент буларни create/update'да эркин ёзарди — масалан ўзига `isDeceased: true`
 *    қўйиб туғилган кун эслатмаси ва индексини (holiday.js) ўчирар, `linkPairKey`ни бошқа ёзувга ёзиб FamilyLinks ва
 *    миграция (спец §12) қайси ёзувни ишлатишини ўзгартирарди. Эски илова (web 158, APK ≤ 159) бу майдонларни
 *    ёзмайди ва фақат `set(merge)` қилади (relatives_repository.dart updatePerson / updatePersonCrm) — CRM таҳрири ўтади.
 * 2) Янги сервер коллекциялари `tree_components/{cid}` (+ `snap/{i}`) ва `tree_ops/{uid}_{opId}` — мижозга тўлиқ ёпиқ
 *    (ўқиш ҳам): кеш нусхада `claimedBy` (телефон) бор; `tree_ops`ни мижоз олдиндан ёзса, сервер сохта «натижа» қайтарарди.
 * 3) Telegram таклифи (`tree_link_invites/t_<sha256>`, токен сақланмайди) — rules ўзгармаган, шу ерда қулфланади.
 * 4) Индекс: `tree_persons (componentId ASC, updatedAt ASC)` — getFamilyView delta сўрови (спец §7, §14.5).
 * 5) Аудит тузатишлари (fixer 2026-12-24): `tree_claim_leases/{cid}` (claim ижараси, F1) ва `tree_undo_private/{historyId}`
 *    (шахсий ёзувнинг тўлиқ олдинги нусхаси, F8) — мижозга тўлиқ ёпиқ (C8); `people` collectionGroup ҳаволалари
 *    (fatherId/motherId/spouseId == S) учун single-field override (F3, IX3).
 *
 *   P*  оддий ёзувлар ўтади            N*  сервер майдонлари рад (create ва update)
 *   R*  эски қоидалар ўзгармаган       C*  янги коллекциялар рад
 *   I*  таклиф/токен ҳужжати           T*  tree_persons ёзиб бўлмайди
 *   X*  рад этилгандан кейин ҳужжат ўзгармаган      IX* индекс файли
 *
 *   RULES_FILE=<path> INDEXES_FILE=<path> firebase emulators:exec --only firestore --project demo-family-s1-rules \
 *     "node functions/test/tree_family_rules.test.js"
 */
'use strict';
const fs = require('fs');
const path = require('path');
const {
  initializeTestEnvironment, assertSucceeds, assertFails,
} = require('@firebase/rules-unit-testing');
const firebase = require('firebase/compat/app');
require('firebase/compat/firestore');

const ROOT = path.join(__dirname, '..', '..');
const RULES_PATH = process.env.RULES_FILE || path.join(ROOT, 'firestore.rules');
const INDEXES_PATH = process.env.INDEXES_FILE || path.join(ROOT, 'firestore.indexes.json');
const [HOST, PORT] = (process.env.FIRESTORE_EMULATOR_HOST || '127.0.0.1:18080').split(':');

// Синов рақамлари (ҳақиқий эмас).
const ME = '998900000401';
const OTHER = '998900000402';
const ADMIN = '998900000404';
const CRM_PHONE = '998900000499';
const CMP = `cmp_${ME}`;
const PAIR = `${ME}_${OTHER}`;
const TG_INVITE = `t_${'ab'.repeat(32)}`; // `t_` + sha256hex (64 белги) — спец §4.4
const PLAIN = 'p_plain'; // эски рўйхат ёзуви — сервер майдонлари йўқ
const SRV = 'p_srv'; // сервер ёзган ёзув — 5 сервер майдони бор (FamilyLinks + вафот нусхаси)
const SELF = 'self_me'; // «Мен» ёзуви

// Спец §4.2 / §14.1 — шахсий ёзувдаги сервер майдонлари (rules: `relativePersonServerFields()`).
const SERVER_FIELDS = ['isDeceased', 'deathDate', 'deathYear', 'birthYear', 'linkPairKey'];
const TS = firebase.firestore.Timestamp;
const FV = firebase.firestore.FieldValue;
const REAL = {
  isDeceased: true, deathDate: TS.fromDate(new Date('2001-03-04T19:00:00Z')), deathYear: 2001, birthYear: 1950,
  linkPairKey: PAIR,
};
// Чегара: калит бор, қиймати «бўш» — барибир рад (калитнинг ўзи сервер майдони).
const EMPTY = {isDeceased: false, deathDate: null, deathYear: 0, birthYear: null, linkPairKey: ''};

// Эски илова `RelativePerson.toMap()` шакли (hello-158 relative_person.dart 124-142) — сервер майдонлари ЙЎҚ.
const oldToMap = (o) => ({
  fullName: '', firstName: '', lastName: '', patronymic: '', photoUrl: '', photoPath: '', phone: '', address: '',
  birthDate: null, gender: '', relationDegree: '', side: '', notes: '', fatherId: null, motherId: null, spouseId: null,
  updatedAt: FV.serverTimestamp(), ...o,
});

const results = [];
async function check(name, fn) {
  try {
    await fn();
    results.push(true);
    console.log(`PASS - ${name}`);
  } catch (e) {
    results.push(false);
    console.log(`FAIL - ${name} :: ${e.message}`);
  }
}

function indexKey(x) {
  return `${x.collectionGroup}|${x.queryScope || 'COLLECTION'}|` +
    (x.fields || []).map((f) => `${f.fieldPath}:${f.order || f.arrayConfig || ''}`).join(',');
}

async function main() {
  // ── Индекс файли (эмуляторсиз) ──
  await check('IX1 tree_persons (componentId ASC, updatedAt ASC) индекси бир марта бор (delta сўрови)', () => {
    const j = JSON.parse(fs.readFileSync(INDEXES_PATH, 'utf8'));
    const want = 'tree_persons|COLLECTION|componentId:ASCENDING,updatedAt:ASCENDING';
    const n = (j.indexes || []).filter((x) => indexKey(x) === want).length;
    if (n !== 1) throw new Error(`топилди: ${n}`);
  });
  await check('IX2 мавжуд tree_* индекслари жойида, tree_* да дубликат йўқ', () => {
    const j = JSON.parse(fs.readFileSync(INDEXES_PATH, 'utf8'));
    const keys = (j.indexes || []).filter((x) => /^tree_/.test(x.collectionGroup)).map(indexKey);
    for (const k of [
      'tree_persons|COLLECTION|componentId:ASCENDING,fullName:ASCENDING',
      'tree_link_invites|COLLECTION|toUid:ASCENDING,status:ASCENDING,createdAt:DESCENDING',
      'tree_link_invites|COLLECTION|fromUid:ASCENDING,createdAt:DESCENDING',
      'tree_history|COLLECTION|componentId:ASCENDING,createdAt:DESCENDING',
    ]) {
      if (!keys.includes(k)) throw new Error(`йўқ: ${k}`);
    }
    if (new Set(keys).size !== keys.length) throw new Error(`дубликат: ${keys.join(' ; ')}`);
  });

  await check('IX3 (аудит F3) people collectionGroup: fatherId/motherId/spouseId COLLECTION_GROUP ASC + коллекция индекслари сақланган', () => {
    const j = JSON.parse(fs.readFileSync(INDEXES_PATH, 'utf8'));
    for (const f of ['fatherId', 'motherId', 'spouseId']) {
      const o = (j.fieldOverrides || []).filter((x) => x.collectionGroup === 'people' && x.fieldPath === f);
      if (o.length !== 1) throw new Error(`${f}: ${o.length}`);
      const ix = (o[0].indexes || []).map((i) => `${i.queryScope}:${i.order || i.arrayConfig}`).sort().join(',');
      const want = 'COLLECTION:ASCENDING,COLLECTION:CONTAINS,COLLECTION:DESCENDING,COLLECTION_GROUP:ASCENDING';
      if (ix !== want) throw new Error(`${f}: ${ix}`);
    }
  });

  const env = await initializeTestEnvironment({
    projectId: process.env.GCLOUD_PROJECT || 'demo-family-s1-rules',
    firestore: {rules: fs.readFileSync(RULES_PATH, 'utf8'), host: HOST, port: Number(PORT)},
  });

  async function seed() {
    await env.clearFirestore();
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      await db.doc(`users/${ME}`).set({phone: ME, role: 'user', treeComponentId: CMP, treePersonId: SELF});
      await db.doc(`users/${OTHER}`).set({phone: OTHER, role: 'user', treeComponentId: `cmp_${OTHER}`});
      await db.doc(`users/${ADMIN}`).set({phone: ADMIN, role: 'admin', treeComponentId: CMP});
      const base = {...oldToMap({gender: 'male'}), isSelf: false, createdAt: new Date(), updatedAt: new Date()};
      await db.doc(`relatives/${ME}/people/${PLAIN}`).set({...base, fullName: 'Ота', relationDegree: 'ота'});
      await db.doc(`relatives/${ME}/people/${SRV}`).set({...base, fullName: 'Бобо', relationDegree: 'бобо', ...REAL});
      await db.doc(`relatives/${ME}/people/${SELF}`).set({...base, fullName: 'Мен', isSelf: true});
      await db.doc(`tree_persons/${SELF}`).set({fullName: 'Мен', componentId: CMP, claimedBy: ME, ownerUid: ME});
      await db.doc(`tree_components/${CMP}`).set({
        schemaV: 1, engineV: 1, codesV: 1, nodeCount: 1, maxUpdatedAt: new Date(), parts: 1, buildId: 'b1',
      });
      await db.doc(`tree_components/${CMP}/snap/0`).set({nodes: [{i: SELF, n: 'Мен', c: ME}]});
      await db.doc(`tree_claim_leases/${CMP}`).set({inviteId: 'inv1', uid: ME, until: new Date(Date.now() + 6e5), started: true});
      await db.doc('tree_undo_private/h1').set({moves: [{uid: ME, from: 'a', to: 'b', data: {phone: `+${ME}`}}]});
      await db.doc(`tree_ops/${ME}_op1`).set({
        kind: 'add_relative', result: {ok: true, nodeId: 'n1'}, historyId: 'h1', createdAt: new Date(),
      });
      await db.doc(`tree_link_invites/${TG_INVITE}`).set({
        channel: 'telegram', fromUid: ME, toUid: null, fromNodeId: 'n1', status: 'pending',
        createdAt: new Date(), expiresAt: new Date(Date.now() + 7 * 864e5),
      });
    });
  }
  async function readPerson(id) {
    let got = null;
    await env.withSecurityRulesDisabled(async (ctx) => {
      got = (await ctx.firestore().doc(`relatives/${ME}/people/${id}`).get()).data() || null;
    });
    return got;
  }
  const as = (p) => env.authenticatedContext(`uid_${p}`, {phone_number: `+${p}`}).firestore();
  const unauth = () => env.unauthenticatedContext().firestore();
  const person = (who, id) => as(who).doc(`relatives/${ME}/people/${id}`);

  // ── Оддий ёзувлар (ўтиши шарт; асос rules'да ҳам ўтади) ──
  await seed();
  await check('P1 эски илова updatePersonCrm (set merge, CRM) сервер майдонли ёзувга — ўтади', () =>
    assertSucceeds(person(ME, SRV).set({
      phone: CRM_PHONE, address: 'Гурлан', relationDegree: 'бобо', side: 'paternal', notes: 'изоҳ',
      updatedAt: FV.serverTimestamp(),
    }, {merge: true})));
  await check('P2 эски илова updatePerson (toMap, set merge, birthDate билан) сервер майдонли ёзувга — ўтади', () =>
    assertSucceeds(person(ME, SRV).set(oldToMap({
      fullName: 'Бобо Каримов', firstName: 'Бобо', lastName: 'Каримов', gender: 'male', relationDegree: 'бобо',
      birthDate: TS.fromDate(new Date('1930-05-01T19:00:00Z')),
    }), {merge: true})));
  await check('P3 update() фақат notes — ўтади', () =>
    assertSucceeds(person(ME, SRV).update({notes: 'янги изоҳ'})));
  await check('P4 сервер майдони ЎША қиймат билан қайта юборилади (ўзгармаган) — ўтади (чегара)', () =>
    assertSucceeds(person(ME, SRV).set({isDeceased: true, notes: 'яна'}, {merge: true})));
  await check('P5 янги ёзув create (toMap, merge\'сиз) — ўтади', () =>
    assertSucceeds(person(ME, 'p_new1').set(oldToMap({fullName: 'Ука', gender: 'male', relationDegree: 'ука'}))));
  await check('P6 янги id\'га set(merge) (create) — ўтади', () =>
    assertSucceeds(person(ME, 'p_new2').set(oldToMap({fullName: 'Опа', gender: 'female'}), {merge: true})));
  await check('P7 «Мен» ёзуви эски updatePerson (isSelf ўзгармайди) — ўтади', () =>
    assertSucceeds(person(ME, SELF).set(oldToMap({fullName: 'Мен Ўзим', gender: 'male'}), {merge: true})));
  await check('P8 эгаси ўз рўйхатини ўқийди (get ва orderBy fullName) — ўтади', async () => {
    await assertSucceeds(person(ME, SRV).get());
    await assertSucceeds(as(ME).collection(`relatives/${ME}/people`).orderBy('fullName').get());
  });
  await check('P9 P1-P7 дан кейин сервер майдонлари ўзгармаган', async () => {
    const d = await readPerson(SRV);
    for (const f of SERVER_FIELDS) {
      const a = d[f] && d[f].toMillis ? d[f].toMillis() : d[f];
      const b = REAL[f] && REAL[f].toMillis ? REAL[f].toMillis() : REAL[f];
      if (a !== b) throw new Error(`${f} = ${JSON.stringify(d[f])}`);
    }
  });

  // ── Сервер майдонлари (рад этилиши шарт) ──
  await seed();
  for (const f of SERVER_FIELDS) {
    await check(`N1 update set(merge) ${f} (майдони йўқ ёзувга) — рад`, () =>
      assertFails(person(ME, PLAIN).set({[f]: REAL[f]}, {merge: true})));
  }
  await check('N2 update() мавжуд сервер қийматини ўзгартиради (isDeceased true → false) — рад', () =>
    assertFails(person(ME, SRV).update({isDeceased: false})));
  await check('N3 сервер майдонини ўчириш (linkPairKey: FieldValue.delete) — рад (чегара)', () =>
    assertFails(person(ME, SRV).update({linkPairKey: FV.delete()})));
  await check('N4 merge\'сиз тўлиқ set() сервер майдонларини олиб ташлайди — рад', () =>
    assertFails(person(ME, SRV).set(oldToMap({fullName: 'Бобо', gender: 'male'}))));
  await check('N5 CRM таҳрири + битта сервер майдони бир ёзувда — бутун ёзув рад', () =>
    assertFails(person(ME, SRV).set({notes: 'x', deathYear: 1999}, {merge: true})));
  for (const f of SERVER_FIELDS) {
    await check(`N6 create ${f} (ҳақиқий қиймат) билан — рад`, () =>
      assertFails(person(ME, `p_c_${f}`).set(oldToMap({fullName: 'Янги', [f]: REAL[f]}))));
  }
  for (const f of SERVER_FIELDS) {
    await check(`N7 create ${f}: ${JSON.stringify(EMPTY[f])} (бўш қиймат) — рад (чегара)`, () =>
      assertFails(person(ME, `p_e_${f}`).set(oldToMap({fullName: 'Янги', [f]: EMPTY[f]}), {merge: true})));
  }
  await check('N8 бошқа фойдаланувчи менинг ёзувимга сервер майдони — рад', () =>
    assertFails(person(OTHER, PLAIN).set({isDeceased: true}, {merge: true})));
  await check('N9 админ клиенти менинг ёзувимга сервер майдони — рад (фақат сервер)', () =>
    assertFails(person(ADMIN, PLAIN).set({linkPairKey: PAIR}, {merge: true})));
  await check('X1 рад этилгандан кейин: p_plain\'да сервер майдони йўқ, p_srv ўзгармаган, create бўлмаган', async () => {
    const plain = await readPerson(PLAIN);
    const leaked = SERVER_FIELDS.filter((f) => f in plain);
    if (leaked.length) throw new Error(`p_plain: ${leaked.join(',')}`);
    const srv = await readPerson(SRV);
    if (srv.isDeceased !== true || srv.linkPairKey !== PAIR || srv.deathYear !== 2001 || srv.fullName !== 'Бобо') {
      throw new Error(`p_srv: ${JSON.stringify({isDeceased: srv.isDeceased, deathYear: srv.deathYear, name: srv.fullName})}`);
    }
    for (const f of SERVER_FIELDS) {
      if (await readPerson(`p_c_${f}`)) throw new Error(`p_c_${f} яратилган`);
      if (await readPerson(`p_e_${f}`)) throw new Error(`p_e_${f} яратилган`);
    }
  });

  // ── Эски қоидалар (ўзгармаган) ──
  await seed();
  await check('R1 create isSelf: true — рад (ўзгармаган)', () =>
    assertFails(person(ME, 'p_fake_self').set(oldToMap({fullName: 'Сохта', isSelf: true}))));
  await check('R2 мижоз ёзувни ўчиради — рад (фақат deleteRelativePerson)', () =>
    assertFails(person(ME, PLAIN).delete()));
  await check('R3 «Мен» ёзувида isSelf true → false — рад (ўзгармаган)', () =>
    assertFails(person(ME, SELF).update({isSelf: false})));
  await check('R4 бошқа фойдаланувчи менинг рўйхатимни ўқийди — рад', async () => {
    await assertFails(person(OTHER, PLAIN).get());
    await assertFails(as(OTHER).collection(`relatives/${ME}/people`).get());
  });

  // ── Янги сервер коллекциялари (мижозга ёпиқ) ──
  await seed();
  await check('C1 компонент аъзоси tree_components/{cid} ни ўқийди — рад', () =>
    assertFails(as(ME).doc(`tree_components/${CMP}`).get()));
  await check('C2 tree_components рўйхати — рад', () =>
    assertFails(as(ME).collection('tree_components').get()));
  await check('C3 tree_components га ёзиш (lease, янги, ўчириш) — рад', async () => {
    await assertFails(as(ME).doc(`tree_components/${CMP}`).set({lease: {until: new Date(), by: ME}}, {merge: true}));
    await assertFails(as(ME).doc('tree_components/cmp_new').set({schemaV: 1, nodeCount: 0}));
    await assertFails(as(ME).doc(`tree_components/${CMP}`).delete());
  });
  await check('C4 snap/{i}: ўқиш, рўйхат, ёзиш — рад', async () => {
    await assertFails(as(ME).doc(`tree_components/${CMP}/snap/0`).get());
    await assertFails(as(ME).collection(`tree_components/${CMP}/snap`).get());
    await assertFails(as(ME).doc(`tree_components/${CMP}/snap/1`).set({nodes: []}));
  });
  await check('C5 tree_ops: эгаси ўқиш, рўйхат, олдиндан create, update, delete — рад', async () => {
    await assertFails(as(ME).doc(`tree_ops/${ME}_op1`).get());
    await assertFails(as(ME).collection('tree_ops').get());
    await assertFails(as(ME).doc(`tree_ops/${ME}_op2`).set({kind: 'add_relative', result: {ok: true, nodeId: 'x'}}));
    await assertFails(as(ME).doc(`tree_ops/${ME}_op1`).update({result: {ok: true, nodeId: 'y'}}));
    await assertFails(as(ME).doc(`tree_ops/${ME}_op1`).delete());
  });
  await check('C6 админ клиенти ҳам: tree_components, snap, tree_ops — рад', async () => {
    await assertFails(as(ADMIN).doc(`tree_components/${CMP}`).get());
    await assertFails(as(ADMIN).doc(`tree_components/${CMP}/snap/0`).get());
    await assertFails(as(ADMIN).doc(`tree_ops/${ME}_op1`).get());
    await assertFails(as(ADMIN).doc(`tree_ops/${ADMIN}_op9`).set({kind: 'x'}));
  });
  await check('C8 (аудит F1/F8) tree_claim_leases ва tree_undo_private: эгаси, админ, кирмаган — ўқиш/рўйхат/ёзиш рад', async () => {
    for (const db of [as(ME), as(ADMIN), unauth()]) {
      await assertFails(db.doc(`tree_claim_leases/${CMP}`).get());
      await assertFails(db.collection('tree_claim_leases').get());
      await assertFails(db.doc(`tree_claim_leases/${CMP}`).set({inviteId: 'i', uid: ME, started: false}, {merge: true}));
      await assertFails(db.doc('tree_claim_leases/cmp_x').set({inviteId: 'i', uid: ME, until: new Date(), started: false}));
      await assertFails(db.doc(`tree_claim_leases/${CMP}`).delete());
      await assertFails(db.doc('tree_undo_private/h1').get());
      await assertFails(db.collection('tree_undo_private').get());
      await assertFails(db.doc('tree_undo_private/h1').set({moves: []}, {merge: true}));
      await assertFails(db.doc('tree_undo_private/h2').set({moves: []}));
      await assertFails(db.doc('tree_undo_private/h1').delete());
    }
  });
  await check('C7 кирмаган: tree_components ва tree_ops — рад', async () => {
    await assertFails(unauth().doc(`tree_components/${CMP}`).get());
    await assertFails(unauth().doc(`tree_ops/${ME}_op1`).get());
  });

  // ── Telegram таклифи (токен ҳужжати; rules ўзгармаган) ──
  await check('I1 бегона t_<hash> таклифини ўқийди (toUid: null) — рад', () =>
    assertFails(as(OTHER).doc(`tree_link_invites/${TG_INVITE}`).get()));
  await check('I2 таклиф қилувчи (fromUid) ўз таклифини ўқийди — ўтади', () =>
    assertSucceeds(as(ME).doc(`tree_link_invites/${TG_INVITE}`).get()));
  await check('I3 мижоз t_<hash> таклиф ҳужжатини ўзи яратади — рад', () =>
    assertFails(as(OTHER).doc(`tree_link_invites/t_${'cd'.repeat(32)}`).set({
      channel: 'telegram', fromUid: OTHER, toUid: OTHER, fromNodeId: 'n1', status: 'pending',
    })));
  await check('I4 таклиф ҳолатини мижоз ўзгартиради (бекор / ўзига олиш) — рад', async () => {
    await assertFails(as(ME).doc(`tree_link_invites/${TG_INVITE}`).update({status: 'cancelled'}));
    await assertFails(as(OTHER).doc(`tree_link_invites/${TG_INVITE}`).update({toUid: OTHER, status: 'claiming'}));
  });
  await check('I5 бегона `toUid == null` сўрови билан Telegram таклифларини тополмайди — рад', () =>
    assertFails(as(OTHER).collection('tree_link_invites').where('toUid', '==', null).get()));

  // ── tree_persons (ўзгармаган: фақат сервер ёзади) ──
  await check('T1 аъзо tree_persons га claimLock / isDeceased / olderThanIds ёзади — рад', async () => {
    await assertFails(as(ME).doc(`tree_persons/${SELF}`).update({claimLock: {inviteId: 'i', uid: ME, started: false}}));
    await assertFails(as(ME).doc(`tree_persons/${SELF}`).update({isDeceased: true}));
    await assertFails(as(ME).doc(`tree_persons/${SELF}`).update({olderThanIds: ['n1']}));
  });

  await env.cleanup();
  const failed = results.filter((x) => !x).length;
  console.log(`\n${results.length - failed}/${results.length} passed`);
  process.exit(failed ? 1 : 0);
}

main().catch((e) => {
  console.error('FATAL', e);
  process.exit(1);
});
