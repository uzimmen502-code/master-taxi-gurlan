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
 *   node functions/tools/cleanup_duplicate_self_nodes.js --project <id> --verify [--backup <backup.ndjson>]
 *   node functions/tools/cleanup_duplicate_self_nodes.js --project <id> --restore <backup.ndjson> [--apply]   # қайтариш
 *   Эмулятор: FIRESTORE_EMULATOR_HOST=127.0.0.1:<p> … --project demo-xxx. Production — раҳбарнинг ADC'си
 *   (service-account файли ИШЛАТИЛМАЙДИ).
 */
'use strict';

const fs = require('fs');
const path = require('path');
const { encodeValue, decodeValue } = require('./migrate_family_links_to_tree');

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

function makeDeps(project, { admin: adminIn = null } = {}) {
  const admin = adminIn || require('firebase-admin');
  if (!admin.apps.length) {
    if (process.env.FIRESTORE_EMULATOR_HOST) admin.initializeApp({ projectId: project });
    else admin.initializeApp({ projectId: project, credential: admin.credential.applicationDefault() });
  }
  return { admin, db: admin.firestore() };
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
 * Битта номзод: шартлар ТРАНЗАКЦИЯДА қайта ўқиб текширилади; [apply] бўлса — backup, сўнг ўчириш (шу транзакцияда).
 * DRY RUN айнан шу йўлдан ўтади (ёзувсиз). Қайтаради: { uid, dupId, selfId, status: delete|deleted|skip|gone, code, … }.
 */
async function cleanOne({ db, admin }, cand, { apply = false, runId = '', onBackup = null, nowMs = Date.now() } = {}) {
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
    if (LINK_FIELDS.some((f) => !isEmpty(nodeD[f]) || (recD && !isEmpty(recD[f])))) return skip('DUP_HAS_LINKS');
    if (s.redirD.exists) return skip('DUP_REDIRECT');

    const any = async (q) => !(await t.get(q.limit(1))).empty;
    for (const f of LINK_FIELDS) {
      if (await any(db.collection('tree_persons').where(f, '==', D))) return skip('DUP_REFERENCED', { by: `tree_persons.${f}` });
      if (await any(db.collectionGroup('people').where(f, '==', D))) return skip('DUP_REFERENCED', { by: `people.${f}` });
    }
    if (await any(db.collection('tree_redirects').where('to', '==', D))) return skip('DUP_REDIRECT');
    if (await any(db.collection('tree_link_invites').where('fromNodeId', '==', D))) return skip('DUP_IN_INVITE');
    if (await any(db.collection('tree_link_invites').where('toUid', '==', uid).where('status', '==', 'claiming'))) return skip('CLAIM_IN_PROGRESS');
    if (await any(refs.recD.collection('photos'))) return skip('DUP_HAS_PHOTOS');

    // D'нинг ўз маълумоти борми (S'да йўқ қиймат)? Профил майдонидаги фарқ «эскирган нусха» ҳисобланади — фақат (1) D
    // яратилгандан кейин тегилмаган ВА (2) S'да шу майдон БЎШ ЭМАС бўлса (S янгироқ қиймат билан алмаштирган). S'да бўш,
    // D'да бор қиймат — ягона нусха бўлиши мумкин: ЎЧИРИЛМАЙДИ (production 2026-12-25: 1 ҳолат — туғилган сана фақат D'да).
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
      if (!own.every((k) => PROFILE_FIELDS.has(k)) || !untouched || missingInSelf.length) {
        return skip('DUP_HAS_OWN_DATA', { fields: own, untouched, missingInSelf });
      }
      reason = 'stale_profile';
    }
    // Ўз туғилган куни индекси D'ни кўрсатса — S'га кўчади (сана бир хил бўлсагина; акс ҳолда қўл билан кўриш керак).
    const moveSelfIdx = !!selfIdx && selfIdx.personId === D;
    if (moveSelfIdx && !same((recD || nodeD).birthDate || null, (recS || nodeS).birthDate || null)) return skip('SELF_BIRTHDAY_INDEX_MISMATCH');

    const plan = { ...base, type: unclaimed ? 'unclaimed' : 'claimed', reason, fields: own, record: !!recD, birthdayIndex: s.bdIdx.exists,
      selfIndexMoved: moveSelfIdx };
    if (!apply) return { ...plan, status: 'delete' };

    const touched = ['nodeD', ...(recD ? ['recD'] : []), ...(s.bdIdx.exists ? ['bdIdx'] : []), ...(moveSelfIdx ? ['selfIdx'] : [])];
    if (onBackup) await onBackup(touched.map((k) => ({ path: refs[k].path, exists: true, data: data(k) })));
    t.delete(refs.nodeD);
    if (recD) t.delete(refs.recD);
    if (s.bdIdx.exists) t.delete(refs.bdIdx);
    if (moveSelfIdx) t.update(refs.selfIdx, { personId: S, updatedAt: ts() });
    t.set(db.collection('admin_audit').doc(`tree_dup_self_${runId}`), {
      kind: AUDIT_KIND, action: 'treeDuplicateSelfCleanup', actor: ACTOR, runId, reason: REASON, at: ts(),
      deleted: admin.firestore.FieldValue.increment(1),
      rows: admin.firestore.FieldValue.arrayUnion({ uid, dupId: D, selfId: S, why: reason, type: plan.type, atMs: nowMs }),
    }, { merge: true });
    return { ...plan, status: 'deleted' };
  }, apply ? {} : { readOnly: true });
}

