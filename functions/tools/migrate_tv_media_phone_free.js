/**
 * AVAGram медиасини ТЕЛЕФОНСИЗ папкага кўчириш (эга 2026-12-15 «ҳа, қил»: оммавий AVAGram лентасида телефон бўлмасин).
 *
 * МУАММО: клип видеоси/постери `tv_clips/<телефон>/<файл>`, канал аватари `tv_profile/<телефон>/<файл>`, дўкон маҳсулоти
 * расми `tv_shop/<телефон>/<файл>` да — Firebase Storage download URL'ида рақам очиқ (`…/o/tv_clips%2F998…%2F…`).
 * Телефонсиз лента (`feed/v2`) бундай URL'ни ёзмайди — эски клипларда постер/аватар кўчирилгунча кўринмайди.
 * ЕЧИМ (шу восита): файл ўша bucket ичида СЕРВЕРДА нусхаланади (egress йўқ) → `tv_clips_u/<эганинг Firebase Auth uid'и>/
 * <ўша ном>` (аватар — `tv_profile_u/<uid>/`, маҳсулот расми — `tv_shop_u/<uid>/`), янги download token; ҳужжат URL'и
 * транзакцияда алмаштирилади (фақат ҳали ўша эски URL бўлса — орада эга алмаштирган бўлса тегилмайди). Клипда ва
 * маҳсулотда сервер белгиси `mediaRelocatedAt` ёзилади: `onTvClipVideoReplacedV2` (`tvClipMediaRelocated`) ва
 * `onShopItemModeration` (`shopItemMediaRelocated`) уни кўриб қайта модерацияни ЎТКАЗИБ ЮБОРАДИ.
 * Маҳсулот белгилари (`video.posterUrl`: tv_shop_items / platform_products / wholesale_products) ҳам шу клип учун.
 * ЭСКИ ФАЙЛЛАР ЎЧИРИЛМАЙДИ — ўчириш фақат cutoff (S7) қадамида, эга рухсати билан; бу воситада ЙЎҚ.
 *
 * UID (махфийлик 2-қисм S1, эга 2026-12-15): эганинг ШАХСИЙ ADC'си билан firebase-admin Auth `getUsers` identitytoolkit
 * 403 «quota project» берарди (Admin SDK `x-goog-user-project` юбормайди). Энди сукут (`--auth auto`):
 *   - эмулятор (FIREBASE_AUTH_EMULATOR_HOST) ёки service account ADC → firebase-admin `getUsers` (аввалгидек);
 *   - фойдаланувчи ADC (`gcloud auth application-default login`) → Identity Toolkit REST
 *     `POST https://identitytoolkit.googleapis.com/v1/projects/<project>/accounts:lookup` {phoneNumber: [E.164 …]}
 *     (100 тадан), `Authorization: Bearer <ADC token>`, `x-goog-user-project: <--quota-project | --project>`;
 *     жавоб `users[].localId` = uid, `users[].phoneNumber`. Ҳуқуқ: `firebaseauth.users.get` + квота лойиҳасида
 *     `serviceusage.services.use`.
 *   Auth — ЯГОНА манба. `users/{телефон}.authUid` (сервер майдони, бўлмаслиги мумкин) фақат ТЕКШИРУВ: бор ва Auth'дан
 *   фарқли бўлса — ҳужжат кўчирилмайди (`uidMismatch`). Сабаб: жонли rules'да `users/{id}` эгаси ўзи бошқа майдон ёза
 *   олади (firestore.rules users update) — бегона uid папкасига кўчириш хавфи.
 *
 * ТАРТИБ (ҳар бири алоҳида рухсат — SYSTEM GUARD 3.3):
 *   0. functions deploy (`tvClipMediaRelocated`, `tvClipOwnedStoragePathAsync`, v2 builder) + rules патчи
 *      (`mediaRelocatedAt` клиентга ёпиқ, uid папкалари). Акс ҳолда ҚЎЛДА режимда барча фаол клиплар қайта модерацияга
 *      тушади ва ҳар бири 4 GiB transcode'дан ўтади — шунинг учун восита триггер версиясини ТЕКШИРМАЙДИ, бу эганинг
 *      чек-листида. `--only shop_items` учун ҚЎШИМЧА: `onShopItemModeration` (shopItemMediaRelocated) ва ҳисоб ўчириш
 *      функцияси (`TV_UID_MEDIA_ROOTS` + `tv_shop_u`) deploy қилинган бўлиши шарт — production'да восита
 *      `--moderation-guard-deployed` белгисисиз `--apply` қилмайди. `--only all` = клиплар + профиллар (маҳсулотсиз).
 *   1. DRY RUN (сукут) → сонлар ва ҳажм.  2. `--apply --limit 5` (синов).  3. `--verify <backup>`.
 *   4. `--apply --resume` (қолгани; ўша backup'га қўшилади).  5. `--verify`; лента (`feed/v2`) да постерлар чиқди.
 * Rollback: `--rollback <backup> [--apply]` — ҳужжатлар эски URL'га (ўша белги билан, қайта модерациясиз); эски файллар
 *   жойида бўлгани учун дарҳол ишлайди. Фақат шу восита қўйган URL ҳали турган майдонлар қайтарилади.
 *
 * Хавфсизлик (27, 28-банд): DRY RUN — сукут; `--project` мажбурий. `--apply` / `--rollback … --apply` эмуляторсиз
 *   (FIRESTORE_EMULATOR_HOST ва FIREBASE_STORAGE_EMULATOR_HOST) фақат `--allow-production` билан (эганинг C-босқич рухсати).
 *   Backup (NDJSON, ҳар ёзувдан ОЛДИН) — `functions/tools/backup/` (gitignore; телефон бор — commit ҚИЛИНМАЙДИ).
 *   Progress (`…_progress_<only>[_posters].json`, ўша папкада) — `--resume` охирги ишланган ҳужжатдан давом эттиради.
 *   Логда телефон ЙЎҚ — фақат сонлар, клип/маҳсулот id ва профилда рақам охири (`***1234`).
 *
 *   node tools/migrate_tv_media_phone_free.js --project <id> [--limit N] [--only clips|profiles|shop_items] [--posters-only]
 *   node tools/migrate_tv_media_phone_free.js --project <id> --apply [--limit N] [--resume] [--allow-production]
 *   node tools/migrate_tv_media_phone_free.js --project <id> --verify <backup.ndjson>
 *   node tools/migrate_tv_media_phone_free.js --project <id> --rollback <backup.ndjson> [--apply] [--allow-production]
 *   Қўшимча: --auth auto|rest|admin  --quota-project <id>  --bucket <name>  --moderation-guard-deployed
 */
