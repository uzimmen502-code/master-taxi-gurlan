/**
 * Qurilma bog'lanishi kalitlari (ega 2026-12-06, «розиман» b-band) — SOF yordamchilar (testlanadi).
 *
 * Muammo (audit 2026-12-06): `device_bindings/{xomHash}` hujjat ID'si klient yuboradigan xom qurilma
 * hash'ining O'ZI edi. `checkDeviceBinding` shu xom qiymatni «qurilma egasi» isboti deb qabul qiladi —
 * ya'ni saqlangan ID (admin ro'yxatida, alias'da, so'rovlarda) sizib chiqsa, uni bilgan har kim o'sha
 * raqamga token olardi. Saqlangan `fingerprint` xaritasidagi Firebase Installation ID (FID) bilan xom
 * hash'ni qayta hisoblash ham mumkin edi (hash = sha256(androidId|FID|hardwareId|model|...)).
 *
 * Yechim:
 *  1. Saqlash kaliti = sha256('ava-device-binding-v2:' + xomHash) — `bindingKeyOf`. Server klientdan
 *     kelgan xom hash'ni CHEGARADA kalitga aylantiradi; xom qiymat hech qayerga YOZILMAYDI. Kalitdan xom
 *     hash'ni tiklab bo'lmaydi (preimage) → sizib chiqqan kalit «bearer» emas.
 *  2. Yangi yozuvlarda `keyVersion: 2`. O'tish davri (`settings/device_security.legacyRawKeysAccepted`,
 *     standart TRUE): server eski (xom ID'li, `keyVersion`siz) hujjatlarni ham taniydi; `keyVersion: 2`
 *     hujjat hech qachon «eski» deb qabul qilinmaydi (kalitni xom hash sifatida yuborib kirish yo'q).
 *  3. Fingerprint sirlari (FID, ssaid, hardwareId) saqlashda `h1:<sha256>` ko'rinishida (`protectFingerprint`):
 *     taqqoslash `secretMatches` bilan — klient qiymati HAR DOIM xom deb hisoblanadi (saqlangan `h1:`
 *     qiymatni yuborib «o'sha telefon» bo'lib o'tib bo'lmaydi).
 *  4. Migratsiya — `planDeviceKeyMigration` (sof reja) + functions/tools/migrate_device_binding_keys.js.
 */
'use strict';

const crypto = require('crypto');

const KEY_VERSION = 2;
const KEY_DOMAIN = 'ava-device-binding-v2:';
const HEX64 = /^[a-f0-9]{64}$/;

const sha256Hex = (s) => crypto.createHash('sha256').update(s).digest('hex');

function isHex64(v) {
  return typeof v === 'string' && HEX64.test(v.trim().toLowerCase());
}

/** Xom qurilma hash'i (64 hex, klient hisoblaydi) → saqlash kaliti (64 hex). */
function bindingKeyOf(rawHash) {
  const raw = String(rawHash || '').trim().toLowerCase();
  if (!HEX64.test(raw)) throw new Error('INVALID_RAW_HASH');
  return sha256Hex(KEY_DOMAIN + raw);
}

/** Hujjat yangi formatdami (`keyVersion: 2`). */
function isV2Doc(data) {
  return !!data && typeof data === 'object' && data.keyVersion === KEY_VERSION;
}

/**
 * Saqlangan havola (`device_aliases.deviceFingerprintHash`, `device_transfer_requests.fromHash|toHash`)
 * → `{ key, docId, legacy }`. `key` — kanonik kimlik (taqqoslash shu bilan); `docId` — bog'lanish hujjati
 * qayerda turgani (eski hujjat xom ID'da). Hujjat `keyVersion: 2` bo'lsa qiymat allaqachon kalit.
 * O'tish davri yopilgan bo'lsa (`legacyAccepted: false`) xom ID'ga murojaat qilinmaydi.
 */
function refFromStored(value, keyVersion, { legacyAccepted = true } = {}) {
  const v = String(value || '').trim().toLowerCase();
  if (!HEX64.test(v)) return null;
  if (keyVersion === KEY_VERSION) return { key: v, docId: v, legacy: false };
  const key = bindingKeyOf(v);
  return { key, docId: legacyAccepted ? v : key, legacy: true };
}

// ── Fingerprint sirlari ──────────────────────────────────────────────────

/** Saqlashda himoyalanadigan maydonlar → domen yorlig'i. */
const SECRET_FIELDS = Object.freeze({
  firebaseInstallationId: 'fid',
  ssaid: 'ssaid',
  hardwareId: 'hw',
});
const SECRET_PREFIX = 'h1:';
const PROTECTED_RE = /^h1:[a-f0-9]{64}$/;

