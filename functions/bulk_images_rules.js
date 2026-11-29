/**
 * «Расмларни оммавий юклаш» (эга 2026-11-29, «қур») — СОФ қоидалар (Firestore'сиз, тестланади).
 * Callable'лар: `bulk_images.js`. Мижоз: `lib/features/bulk_images/`.
 *
 * Файл номи → SKU + расм ўрни (slot):
 *   `<SKU>.jpg`            → 1-расм (асосий)
 *   `<SKU>_2.jpg` … `_7`   → 2…7-расм (Улгуржи/Хитой ≤ 7 = rules `imageUrls ≤ 7`)
 *   `<SKU>_1.jpg`          → 1-расм ҳам (PROPOSED: қулайлик учун)
 * SKU таққослаш — `wholesale_import_rules.normSku` (регистр/бўшлиқдан мустақил; Excel импорти билан ЯГОНА қоида).
 * Бутун ном (масалан «A_2») ўзи мавжуд SKU бўлса — у ютади (1-расм); акс ҳолда «_N» ўрин деб ўқилади.
 *
 * Ўрин семантикаси (PROPOSED, 47-банд): N-ўрин мавжуд бўлса — алмаштирилади (`replace`), мавжуд бўлмаса —
 * рўйхат охирига қўшилади (`add`, бўшлиқ қолдирилмайди). Бир партияда бир маҳсулотнинг бир ўрнига 2 файл — иккаласи ҳам хато.
 *
 * Чегаралар (PROPOSED): ≤ 500 файл/партия, ≤ 10 МБ/файл (= wholesale_import_images.IMG.maxBytes),
 * кунига ≤ 10 партия (Excel импорти билан бир хил), staging 48 соатдан кейин ўчирилади.
 */
'use strict';

const crypto = require('crypto');
const R = require('./wholesale_import_rules');
const IMGLIB = require('./wholesale_import_images');

// 'business' (эга 2026-11-29): «Менинг бизнесим» каталоги (tv_shop_items + businessId), SKU — business_catalog_import.
const SCOPES = Object.freeze(['wholesale', 'sm_admin', 'sm_partner', 'business']);

const LIMITS = Object.freeze({
  maxFileBytes: IMGLIB.IMG.maxBytes, // 10 МБ — Storage қоидаси ҳам шу (storage.rules import_staging)
  maxFilesPerBatch: 500,
  maxUploadsPerDay: 10,
  fileNameMax: 120,
  batchTtlMs: 24 * 60 * 60 * 1000,
  stagingTtlMs: 48 * 60 * 60 * 1000,
  // Улгуржи: rules `imageUrls.size() <= 7`, WholesaleProduct.maxImages. Супермаркет: илова фақат 1-расмни
  // кўрсатади (SmOffer.fromMap → imageUrls.first), сервер модели 10 гача рухсат беради — шу сабаб 1 (INFERRED).
  maxSlots: Object.freeze({ wholesale: 7, sm_admin: 1, sm_partner: 1, business: 7 }), // business: rules photoUrls ≤ 7
});

const EXTENSIONS = Object.freeze({ jpg: 'image/jpeg', jpeg: 'image/jpeg', png: 'image/png', webp: 'image/webp' });
const CONTENT_TYPES = Object.freeze(['image/jpeg', 'image/png', 'image/webp']);
const REQ_RE = /^[A-Za-z0-9_-]{8,64}$/;
const BATCH_RE = /^bim_[a-f0-9]{24}$/;
const STAGING_ROOT = 'import_staging';

/** Staging йўли: import_staging/{phone}/{clientRequestId}/ (Storage қоидаси шу шаклни талаб қилади). */
function stagingPrefix(phoneDigits, clientRequestId) {
  return `${STAGING_ROOT}/${phoneDigits}/${clientRequestId}/`;
}

/** Партия ID — детерминистик (бир актёр + scope + бозор + сўров = бир партия; қайта preview — ўша натижа). */
function batchIdFor(actorKey, scope, market, clientRequestId) {
  const h = crypto.createHash('sha256').update(`${actorKey}|${scope}|${market}|${clientRequestId}`).digest('hex');
  return `bim_${h.slice(0, 24)}`;
}

/**
 * Файл номи → { name, stem, ext, candidates[{sku, slot}], error? }.
 * name — йўлсиз асос ном (ZIP ичидаги папкалар ташланади). candidates — аввал бутун ном (slot 1), кейин «_N».
 */
