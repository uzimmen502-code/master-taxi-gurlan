/**
 * Шажара: иккиланган «Мен» тугунларини тозалаш (эга 2026-12-25 «160 дан олдин тузат»).
 *
 * Нима учун: `ensureTreeForUid` / `ensureMyTree` транзакциясиз эди — рўйхатдан ўтишда иккита сервер иши бир вақтда «Мен»
 *   тугунини яратарди; `users.treePersonId` охиргисини кўрсатади, биринчиси (D) етим қолган: `tree_persons/{D}`
 *   (claimedBy = createdBy = ownerUid = ўзи) + `relatives/{uid}/people/{D}` (isSelf). Код тузатилди
 *   (tree_core.ensureSelfNode, тест: test/tree_self_race_cf.test.js); бу восита ЭСКИ нусхаларни олиб ташлайди.
 *
 * Икки тур нусха (production 2026-12-25): (а) тугунда claimedBy = ўзи (90 та); (б) эски код (2026-07) қолдирган — тугунда
 *   claimedBy БЎШ, ownerUid = createdBy = ўзи, шахсий ёзуви isSelf (11 та). (б) фақат isSelf ёзуви бор ВА ҳақиқий «Мен» билан
 *   бир вақтда (≤ 10 дақиқа) яратилган бўлса нусха саналади — оддий қариндош тугунлари ҳеч қачон номзод бўлмайди.
 *
 * Нима ўчади (фақат ҳамма шарт бажарилса — қуйида `cleanOne`): `tree_persons/{D}`, `relatives/{uid}/people/{D}`,
 *   `holiday_birthday_index/{uid}_{D}` (бўлса); `holiday_self_birthday_index/{uid}` D'ни кўрсатса — ҳақиқий «Мен» (S)га
 *   кўчирилади (акс ҳолда ёзув ўчганда `onRelativeBirthdayIndex` триггери фойдаланувчининг ўз туғилган куни индексини
 *   ўчириб юборарди). Ҳақиқий «Мен» (S), `users/{uid}`, бошқа тугунлар ва тарих — ТЕГИЛМАЙДИ.
 *   Триггерлар: `onRelativePersonWrite` (ўчириш) → `releaseOwnedNode` тугунни топмайди (`missing`) — ҳеч нарса қилмайди.
 *
 * Қачон ЎЧИРИЛМАЙДИ (SKIP, сабаб коди билан ҳисоботда): D'да ўз маълумоти бор (S'да йўқ ёки S'да бўш қиймат; профил
 *   майдонидаги фарқ фақат S'да янгироқ қиймат бўлса ва D яратилгандан кейин тегилмаган бўлса «эскирган» саналади), боғланиши бор, унга бирор
 *   тугун/ёзув/таклиф/redirect ишора қилади, расмлари бор, комплект бошқа, claim давом этмоқда, `users.treePersonId`
 *   ноаниқ ва ҳ.к. Шубҳа бўлса — ўчирилмайди.
 *
 * «Профил устун» қоидаси (эга 2026-12-25 «Ҳа, тайёрла»): «Мен» ёзувининг исм/расм/жинс/сана/телефон/манзили профилдан
 *   олинади (tree_core.syncSelfRelativePerson — ягона манба `users/{uid}`). Шунинг учун D'даги фарқли профил майдони ўз
 *   маълумот ЭМАС, агар профилда шу майдон БЎШ ЭМАС ва ҳақиқий «Мен» шу қийматда (ёки бўш) бўлса — D кейин тегилган бўлса
 *   ҳам (`stale_vs_profile`). Профилда бўш майдон, профилга тенг бўлмаган ҳақиқий «Мен», профилдан келмайдиган майдон
 *   (изоҳ, вафот ва ҳ.к.) — аввалгидек ЎЧИРИЛМАЙДИ. Профилдаги сана матн «КК.ОО.ЙЙЙЙ» бўлса ҳам ўқилади (фақат солиштириш).
 *
 * `--merge` (эга 2026-12-25 «Ҳа, тайёрла»; сукутда ЎЧИҚ — рад кодлари аввалгидек): нусханинг ўз боғланиши бор ёки унга
 *   бошқа тугун/ёзув ишора қилади (фарзандлар, турмуш ўртоғи нотўғри «Мен»га уланган) — БИТТА транзакцияда: нусханинг
 *   ота/она/турмуш ўртоғи ҳақиқий «Мен»нинг БЎШ жойига; нусхага ишора қилган тугунлар ва шу одамнинг шахсий ёзувлари
 *   ҳақиқий «Мен»га; `tree_redirects/{D}` → S (серверда бирлаштириш қолдирадиган из — эски id келса ҳақиқий «Мен»
 *   топилади; ёзув ўчганда триггер тугунга тегмайди); сўнг нусха ўчади. Натижа сервердаги `mergeTreePersons` билан
 *   бир хил (тест C11 иккаласини солиштиради). Рад: боғланишлар зид (иккала «Мен»да ҳар хил), ишора бошқа оиладан ёки
 *   бошқа одамнинг ёзувидан, ҳақиқий «Мен» тугунининг эгаси бошқа одам, ўзига ишора. Тарихга (tree_history) ёзилмайди —
 *   аудит ва қайтариш шу воситада (backup: ҳар ўзгарган ҳужжатнинг before-image'и + қайси майдон нимага ўзгаргани;
 *   `--restore` фақат восита ёзган қиймат ҳали турган майдонни қайтаради).
 *
 * Хавфсизлик (27, 28-банд; SYSTEM GUARD 3.3): `--project` МАЖБУРИЙ; сукут — DRY RUN (ҲЕЧ НАРСА ёзилмайди; текширувлар
 *   --apply билан БИР ХИЛ код орқали). `--apply` production'да фақат `--confirm-production <project>` билан (C босқичи
 *   рухсати, DRY RUN ҳисоботини эга кўргандан кейин). DRY RUN ҳам production'ни ЎҚИЙДИ — унга ҳам рухсат керак.
 *   Backup (ёзувдан ОЛДИН, NDJSON): functions/tools/backup/dupself_<project>_<runId>.ndjson — тегиладиган ҳужжатларнинг
 *   тўлиқ before-image'и (телефонлар бор → commit ҚИЛИНМАЙДИ; backup/ gitignore'да). Прогресс:
 *   functions/tools/backup/dupself_<project>.progress.json. Ҳар ўчириш — транзакцияда (шартлар қайта текширилади) ва
 *   `admin_audit/tree_dup_self_<runId>` билан бирга. Қайта юриш зарарсиз (қолган нусхаларгина топилади). Консолда
 *   телефон — фақат охирги 4 рақам. Бир марталик восита: `tree_persons` тўлиқ ўқилади (бўлаклаб).
 *
 *   node functions/tools/cleanup_duplicate_self_nodes.js --project <id>                          # DRY RUN ҳисоботи
 *   node functions/tools/cleanup_duplicate_self_nodes.js --project <id> --apply [--limit N] [--uid <uid>]
 *   … [--merge]   # DRY RUN'да ҳам, --apply'да ҳам: боғланиши бор нусхалар бирлаштириш режасига киради
 *   node functions/tools/cleanup_duplicate_self_nodes.js --project <id> --verify [--backup <backup.ndjson>]
 *   node functions/tools/cleanup_duplicate_self_nodes.js --project <id> --restore <backup.ndjson> [--apply]   # қайтариш
 *   Эмулятор: FIRESTORE_EMULATOR_HOST=127.0.0.1:<p> … --project demo-xxx. Production — раҳбарнинг ADC'си
 *   (service-account файли ИШЛАТИЛМАЙДИ).
 */
