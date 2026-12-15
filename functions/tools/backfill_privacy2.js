/**
 * Махфийлик 2-қисм (эга 2026-12-15, «ҳа»; docs/privacy2_contract.md) — МАВЖУД ҳужжатлар учун тўлдириш воситаси.
 * Янги ёзувларни сервер ўзи қилади (login → users.authUid; яратилишда ownerUid; кўзгу триггерлари; tutors v2;
 * admin callable'лар тахаллус ва махфий синовчилар). Бу восита ЭСКИ ҳужжатларни шу ҳолатга келтиради.
 *
 * Қадамлар (тартиб муҳим — `all` шу тартибда):
 *   users_auth_uid      users/{998…}.authUid ← Auth (getUsers, 100 талик); ҳужжат йўқ/ўчирилган — тегилмайди
 *   clips_owner_uid     tv_clips.ownerUid ← эга телефонининг uid'и (бўш ёки фарқли бўлса — бегона қиймат алмаштирилади)
 *   items_owner_uid     tv_shop_items.ownerUid (бўш ёки фарқли бўлса)
 *   comments_author_uid tv_clips/{id}/comments.authorUid (бўш бўлса) ← authorPhone'нинг uid'и (authorPhone ЎЧИРИЛМАЙДИ)
 *   profiles_mirror     tv_public_profiles/{телефон} → tv_public_profiles_u/{uid} (privacy_mirrors.js шакли)
 *   shops_mirror        tv_shops/{телефон} → tv_shops_u/{uid}
 *   tutor_card_ids      кўринадиган tutor_profiles: cardId (бир марта) + tutor_cards_v2/tutor_contacts_v2
 *   restaurant_testers  settings/restaurant_{sections,bookings}.testerIds → server_config/restaurant_testers;
 *                       оммавий рўйхат фақат `internal` босқичда қолади (restaurant_testers.js)
 *   actor_alias         оммавий ҳужжатлардаги актор телефонлари → `adm_…` тахаллус (actor_alias.js)
 *
 * Хавфсизлик (27, 28-банд): DRY RUN — сукут (ҳеч нарса ёзилмайди, тахаллус/uid ЯРАТИЛМАЙДИ); `--project` МАЖБУРИЙ.
 *   `--apply`: ҳар ҳужжат алоҳида ТРАНЗАКЦИЯДА (манба қайта ўқилади, режа қайта ҳисобланади — орада ўзгарган бўлса
 *   тегилмайди; ≤ 4 ёзув/транзакция). Ёзувдан ОЛДИН backup (NDJSON): functions/tools/backup/privacy2_<step>_<project>_<ts>.ndjson
 *   — ўзгарадиган майдонларнинг ЭСКИ қийматлари (телефонлар бор → файлни commit ҚИЛМАНГ; backup/ gitignore'да).
 *   Прогресс: functions/tools/backup/privacy2_<step>_<project>.progress.json (охирги ҳужжат ID); `--resume` — давом.
 *   Якунда текширув: ёзилганлар қайта ўқилади. Идемпотент: қайта ишга туширилса «ўзгариш: 0».
 * Rollback: `--rollback <backup.ndjson> [--apply]` — backup'даги эски қийматлар тикланади (майдон йўқ эди — ўчирилади;
 *   кўзгу/v2 ҳужжат йўқ эди — ўчирилади). `users.authUid` (users_auth_uid қадами) ҳам backup'да. Яратилган
 *   `users.actorAlias` тахаллуслари қолади (зарарсиз: фақат сервер ўқийди; кейинги admin ёзувлари уларни ишлатади).
 *
 *   node functions/tools/backfill_privacy2.js --project <id> --step all            # DRY RUN
 *   node functions/tools/backfill_privacy2.js --project <id> --step clips_owner_uid --apply [--resume] [--limit N]
 *   node functions/tools/backfill_privacy2.js --project <id> --rollback <file> [--apply]
 *   Эмулятор: FIRESTORE_EMULATOR_HOST=127.0.0.1:<p> FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:<p> … --project demo-xxx.
 *   Production — фақат C босқичи рухсати билан, раҳбарнинг ADC'си (service-account файли ИШЛАТИЛМАЙДИ).
 */
'use strict';