'use strict';

const fs = require('fs');
const path = require('path');
const crypto = require('crypto');
const { storagePathFromUrl, TV_CLIP_UID_ROOT, TV_PROFILE_UID_ROOT, TV_SHOP_UID_ROOT } = require('../tv_clip_media_path');
const { ownerFolderAliases } = require('../owned_storage_path');

const KIND = 'tv_media_phone_free';
const BACKUP_DIR = path.join(__dirname, 'backup');
const DEFAULT_BUCKET = 'master-taxi-gurlan.firebasestorage.app';
const PAGE = 200;
/** accounts:lookup / getUsers бир сўровда ≤ 100 идентификатор (Admin SDK чегараси билан бир хил). */
const UID_CHUNK = 100;
const PHONE_SEG_RE = /^\+?\d{9,15}$/;
const AUTH_UID_RE = /^[A-Za-z0-9_-]{1,128}$/;
const IDENTITY_TOOLKIT = 'https://identitytoolkit.googleapis.com/v1';
const CLOUD_PLATFORM_SCOPE = 'https://www.googleapis.com/auth/cloud-platform';
/** Телефон папкаси → телефонсиз жуфти (storage.rules патчи ва `tv_clip_media_path.js` билан бир хил). */
const UID_ROOT_OF = Object.freeze({ tv_clips: TV_CLIP_UID_ROOT, tv_profile: TV_PROFILE_UID_ROOT, tv_shop: TV_SHOP_UID_ROOT });
/** Клипдаги кўчириладиган URL майдонлари. */
const CLIP_FIELDS = Object.freeze(['videoUrl', 'posterUrl']);
/** `--only` қийматлари; `all` = клиплар + профиллар (маҳсулот расмлари — фақат аниқ `shop_items`, юқоридаги 0-қадам). */
const ONLY = Object.freeze(['all', 'clips', 'profiles', 'shop_items']);
/** Маҳсулот видео белгиси (`product_video.js` TARGETS): коллекция → клипдаги id манбаи. */
const BADGE_TARGETS = Object.freeze([
  { col: 'tv_shop_items', idOf: (c) => c.shopItemId },
  { col: 'platform_products', idOf: (c) => (c.linkKind === 'sm_offer' ? c.linkId : '') },
  { col: 'wholesale_products', idOf: (c) => (c.linkKind === 'wholesale_product' ? c.linkId : '') },
]);
/** Маҳсулот расмида бошқа телефон папкалари (бу восита кўчирмайди — фақат санайди, S8 учун). */
const OTHER_PHONE_ROOTS = Object.freeze(['ads', 'wholesale_products']);

const str = (v) => (typeof v === 'string' ? v : '');
const digits = (v) => String(v == null ? '' : v).replace(/\D/g, '');
/** Каноник рақам (`index.js canonicalUid` жуфти): 9 хонали — 998 қўшилади. */
const canonical = (v) => {
  const d = digits(v);
  return d.length === 9 ? `998${d}` : d;
};
/** Логга фақат рақам охири. */
const tail = (v) => `***${digits(v).slice(-4)}`;
const redact = (s) => String(s == null ? '' : s).replace(/\d{7,}/g, (m) => `***${m.slice(-4)}`);

function parseArgs(argv) {
  const val = (flag) => {
    const i = argv.indexOf(flag);
    if (i < 0) return undefined;
    return argv[i + 1] && !argv[i + 1].startsWith('--') ? argv[i + 1] : '';
  };
  const limit = Number(val('--limit'));
  return {
    project: val('--project'),
    apply: argv.includes('--apply'),
    allowProduction: argv.includes('--allow-production'),
    moderationGuardDeployed: argv.includes('--moderation-guard-deployed'),
    resume: argv.includes('--resume'),
    verify: val('--verify'),
    rollback: val('--rollback'),
    only: val('--only') || 'all',
    // `--posters-only`: клипда фақат `posterUrl` (1-босқич: лента учун етарли, ~6 MB); хом видео — кейин.
    clipFields: argv.includes('--posters-only') ? ['posterUrl'] : CLIP_FIELDS,
    bucket: val('--bucket') || DEFAULT_BUCKET,
    auth: val('--auth') || 'auto',
    quotaProject: val('--quota-project') || '',
    limit: Number.isInteger(limit) && limit > 0 ? limit : Infinity,
  };
}

/** Эмулятор ёки эганинг аниқ рухсати (`--allow-production`) — ёзиш учун. */
function writeAllowed(args, env = process.env) {
  const emu = !!(env.FIRESTORE_EMULATOR_HOST && env.FIREBASE_STORAGE_EMULATOR_HOST);
  return emu || args.allowProduction === true;
}

/**
 * Телефон папкасидаги Storage файли: `{root, folder, name, path}` (root — `tv_clips` | `tv_profile` | `tv_shop`, folder —
 * телефонга ўхшаган бўлак). [roots] — рухсат этилган илдизлар (сукут — ҳаммаси). Бошқа ҳар қандай URL — `null`.
 */
function parsePhoneMedia(url, roots) {
  const p = storagePathFromUrl(str(url));
  if (!p) return null;
  const parts = p.split('/');
  if (parts.length !== 3 || !UID_ROOT_OF[parts[0]]) return null;
  if (Array.isArray(roots) && !roots.includes(parts[0])) return null;
  if (!PHONE_SEG_RE.test(parts[1]) || !parts[2] || parts[2] === '.' || parts[2] === '..') return null;
  return { root: parts[0], folder: parts[1], name: parts[2], path: p };
}

/** `tv_clips_u/<uid>/<ном>` (аватар — `tv_profile_u/…`, маҳсулот — `tv_shop_u/…`). */
function targetPathOf(media, uid) {
  if (!media || !AUTH_UID_RE.test(str(uid))) return null;
  return `${UID_ROOT_OF[media.root]}/${uid}/${media.name}`;
}

function downloadUrlOf(bucket, objectPath, token) {
  return `https://firebasestorage.googleapis.com/v0/b/${bucket}/o/${encodeURIComponent(objectPath)}?alt=media&token=${token}`;
}