'use strict';

const fs = require('fs');
const path = require('path');
const { encodeValue, decodeValue, makeDeps: makeCoreDeps } = require('./migrate_family_links_to_tree');

const PAGE = 300;
const BACKUP_DIR = path.join(__dirname, 'backup');
const AUDIT_KIND = 'tree_duplicate_self_cleanup';
const ACTOR = 'tool:cleanup_duplicate_self_nodes';
const REASON = 'Иккиланган «Мен» тугуни (ensureTreeForUid пойгаси) — эга 2026-12-25';
const LINK_FIELDS = ['fatherId', 'motherId', 'spouseId'];
/** Профилдан олинадиган майдонлар (tree_core.profileSelfFields) — D яратилгандан кейин тегилмаган бўлса, фарқ = эскирган нусха. */
const PROFILE_FIELDS = new Set(['fullName', 'photoUrl', 'gender', 'birthDate', 'phone', 'address']);
const NODE_IGNORE = new Set(['createdAt', 'updatedAt', 'claimedBy', 'ownerUid', 'createdBy', 'componentId', ...LINK_FIELDS]);
const REC_IGNORE = new Set(['createdAt', 'updatedAt', 'isSelf', 'relationDegree', ...LINK_FIELDS]);
/** D «яратилгандан кейин тегилмаган»: охирги ўзгариш яратилишдан шунча вақт ичида. */
const UNTOUCHED_WINDOW_MS = 10 * 60 * 1000;

const tail4 = (v) => `***${String(v || '').replace(/\D/g, '').slice(-4)}`;
const shortId = (v) => String(v || '').slice(0, 6);

function parseArgs(argv) {
  const val = (flag) => {
    const i = argv.indexOf(flag);
    if (i < 0) return undefined;
    return argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : '';
  };
  const limit = Number(val('--limit'));
  return {
    project: val('--project'), apply: argv.includes('--apply'), verify: argv.includes('--verify'), backup: val('--backup'),
    merge: argv.includes('--merge'),
    restore: val('--restore'), uid: val('--uid'), confirmProduction: val('--confirm-production'),
    limit: Number.isSafeInteger(limit) && limit > 0 ? limit : null,
  };
}

/** Production'га ёзиш қулфи: `--apply` фақат эмуляторда ёки `--confirm-production <project>` билан. */
function assertWriteAllowed(args, env = process.env) {
  if (!args.project) throw new Error('--project majburiy');
  const writes = !!args.apply && !args.verify;
  if (writes && !env.FIRESTORE_EMULATOR_HOST && args.confirmProduction !== args.project) {
    throw new Error('PRODUCTION --apply: C bosqichi ruxsati va --confirm-production <project> kerak');
  }
  return writes;
}