const fs = require('fs');
const path = require('path');
const { createOwnerUid, phone12, isPublicOwnerUid } = require('../owner_uid');
const mirrors = require('../privacy_mirrors');
const actorAliasLib = require('../actor_alias');
const testers = require('../restaurant_testers');
const tutors = require('../tutors');

const PAGE = 300;
const BACKUP_DIR = path.join(__dirname, 'backup');
const STEPS = ['users_auth_uid', 'clips_owner_uid', 'items_owner_uid', 'comments_author_uid', 'profiles_mirror',
  'shops_mirror', 'tutor_card_ids', 'restaurant_testers', 'actor_alias'];
/** S2: оммавий/рўйхатланадиган коллекциялар ва ичма-ич актор майдонлари (`a.b` — map ичида). */
const ACTOR_TARGETS = Object.freeze({
  tv_shop_items: ['moderatedBy', 'updatedBy', 'promo.approvedBy', 'promoState.decidedBy'],
  ads: ['moderatedBy'],
  wholesale_products: ['moderatedBy'],
  wholesale_sellers: ['approvedBy'],
  realty_listings: ['moderatedBy'],
  restaurants: ['approvedBy'],
  businesses: ['blockedBy', 'updatedBy', 'createdBy'],
  tv_shops: ['blockedBy'],
  marshrut_route_prices: ['lastEditedBy'],
  holiday_occasions: ['updatedBy'],
  holiday_baskets: ['updatedBy'],
  module_config: ['updatedBy'],
  taxonomy: ['updatedBy'],
  settings: ['updatedBy'],
});

const tail4 = (v) => `***${String(v || '').replace(/\D/g, '').slice(-4)}`;

function parseArgs(argv) {
  const val = (flag) => {
    const i = argv.indexOf(flag);
    if (i < 0) return undefined;
    return argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : '';
  };
  const limit = Number(val('--limit'));
  return {
    apply: argv.includes('--apply'), resume: argv.includes('--resume'), project: val('--project'),
    step: val('--step'), rollback: val('--rollback'), limit: Number.isSafeInteger(limit) && limit > 0 ? limit : null,
  };
}

// ── backup кодлаш (Timestamp/ичма-ич map) ──
function encodeValue(v) {
  if (v === undefined) return { __absent: true };
  if (v === null || ['string', 'number', 'boolean'].includes(typeof v)) return v;
  if (Array.isArray(v)) return v.map(encodeValue);
  if (typeof v === 'object' && typeof v.toMillis === 'function' && Number.isFinite(v.seconds)) {
    return { __ts: [v.seconds, v.nanoseconds] };
  }
  if (typeof v === 'object') {
    const out = {};
    for (const [k, x] of Object.entries(v)) out[k] = encodeValue(x);
    return out;
  }
  throw new Error(`BACKUP_UNSUPPORTED_VALUE ${typeof v}`);
}
function decodeValue(v, Timestamp) {
  if (v === null || typeof v !== 'object') return v;
  if (Array.isArray(v)) return v.map((x) => decodeValue(x, Timestamp));
  if (Array.isArray(v.__ts) && Object.keys(v).length === 1) return new Timestamp(v.__ts[0], v.__ts[1]);
  const out = {};
  for (const [k, x] of Object.entries(v)) out[k] = decodeValue(x, Timestamp);
  return out;
}

/** `a.b` йўлидаги қиймат (йўқ — undefined). */
function getPath(obj, dotted) {
  return dotted.split('.').reduce((o, k) => (o && typeof o === 'object' ? o[k] : undefined), obj);
}

function initFirebase(project) {
  const admin = require('firebase-admin');
  if (!admin.apps.length) {
    if (process.env.FIRESTORE_EMULATOR_HOST) admin.initializeApp({ projectId: project });
    else admin.initializeApp({ projectId: project, credential: admin.credential.applicationDefault() });
  }
  return { admin, db: admin.firestore(), auth: admin.auth() };
}

/**
 * Production'да шахсий ADC билан firebase-admin Auth identitytoolkit 403 «quota project» беради (Admin SDK
 * `x-goog-user-project` юбормайди). Шунда Auth migrate_tv_media_phone_free.js'даги REST манбаи (accounts:lookup +
 * x-goog-user-project) орқали Admin Auth шаклига ўралади: getUsers / getUserByPhoneNumber. Эмулятор ва service
 * account — аввалгидек admin.auth() (merge 2026-12-15).
 */