function normSecret(field, value) {
  const s = String(value == null ? '' : value).trim();
  // ssaid avvaldan kichik harf bilan solishtirilardi (sameDeviceReinstall) — xuddi shunday.
  return field === 'ssaid' ? s.toLowerCase() : s;
}

function protectSecret(field, value) {
  if (!SECRET_FIELDS[field]) throw new Error(`UNKNOWN_SECRET_FIELD ${field}`);
  const s = normSecret(field, value);
  if (!s) return '';
  return SECRET_PREFIX + sha256Hex(`ava-fp-v1:${SECRET_FIELDS[field]}:${s}`);
}

function isProtectedSecret(v) {
  return PROTECTED_RE.test(String(v == null ? '' : v).trim());
}

/** Saqlash uchun nusxa: sirli maydonlar `h1:` ko'rinishida. Idempotent (himoyalangani o'zgarmaydi). */
function protectFingerprint(fp) {
  if (!fp || typeof fp !== 'object' || Array.isArray(fp)) return {};
  const out = { ...fp };
  for (const f of Object.keys(SECRET_FIELDS)) {
    if (!(f in out)) continue;
    const v = String(out[f] == null ? '' : out[f]).trim();
    out[f] = !v ? '' : (isProtectedSecret(v) ? v : protectSecret(f, v));
  }
  return out;
}

/** Saqlangan fingerprint'da xom (himoyalanmagan) sir qolganmi — migratsiya rejasi uchun. */
function fingerprintNeedsProtection(fp) {
  if (!fp || typeof fp !== 'object' || Array.isArray(fp)) return false;
  return Object.keys(SECRET_FIELDS).some((f) => {
    const v = String(fp[f] == null ? '' : fp[f]).trim();
    return v !== '' && !isProtectedSecret(v);
  });
}

/**
 * `stored` — saqlangan qiymat (himoyalangan yoki eski xom); `current` — KLIENT yuborgan qiymat,
 * HAR DOIM xom deb qabul qilinadi (u `h1:` bo'lsa ham qayta hash'lanadi — saqlangan himoyalangan
 * qiymatni nusxalab yuborish hech narsa bermaydi). Bo'sh qiymat — mos emas.
 */
function secretMatches(field, stored, current) {
  const c = normSecret(field, current);
  const s = String(stored == null ? '' : stored).trim();
  if (!c || !s) return false;
  const cp = protectSecret(field, c);
  const sp = isProtectedSecret(s) ? s : protectSecret(field, s);
  return crypto.timingSafeEqual(Buffer.from(cp), Buffer.from(sp));
}

// ── Migratsiya rejasi (sof) ──────────────────────────────────────────────

/** `relative_link_<hash>` (family_links.js DEVICE_CLAIMS) — prefiks + hash. */
const DEVICE_CLAIM_RE = /^(.+)_([a-f0-9]{64})$/;
/** `device_binding_denials` ID: `${phone}__${hash}` (device_security.denialDocId). */
const DENIAL_RE = /^(.+)__([a-f0-9]{64})$/;

/**
 * Eski formatdagi yozuvlardan yangisiga o'tish rejasi. Kirish: har kolleksiya — `[{id, data}]`.
 * Chiqish: `{ ops, conflicts, stats }`. Hech narsa yozmaydi. Qayta ishga tushirilsa — faqat hali
 * ko'chmaganlar (idempotent): `keyVersion: 2` hujjatlar va himoyalangan qiymatlar tegilmaydi.
 *
 * ops turlari:
 *  - `binding_move`  { from, to, data }  — eski hujjat → kalit ID, eski o'chiriladi
 *  - `binding_patch` { id, set }         — v2 hujjatda xom sir qolgan (fingerprint himoyasi)
 *  - `alias_set`     { id, set }
 *  - `request_set`   { id, set }
 *  - `denial_move`   { from, to, data }
 *  - `claim_move`    { from, to, data }
 *  - `pending_code_scrub` { id, fields }  — eski (yopilgan) oqimdagi xom hash maydoni o'chiriladi
 */