/** URL'даги download token (`?token=`) — verify учун. */
function tokenOfUrl(url) {
  const m = /[?&]token=([^&#]+)/.exec(str(url));
  return m ? decodeURIComponent(m[1]) : '';
}

/**
 * Клип режаси: кўчириладиган майдонлар ёки ўтказиб юбориш сабаби. [uidOf] — каноник телефон → uid ('' — йўқ).
 * Папка бошқа одамники бўлса ҳам (масалан админ юклаган) — клип ЭГАСИНИНГ uid папкасига (сервер нусхаси).
 * Фақат `tv_clips/` илдизи (2026-12-15): `tvClipMediaRelocated` фақат `tv_clips` ↔ `tv_clips_u` ни «кўчириш» деб
 * билади — бошқа илдиздаги постер кўчирилса клип қайта модерацияга тушарди.
 */
function planClip(id, data, uidOf, clipFields = CLIP_FIELDS) {
  const d = data || {};
  const fields = [];
  let foreign = 0;
  for (const field of clipFields) {
    const m = parsePhoneMedia(d[field], ['tv_clips']);
    if (!m) continue;
    if (!ownerFolderAliases(d.ownerPhone).has(m.folder)) foreign += 1;
    fields.push({ field, oldUrl: d[field], oldPath: m.path, media: m });
  }
  if (!fields.length) return { id, skip: 'nothing_to_move' };
  const uid = uidOf(canonical(d.ownerPhone));
  if (!uid) return { id, skip: 'no_auth_uid', count: fields.length };
  for (const f of fields) {
    f.newPath = targetPathOf(f.media, uid);
    delete f.media;
  }
  return { id, uid, fields, foreign };
}

/** Профил режаси (`tv_public_profiles/{телефон}.photoUrl`). */
function planProfile(id, data, uidOf) {
  const m = parsePhoneMedia((data || {}).photoUrl, ['tv_profile']);
  if (!m) return { id, skip: 'nothing_to_move' };
  const uid = uidOf(canonical(id));
  if (!uid) return { id, skip: 'no_auth_uid', count: 1 };
  return { id, uid, fields: [{ field: 'photoUrl', oldUrl: data.photoUrl, oldPath: m.path, newPath: targetPathOf(m, uid) }] };
}

/**
 * Маҳсулот ҳужжатидаги `tv_shop/<телефон>/` URL'лари (такрорсиз): `photoUrls[]`, `photoUrl` (муқова), импорт кеши
 * `importImages[].url` (`business_catalog_import.js` — қайта импортда расмни қайта юкламаслик учун шу URL'ни солиштиради).
 */
function shopItemPhoneUrls(d) {
  const x = d || {};
  const out = [];
  const add = (u) => {
    if (typeof u === 'string' && !out.includes(u) && parsePhoneMedia(u, ['tv_shop'])) out.push(u);
  };
  if (Array.isArray(x.photoUrls)) x.photoUrls.forEach(add);
  add(x.photoUrl);
  if (Array.isArray(x.importImages)) x.importImages.forEach((i) => add(i && i.url));
  return out;
}

/** Маҳсулот расмида `ads/<телефон>/`, `wholesale_products/<телефон>/` бор-йўқлиги (фақат санаш). */
function shopItemOtherPhoneFolders(d) {
  const x = d || {};
  const list = [...(Array.isArray(x.photoUrls) ? x.photoUrls : []), x.photoUrl];
  return list.some((u) => {
    const parts = String(storagePathFromUrl(str(u)) || '').split('/');
    return parts.length === 3 && OTHER_PHONE_ROOTS.includes(parts[0]) && PHONE_SEG_RE.test(parts[1]);
  });
}

/** Маҳсулот режаси (`tv_shop_items/{id}`): ҳар бир телефон папкасидаги расм → эганинг `tv_shop_u/<uid>/`. */
function planShopItem(id, data, uidOf) {
  const d = data || {};
  const urls = shopItemPhoneUrls(d);
  if (!urls.length) return { id, skip: 'nothing_to_move' };
  const uid = uidOf(canonical(d.ownerPhone));
  if (!uid) return { id, skip: 'no_auth_uid', count: urls.length };
  let foreign = 0;
  const fields = urls.map((u) => {
    const m = parsePhoneMedia(u, ['tv_shop']);
    if (!ownerFolderAliases(d.ownerPhone).has(m.folder)) foreign += 1;
    return { field: 'photo', oldUrl: u, oldPath: m.path, newPath: targetPathOf(m, uid) };
  });
  return { id, uid, fields, foreign };
}

// ───────────────────────── Auth: телефон → uid ─────────────────────────

/** firebase-admin Auth (service account / эмулятор). */
function adminAuthLookup(auth) {
  return {
    source: 'admin',
    async lookup(e164s) {
      const res = await auth.getUsers(e164s.map((p) => ({ phoneNumber: p })));
      return ((res && res.users) || []).map((u) => ({ uid: u.uid, phoneNumber: u.phoneNumber }));
    },
  };
}

/**
 * Identity Toolkit REST `accounts:lookup` (фойдаланувчи ADC билан ишлайди). opts: {project, quotaProject,
 * getAccessToken, fetchImpl, baseUrl, retries, sleep}. 429/5xx — қайта уриниш (2 марта, 0.5 с → 1 с).
 */
function restAuthLookup(opts) {
  const {
    project, quotaProject = '', getAccessToken, fetchImpl = globalThis.fetch, baseUrl = IDENTITY_TOOLKIT,
    retries = 2, sleep = (ms) => new Promise((r) => setTimeout(r, ms)),
  } = opts || {};
  if (!project) throw new Error('restAuthLookup: project kerak');
  if (typeof getAccessToken !== 'function' || typeof fetchImpl !== 'function') throw new Error('restAuthLookup: token/fetch kerak');
  const url = `${baseUrl}/projects/${encodeURIComponent(project)}/accounts:lookup`;
  return {
    source: 'rest',
    async lookup(e164s) {
      for (let attempt = 0; ; attempt += 1) {
        const token = await getAccessToken();
        const headers = { 'content-type': 'application/json', authorization: `Bearer ${token}` };
        if (quotaProject) headers['x-goog-user-project'] = quotaProject;
        const res = await fetchImpl(url, { method: 'POST', headers, body: JSON.stringify({ phoneNumber: e164s }) });
        if (res.ok) {
          const j = await res.json();
          return ((j && j.users) || []).map((u) => ({ uid: u.localId, phoneNumber: u.phoneNumber }));
        }
        if ((res.status === 429 || res.status >= 500) && attempt < retries) {
          await sleep(500 * 2 ** attempt);
          continue;
        }
        let msg = '';
        try {
          const j = await res.json();
          msg = (j && j.error && (j.error.message || j.error.status)) || '';
        } catch (_) {
          msg = '';
        }
        const e = new Error(`AUTH_LOOKUP_HTTP_${res.status}${msg ? `: ${redact(msg).slice(0, 200)}` : ''}`);
        e.code = 'AUTH_LOOKUP_FAILED';
        throw e;
      }
    },
  };
}

/** deps.auth: `{lookup}` манба ёки firebase-admin шаклидаги `{getUsers}` (эски тестлар/сохталар). */
function lookupSourceOf(auth) {
  if (auth && typeof auth.lookup === 'function') return auth;
  if (auth && typeof auth.getUsers === 'function') return adminAuthLookup(auth);
  throw new Error('auth manbai yo\'q');
}

/** Каноник телефонлар → Auth uid (100 тадан). Топилмаганлар — картада йўқ. Фақат сўралган рақамлар қабул қилинади. */
async function uidsForPhones(auth, phones, stats) {
  const src = lookupSourceOf(auth);
  const out = new Map();
  const list = [...new Set([...phones].filter((p) => /^\d{9,15}$/.test(p)))];
  for (let i = 0; i < list.length; i += UID_CHUNK) {
    const part = list.slice(i, i + UID_CHUNK);
    const asked = new Set(part);
    const users = await src.lookup(part.map((p) => `+${p}`));
    if (stats) stats.uidLookupCalls = (stats.uidLookupCalls || 0) + 1;
    for (const u of users || []) {
      const id = digits(u.phoneNumber);
      if (id && asked.has(id) && AUTH_UID_RE.test(str(u.uid))) out.set(id, u.uid);
    }
  }
  return out;
}

/**
 * `users/{телефон}.authUid` текшируви: майдон бор ва Auth uid'дан ФАРҚЛИ бўлган рақамлар (тўплам). Майдон йўқ — тегилмайди.
 */
async function authUidMismatches(db, uids) {
  const bad = new Set();
  const ids = [...uids.keys()];
  for (let i = 0; i < ids.length; i += UID_CHUNK) {
    const refs = ids.slice(i, i + UID_CHUNK).map((p) => db.collection('users').doc(p));
    if (!refs.length) continue;
    const snaps = await db.getAll(...refs);
    for (const s of snaps) {
      const v = s.exists ? (s.data() || {}).authUid : undefined;
      if (typeof v === 'string' && v && v !== uids.get(s.id)) bad.add(s.id);
    }
  }
  return bad;
}

/** Телефонлар → {uids, mismatch} (Auth + `users.authUid` текшируви). */
async function resolveUids(deps, phones, s) {
  const uids = await uidsForPhones(deps.auth, phones, s);
  const mismatch = await authUidMismatches(deps.db, uids);
  for (const p of mismatch) uids.delete(p);
  s.uidPhonesAsked += new Set(phones.filter((p) => /^\d{9,15}$/.test(p))).size;
  s.uidFound += uids.size;
  return { uids, mismatch };
}

// ───────────────────────── Storage ─────────────────────────

/**
 * Файлни нусхалаш (идемпотент): янги объект бор ва md5 тенг — қайта ишлатилади; йўқ — нусха + ЯНГИ download token.
 * `ops` — {meta(path) → {exists, md5, size, contentType, cacheControl, token, tokens}, copy(src, dst), setToken(path, meta)}.
 */
async function ensureCopy(ops, oldPath, newPath) {
  const src = await ops.meta(oldPath);
  if (!src.exists) return { ok: false, reason: 'missing_object' };
  let dst = await ops.meta(newPath);
  if (dst.exists && dst.md5 !== src.md5) return { ok: false, reason: 'target_conflict' };
  // URL'га айнан шу восита ЎРНАТГАН token ёзилади (2026-12-15): нусха манбанинг метадатасини (эски token'ини ҳам)
  // олиб ўтади; `tokens[0]` эски token бўлиб қолиши мумкин (Storage эмулятори setMetadata'да рўйхатга қўшади).
  let token = dst.exists ? dst.token : '';
  if (!dst.exists || !token) {
    if (!dst.exists) await ops.copy(oldPath, newPath);
    token = crypto.randomUUID();
    await ops.setToken(newPath, { token, contentType: src.contentType, cacheControl: src.cacheControl });
    dst = await ops.meta(newPath);
  }
  const tokens = Array.isArray(dst.tokens) ? dst.tokens : [dst.token].filter(Boolean);
  if (!dst.exists || dst.md5 !== src.md5 || dst.size !== src.size || !tokens.includes(token)) return { ok: false, reason: 'verify_failed' };
  return { ok: true, token, size: src.size };
}

/** Ҳақиқий Storage (Admin SDK) амаллари. */
function gcsOps(bucket) {
  return {
    async meta(p) {
      const f = bucket.file(p);
      const [exists] = await f.exists();
      if (!exists) return { exists: false };
      const [m] = await f.getMetadata();
      const tokens = str(((m && m.metadata) || {}).firebaseStorageDownloadTokens).split(',').map((t) => t.trim()).filter(Boolean);
      return {
        exists: true, md5: m.md5Hash, size: Number(m.size), contentType: m.contentType, cacheControl: m.cacheControl,
        token: tokens[0] || '', tokens,
      };
    },
    async copy(from, to) {
      await bucket.file(from).copy(bucket.file(to));
    },
    async setToken(p, { token, contentType, cacheControl }) {
      await bucket.file(p).setMetadata({
        ...(contentType ? { contentType } : {}),
        ...(cacheControl ? { cacheControl } : {}),
        metadata: { firebaseStorageDownloadTokens: token },
      });
    },
  };
}

// ───────────────────────── Backup / progress ─────────────────────────

function openBackup(args, runAt) {
  fs.mkdirSync(BACKUP_DIR, { recursive: true });
  const file = path.join(BACKUP_DIR, `tv_media_phone_free_${args.project}_${runAt.toISOString().replace(/[:.]/g, '-')}.ndjson`);
  fs.writeFileSync(file, `${JSON.stringify({ kind: KIND, project: args.project, bucket: args.bucket, createdAt: runAt.toISOString() })}\n`);
  return file;
}

/** Progress файли (режим бўйича алоҳида: `--only` ва `--posters-only`). */
function progressPathOf(args) {
  const posters = (args.clipFields || CLIP_FIELDS).length === 1 ? '_posters' : '';
  return path.join(BACKUP_DIR, `tv_media_phone_free_${args.project}_progress_${args.only || 'all'}${posters}.json`);
}

function loadProgress(args) {
  const file = progressPathOf(args);
  if (!args.resume || !fs.existsSync(file)) return { file, cursors: {}, done: {}, backup: null, failedIds: [] };
  const p = JSON.parse(fs.readFileSync(file, 'utf8'));
  if (p.kind !== KIND || p.project !== args.project) throw new Error('Progress boshqa loyiha/tur uchun');
  return { file, cursors: p.cursors || {}, done: p.done || {}, backup: p.backup || null, failedIds: p.failedIds || [] };
}

function saveProgress(args, prog) {
  fs.mkdirSync(BACKUP_DIR, { recursive: true });
  fs.writeFileSync(prog.file, JSON.stringify({
    kind: KIND, project: args.project, only: args.only, clipFields: args.clipFields || CLIP_FIELDS,
    backup: prog.backup, cursors: prog.cursors, done: prog.done, failedIds: prog.failedIds.slice(-500),
    updatedAt: new Date().toISOString(),
  }, null, 1));
}

// ───────────────────────── Firestore алмаштиришлар ─────────────────────────

/** Клип ҳужжатини транзакцияда алмаштиради — фақат майдон ҲАЛИ эски URL бўлса. Қайтаради: алмашган майдонлар. */
async function swapClipUrls(db, FV, id, changes) {
  const ref = db.collection('tv_clips').doc(id);
  return db.runTransaction(async (t) => {
    const snap = await t.get(ref);
    if (!snap.exists) return [];
    const cur = snap.data() || {};
    const patch = {};
    for (const c of changes) {
      if (cur[c.field] !== c.from) continue;
      patch[c.field] = c.to;
      if (c.field === 'videoUrl' && cur.processedVideoUrl === c.from) patch.processedVideoUrl = c.to;
    }
    if (!Object.keys(patch).length) return [];
    patch.mediaRelocatedAt = FV.serverTimestamp();
    t.update(ref, patch);
    return Object.keys(patch).filter((k) => CLIP_FIELDS.includes(k));
  });
}

/** Маҳсулот белгиси `video.posterUrl` — фақат шу клипники ва ҳали эски постер бўлса. */
async function swapBadge(db, col, docId, clipId, from, to) {
  const ref = db.collection(col).doc(docId);
  return db.runTransaction(async (t) => {
    const snap = await t.get(ref);
    const v = snap.exists ? (snap.data() || {}).video : null;
    if (!v || v.clipId !== clipId || v.posterUrl !== from) return false;
    t.update(ref, { 'video.posterUrl': to });
    return true;
  });
}

async function swapProfile(db, id, from, to) {
  const ref = db.collection('tv_public_profiles').doc(id);
  return db.runTransaction(async (t) => {
    const snap = await t.get(ref);
    if (!snap.exists || (snap.data() || {}).photoUrl !== from) return false;
    t.update(ref, { photoUrl: to });
    return true;
  });
}

/**
 * Маҳсулот: [mapping] (эски URL → янги URL) ни ЖОРИЙ қийматларга қўллайди (транзакция): `photoUrls` (тартиб сақланади),
 * `photoUrl`, `importImages[].url`. Орада эга алмаштирган/олиб ташлаган расмга тегилмайди. Ўзгариш бўлса —
 * `mediaRelocatedAt` (onShopItemModeration «кўчириш» деб билади). Қайтаради: ўзгарган майдонлар.
 */
async function swapShopItemUrls(db, FV, id, mapping) {
  const ref = db.collection('tv_shop_items').doc(id);
  return db.runTransaction(async (t) => {
    const snap = await t.get(ref);
    if (!snap.exists) return [];
    const cur = snap.data() || {};
    const map = (u) => (typeof u === 'string' && mapping.has(u) ? mapping.get(u) : u);
    const patch = {};
    if (Array.isArray(cur.photoUrls)) {
      const next = cur.photoUrls.map(map);
      if (next.some((u, i) => u !== cur.photoUrls[i])) patch.photoUrls = next;
    }
    if (typeof cur.photoUrl === 'string' && mapping.has(cur.photoUrl)) patch.photoUrl = mapping.get(cur.photoUrl);
    if (Array.isArray(cur.importImages)) {
      let changed = false;
      const next = cur.importImages.map((x) => {
        if (x && typeof x.url === 'string' && mapping.has(x.url)) {
          changed = true;
          return { ...x, url: mapping.get(x.url) };
        }
        return x;
      });
      if (changed) patch.importImages = next;
    }
    const fields = Object.keys(patch);
    if (!fields.length) return [];
    patch.mediaRelocatedAt = FV.serverTimestamp();
    t.update(ref, patch);
    return fields;
  });
}

async function* scanPages(db, admin, col, startAfterId) {
  let last = startAfterId || null;
  for (;;) {
    let q = db.collection(col).orderBy(admin.firestore.FieldPath.documentId()).limit(PAGE);
    if (last) q = q.startAfter(last);
    const snap = await q.get();
    if (snap.size) yield snap.docs;
    if (snap.size < PAGE) break;
    last = snap.docs[snap.docs.length - 1].id;
  }
}

// ───────────────────────── Асосий оқим ─────────────────────────

/**
 * DRY RUN ёки APPLY. deps: {db, admin, auth, ops, log}. Қайтаради: сонлар (телефонсиз).
 */
async function migrate(deps, args) {
  const { db, admin, ops } = deps;
  const log = deps.log || console.log;
  const FV = admin.firestore.FieldValue;
  const runAt = new Date();
  const only = args.only || 'all';
  if (!ONLY.includes(only)) throw new Error(`--only ${ONLY.join('|')}`);
  const s = {
    mode: args.apply ? 'apply' : 'dry_run', clipsScanned: 0, clipsToMove: 0, clipsNoUid: 0, foreignFolder: 0,
    profilesScanned: 0, profilesToMove: 0, profilesNoUid: 0,
    shopItemsScanned: 0, shopItemsToMove: 0, shopItemsNoUid: 0, shopItemsOtherPhoneFolders: 0,
    uidMismatch: 0, uidLookupCalls: 0, uidPhonesAsked: 0, uidFound: 0,
    objects: 0, bytes: 0, missingObjects: 0,
    copied: 0, docsUpdated: 0, docsSkippedChanged: 0, badgesUpdated: 0, failed: 0, backup: null, resumed: false,
  };
  if (args.apply && !writeAllowed(args)) throw new Error('--apply: emulator yo\'q — production uchun --allow-production (ega ruxsati) kerak');
  const emulator = !!(process.env.FIRESTORE_EMULATOR_HOST && process.env.FIREBASE_STORAGE_EMULATOR_HOST);
  if (args.apply && only === 'shop_items' && !emulator && args.moderationGuardDeployed !== true) {
    throw new Error('--only shop_items --apply: avval onShopItemModeration (shopItemMediaRelocated) deploy — keyin '
      + '--moderation-guard-deployed (aks holda faol e\'lonlar qayta moderatsiyaga tushadi)');
  }
  const prog = loadProgress(args);
  s.resumed = !!args.resume;
  let backup = args.apply && prog.backup && fs.existsSync(prog.backup) ? prog.backup : null;
  const note = (rec) => {
    if (!backup) backup = openBackup(args, runAt);
    fs.appendFileSync(backup, `${JSON.stringify(rec)}\n`);
  };
  const advance = (col, id) => {
    if (!args.apply) return;
    prog.cursors[col] = id;
    prog.backup = backup;
    saveProgress(args, prog);
  };
  let budget = args.limit;

  // Объектлар мавжудлиги ва ҳажми (DRY RUN'да ҳам — ҳажм баҳоси учун). Қайтаради: нусхаланган {field, from, to}.
  const copyAll = async (kind, plan, logId) => {
    const ready = [];
    for (const f of plan.fields) {
      const src = await ops.meta(f.oldPath);
      if (!src.exists) {
        s.missingObjects += 1;
        continue;
      }
      s.objects += 1;
      s.bytes += src.size || 0;
      ready.push(f);
    }
    if (!args.apply || !ready.length) return [];
    const changes = [];
    for (const f of ready) {
      const r = await ensureCopy(ops, f.oldPath, f.newPath);
      if (!r.ok) {
        s.failed += 1;
        log(JSON.stringify({ tool: KIND, kind, id: logId, field: f.field, result: 'error', errorCode: r.reason }));
        continue;
      }
      s.copied += 1;
      const to = downloadUrlOf(args.bucket, f.newPath, r.token);
      // Backup — ҳужжат ёзилишидан ОЛДИН.
      note({ kind, id: plan.id, field: f.field, from: f.oldUrl, to, oldPath: f.oldPath, newPath: f.newPath });
      changes.push({ field: f.field, from: f.oldUrl, to });
    }
    return changes;
  };

  const handleClip = async (plan, data) => {
    const changes = await copyAll('clip', plan, plan.id);
    if (!changes.length) return;
    const done = await swapClipUrls(db, FV, plan.id, changes);
    if (done.length) s.docsUpdated += 1;
    if (done.length < changes.length) s.docsSkippedChanged += 1;
    log(JSON.stringify({ tool: KIND, kind: 'clip', id: plan.id, objects: changes.length, fields: done, result: done.length ? 'moved' : 'skipped_changed' }));
    const poster = changes.find((c) => c.field === 'posterUrl' && done.includes('posterUrl'));
    if (!poster) return;
    for (const tgt of BADGE_TARGETS) {
      const docId = str(tgt.idOf(data || {}));
      if (!/^[A-Za-z0-9_-]{1,128}$/.test(docId)) continue;
      if (await swapBadge(db, tgt.col, docId, plan.id, poster.from, poster.to)) {
        note({ kind: 'badge', col: tgt.col, id: docId, clipId: plan.id, field: 'video.posterUrl', from: poster.from, to: poster.to });
        s.badgesUpdated += 1;
      }
    }
  };

  const handleProfile = async (plan) => {
    const changes = await copyAll('profile', plan, tail(plan.id));
    if (!changes.length) return;
    const ok = await swapProfile(db, plan.id, changes[0].from, changes[0].to);
    if (ok) s.docsUpdated += 1; else s.docsSkippedChanged += 1;
    log(JSON.stringify({ tool: KIND, kind: 'profile', id: tail(plan.id), objects: 1, result: ok ? 'moved' : 'skipped_changed' }));
  };

  const handleShopItem = async (plan, data) => {
    const changes = await copyAll('shop_item', plan, plan.id);
    if (!changes.length) return;
    const d = data || {};
    // Ҳужжатнинг асл ҳолати (қўлда тиклаш учун) — ёзувдан ОЛДИН.
    note({ kind: 'shop_item_doc', id: plan.id, before: {
      photoUrls: Array.isArray(d.photoUrls) ? d.photoUrls : null, photoUrl: d.photoUrl === undefined ? null : d.photoUrl,
      importImages: Array.isArray(d.importImages) ? d.importImages : null } });
    const done = await swapShopItemUrls(db, FV, plan.id, new Map(changes.map((c) => [c.from, c.to])));
    if (done.length) s.docsUpdated += 1; else s.docsSkippedChanged += 1;
    log(JSON.stringify({ tool: KIND, kind: 'shop_item', id: plan.id, objects: changes.length, fields: done, result: done.length ? 'moved' : 'skipped_changed' }));
  };

  /** Битта коллекцияни сканерлаш: [needs] — кўчириладиган URL борми, [phoneOf] — эга рақами, [plan]/[handle]. */
  const runPhase = async (col, { needs, phoneOf, plan, handle, counters, extra }) => {
    if (prog.done[col] && args.resume) {
      log(`  ${col}: oldingi ishga tushirishda tugagan (--resume) — o'tkazildi`);
      return;
    }
    let finished = true;
    for await (const docs of scanPages(db, admin, col, args.resume ? prog.cursors[col] : null)) {
      if (budget <= 0) {
        finished = false;
        break;
      }
      s[counters.scanned] += docs.length;
      const needed = docs.filter((d) => needs(d.data() || {}));
      const { uids, mismatch } = await resolveUids(deps, needed.map((d) => phoneOf(d)), s);
      for (const d of docs) {
        const data = d.data() || {};
        if (extra) extra(data);
        if (!needs(data)) {
          advance(col, d.id);
          continue;
        }
        if (budget <= 0) {
          finished = false;
          break;
        }
        const phone = phoneOf(d);
        if (mismatch.has(phone)) {
          s.uidMismatch += 1;
          log(JSON.stringify({ tool: KIND, kind: col, id: col === 'tv_public_profiles' ? tail(d.id) : d.id, result: 'skipped', errorCode: 'AUTH_UID_MISMATCH' }));
          advance(col, d.id);
          continue;
        }
        const p = plan(d.id, data, (x) => uids.get(x) || '');
        if (p.skip === 'no_auth_uid') {
          s[counters.noUid] += 1;
          advance(col, d.id);
          continue;
        }
        if (p.skip) {
          advance(col, d.id);
          continue;
        }
        s[counters.toMove] += 1;
        s.foreignFolder += p.foreign ? 1 : 0;
        budget -= 1;
        try {
          await handle(p, data);
        } catch (e) {
          s.failed += 1;
          prog.failedIds.push(d.id);
          log(JSON.stringify({ tool: KIND, kind: col, id: col === 'tv_public_profiles' ? tail(d.id) : d.id, result: 'error',
            errorCode: 'TV_MEDIA_MOVE_FAILED', message: redact((e && e.message) || e).slice(0, 200) }));
        }
        advance(col, d.id);
      }
      log(`  ${col}: ko'rildi=${s[counters.scanned]}, ko'chiriladi=${s[counters.toMove]}, uid yo'q=${s[counters.noUid]}` +
        `, uid farqli=${s.uidMismatch}` +
        (args.apply ? `, nusxa=${s.copied}, hujjat=${s.docsUpdated}, belgi=${s.badgesUpdated}, xato=${s.failed}` : ''));
      if (!finished) break;
    }
    if (finished && args.apply) {
      prog.done[col] = true;
      prog.backup = backup;
      saveProgress(args, prog);
    }
  };

  const clipFields = args.clipFields || CLIP_FIELDS;
  if (only === 'all' || only === 'clips') {
    await runPhase('tv_clips', {
      needs: (x) => clipFields.some((f) => parsePhoneMedia(x[f], ['tv_clips'])),
      phoneOf: (d) => canonical((d.data() || {}).ownerPhone),
      plan: (id, data, uidOf) => planClip(id, data, uidOf, clipFields),
      handle: handleClip,
      counters: { scanned: 'clipsScanned', toMove: 'clipsToMove', noUid: 'clipsNoUid' },
    });
  }
  if (only === 'all' || only === 'profiles') {
    await runPhase('tv_public_profiles', {
      needs: (x) => !!parsePhoneMedia(x.photoUrl, ['tv_profile']),
      phoneOf: (d) => canonical(d.id),
      plan: planProfile,
      handle: handleProfile,
      counters: { scanned: 'profilesScanned', toMove: 'profilesToMove', noUid: 'profilesNoUid' },
    });
  }
  if (only === 'shop_items') {
    await runPhase('tv_shop_items', {
      needs: (x) => shopItemPhoneUrls(x).length > 0,
      phoneOf: (d) => canonical((d.data() || {}).ownerPhone),
      plan: planShopItem,
      handle: handleShopItem,
      counters: { scanned: 'shopItemsScanned', toMove: 'shopItemsToMove', noUid: 'shopItemsNoUid' },
      extra: (x) => { if (shopItemOtherPhoneFolders(x)) s.shopItemsOtherPhoneFolders += 1; },
    });
  }
  s.backup = backup;
  if (args.apply) {
    prog.backup = backup;
    saveProgress(args, prog);
  }
  log(JSON.stringify({ tool: KIND, summary: { ...s, backup: backup ? path.basename(backup) : null } }));
  if (backup) {
    log(`Backup: ${backup}`);
    log(`Progress: ${prog.file}`);
    log(`TEKSHIRUV: node tools/migrate_tv_media_phone_free.js --project ${args.project} --verify "${backup}"`);
    log(`ROLLBACK:  node tools/migrate_tv_media_phone_free.js --project ${args.project} --rollback "${backup}" --apply`);
  }
  if (s.failed) process.exitCode = 1;
  return s;
}

function readBackup(file, project) {
  const lines = fs.readFileSync(path.resolve(file), 'utf8').split('\n').filter((l) => l.trim());
  const head = JSON.parse(lines[0] || '{}');
  if (head.kind !== KIND || head.project !== project) throw new Error('Backup boshqa loyiha/tur uchun');
  return { head, records: lines.slice(1).map((l) => JSON.parse(l)) };
}

/** Маҳсулот ҳужжатидаги барча расм URL'лари (verify учун). */
function shopItemAllUrls(d) {
  const x = d || {};
  return [
    ...(Array.isArray(x.photoUrls) ? x.photoUrls : []), x.photoUrl,
    ...(Array.isArray(x.importImages) ? x.importImages.map((i) => i && i.url) : []),
  ].filter((u) => typeof u === 'string');
}

/**
 * Ҳужжат янги URL'дами; янги объект бор, md5/ҳажм эскисига тенг ва URL'даги download token объектда бор (HEAD/метадата).
 */
async function verify(deps, args) {
  const { db, ops } = deps;
  const log = deps.log || console.log;
  const { records } = readBackup(args.verify, args.project);
  const s = { records: 0, docOk: 0, docOther: 0, objectOk: 0, objectBad: 0, tokenBad: 0, byKind: {} };
  for (const r of records) {
    if (r.kind === 'shop_item_doc') continue; // асл ҳолат ёзуви — текширилмайди
    s.records += 1;
    s.byKind[r.kind] = (s.byKind[r.kind] || 0) + 1;
    const col = r.kind === 'badge' ? r.col
      : r.kind === 'profile' ? 'tv_public_profiles' : r.kind === 'shop_item' ? 'tv_shop_items' : 'tv_clips';
    const snap = await db.collection(col).doc(r.id).get();
    const d = snap.exists ? (snap.data() || {}) : null;
    let ok;
    if (!d) ok = false;
    else if (r.kind === 'badge') ok = ((d.video || {}).posterUrl) === r.to;
    else if (r.kind === 'shop_item') {
      const all = shopItemAllUrls(d);
      ok = all.includes(r.to) && !all.includes(r.from);
    } else ok = d[r.field] === r.to;
    if (ok) s.docOk += 1; else s.docOther += 1;
    if (r.kind === 'badge') continue;
    const [a, b] = [await ops.meta(r.oldPath), await ops.meta(r.newPath)];
    const sameBytes = b.exists && (!a.exists || (a.md5 === b.md5 && (a.size === undefined || a.size === b.size)));
    const tokens = Array.isArray(b.tokens) ? b.tokens : [b.token].filter(Boolean);
    const tokenOk = b.exists && tokens.includes(tokenOfUrl(r.to));
    if (sameBytes && tokenOk) s.objectOk += 1; else s.objectBad += 1;
    if (b.exists && !tokenOk) s.tokenBad += 1;
  }
  log(JSON.stringify({ tool: KIND, verify: s }));
  if (s.objectBad) process.exitCode = 1;
  return s;
}

/**
 * Ҳужжатларни эски URL'га қайтаради (фақат ҳали шу восита қўйган URL бўлса). Янги объектлар қолади (зарарсиз).
 * restored: клип — майдонлар сони; белги/профил/маҳсулот — ҳужжатлар сони.
 */
async function rollback(deps, args) {
  const { db, admin } = deps;
  const log = deps.log || console.log;
  const FV = admin.firestore.FieldValue;
  if (args.apply && !writeAllowed(args)) throw new Error('--rollback --apply: emulator yo\'q — --allow-production kerak');
  const { records } = readBackup(args.rollback, args.project);
  const s = { mode: args.apply ? 'apply' : 'dry_run', records: records.length, restored: 0, skipped: 0, planned: 0 };
  const byClip = new Map();
  const byItem = new Map();
  for (const r of records) {
    if (r.kind === 'clip') {
      if (!byClip.has(r.id)) byClip.set(r.id, []);
      byClip.get(r.id).push({ field: r.field, from: r.to, to: r.from });
    } else if (r.kind === 'shop_item') {
      if (!byItem.has(r.id)) byItem.set(r.id, new Map());
      byItem.get(r.id).set(r.to, r.from);
    }
  }
  for (const r of records) {
    if (r.kind !== 'badge' && r.kind !== 'profile') continue;
    s.planned += 1;
    if (!args.apply) continue;
    const ok = r.kind === 'badge' ? await swapBadge(db, r.col, r.id, r.clipId, r.to, r.from) : await swapProfile(db, r.id, r.to, r.from);
    if (ok) s.restored += 1; else s.skipped += 1;
  }
  for (const [id, changes] of byClip) {
    s.planned += changes.length;
    if (!args.apply) continue;
    const done = await swapClipUrls(db, FV, id, changes);
    s.restored += done.length;
    s.skipped += changes.length - done.length;
  }
  for (const [id, mapping] of byItem) {
    s.planned += 1;
    if (!args.apply) continue;
    const done = await swapShopItemUrls(db, FV, id, mapping);
    if (done.length) s.restored += 1; else s.skipped += 1;
  }
  log(JSON.stringify({ tool: KIND, rollback: s }));
  return s;
}

/** ADC тури: фойдаланувчи (`authorized_user`) — REST керак (Admin SDK Auth квота лойиҳасини юбормайди). */
function isUserCredentialClient(client) {
  const name = client && client.constructor ? client.constructor.name : '';
  return name === 'UserRefreshClient';
}

/** `--auth auto|rest|admin` бўйича uid манбаи. */
async function buildAuthLookup(args, admin, env = process.env) {
  const mode = args.auth || 'auto';
  if (!['auto', 'rest', 'admin'].includes(mode)) throw new Error('--auth auto|rest|admin');
  const emuHost = env.FIREBASE_AUTH_EMULATOR_HOST;
  // Firestore эмуляторда Auth ҳам эмулятордан бўлсин — акс ҳолда demo лойиҳа учун ҲАҚИҚИЙ Auth'га сўров кетарди.
  if (env.FIRESTORE_EMULATOR_HOST && !emuHost) throw new Error('emulator: FIREBASE_AUTH_EMULATOR_HOST kerak (Auth emulatori ham ishga tushirilsin)');
  if (mode === 'admin' || (mode === 'auto' && emuHost)) return adminAuthLookup(admin.auth());
  if (emuHost) {
    // Эмулятор REST'и (Admin SDK билан бир хил API): `Bearer owner` — эмуляторнинг админ токени.
    return restAuthLookup({ project: args.project, baseUrl: `http://${emuHost}/identitytoolkit.googleapis.com/v1`,
      getAccessToken: async () => 'owner' });
  }
  const { GoogleAuth } = require('google-auth-library');
  const ga = new GoogleAuth({ scopes: [CLOUD_PLATFORM_SCOPE] });
  const client = await ga.getClient();
  if (mode === 'auto' && !isUserCredentialClient(client)) return adminAuthLookup(admin.auth());
  return restAuthLookup({
    project: args.project,
    quotaProject: args.quotaProject || args.project,
    getAccessToken: async () => {
      const t = await client.getAccessToken();
      const tok = typeof t === 'string' ? t : (t && t.token) || '';
      if (!tok) throw new Error('ADC access token olinmadi (gcloud auth application-default login)');
      return tok;
    },
  });
}

async function initDeps(args) {
  const admin = require('firebase-admin');
  if (!admin.apps.length) {
    const emu = !!process.env.FIRESTORE_EMULATOR_HOST;
    admin.initializeApp(emu ? { projectId: args.project, storageBucket: args.bucket }
      : { projectId: args.project, storageBucket: args.bucket, credential: admin.credential.applicationDefault() });
  }
  const needAuth = !args.verify && !args.rollback;
  const auth = needAuth ? await buildAuthLookup(args, admin) : null;
  return { admin, db: admin.firestore(), auth, ops: gcsOps(admin.storage().bucket(args.bucket)) };
}

async function main(argv = process.argv.slice(2)) {
  const args = parseArgs(argv);
  if (!args.project) throw new Error('--project <id> majburiy');
  if (args.verify === '' || args.rollback === '') throw new Error('backup fayli berilmadi');
  if (!ONLY.includes(args.only)) throw new Error(`--only ${ONLY.join('|')}`);
  console.log(`${args.apply ? 'APPLY' : 'DRY RUN'} — loyiha ${args.project} | ${process.env.FIRESTORE_EMULATOR_HOST
    ? `emulator ${process.env.FIRESTORE_EMULATOR_HOST}` : 'PRODUCTION (Admin SDK)'} | only=${args.only}` +
    `${args.clipFields.length === 1 ? ' (posters-only)' : ''}${args.resume ? ' | --resume' : ''}`);
  const deps = await initDeps(args);
  if (deps.auth) {
    console.log(`uid manbai: ${deps.auth.source}${deps.auth.source === 'rest'
      ? ` (identitytoolkit accounts:lookup, quota=${args.quotaProject || args.project})` : ' (firebase-admin getUsers)'}`);
  }
  if (args.verify) return verify(deps, args);
  if (args.rollback) return rollback(deps, args);
  return migrate(deps, args);
}

if (require.main === module) {
  main().catch((e) => {
    console.error(redact(e.message || e));
    process.exit(1);
  });
}

module.exports = {
  KIND, UID_ROOT_OF, ONLY, parseArgs, writeAllowed, parsePhoneMedia, targetPathOf, downloadUrlOf, tokenOfUrl,
  planClip, planProfile, planShopItem, shopItemPhoneUrls, shopItemOtherPhoneFolders,
  adminAuthLookup, restAuthLookup, lookupSourceOf, uidsForPhones, authUidMismatches, buildAuthLookup,
  isUserCredentialClient, ensureCopy, gcsOps, progressPathOf, migrate, verify, rollback, main,
};