/** Боғлиқликлар (эмулятор ёки ADC) — миграция воситасиники: { admin, db, core } (core — tree_core ёрдамчилари). */
function makeDeps(project, opts = {}) {
  return makeCoreDeps(project, opts);
}

const isEmpty = (v) => v === undefined || v === null || v === '' || v === false
  || (Array.isArray(v) && !v.length)
  || (typeof v === 'object' && typeof v.toMillis !== 'function' && !Array.isArray(v) && !Object.keys(v).length);
const ms = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : null);
function same(a, b) {
  if (ms(a) !== null || ms(b) !== null) return ms(a) === ms(b);
  if (a === b) return true;
  return JSON.stringify(encodeValue(a)) === JSON.stringify(encodeValue(b === undefined ? null : b));
}
/** D'даги бўш бўлмаган, S'дагидан фарқли майдонлар номи. */
function ownKeys(d, s, ignore) {
  return Object.keys(d || {}).filter((k) => !ignore.has(k) && !isEmpty(d[k]) && !same(d[k], (s || {})[k]));
}

/**
 * Профилдаги туғилган сана — фақат СОЛИШТИРИШ учун: сервер ўқийдиган шакллар (core.parseBirthDateValue) ёки матн
 * «КК.ОО.ЙЙЙЙ» (production 2026-12-25: 43 профилда шундай; сервер бу шаклни ўқимайди — ҳақиқий «Мен»да сана бўш қолган).
 */
function profileBirthDate(core, raw) {
  const parsed = core.parseBirthDateValue(raw);
  if (parsed) return parsed;
  const m = /^(\d{1,2})[./-](\d{1,2})[./-](\d{4})$/.exec(String(raw || '').trim());
  return m ? core.parseBirthDateValue(`${m[3]}-${m[2].padStart(2, '0')}-${m[1].padStart(2, '0')}`) : null;
}
/** Профилдан келадиган «Мен» майдонлари (tree_core.profileSelfFields — ягона манба). Исм йўқ профил («Мен» ўрнини босар) — бўш. */
function profileValues(core, user) {
  const u = user || {};
  const p = core.profileSelfFields(u);
  const named = String(u.name || u.fullName || u.displayName || '').trim();
  return { fullName: named ? p.fullName : '', photoUrl: p.photoUrl, gender: p.gender, phone: p.phone, address: p.address,
    birthDate: p.birthDate || profileBirthDate(core, u.birthDate) };
}
const sameProfileValue = (core, k, a, b) => (k === 'birthDate' ? core.treeDateSame(a, b) : same(a, b));

/**
 * Номзодлар (фақат ўқиш): (1) бутун `tree_persons` (бўлаклаб) → бир одам эгаллаган 2+ тугун; (2) ҳар фойдаланувчининг
 * ҳақиқий «Мен»идан (`users.treePersonId`) бошқа isSelf шахсий ёзувлари — эски турни (тугунда claimedBy бўш) шу топади.
 */
async function scanCandidates({ db, admin }, { uid: onlyUid = '' } = {}) {
  const byClaimer = new Map();
  let nodes = 0;
  if (onlyUid) {
    const s = await db.collection('tree_persons').where('claimedBy', '==', onlyUid).get();
    nodes = s.size;
    byClaimer.set(onlyUid, s.docs.map((d) => d.id));
  } else {
    let last = null;
    for (;;) {
      let q = db.collection('tree_persons').orderBy(admin.firestore.FieldPath.documentId()).limit(PAGE);
      if (last) q = q.startAfter(last);
      const s = await q.get();
      if (s.empty) break;
      for (const d of s.docs) {
        nodes += 1;
        const c = String((d.data() || {}).claimedBy || '');
        if (!c) continue;
        if (!byClaimer.has(c)) byClaimer.set(c, []);
        byClaimer.get(c).push(d.id);
      }
      last = s.docs[s.docs.length - 1].id;
    }
  }
  const multi = [...byClaimer.entries()].filter(([, ids]) => ids.length >= 2).sort((a, b) => (a[0] < b[0] ? -1 : 1));
  const candidates = [];
  for (let i = 0; i < multi.length; i += 100) {
    const part = multi.slice(i, i + 100);
    const users = await db.getAll(...part.map(([u]) => db.collection('users').doc(u)));
    part.forEach(([u, ids], j) => {
      const selfId = String(((users[j].data() || {}).treePersonId) || '');
      for (const id of ids.sort()) if (id !== selfId) candidates.push({ uid: u, dupId: id, selfId, via: 'claimed' });
    });
  }
  const seen = new Set(candidates.map((c) => `${c.uid}|${c.dupId}`));
  let users = 0;
  const visit = async (uid, selfId) => {
    users += 1;
    if (!selfId) return;
    const q = await db.collection('relatives').doc(uid).collection('people').where('isSelf', '==', true).select().get();
    for (const d of q.docs) {
      if (d.id === selfId || seen.has(`${uid}|${d.id}`)) continue;
      seen.add(`${uid}|${d.id}`);
      candidates.push({ uid, dupId: d.id, selfId, via: 'record' });
    }
  };
  if (onlyUid) {
    const u = await db.collection('users').doc(onlyUid).get();
    await visit(onlyUid, String(((u.data() || {}).treePersonId) || ''));
  } else {
    let last = null;
    for (;;) {
      let q = db.collection('users').orderBy(admin.firestore.FieldPath.documentId()).select('treePersonId').limit(PAGE);
      if (last) q = q.startAfter(last);
      const s = await q.get();
      if (s.empty) break;
      for (const d of s.docs) await visit(d.id, String(((d.data() || {}).treePersonId) || ''));
      last = s.docs[s.docs.length - 1].id;
    }
  }
  candidates.sort((a, b) => (a.uid === b.uid ? (a.dupId < b.dupId ? -1 : 1) : (a.uid < b.uid ? -1 : 1)));
  return { nodes, claimers: byClaimer.size, users, usersWithDuplicates: new Set(candidates.map((c) => c.uid)).size, candidates };
}