function parseFileName(raw) {
  const name = String(raw == null ? '' : raw).split(/[\\/]/).pop().trim();
  const out = { name, stem: '', ext: '', candidates: [] };
  if (!name || name.length > LIMITS.fileNameMax) return { ...out, error: 'FILE_NAME_INVALID' };
  const dot = name.lastIndexOf('.');
  if (dot <= 0) return { ...out, error: 'FILE_TYPE_INVALID' };
  out.ext = name.slice(dot + 1).toLowerCase();
  out.stem = name.slice(0, dot).trim();
  if (!EXTENSIONS[out.ext]) return { ...out, error: 'FILE_TYPE_INVALID' };
  if (!out.stem) return { ...out, error: 'FILE_NAME_INVALID' };
  out.candidates.push({ sku: out.stem, slot: 1 });
  const m = out.stem.match(/^(.*\S)\s*_\s*(\d{1,2})$/);
  if (m) {
    const slot = Number(m[2]);
    if (slot >= 1) out.candidates.push({ sku: m[1].trim(), slot });
  }
  return out;
}

/** SKU шакли scope бўйича (тармоқсиз). Ёмон шакл — номзод қидирилмайди. */
function skuShapeOk(scope, sku) {
  const s = String(sku || '').trim();
  if (!s) return false;
  if (scope === 'wholesale' || scope === 'business') return s.length <= R.LIMITS.skuMax;
  if (scope === 'sm_partner') return /^[A-Za-z0-9_-]{1,40}$/.test(s);
  return /^[A-Za-z0-9_-]{6,64}$/.test(s); // sm_admin: SKU = productId (supermarket.PRODUCT_ID_RE)
}

/** Staging объект метамаълумоти текшируви: ҳажм ва тур. Қайтаради: хато коди ёки ''. */
function stagedFileProblem(f) {
  const size = Number(f && f.size);
  if (!Number.isFinite(size) || size <= 0) return 'FILE_EMPTY';
  if (size > LIMITS.maxFileBytes) return 'FILE_TOO_LARGE';
  const ct = String((f && f.contentType) || '').toLowerCase();
  if (!CONTENT_TYPES.includes(ct)) return 'FILE_TYPE_INVALID';
  return '';
}

/** Маҳсулотнинг жорий расм рўйхати (Улгуржи imageUrls; Супермаркет imageUrls ёки эски imageUrl). */
function currentImages(doc) {
  const d = doc || {};
  const arr = Array.isArray(d.imageUrls) ? d.imageUrls.filter((u) => typeof u === 'string' && u) : [];
  if (arr.length) return arr;
  // Бизнес каталоги (tv_shop_items): photoUrls / photoUrl.
  const photos = Array.isArray(d.photoUrls) ? d.photoUrls.filter((u) => typeof u === 'string' && u) : [];
  if (photos.length) return photos;
  if (typeof d.photoUrl === 'string' && d.photoUrl) return [d.photoUrl];
  return typeof d.imageUrl === 'string' && d.imageUrl ? [d.imageUrl] : [];
}

/**
 * Номзодлар + топилган маҳсулотлар → қатор (тоза).
 * found: Map<normSku, { productId, title, images[] } | { ambiguous: true }>
 * Қайтаради: { sku, slot, productId, title, errors[] }.
 */
function resolveRow(scope, parsed, found) {
  const maxSlots = LIMITS.maxSlots[scope];
  const base = { sku: parsed.stem, slot: 1, productId: '', title: '', errors: [] };
  if (parsed.error) return { ...base, errors: [parsed.error] };
  for (const c of parsed.candidates) {
    if (!skuShapeOk(scope, c.sku)) continue;
    const hit = found.get(R.normSku(c.sku));
    if (!hit) continue;
    const row = { ...base, sku: c.sku, slot: c.slot };
    if (hit.ambiguous) return { ...row, errors: ['SKU_AMBIGUOUS'] };
    row.productId = hit.productId;
    row.title = hit.title || '';
    if (c.slot > maxSlots) row.errors.push(maxSlots === 1 ? 'SLOT_NOT_SUPPORTED' : 'SLOT_INVALID');
    return row;
  }
  const last = parsed.candidates[parsed.candidates.length - 1];
  const shapeOk = parsed.candidates.some((c) => skuShapeOk(scope, c.sku));
  return { ...base, sku: last ? last.sku : parsed.stem, slot: last ? last.slot : 1, errors: [shapeOk ? 'SKU_NOT_FOUND' : 'SKU_INVALID'] };
}