/** DRY RUN ёки --apply. Қайтаради: { runId, apply, scan, total, byStatus, byCode, byReason, rows, backupFile }. */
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
    fs.appendFileSync(backupFile, rows.map((r) => JSON.stringify({ path: r.path, exists: r.exists, data: encodeValue(r.data) })).join('\n') + '\n');
  } : null;
  const out = { runId, apply: !!args.apply, scan: { ...scan, candidates: scan.candidates.length }, total: 0,
    byStatus: {}, byCode: {}, byReason: {}, byType: {}, rows: [] };
  for (const cand of scan.candidates) {
    if (args.limit && out.total >= args.limit) break;
    out.total += 1;
    let r;
    try {
      r = await cleanOne(deps, cand, { apply: !!args.apply, runId, onBackup });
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
      by: r.by, selfIndexMoved: r.selfIndexMoved || undefined });
    if (args.apply) {
      fs.mkdirSync(BACKUP_DIR, { recursive: true });
      fs.writeFileSync(path.join(BACKUP_DIR, `${prefix}.progress.json`), JSON.stringify({ runId, processed: out.total,
        of: scan.candidates.length, byStatus: out.byStatus, lastUser: tail4(r.uid) }));
    }
  }
  out.backupFile = backupFile;
  return out;
}

const readBackup = (file) => {
  const last = new Map(); // бир йўл бир неча марта ёзилган бўлса (транзакция қайта уринган) — commit олдидаги ОХИРГИ нусха
  for (const l of fs.readFileSync(file, 'utf8').split('\n').filter(Boolean)) { const r = JSON.parse(l); last.set(r.path, r); }
  return last;
};

/** `--verify`: қолган нусхалар (қайта скан, ёзувсиз) + [backup] берилса — ўчирилганлар йўқлиги ва ҳақиқий «Мен» бутунлиги. */
async function runVerify(deps, args, log = () => {}) {
  const { db } = deps;
  const dry = await runClean(deps, { ...args, apply: false, limit: null });
  const out = { remaining: dry.total, wouldDelete: dry.byStatus.delete || 0, skipped: dry.byStatus.skip || 0, byCode: dry.byCode, checked: 0, bad: 0 };
  if (!args.backup) return out;
  const rows = readBackup(args.backup);
  for (const r of rows.values()) {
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

/** `--restore <file>` (қайтариш): before-image'лар қайта ёзилади. DRY — сони. Мавжуд ҳужжат устидан ЁЗИЛМАЙДИ (индексдан ташқари). */
async function runRestore(deps, args, log = () => {}) {
  const { db, admin } = deps;
  const rows = [...readBackup(args.restore).values()];
  const out = { docs: rows.length, applied: 0, kept: 0 };
  if (!args.apply) return out;
  for (const r of rows) {
    const ref = db.doc(r.path);
    const isIndex = r.path.startsWith('holiday_self_birthday_index/');
    const done = await db.runTransaction(async (t) => {
      const cur = await t.get(ref);
      if (cur.exists && !isIndex) return false; // қайта яратилган/бошқа маълумот — тегилмайди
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
  console.log(`${args.apply && !args.verify ? 'APPLY' : 'DRY RUN'} — loyiha ${args.project} | ${emulator ? `emulator ${process.env.FIRESTORE_EMULATOR_HOST}` : 'PRODUCTION (Admin SDK, ADC)'}`);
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
