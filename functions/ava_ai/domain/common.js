'use strict';
/**
 * AVA AI домен воситалари учун умумий ёрдамчилар (эга 2026-12-15).
 * Бу папка (`ava_ai/domain/`) registry томонидан юкланмайди — фақат `ava_ai/tools/*.js` юкланади.
 *
 * Қоидалар: шахс ва ҳуқуқ ФАҚАТ `ctx`дан (токен); моделга кетадиган `data` — телефон/манзил матни/бошқа одам исмисиз (С6);
 * пул — бутун сўм; модул дарвозаси AI учун FAIL-CLOSED (Қ18): фақат `status === 'enabled'` очиқ.
 */

const moduleGate = require('../../module_gate');
const contract = require('../contract');
const { langOf } = require('./texts');

const TZ_OFFSET_MS = 5 * 3600000; // Asia/Tashkent
const DAY_MS = 86400000;
/** Нархли карточка (квота) яроқлилиги — PROPOSED 15 дақиқа (Улгуржи квотаси ҳам 15 дақ). */
const QUOTE_TTL_MS = 15 * 60000;
/** Амал (бекор қилиш, хабарнома ва ҳ.к.) карточкаси — PROPOSED 30 дақиқа. */
const ACTION_TTL_MS = 30 * 60000;
const DISTRICT_RE = /^[a-z0-9_]{1,64}$/;

const digits = (v) => String(v == null ? '' : v).replace(/\D/g, '');

/** Канон телефон ID (998XXXXXXXXX) — фақат ctx'дан (С6: моделга берилмайди). */
function canonOf(ctx) {
  const d = digits((ctx && (ctx.phone || ctx.uid)) || '');
  if (d.length === 9) return `998${d}`;
  return d;
}

/** Илова `phoneAliases` (core/utils/formatters.dart:71) нинг сервер қисми: канондан маълум шакллар. */
function phoneAliases(canon) {
  const d = digits(canon);
  if (!d) return [];
  const out = new Set([d, `+${d}`]);
  if (d.length === 12 && d.startsWith('998')) out.add(d.slice(3));
  if (d.length === 9) out.add(`998${d}`);
  return [...out];
}

/** Эгалик: ҳужжатдаги телефон майдони (ҳар қандай шакл) ctx телефонига тенгми. */
function samePhone(raw, canon) {
  const d = digits(raw);
  if (!d || !canon) return false;
  const c = d.length === 9 ? `998${d}` : d;
  return c === canon;
}

/** `users/{12}` ёки эски `users/{9}` — битта getAll (supermarket.userDocRef билан бир хил тартиб: 12 устун). */
async function userDocOf(db, canon) {
  const d = digits(canon);
  if (d.length < 9) return null;
  const ids = d.length === 12 && d.startsWith('998') ? [d, d.slice(3)] : [d];
  const refs = ids.map((id) => db.collection('users').doc(id));
  const snaps = await db.getAll(...refs);
  const i = snaps.findIndex((s) => s.exists);
  return i < 0 ? null : { id: ids[i], ref: refs[i], data: snaps[i].data() || {} };
}

function validLatLng(lat, lng) {
  return typeof lat === 'number' && typeof lng === 'number' && Number.isFinite(lat) && Number.isFinite(lng)
    && Math.abs(lat) <= 90 && Math.abs(lng) <= 180 && !(Math.abs(lat) < 1e-6 && Math.abs(lng) < 1e-6);
}

/**
 * Фойдаланувчининг ЎЗ сақланган манзили GPS нуқтаси (`users.address.lat/lng`, илова UserAddress) — фақат серверда
 * (масофа/етказиш учун); моделга ҳеч қачон берилмайди. Йўқ — null (тахмин қилинмайди).
 */
function userPointOf(userData) {
  const a = userData && userData.address;
  if (!a || typeof a !== 'object') return null;
  const lat = Number(a.lat);
  const lng = Number(a.lng);
  return validLatLng(lat, lng) ? { lat, lng } : null;
}

/** Фаол туман: ctx.districtId (srv-core қайта текширган) → профил тумани. */
function districtOf(ctx, userData) {
  const a = String((ctx && ctx.districtId) || '').trim();
  if (DISTRICT_RE.test(a)) return a;
  const b = String((userData && userData.districtId) || '').trim();
  return DISTRICT_RE.test(b) ? b : '';
}

/**
 * AI учун модул дарвозаси — FAIL-CLOSED (Қ18): `module_gate.moduleOpenFor` (илова ServiceConfig нусхаси) натижаси
 * ФАҚАТ `enabled` бўлса очиқ; конфиг йўқ / ўқиш хатоси ('unknown') — ёпиқ.
 */