function planDeviceKeyMigration({
  bindings = [], aliases = [], requests = [], denials = [], deviceClaims = [], pendingCodes = [],
} = {}) {
  const ops = [];
  const conflicts = [];
  const stats = {
    bindingsScanned: bindings.length, bindingsToMove: 0, bindingsToPatch: 0, bindingsSkippedNonHash: 0,
    aliasesScanned: aliases.length, aliasesToUpdate: 0,
    requestsScanned: requests.length, requestsToUpdate: 0,
    denialsScanned: denials.length, denialsToMove: 0,
    claimsScanned: deviceClaims.length, claimsToMove: 0,
    pendingCodesScanned: pendingCodes.length, pendingCodesToScrub: 0,
  };

  const bindingIds = new Set(bindings.map((b) => b.id));
  for (const b of bindings) {
    const d = b.data || {};
    if (isV2Doc(d)) {
      if (fingerprintNeedsProtection(d.fingerprint)) {
        ops.push({ type: 'binding_patch', id: b.id, set: { fingerprint: protectFingerprint(d.fingerprint) } });
        stats.bindingsToPatch += 1;
      }
      continue;
    }
    if (!isHex64(b.id)) { stats.bindingsSkippedNonHash += 1; continue; }
    const to = bindingKeyOf(b.id);
    if (bindingIds.has(to)) { conflicts.push({ type: 'binding_target_exists', from: b.id, to }); continue; }
    const data = { ...d, keyVersion: KEY_VERSION, deviceFingerprintHash: to };
    if (d.fingerprint && typeof d.fingerprint === 'object') data.fingerprint = protectFingerprint(d.fingerprint);
    ops.push({ type: 'binding_move', from: b.id, to, data });
    stats.bindingsToMove += 1;
  }

  for (const a of aliases) {
    const d = a.data || {};
    if (isV2Doc(d)) continue;
    const ref = refFromStored(d.deviceFingerprintHash, d.keyVersion);
    if (!ref) continue;
    ops.push({ type: 'alias_set', id: a.id, set: { deviceFingerprintHash: ref.key, keyVersion: KEY_VERSION } });
    stats.aliasesToUpdate += 1;
  }

  for (const r of requests) {
    const d = r.data || {};
    if (isV2Doc(d)) continue;
    const set = { keyVersion: KEY_VERSION };
    const from = refFromStored(d.fromHash, d.keyVersion);
    const to = refFromStored(d.toHash, d.keyVersion);
    if (from) set.fromHash = from.key;
    if (to) set.toHash = to.key;
    if (d.toFingerprint && typeof d.toFingerprint === 'object') set.toFingerprint = protectFingerprint(d.toFingerprint);
    ops.push({ type: 'request_set', id: r.id, set });
    stats.requestsToUpdate += 1;
  }

  const denialIds = new Set(denials.map((x) => x.id));
  for (const x of denials) {
    const d = x.data || {};
    if (isV2Doc(d)) continue;
    const m = DENIAL_RE.exec(x.id);
    if (!m) continue;
    const to = `${m[1]}__${bindingKeyOf(m[2])}`;
    if (denialIds.has(to)) { conflicts.push({ type: 'denial_target_exists', from: x.id, to }); continue; }
    ops.push({ type: 'denial_move', from: x.id, to, data: { ...d, keyVersion: KEY_VERSION } });
    stats.denialsToMove += 1;
  }

  const claimIds = new Set(deviceClaims.map((x) => x.id));
  for (const x of deviceClaims) {
    const d = x.data || {};
    if (isV2Doc(d)) continue;
    const m = DEVICE_CLAIM_RE.exec(x.id);
    if (!m) continue;
    const to = `${m[1]}_${bindingKeyOf(m[2])}`;
    if (claimIds.has(to)) { conflicts.push({ type: 'claim_target_exists', from: x.id, to }); continue; }
    ops.push({ type: 'claim_move', from: x.id, to, data: { ...d, keyVersion: KEY_VERSION } });
    stats.claimsToMove += 1;
  }

  // `pending_codes` (oqim 2026-11-28 da yopilgan, admin o'qiy oladi): xom hash va to'liq fingerprint
  // (FID bilan xom hash'ni qayta hisoblash mumkin) — ikkalasi ham o'chiriladi.
  for (const p of pendingCodes) {
    const d = p.data || {};
    const fields = ['deviceFingerprintHash', 'fingerprint'].filter((f) => d[f] != null && d[f] !== '');
    if (!fields.length) continue;
    ops.push({ type: 'pending_code_scrub', id: p.id, fields });
    stats.pendingCodesToScrub += 1;
  }

  return { ops, conflicts, stats };
}

module.exports = {
  KEY_VERSION,
  KEY_DOMAIN,
  SECRET_FIELDS,
  isHex64,
  bindingKeyOf,
  isV2Doc,
  refFromStored,
  protectSecret,
  isProtectedSecret,
  protectFingerprint,
  fingerprintNeedsProtection,
  secretMatches,
  planDeviceKeyMigration,
};