/**
 * Битта номзод: шартлар ТРАНЗАКЦИЯДА қайта ўқиб текширилади; [apply] бўлса — backup, сўнг ёзиш (шу транзакцияда).
 * DRY RUN айнан шу йўлдан ўтади (ёзувсиз). Қайтаради: { uid, dupId, selfId, status, code, … }; status:
 * delete|deleted — нусха ўчади; merge|merged ([merge] берилганда) — нусханинг боғланишлари ҳақиқий «Мен»га кўчади, сўнг
 * нусха ўчади; skip (сабаб коди билан); gone.
 */
async function cleanOne({ db, admin, core }, cand, { apply = false, merge = false, runId = '', onBackup = null, nowMs = Date.now() } = {}) {
  const { uid, dupId: D, selfId: S } = cand;
  const base = { uid, dupId: D, selfId: S };
  const skip = (code, extra = {}) => ({ ...base, status: 'skip', code, ...extra });
  if (!S) return skip('SELF_POINTER_UNCLEAR');
  const tp = (id) => db.collection('tree_persons').doc(id);
  const people = db.collection('relatives').doc(uid).collection('people');
  const refs = {
    user: db.collection('users').doc(uid), nodeD: tp(D), nodeS: tp(S), recD: people.doc(D), recS: people.doc(S),
    selfIdx: db.collection('holiday_self_birthday_index').doc(uid),
    bdIdx: db.collection('holiday_birthday_index').doc(`${uid}_${D}`),
    redirD: db.collection('tree_redirects').doc(D),
  };
  const ts = () => admin.firestore.FieldValue.serverTimestamp();
  // DRY RUN — фақат-ўқиш транзакцияси (қулф олинмайди, ёзиш имкони йўқ).
  return db.runTransaction(async (t) => {
    const keys = Object.keys(refs);
    const snaps = await t.getAll(...keys.map((k) => refs[k]));
    const s = Object.fromEntries(keys.map((k, i) => [k, snaps[i]]));
    const data = (k) => (s[k].exists ? (s[k].data() || {}) : null);
    const user = data('user'); const nodeD = data('nodeD'); const nodeS = data('nodeS');
    const recD = data('recD'); const recS = data('recS'); const selfIdx = data('selfIdx');

    if (!nodeD && !recD) return { ...base, status: 'gone', code: 'DUP_MISSING' };
    if (!user) return skip('USER_MISSING');
    if (String(user.treePersonId || '') !== S || S === D) return skip('SELF_POINTER_CHANGED');
    if (!nodeS) return skip('SELF_NODE_MISSING');
    // Ҳақиқий «Мен» меникими — tree_core.treeSelfNodeIsMine қоидаси (claimedBy = ўзи ёки claimedBy бўш + ownerUid = ўзи).
    if (!(nodeS.claimedBy === uid || (isEmpty(nodeS.claimedBy) && nodeS.ownerUid === uid))) return skip('SELF_NOT_CLAIMED');
    if (!nodeD) return skip('DUP_NODE_MISSING');
    const unclaimed = isEmpty(nodeD.claimedBy);
    if ((!unclaimed && nodeD.claimedBy !== uid) || nodeD.createdBy !== uid || nodeD.ownerUid !== uid) return skip('DUP_NOT_OWN');
    if (unclaimed) {
      // Эски тур: claimedBy йўқ — «Мен» нусхаси экани isSelf ёзуви ВА ҳақиқий «Мен» билан бир вақтда яратилгани билан исботланади.
      if (!recD || recD.isSelf !== true) return skip('UNCLAIMED_NOT_SELF');
      const cD = ms(nodeD.createdAt); const cS = ms(nodeS.createdAt);
      if (cD === null || cS === null || Math.abs(cD - cS) > UNTOUCHED_WINDOW_MS) return skip('UNCLAIMED_NOT_RACE');
    }
    if (String(nodeD.componentId || '') !== String(nodeS.componentId || '')) return skip('COMPONENT_DIFFERS');
    if (nodeD.claimLock || nodeS.claimLock) return skip('CLAIM_IN_PROGRESS');
    if (recD && recD.isSelf !== true) return skip('REC_NOT_SELF');
    const hasLinks = LINK_FIELDS.some((f) => !isEmpty(nodeD[f]) || (recD && !isEmpty(recD[f])));
    if (hasLinks && !merge) return skip('DUP_HAS_LINKS');
    if (s.redirD.exists) return skip('DUP_REDIRECT');

    const any = async (q) => !(await t.get(q.limit(1))).empty;
    // Нусхага ишора қилувчилар: сукутда — биттаси бўлса ҳам рад; [merge] — ҳаммаси ўқилади (ҳақиқий «Мен»га кўчирилади).
    const refNodes = new Map(); const refRecs = new Map(); // йўл → { ref, id, data, fields }
    for (const f of LINK_FIELDS) {
      const qNodes = db.collection('tree_persons').where(f, '==', D);
      const qRecs = db.collectionGroup('people').where(f, '==', D);
      if (!merge) {
        if (await any(qNodes)) return skip('DUP_REFERENCED', { by: `tree_persons.${f}` });
        if (await any(qRecs)) return skip('DUP_REFERENCED', { by: `people.${f}` });
        continue;
      }
      for (const [map, q] of [[refNodes, qNodes], [refRecs, qRecs]]) {
        for (const d of (await t.get(q)).docs) {
          if (!map.has(d.ref.path)) map.set(d.ref.path, { ref: d.ref, id: d.id, data: d.data() || {}, fields: [] });
          map.get(d.ref.path).fields.push(f);
        }
      }
    }
    if (await any(db.collection('tree_redirects').where('to', '==', D))) return skip('DUP_REDIRECT');
    if (await any(db.collection('tree_link_invites').where('fromNodeId', '==', D))) return skip('DUP_IN_INVITE');
    if (await any(db.collection('tree_link_invites').where('toUid', '==', uid).where('status', '==', 'claiming'))) return skip('CLAIM_IN_PROGRESS');
    if (await any(refs.recD.collection('photos'))) return skip('DUP_HAS_PHOTOS');

    // D'нинг ўз маълумоти борми (S'да йўқ қиймат)? Профил майдонидаги фарқ ўз маълумот ЭМАС, агар:
    //  (а) «эскирган-тегилмаган»: D яратилгандан кейин тегилмаган ВА S'да шу майдон БЎШ ЭМАС (S янгироқ қиймат олган), ёки
    //  (б) «профил устун»: профилда шу майдон БЎШ ЭМАС ва S шу қийматда (ёки бўш) — «Мен» майдонлари профилдан олинади.
    // Қолгани (профилда ҳам, S'да ҳам йўқ қиймат; профилдан келмайдиган майдон) — ягона нусха бўлиши мумкин: ЎЧИРИЛМАЙДИ.
    const sRec = { ...nodeS, ...(recS || {}) };
    const ownNode = ownKeys(nodeD, nodeS, NODE_IGNORE);
    const ownRec = ownKeys(recD, sRec, REC_IGNORE);
    const own = [...new Set([...ownNode, ...ownRec])].sort();
    const missingInSelf = [...new Set([...ownNode.filter((k) => isEmpty(nodeS[k])), ...ownRec.filter((k) => isEmpty(sRec[k]))])].sort();
    const created = [ms(nodeD.createdAt), recD ? ms(recD.createdAt) : null].filter((x) => x !== null);
    const updated = [ms(nodeD.updatedAt), recD ? ms(recD.updatedAt) : null].filter((x) => x !== null);
    const untouched = created.length > 0 && updated.length > 0 && Math.max(...updated) - Math.min(...created) <= UNTOUCHED_WINDOW_MS;
    let reason = 'identical';
    if (own.length) {
      const P = profileValues(core, user);
      const realOf = (k) => [...(ownNode.includes(k) ? [nodeS[k]] : []), ...(ownRec.includes(k) ? [sRec[k]] : [])];
      const staleUntouched = (k) => untouched && !missingInSelf.includes(k);
      const byProfile = (k) => !isEmpty(P[k]) && realOf(k).every((v) => isEmpty(v) || sameProfileValue(core, k, v, P[k]));
      if (own.some((k) => !PROFILE_FIELDS.has(k) || !(staleUntouched(k) || byProfile(k)))) {
        return skip('DUP_HAS_OWN_DATA', { fields: own, untouched, missingInSelf });
      }
      reason = own.every(staleUntouched) ? 'stale_profile' : 'stale_vs_profile';
    }
    // Ўз туғилган куни индекси D'ни кўрсатса — S'га кўчади (сана бир хил бўлсагина; акс ҳолда қўл билан кўриш керак).
    const moveSelfIdx = !!selfIdx && selfIdx.personId === D;
    if (moveSelfIdx && !same((recD || nodeD).birthDate || null, (recS || nodeS).birthDate || null)) return skip('SELF_BIRTHDAY_INDEX_MISMATCH');

    // [merge] режаси: нусханинг боғланишлари ҳақиқий «Мен»нинг бўш жойига, нусхага ишоралар — ҳақиқий «Мен»га.
    let mp = null;
    if (hasLinks || refNodes.size || refRecs.size) {
      const comp = String(nodeS.componentId || '');
      if (nodeS.ownerUid !== uid) return skip('MERGE_SELF_SHARED'); // «Мен» тугунининг бошқа эгаси бор — унинг нусхаси ҳам ўзгарарди
      const fill = {};
      for (const f of LINK_FIELDS) {
        const d = isEmpty(nodeD[f]) ? null : nodeD[f];
        if (recD && !isEmpty(recD[f]) && recD[f] !== d) return skip('MERGE_RECORD_LINK_MISMATCH', { field: f });
        if (d === null) continue;
        if (d === S || d === D) return skip('MERGE_SELF_LINK', { field: f });
        if ((!isEmpty(nodeS[f]) && nodeS[f] !== d) || (recS && !isEmpty(recS[f]) && recS[f] !== d)) return skip('MERGE_LINK_CONFLICT', { field: f });
        if (isEmpty(nodeS[f])) fill[f] = d;
      }
      const targets = [...new Set(Object.values(fill))];
      if (targets.length) {
        const tSnaps = await t.getAll(...targets.map(tp));
        if (tSnaps.some((x) => !x.exists || String((x.data() || {}).componentId || '') !== comp)) return skip('MERGE_LINK_TARGET_BAD');
      }
      for (const r of refNodes.values()) {
        if (r.id === S) return skip('MERGE_SELF_LINK', { by: 'tree_persons' });
        if (String(r.data.componentId || '') !== comp) return skip('MERGE_REF_OTHER_COMPONENT');
        if (r.data.claimLock) return skip('CLAIM_IN_PROGRESS');
      }
      for (const r of refRecs.values()) {
        if (r.ref.parent.path !== people.path) return skip('MERGE_REF_FOREIGN_RECORD'); // бошқа одамнинг шахсий ёзуви — тегилмайди
        if (r.id === S || r.id === D) return skip('MERGE_SELF_LINK', { by: 'people' });
      }
      mp = { fill, refNodes: [...refNodes.values()], refRecs: [...refRecs.values()] };
    }

    const type = unclaimed ? 'unclaimed' : 'claimed';
    const plan = { ...base, type, reason, fields: own, record: !!recD, birthdayIndex: s.bdIdx.exists, selfIndexMoved: moveSelfIdx,
      ...(mp ? { links: Object.keys(mp.fill).sort(), referrers: mp.refNodes.length, records: mp.refRecs.length } : {}) };
    if (!apply) return { ...plan, status: mp ? 'merge' : 'delete' };

    const touched = ['nodeD', ...(recD ? ['recD'] : []), ...(s.bdIdx.exists ? ['bdIdx'] : []), ...(moveSelfIdx ? ['selfIdx'] : [])];
    const rows = touched.map((k) => ({ path: refs[k].path, exists: true, data: data(k) }));
    const updates = []; // { ref, before, set } — фақат шу майдонлар ўзгаради
    if (mp) {
      if (Object.keys(mp.fill).length) {
        updates.push({ ref: refs.nodeS, before: nodeS, set: mp.fill });
        // «Мен» ёзувига тугундаги ота/она/турмуш ўртоғи ҳам (S1 I4 — syncSelfRelativePerson ҳам шундай қилади).
        const recFill = Object.fromEntries(Object.entries(mp.fill).filter(([k, v]) => recS && recS[k] !== v));
        if (Object.keys(recFill).length) updates.push({ ref: refs.recS, before: recS, set: recFill });
      }
      for (const r of [...mp.refNodes, ...mp.refRecs]) updates.push({ ref: r.ref, before: r.data, set: Object.fromEntries(r.fields.map((f) => [f, S])) });
      rows.push(...updates.map((u) => ({ path: u.ref.path, exists: true, data: u.before, op: 'update', set: u.set })));
      rows.push({ path: refs.redirD.path, exists: false, data: null, op: 'create', set: { to: S } });
    }
    if (onBackup) await onBackup(rows.map((r) => ({ ...r, cand: D })));
    t.delete(refs.nodeD);
    if (recD) t.delete(refs.recD);
    if (s.bdIdx.exists) t.delete(refs.bdIdx);
    if (moveSelfIdx) t.update(refs.selfIdx, { personId: S, updatedAt: ts() });
    for (const u of updates) t.update(u.ref, { ...u.set, updatedAt: ts() });
    if (mp) t.set(refs.redirD, { to: S, createdAt: ts() });
    t.set(db.collection('admin_audit').doc(`tree_dup_self_${runId}`), {
      kind: AUDIT_KIND, action: 'treeDuplicateSelfCleanup', actor: ACTOR, runId, reason: REASON, at: ts(),
      [mp ? 'merged' : 'deleted']: admin.firestore.FieldValue.increment(1),
      rows: admin.firestore.FieldValue.arrayUnion({ uid, dupId: D, selfId: S, why: reason, type,
        ...(mp ? { action: 'merge', links: plan.links, referrers: plan.referrers, records: plan.records } : {}), atMs: nowMs }),
    }, { merge: true });
    return { ...plan, status: mp ? 'merged' : 'deleted' };
  }, apply ? {} : { readOnly: true });
}