/**
 * Бир маҳсулотнинг қаторлари → ҳар бирига амал ва якуний ўрин (тоза).
 * rows: [{ slot, errors[] }] (бир productId); imagesCount — жорий расм сони.
 * Такрорий ўрин — ҳаммаси SLOT_DUPLICATE. Қолганлари ўрин бўйича: slot ≤ сон → replace (ўрни = slot), акс ҳолда add (охирига).
 */
function planProduct(rows, imagesCount) {
  const bySlot = new Map();
  for (const r of rows) {
    if (r.errors.length) continue;
    bySlot.set(r.slot, (bySlot.get(r.slot) || 0) + 1);
  }
  for (const r of rows) {
    if (!r.errors.length && bySlot.get(r.slot) > 1) r.errors.push('SLOT_DUPLICATE');
  }
  let len = Math.max(0, Number(imagesCount) || 0);
  const ok = rows.filter((r) => !r.errors.length).sort((a, b) => a.slot - b.slot);
  for (const r of ok) {
    if (r.slot <= len) {
      r.action = 'replace';
      r.position = r.slot;
    } else {
      len += 1;
      r.action = 'add';
      r.position = len;
    }
  }
  for (const r of rows) if (r.errors.length) { r.action = 'error'; r.position = 0; }
  return rows;
}

/**
 * Транзакция ичида: жорий рўйхатга ўринларни қўллаш (тоза, идемпотент).
 * items: [{ slot, url, path }] — slot бўйича; pathOf(url) — URL'дан Storage йўли.
 * Йўли аллақачон рўйхатда бўлса — `unchanged` (қайта чақирув иккинчи марта қўшмайди, 21-банд).
 * Қайтаради: { images, outcomes[{status, position}], replaced[url] }.
 */
function applySlots(current, items, maxSlots, pathOf) {
  const images = current.slice();
  const outcomes = [];
  const replaced = [];
  for (const it of items.slice().sort((a, b) => a.slot - b.slot)) {
    const at = images.findIndex((u) => pathOf(u) === it.path);
    if (at >= 0) { outcomes.push({ status: 'unchanged', position: at + 1 }); continue; }
    // URL'сиз элемент = «аллақачон бор» деб ўтказилган, лекин орада рўйхатдан чиқиб кетган — ёзилмайди.
    if (!it.url) { outcomes.push({ status: 'error', codes: ['CONCURRENT_CHANGE'], position: 0 }); continue; }
    if (it.slot <= images.length) {
      replaced.push(images[it.slot - 1]);
      images[it.slot - 1] = it.url;
      outcomes.push({ status: 'replaced', position: it.slot });
    } else if (images.length < maxSlots) {
      images.push(it.url);
      outcomes.push({ status: 'added', position: images.length });
    } else {
      outcomes.push({ status: 'error', codes: ['SLOT_INVALID'], position: 0 });
    }
  }
  return { images, outcomes, replaced };
}

/** Расм объекти номи: маҳсулотга хос + кириш байтлари хэши (бир хил расм → бир хил йўл; Excel импорти префикси билан мос). */
function bulkObjectName(productId, rawSha256) {
  return R.imageObjectName(productId, `bulk|${rawSha256}`);
}

const countsOf = (rows) => {
  const ok = rows.filter((r) => !r.errors.length);
  return {
    total: rows.length,
    ready: ok.length,
    errors: rows.length - ok.length,
    replace: ok.filter((r) => r.action === 'replace').length,
    add: ok.filter((r) => r.action === 'add').length,
    products: new Set(ok.map((r) => r.productId)).size,
  };
};

module.exports = {
  SCOPES,
  LIMITS,
  EXTENSIONS,
  CONTENT_TYPES,
  REQ_RE,
  BATCH_RE,
  STAGING_ROOT,
  stagingPrefix,
  batchIdFor,
  parseFileName,
  skuShapeOk,
  stagedFileProblem,
  currentImages,
  resolveRow,
  planProduct,
  applySlots,
  bulkObjectName,
  countsOf,
};