async function authFor(args, admin, env = process.env) {
  const media = require('./migrate_tv_media_phone_free');
  const src = await media.buildAuthLookup({ project: args.project, quotaProject: args.project, auth: args.auth || 'auto' }, admin, env);
  if (src.source !== 'rest') return admin.auth();
  const notFound = () => Object.assign(new Error('auth/user-not-found'), { code: 'auth/user-not-found' });
  return {
    async getUsers(ids) {
      const phones = (ids || []).map((x) => x && x.phoneNumber).filter(Boolean);
      const users = phones.length ? await src.lookup(phones) : [];
      return { users: users.map((u) => ({ uid: u.uid, phoneNumber: u.phoneNumber })), notFound: [] };
    },
    async getUserByPhoneNumber(e164) {
      const [u] = await src.lookup([e164]);
      if (!u || !u.uid) throw notFound();
      return { uid: u.uid, phoneNumber: u.phoneNumber };
    },
  };
}

async function* scan(db, admin, source, startAfterId) {
  let last = startAfterId || null;
  for (;;) {
    let q = source.orderBy(admin.firestore.FieldPath.documentId()).limit(PAGE);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    if (snap.size) yield snap.docs;
    if (snap.size < PAGE) break;
    last = snap.docs[snap.docs.length - 1].ref.path.includes('/comments/')
      ? snap.docs[snap.docs.length - 1].ref.path : snap.docs[snap.docs.length - 1].id;
  }
}

/**
 * Қадамлар. Ҳар бирида:
 *   source(db) — сканер (collection/collectionGroup query), filter(doc) — ҳужжат шу қадамга тегишлими,
 *   plan(data, doc, ctx) → [{ref, op:'update'|'set'|'delete', data, fields}] ёки [] (тоза эмас: uid/тахаллус ўқиши мумкин).
 * `ctx.dry` — режада ЯРАТИШ (тахаллус) йўқ; ёзув фақат `--apply`да.
 */