/** DRY RUN ёки --apply ([args.merge] — боғланиши бор нусхалар бирлаштирилади). Қайтаради: { runId, apply, scan, total, byStatus, byCode, byReason, rows, backupFile }. */
async function runClean(deps, args, log = () => {}) {
  const prefix = `dupself_${args.project}`;
  const runId = args.runId || `r${Date.now().toString(36)}`;
  const scan = await scanCandidates(deps, { uid: args.uid || '' });
  let backupFile = '';
  const onBackup = args.apply ? async (rows) => {
    if (!backupFile) {
      fs.mkdirSync(BACKUP_DIR, { recursive: true });
      backupFile = path.join(BACKUP_DIR, `${prefix}_${runId}.ndjson`);
    }
    fs.appendFileSync(backupFile, rows.map((r) => JSON.stringify({ path: r.path, exists: r.exists, data: encodeValue(r.data), cand: r.cand,
      ...(r.op ? { op: r.op, set: encodeValue(r.set) } : {}) })).join('\n') + '\n');
  } : null;
  const out = { runId, apply: !!args.apply, scan: { ...scan, candidates: scan.candidates.length }, total: 0,
    byStatus: {}, byCode: {}, byReason: {}, byType: {}, rows: [] };
  for (const cand of scan.candidates) {
    if (args.limit && out.total >= args.limit) break;
    out.total += 1;
    let r;
    try {
      r = await cleanOne(deps, cand, { apply: !!args.apply, merge: !!args.merge, runId, onBackup });
    } catch (e) {
      r = { ...cand, status: 'error', code: String((e && e.code) || 'EXCEPTION'), message: String((e && e.message) || e).slice(0, 200) };
    }
    out.byStatus[r.status] = (out.byStatus[r.status] || 0) + 1;
    if (r.code) out.byCode[r.code] = (out.byCode[r.code] || 0) + 1;
    if (r.reason) out.byReason[r.reason] = (out.byReason[r.reason] || 0) + 1;
    if (r.type) out.byType[r.type] = (out.byType[r.type] || 0) + 1;
    out.rows.push(r);
    log({ user: tail4(r.uid), dup: shortId(r.dupId), self: shortId(r.selfId), type: r.type, status: r.status, code: r.code || '', reason: r.reason || '',
      fields: r.fields && r.fields.length ? r.fields : undefined, missingInSelf: r.missingInSelf && r.missingInSelf.length ? r.missingInSelf : undefined,
      by: r.by, field: r.field, selfIndexMoved: r.selfIndexMoved || undefined, links: r.links, referrers: r.referrers, records: r.records });
    if (args.apply) {
      fs.mkdirSync(BACKUP_DIR, { recursive: true });
      fs.writeFileSync(path.join(BACKUP_DIR, `${prefix}.progress.json`), JSON.stringify({ runId, processed: out.total,
        of: scan.candidates.length, byStatus: out.byStatus, lastUser: tail4(r.uid) }));
    }
  }
  out.backupFile = backupFile;
  return out;
}