async function aiModuleOpen(ctx, moduleId) {
  if (!moduleId) return true;
  // srv-core агент цикли олдиндан ҳисоблаган FAIL-CLOSED харита (ava_ai/gate.js moduleOpenMap; car_insurance openWhenUnset)
  // — бор бўлса ўша (қўшимча ўқиш йўқ, бир хил қарор). Йўқ бўлса (тест/бошқа чақирувчи) — тўғридан-тўғри module_gate.
  if (ctx && typeof ctx.isModuleOpen === 'function') return ctx.isModuleOpen(moduleId) === true;
  const r = await moduleGate.moduleOpenFor(ctx.db, moduleId, canonOf(ctx), {
    activeDistrictId: ctx.districtId || '',
    nowMs: nowMsOf(ctx),
  });
  return r.open === true && r.status === 'enabled';
}

function nowMsOf(ctx) {
  const n = ctx && ctx.now;
  if (typeof n === 'number') return n;
  if (n instanceof Date) return n.getTime();
  if (typeof n === 'function') {
    const v = n();
    return v instanceof Date ? v.getTime() : Number(v);
  }
  return Date.now();
}

function msOf(v) {
  if (!v) return 0;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  const n = Number(v);
  return Number.isFinite(n) ? n : 0;
}

/** Тошкент кун калити YYYY-MM-DD. */
function dayKeyOf(ms) {
  return new Date(ms + TZ_OFFSET_MS).toISOString().slice(0, 10);
}

/** Тошкент вақти HH:MM. */
function hhmmOf(ms) {
  return new Date(ms + TZ_OFFSET_MS).toISOString().slice(11, 16);
}

const clip = (s, n) => String(s == null ? '' : s).replace(/\s+/g, ' ').trim().slice(0, n);
const isPosInt = (n) => Number.isInteger(n) && n > 0;

/** Логда шахс ўрнига қисқа хеш (24/40-банд). */
function uidHash(canon) {
  return require('crypto').createHash('sha256').update(String(canon || '')).digest('hex').slice(0, 10);
}

/** Тузилмали лог (ctx.log бўлса — унга, бўлмаса console). Телефон/манзил ёзилмайди. */
function logOf(ctx, fields) {
  const line = { module: 'assistant', ...fields };
  try {
    if (ctx && typeof ctx.log === 'function') ctx.log(line);
    else console.log(JSON.stringify(line));
  } catch (_) { /* лог ҳеч қачон воситани йиқитмайди */ }
}

/** Карточка ва қатор чегаралари (шартнома §5). */
function capRows(rows) {
  return rows.slice(0, contract.LIMITS.maxRowsPerCard);
}

/** Карточка id: [a-z0-9_]{1,24}. */
function cardIdOf(prefix) {
  const s = String(prefix || 'c').toLowerCase().replace(/[^a-z0-9_]/g, '_').slice(0, 24);
  return contract.LIMITS.cardIdRe.test(s) ? s : 'c';
}

/** Мавжуд шартнома нишони + рухсат этилган параметрлар (srv-core валидатори ҳам текширади). */
function target(id, params) {
  const def = contract.TARGETS[id];
  if (!def) throw new Error(`UNKNOWN_TARGET ${id}`);
  const p = {};
  for (const [k, v] of Object.entries(params || {})) {
    if (!def.params.includes(k)) throw new Error(`TARGET_PARAM ${id}.${k}`);
    if (v === undefined || v === null || v === '') continue;
    p[k] = String(v).slice(0, 80);
  }
  for (const r of def.req || []) if (!p[r]) throw new Error(`TARGET_PARAM_REQUIRED ${id}.${r}`);
  return { id, params: p };
}

/** Шартнома амали (idemKey — srv-core карточка яратилганда беради, шу ерда йўқ). */
function action(id, payload, expectedAmount) {
  if (!contract.ACTIONS[id]) throw new Error(`UNKNOWN_ACTION ${id}`);
  const a = { id, payload };
  if (Number.isInteger(expectedAmount)) a.expected = { amount: expectedAmount };
  return a;
}

module.exports = {
  TZ_OFFSET_MS, DAY_MS, QUOTE_TTL_MS, ACTION_TTL_MS, DISTRICT_RE,
  digits, canonOf, phoneAliases, samePhone, userDocOf, validLatLng, userPointOf, districtOf, aiModuleOpen,
  nowMsOf, msOf, dayKeyOf, hhmmOf, clip, isPosInt, uidHash, logOf, capRows, cardIdOf, target, action, langOf,
};