function buildSteps({ db, admin, auth, ownerUid, actorAlias }) {
  const FV = admin.firestore.FieldValue;
  const uidOf = (phone, ctx) => ownerUid.uidForPhone(phone, { record: false, lookupAuth: true }).catch(() => '');
  return {
    users_auth_uid: {
      source: () => db.collection('users'),
      filter: (d) => /^998\d{9}$/.test(d.id),
      // Auth'дан бир саҳифа учун битта getUsers (ҳар 100 та) — `prepare` саҳифа бошида.
      async prepare(docs, ctx) {
        ctx.uidByPhone = new Map();
        const ids = docs.map((d) => d.id).filter((id) => /^998\d{9}$/.test(id));
        for (let i = 0; i < ids.length; i += 100) {
          const res = await auth.getUsers(ids.slice(i, i + 100).map((id) => ({ phoneNumber: `+${id}` })));
          for (const u of res.users || []) {
            const p = phone12(u.phoneNumber);
            if (p && isPublicOwnerUid(u.uid, p)) ctx.uidByPhone.set(p, u.uid);
          }
        }
      },
      async plan(x, doc, ctx) {
        if (x.deleted === true) return [];
        const uid = ctx.uidByPhone.get(doc.id) || '';
        if (!uid || x.authUid === uid) return [];
        return [{ ref: doc.ref, op: 'update', data: { authUid: uid }, fields: ['authUid'] }];
      },
    },
    clips_owner_uid: {
      source: () => db.collection('tv_clips'),
      filter: () => true,
      async plan(x, doc, ctx) {
        // Бегона (мижоз ёзган) қиймат ҳам сервер мосламаси билан алмаштирилади (merge 2026-12-15).
        if (!phone12(x.ownerPhone)) return [];
        const uid = await uidOf(x.ownerPhone, ctx);
        if (!uid || x.ownerUid === uid) return [];
        return [{ ref: doc.ref, op: 'update', data: { ownerUid: uid }, fields: ['ownerUid'] }];
      },
    },
    items_owner_uid: {
      source: () => db.collection('tv_shop_items'),
      filter: () => true,
      async plan(x, doc, ctx) {
        // Бегона (мижоз ёзган) қиймат ҳам сервер мосламаси билан алмаштирилади (merge 2026-12-15).
        if (!phone12(x.ownerPhone)) return [];
        const uid = await uidOf(x.ownerPhone, ctx);
        if (!uid || x.ownerUid === uid) return [];
        return [{ ref: doc.ref, op: 'update', data: { ownerUid: uid }, fields: ['ownerUid'] }];
      },
    },
    comments_author_uid: {
      source: () => db.collectionGroup('comments'),
      filter: (d) => d.ref.parent.parent && d.ref.parent.parent.parent.id === 'tv_clips',
      async plan(x, doc, ctx) {
        // Бегона (мижоз ёзган) қиймат ҳам сервер мосламаси билан алмаштирилади (merge 2026-12-15).
        if (!phone12(x.authorPhone)) return [];
        const uid = await uidOf(x.authorPhone, ctx);
        if (!uid || x.authorUid === uid) return [];
        return [{ ref: doc.ref, op: 'update', data: { authorUid: uid }, fields: ['authorUid'] }];
      },
    },
    profiles_mirror: mirrorStep('profile'),
    shops_mirror: mirrorStep('shop'),
    tutor_card_ids: {
      source: () => db.collection(tutors.PROFILES),
      filter: (d) => /^998\d{9}$/.test(d.id),
      async plan(x, doc) {
        if (x.listed !== true) return [];
        const known = tutors.CARD_ID_RE.test(String(x.cardId || '')) ? x.cardId : '';
        const cardId = known || `tc_${require('crypto').randomBytes(12).toString('hex')}`;
        const card = { ...tutors.cardOf(cardId, x), updatedAt: FV.serverTimestamp() };
        const ops = [];
        if (!known) ops.push({ ref: doc.ref, op: 'update', data: { cardId }, fields: ['cardId'] });
        const cardRef = db.collection(tutors.CARDS_V2).doc(cardId);
        const contactRef = db.collection(tutors.CONTACTS_V2).doc(cardId);
        const [c, k] = await db.getAll(cardRef, contactRef);
        if (!c.exists) ops.push({ ref: cardRef, op: 'set', data: card });
        if (x.phone && !k.exists) ops.push({ ref: contactRef, op: 'set', data: { phone: x.phone, updatedAt: FV.serverTimestamp() } });
        return ops;
      },
    },
    restaurant_testers: {
      source: () => db.collection('settings').where(admin.firestore.FieldPath.documentId(), 'in',
        ['restaurant_sections', 'restaurant_bookings']),
      filter: () => true,
      async plan(x, doc) {
        const kind = doc.id === 'restaurant_sections' ? 'sections' : 'bookings';
        const privRef = testers.privateRef(db);
        const priv = await privRef.get();
        const pd = priv.exists ? (priv.data() || {}) : null;
        const ops = [];
        const full = Array.isArray(x.testerIds) ? x.testerIds.map(String) : [];
        if (!pd || !Array.isArray(pd[kind])) {
          ops.push({ ref: privRef, op: 'merge', data: { [kind]: full, updatedAt: FV.serverTimestamp() }, fields: [kind] });
        }
        const pub = testers.publicTesterIds(kind, x, full);
        if (JSON.stringify(pub) !== JSON.stringify(full)) {
          ops.push({ ref: doc.ref, op: 'update', data: { testerIds: pub }, fields: ['testerIds'] });
        }
        return ops;
      },
    },
    actor_alias: {
      // Ҳар коллекция алоҳида сканерланади (`targets`), майдонлари ACTOR_TARGETS'да.
      targets: Object.keys(ACTOR_TARGETS),
      filter: () => true,
      async plan(x, doc, ctx) {
        const fields = ACTOR_TARGETS[doc.ref.parent.id] || [];
        const data = {};
        for (const f of fields) {
          const v = getPath(x, f);
          if (!actorAliasLib.isPhoneActor(v)) continue;
          data[f] = ctx.dry ? `adm_<${tail4(v)}>` : await actorAlias.aliasOf(v);
        }
        return Object.keys(data).length ? [{ ref: doc.ref, op: 'update', data, fields: Object.keys(data) }] : [];
      },
    },
  };

  function mirrorStep(kind) {
    const SRC = kind === 'profile' ? mirrors.PROFILES : mirrors.SHOPS;
    const DST = kind === 'profile' ? mirrors.PROFILES_U : mirrors.SHOPS_U;
    const build = kind === 'profile' ? mirrors.profileMirrorOf : mirrors.shopMirrorOf;
    return {
      source: () => db.collection(SRC),
      filter: (d) => phone12(d.id) === d.id,
      async plan(x, doc, ctx) {
        const uid = await uidOf(doc.id, ctx);
        if (!uid) return [];
        const ref = db.collection(DST).doc(uid);
        const next = build(x, doc.id);
        const cur = await ref.get();
        if (cur.exists) {
          const prev = { ...(cur.data() || {}) };
          delete prev.updatedAt;
          if (mirrors.sameMirror(prev, next)) return [];
        }
        return [{ ref, op: 'set', data: { ...next, updatedAt: FV.serverTimestamp() } }];
      },
    };
  }
}