/** Backup қаторлари: бир номзоднинг бир йўли бир неча марта ёзилган бўлса (транзакция қайта уринган) — commit олдидаги ОХИРГИ
 *  нусха; ҳар хил номзодларники (битта «Мен»га икки нусха бирлашган) — алоҳида, ёзилиш тартибида. */
const readBackup = (file) => {
  const last = new Map();
  for (const l of fs.readFileSync(file, 'utf8').split('\n').filter(Boolean)) { const r = JSON.parse(l); last.set(`${r.cand || ''}|${r.path}`, r); }
  return last;
};

/** `--verify`: қолган нусхалар (қайта скан, ёзувсиз) + [backup] берилса — ўчирилганлар йўқлиги ва ҳақиқий «Мен» бутунлиги. */
async function runVerify(deps, args, log = () => {}) {
  const { db } = deps;
  const dry = await runClean(deps, { ...args, apply: false, limit: null });
  const out = { remaining: dry.total, wouldDelete: dry.byStatus.delete || 0, ...(args.merge ? { wouldMerge: dry.byStatus.merge || 0 } : {}),
    skipped: dry.byStatus.skip || 0, byCode: dry.byCode, checked: 0, bad: 0 };
  if (!args.backup) return out;
  const rows = readBackup(args.backup);
  for (const r of rows.values()) {
    if (r.op) { // бирлаштириш ёзган ҳужжат: восита ёзган қийматлар жойидами
      out.mergeDocs = (out.mergeDocs || 0) + 1;
      const cur = await db.doc(r.path).get();
      const set = decodeValue(r.set, deps.admin) || {};
      if (!cur.exists || !Object.keys(set).every((k) => same((cur.data() || {})[k], set[k]))) {
        out.bad += 1;
        log({ doc: `${r.path.split('/')[0]}/…/${shortId(r.path.split('/').pop())}`, issues: ['MERGE_WRITE_MISSING'] });
      }
      continue;
    }
    if (!r.path.startsWith('tree_persons/')) continue;
    out.checked += 1;
    const D = r.path.split('/')[1];
    const uid = String((r.data || {}).ownerUid || (r.data || {}).claimedBy || ''); // эски турда claimedBy бўш — ownerUid доим ўзи
    const issues = [];
    const [nodeD, recD, user] = await db.getAll(db.doc(r.path), db.doc(`relatives/${uid}/people/${D}`), db.doc(`users/${uid}`));
    if (nodeD.exists) issues.push('DUP_NODE_EXISTS');
    if (recD.exists) issues.push('DUP_RECORD_EXISTS');
    const S = String(((user.data() || {}).treePersonId) || '');
    if (!S || S === D) issues.push('SELF_POINTER_BAD');
    else {
      const nodeS = await db.doc(`tree_persons/${S}`).get();
      const ns = nodeS.data() || {};
      if (!nodeS.exists || !(ns.claimedBy === uid || (isEmpty(ns.claimedBy) && ns.ownerUid === uid))) issues.push('SELF_NODE_BAD');
    }
    const idx = await db.doc(`holiday_self_birthday_index/${uid}`).get();
    if (idx.exists && (idx.data() || {}).personId === D) issues.push('SELF_INDEX_POINTS_TO_DUP');
    if (issues.length) { out.bad += 1; log({ user: tail4(uid), dup: shortId(D), issues }); }
  }
  return out;
}