/** Ўзгарадиган майдонлар/ҳужжатларнинг эски ҳолати (backup қатори). */
async function backupRowsFor(ops, step) {
  const rows = [];
  for (const o of ops) {
    if (o.op === 'update' || o.op === 'merge') {
      const snap = await o.ref.get();
      const d = snap.exists ? (snap.data() || {}) : {};
      const before = {};
      for (const f of o.fields) before[f] = encodeValue(getPath(d, f));
      rows.push({ step, path: o.ref.path, kind: 'fields', existed: snap.exists, before });
    } else {
      const snap = await o.ref.get();
      rows.push({ step, path: o.ref.path, kind: 'doc', before: snap.exists ? encodeValue(snap.data() || {}) : null });
    }
  }
  return rows;
}

/** Битта манба ҳужжати: транзакцияда қайта ўқиб, қайта режалаб ёзиш. */
async function applyOne(db, step, doc, ctx) {
  return db.runTransaction(async (t) => {
    const fresh = await t.get(doc.ref);
    if (!fresh.exists) return [];
    const ops = await step.plan(fresh.data() || {}, fresh, ctx);
    for (const o of ops) {
      if (o.op === 'update') t.update(o.ref, o.data);
      else if (o.op === 'merge') t.set(o.ref, o.data, { merge: true });
      else if (o.op === 'set') t.set(o.ref, o.data);
      else if (o.op === 'delete') t.delete(o.ref);
    }
    return ops;
  });
}

/** Ёзилганлар қайта ўқилади: ҳужжат бор ва оддий (сатр/сон/массив) майдонлар режадаги қиймат билан тенг. */
async function verify(ops) {
  let ok = 0;
  let bad = 0;
  const plain = (v) => v === null || ['string', 'number', 'boolean'].includes(typeof v) || Array.isArray(v);
  for (const o of ops) {
    const s = await o.ref.get();
    if (o.op === 'delete') {
      if (!s.exists) ok += 1; else bad += 1;
      continue;
    }
    const d = s.exists ? (s.data() || {}) : null;
    const good = !!d && Object.entries(o.data).every(([k, v]) =>
      !plain(v) || JSON.stringify(getPath(d, k)) === JSON.stringify(v));
    if (good) ok += 1; else bad += 1;
  }
  return { ok, bad };
}