/**
 * `--restore <file>` (қайтариш), охирги ёзилгандан бошлаб. DRY — сони. Ўчирилган ҳужжат — қайта ёзилади (мавжуд ҳужжат
 * устидан ЁЗИЛМАЙДИ, индексдан ташқари). Бирлаштириш ўзгартирган ҳужжат — фақат восита ўзгартирган майдонлар ва фақат
 * ҳозир ҳам восита ёзган қийматда турса (кейин фойдаланувчи ўзгартирган бўлса — тегилмайди, `kept`). Восита яратган
 * redirect — ўзгармаган бўлса ўчади.
 */
async function runRestore(deps, args, log = () => {}) {
  const { db, admin } = deps;
  const rows = [...readBackup(args.restore).values()];
  const out = { docs: rows.length, applied: 0, kept: 0 };
  if (!args.apply) return out;
  for (const r of [...rows].reverse()) {
    const ref = db.doc(r.path);
    const isIndex = r.path.startsWith('holiday_self_birthday_index/');
    const done = await db.runTransaction(async (t) => {
      const cur = await t.get(ref);
      const c = cur.exists ? (cur.data() || {}) : null;
      if (r.op === 'create') {
        const set = decodeValue(r.set, admin) || {};
        if (!c || !Object.keys(set).every((k) => same(c[k], set[k]))) return false;
        t.delete(ref);
        return true;
      }
      if (r.op === 'update') {
        const set = decodeValue(r.set, admin) || {};
        const before = decodeValue(r.data, admin) || {};
        if (!c || !Object.keys(set).every((k) => same(c[k], set[k]))) return false;
        const back = Object.fromEntries(Object.keys(set).map((k) => [k, k in before ? before[k] : admin.firestore.FieldValue.delete()]));
        t.update(ref, { ...back, updatedAt: admin.firestore.FieldValue.serverTimestamp() });
        return true;
      }
      if (c && !isIndex) return false; // қайта яратилган/бошқа маълумот — тегилмайди
      t.set(ref, decodeValue(r.data, admin));
      return true;
    });
    if (done) out.applied += 1; else out.kept += 1;
  }
  log({ restored: out.applied, kept: out.kept });
  return out;
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  assertWriteAllowed(args);
  const emulator = !!process.env.FIRESTORE_EMULATOR_HOST;
  const deps = makeDeps(args.project);
  const log = (o) => console.log(JSON.stringify(o));
  console.log(`${args.apply && !args.verify ? 'APPLY' : 'DRY RUN'}${args.merge ? ' +merge' : ''} — loyiha ${args.project} | ${emulator ? `emulator ${process.env.FIRESTORE_EMULATOR_HOST}` : 'PRODUCTION (Admin SDK, ADC)'}`);
  if (args.verify) { log(await runVerify(deps, args, log)); return; }
  if (args.restore) { log(await runRestore(deps, args, log)); return; }
  const r = await runClean(deps, args, log);
  log({ runId: r.runId, apply: r.apply, scan: r.scan, total: r.total, byStatus: r.byStatus, byCode: r.byCode, byReason: r.byReason, byType: r.byType,
    backupFile: r.backupFile || '' });
}

if (require.main === module) {
  main().catch((e) => {
    console.error(e);
    process.exit(1);
  });
}

module.exports = { parseArgs, assertWriteAllowed, makeDeps, scanCandidates, cleanOne, runClean, runVerify, runRestore,
  AUDIT_KIND, UNTOUCHED_WINDOW_MS };