async function runStep(name, deps, args, log) {
  const { db, admin } = deps;
  const steps = buildSteps(deps);
  const step = steps[name];
  const stamp = new Date().toISOString().replace(/[:.]/g, '-');
  const progressFile = path.join(BACKUP_DIR, `privacy2_${name}_${args.project}.progress.json`);
  const startAfter = args.resume && fs.existsSync(progressFile)
    ? JSON.parse(fs.readFileSync(progressFile, 'utf8')).last : null;
  const stats = { step: name, scanned: 0, candidates: 0, writtenDocs: 0, ops: 0, verifiedOk: 0, verifiedBad: 0, errors: 0 };
  let backupFile = null;
  const sources = step.targets
    ? step.targets.map((c) => db.collection(c))
    : [step.source()];
  const ctx = { dry: !args.apply };
  outer:
  for (const src of sources) {
    for await (const docs of scan(db, admin, src, step.targets ? null : startAfter)) {
      const mine = docs.filter((d) => step.filter(d));
      if (step.prepare) await step.prepare(mine, ctx);
      for (const doc of mine) {
        stats.scanned += 1;
        if (args.limit && stats.candidates >= args.limit) break outer;
        let ops;
        try {
          ops = await step.plan(doc.data() || {}, doc, ctx);
        } catch (e) {
          stats.errors += 1;
          log({ step: name, docPath: doc.ref.path, result: 'plan_error', message: String((e && e.message) || e).slice(0, 160) });
          continue;
        }
        if (!ops.length) continue;
        stats.candidates += 1;
        if (!args.apply) continue;
        try {
          // Тахаллуслар транзакциядан ОЛДИН яратилади (actor_alias.js ўз транзакцияси; ичма-ич бўлмасин).
          if (name === 'actor_alias') await step.plan(doc.data() || {}, doc, { ...ctx, dry: false });
          const rows = await backupRowsFor(ops, name);
          if (!backupFile) {
            fs.mkdirSync(BACKUP_DIR, { recursive: true });
            backupFile = path.join(BACKUP_DIR, `privacy2_${name}_${args.project}_${stamp}.ndjson`);
          }
          fs.appendFileSync(backupFile, rows.map((r) => JSON.stringify(r)).join('\n') + '\n');
          const done = await applyOne(db, step, doc, { ...ctx, dry: false });
          if (done.length) {
            stats.writtenDocs += 1;
            stats.ops += done.length;
            const v = await verify(done);
            stats.verifiedOk += v.ok;
            stats.verifiedBad += v.bad;
          }
        } catch (e) {
          stats.errors += 1;
          log({ step: name, docPath: doc.ref.path, result: 'apply_error', message: String((e && e.message) || e).slice(0, 160) });
        }
      }
      if (args.apply && !step.targets && docs.length) {
        const last = docs[docs.length - 1];
        fs.mkdirSync(BACKUP_DIR, { recursive: true });
        fs.writeFileSync(progressFile, JSON.stringify({ last: name === 'comments_author_uid' ? last.ref.path : last.id, at: new Date().toISOString() }));
      }
    }
  }
  return { ...stats, backupFile };
}

async function rollback(deps, file, apply, log) {
  const { db, admin } = deps;
  const FV = admin.firestore.FieldValue;
  const rows = fs.readFileSync(file, 'utf8').split('\n').filter(Boolean).map((l) => JSON.parse(l));
  let restored = 0;
  // Тескари тартибда (охирги ёзув биринчи қайтарилади).
  for (const r of rows.reverse()) {
    const ref = db.doc(r.path);
    if (r.kind === 'doc') {
      if (apply) {
        if (r.before === null) await ref.delete();
        else await ref.set(decodeValue(r.before, admin.firestore.Timestamp));
      }
    } else {
      const patch = {};
      for (const [f, v] of Object.entries(r.before)) {
        patch[f] = v && v.__absent === true ? FV.delete() : decodeValue(v, admin.firestore.Timestamp);
      }
      if (apply) {
        if (r.existed === false) await ref.delete();
        else await ref.update(patch);
      }
    }
    restored += 1;
  }
  log({ action: 'rollback', file: path.basename(file), rows: rows.length, restored, apply });
  return { rows: rows.length, restored };
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (!args.project) throw new Error('--project majburiy');
  const { admin, db } = initFirebase(args.project);
  const auth = await authFor(args, admin);
  const log = (o) => console.log(JSON.stringify(o));
  const ownerUid = createOwnerUid({ db, auth });
  const actorAlias = actorAliasLib.createActorAlias({ db });
  const deps = { db, admin, auth, ownerUid, actorAlias };
  console.log(`${args.apply ? 'APPLY' : 'DRY RUN'} — loyiha ${args.project} | ${process.env.FIRESTORE_EMULATOR_HOST
    ? `emulator ${process.env.FIRESTORE_EMULATOR_HOST}` : 'PRODUCTION (Admin SDK, ADC)'}`);
  if (args.rollback) {
    await rollback(deps, args.rollback, args.apply, log);
    return;
  }
  const names = args.step === 'all' ? STEPS : [args.step];
  if (!names.every((n) => STEPS.includes(n))) throw new Error(`--step: ${STEPS.join(' | ')} | all`);
  for (const n of names) log(await runStep(n, deps, args, log));
}

if (require.main === module) {
  main().catch((e) => {
    console.error(e);
    process.exit(1);
  });
}

module.exports = { buildSteps, runStep, rollback, parseArgs, encodeValue, decodeValue, getPath, STEPS, ACTOR_TARGETS, authFor };
