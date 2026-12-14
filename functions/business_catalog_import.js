/**
 * «МЕНИНГ БИЗНЕСИМ» КАТАЛОГИ — Excel (.xlsx) орқали маҳсулот/хизматларни оммавий юклаш (эга 2026-11-29: заводлар
 * «барчасини тузат» — «Excel импорти + расмларни оммавий юклаш бизнес каталоги учун ҳам»).
 *
 * Мавжуд Улгуржи импорти двигатели ҚАЙТА ишлатилади (дубликат йўқ, 4-банд): `.xlsx` ўқиш ва ZIP-бомба ҳимояси
 * (`wholesale_import_xlsx.parseXlsx`), катак ўқувчилар / SKU / квота (`wholesale_import_rules`), расмни юклаб олиш ва
 * қайта кодлаш (`wholesale_import_images.fetchAndProcess`), Storage қатлами ва ҳовуз (`wholesale_import`).
 *
 * Callable'лар (default codebase, us-central1):
 *   businessCatalogImportTemplate({ businessId })                                   → { fileName, base64 }
 *   businessCatalogImportPreview({ businessId, fileName, fileBase64, clientRequestId }) → { batchId, counts, rows[], quota }
 *   businessCatalogImportConfirm({ businessId, batchId })                           → { status, counts, rows[], autoApprove }
 *
 * Ёзув: `tv_shop_items` (каталог ҳужжати, `businessId` билан — қўлда қўшиш формаси ёзадиган шакл). ID детерминистик
 * `bci_<sha256(эга|объект|normSku)[0..24]>` (21-банд: қайта юклаш — ўша ҳужжат янгиланади). Янги ҳужжат `pending`
 * ҳолатида ёзилади; модерация ва авто-тасдиқ — мавжуд `onShopItemModeration` триггерида (ягона манба, 7-банд):
 * авто режимда `active`, қўлда — админ «Эълонлар модерацияси»да. Контент ўзгарса триггер ўзи қайта текширувга олади.
 *
 * Ким: объект ЭГАСИ (`businesses/{id}.ownerId == токен телефони`), объект ва онлайн дўкон блокланмаган.
 * Чегаралар: ≤ 1000 қатор, ≤ 7 МБ, кунига ≤ 10 юклаш (Улгуржи импорти билан бир хил `R.LIMITS`).
 * Коллекциялар (client-write ЁПИҚ — rules'да match йўқ = рад): business_catalog_imports/{batchId},
 * business_catalog_import_quota/{эга}. Асл файл: `business_catalog_imports/{эга}/{batchId}.xlsx` (Storage, фақат сервер).
 *
 * Диагностика кодлари: BUSINESS_NOT_FOUND, BUSINESS_BLOCKED, SHOP_BLOCKED, REQUEST_ID_INVALID, FILE_EMPTY,
 * FILE_TOO_LARGE, FILE_NOT_XLSX, HEADER_MISSING, NO_ROWS, TOO_MANY_ROWS, DAILY_LIMIT, BATCH_NOT_FOUND, BATCH_EXPIRED,
 * BATCH_BUSY, FILE_CHANGED + қатор: SKU_REQUIRED, SKU_TOO_LONG, SKU_DUPLICATE, TITLE_INVALID, DESC_INVALID,
 * PRICE_REQUIRED, PRICE_NOT_INT, PRICE_INVALID, PRICE_UNIT_INVALID, KIND_INVALID, IMAGE_URL_INVALID, ITEM_BLOCKED,
 * IMAGE_* (расм), WRITE_FAILED.
 */
'use strict';

const crypto = require('crypto');
// exceljs — X.loadExcelJs() орқали, фақат шаблон ясашда (совуқ старт, эга 2026-12-15).
const R = require('./wholesale_import_rules');
const X = require('./wholesale_import_xlsx');
const IMG = require('./wholesale_import_images');
const { realFileStore, pool } = require('./wholesale_import');
const { PRICE_UNITS } = require('./market_taxonomy');
const moderationModes = require('./moderation_modes');

const BATCHES = 'business_catalog_imports';
const QUOTA = 'business_catalog_import_quota';
const ITEMS = 'tv_shop_items';
const BUSINESSES = 'businesses';
const SHOPS = 'tv_shops';
const REQ_RE = /^[A-Za-z0-9_-]{8,64}$/;
const BATCH_RE = /^bci_[a-f0-9]{24}$/;
const DOC_ID_RE = /^[A-Za-z0-9_-]{1,128}$/;
const LEASE_MS = 9 * 60 * 1000;
const CONFIRM_BUDGET_MS = 470 * 1000;
const ROW_CONCURRENCY = 4;
const TERMINAL = new Set(['created', 'updated', 'unchanged', 'error']);
const MAX_IMAGES = 7; // rules tvShopItemShapeOk photoUrls ≤ 7, TvShopItem.maxPhotos
// Қўлда қўшиш формаси чегаралари (BusinessProductFormScreen: ном ≥ 2, ≤ 120; тавсиф ≤ 1000).
const TITLE_MIN = 2;
const TITLE_MAX = 120;
const DESC_MAX = 1000;
const PRICE_MAX = 999999999; // rules tvShopItemShapeOk
const KINDS = Object.freeze(['product', 'service']);

const L3 = (c, l, r) => [c, l, r];
const IMAGE_KEYS = Object.freeze(Array.from({ length: MAX_IMAGES }, (_, i) => `image_${i + 1}`));
const COLUMNS = Object.freeze([
  { key: 'sku', required: true, h: L3('Артикул', 'Artikul', 'Артикул'), help: L3('Сизнинг код (≤ 64 белги). Қайта юкласангиз шу артикул янгиланади; расм файли номи ҳам шу артикул.', 'Sizning kod (≤ 64 belgi). Qayta yuklasangiz şu artikul yangilanadi; rasm fayli nomi ham şu artikul.', 'Ваш код (≤ 64 символов). Повторная загрузка обновит этот артикул; имя файла фото — тоже артикул.') },
  { key: 'title', required: true, h: L3('Номи', 'Nomi', 'Название'), help: L3(`${TITLE_MIN}–${TITLE_MAX} белги`, `${TITLE_MIN}–${TITLE_MAX} belgi`, `${TITLE_MIN}–${TITLE_MAX} символов`) },
  { key: 'price', required: true, h: L3('Нарх, сўм', 'Narx, söm', 'Цена, сум'), help: L3('Бутун сон ≥ 0 (0 — нарх кўрсатилмайди)', 'Butun son ≥ 0 (0 — narx körsatilmaydi)', 'Целое число ≥ 0 (0 — цена не показывается)') },
  { key: 'priceUnit', h: L3('Нарх бирлиги', 'Narx birligi', 'Единица цены'), help: L3(`Бўш — аниқ нарх. ${PRICE_UNITS.filter(Boolean).join(', ')}`, `Böş — aniq narx. ${PRICE_UNITS.filter(Boolean).join(', ')}`, `Пусто — точная цена. ${PRICE_UNITS.filter(Boolean).join(', ')}`) },
  { key: 'kind', h: L3('Тури', 'Turi', 'Тип'), help: L3('product (маҳсулот) ёки service (хизмат). Бўш — product', 'product (mahsulot) yoki service (xizmat). Böş — product', 'product (товар) или service (услуга). Пусто — product') },
  { key: 'description', h: L3('Тавсиф', 'Tavsif', 'Описание'), help: L3(`Ихтиёрий, ≤ ${DESC_MAX}`, `Ixtiyoriy, ≤ ${DESC_MAX}`, `Необязательно, ≤ ${DESC_MAX}`) },
  ...IMAGE_KEYS.map((k, i) => ({
    key: k,
    h: L3(`Расм ${i + 1} (URL)`, `Rasm ${i + 1} (URL)`, `Фото ${i + 1} (URL)`),
    help: L3('Ихтиёрий, очиқ http(s) ҳавола. Расмни кейин «Расмларни оммавий юклаш» билан ҳам қўшиш мумкин.', 'Ixtiyoriy, oçiq http(s) havola. Rasmni keyin «Rasmlarni ommaviy yuklaş» bilan ham qöşiş mumkin.', 'Необязательно, открытая ссылка http(s). Фото можно добавить и позже через «Массовую загрузку фото».'),
  })),
]);
const KEY_BY_LOWER = new Map(COLUMNS.map((c) => [c.key.toLowerCase(), c.key]));

function headerText(c) {
  const star = c.required ? '*' : '';
  return `${c.h[0]}${star} / ${c.h[1]}${star} / ${c.h[2]}${star} [${c.key}]`;
}
function keyOfHeader(text) {
  const s = String(text == null ? '' : text).trim();
  const m = s.match(/\[([A-Za-z0-9_]+)\]/);
  return KEY_BY_LOWER.get((m ? m[1] : s.replace(/\*/g, '')).trim().toLowerCase()) || null;
}

/** Детерминистик каталог ҳужжати ID (21-банд): бир эга + объект + SKU → доим битта ҳужжат. */
function businessItemIdFor(ownerId, businessId, sku) {
  const h = crypto.createHash('sha256').update(`${ownerId}|${businessId}|${R.normSku(sku)}`).digest('hex');
  return `bci_${h.slice(0, 24)}`;
}

/** Битта қатор → { sku, fields, imageSources, errors[] } (тармоқсиз). */
function validateRow(cells) {
  const errors = [];
  const add = (c) => { if (!errors.includes(c)) errors.push(c); };
  const sku = R.cellStr(cells.sku);
  if (!sku) add('SKU_REQUIRED');
  else if (sku.length > R.LIMITS.skuMax) add('SKU_TOO_LONG');
  const title = R.cellStr(cells.title).replace(/\s+/g, ' ');
  if (title.length < TITLE_MIN || title.length > TITLE_MAX) add('TITLE_INVALID');
  const description = R.cellStr(cells.description);
  if (description.length > DESC_MAX) add('DESC_INVALID');
  const p = R.parseIntCell(cells.price);
  let price = 0;
  if (p.empty) add('PRICE_REQUIRED');
  else if (p.error === 'not_int') add('PRICE_NOT_INT');
  else if (p.error || p.value < 0 || p.value > PRICE_MAX) add('PRICE_INVALID');
  else price = p.value;
  const priceUnit = R.cellStr(cells.priceUnit).toLowerCase();
  if (!PRICE_UNITS.includes(priceUnit)) add('PRICE_UNIT_INVALID');
  const kind = R.cellStr(cells.kind).toLowerCase() || 'product';
  if (!KINDS.includes(kind)) add('KIND_INVALID');
  const imageSources = [];
  for (const k of IMAGE_KEYS) {
    const s = R.cellStr(cells[k]);
    if (!s) continue;
    if (!R.imageUrlShapeOk(s)) add('IMAGE_URL_INVALID');
    else if (!imageSources.includes(s)) imageSources.push(s);
  }
  return { sku, fields: { title, price, priceUnit, kind, description }, imageSources, errors };
}

/** Жадвал → текширилган қаторлар. */
function validateSheet(sheet) {
  const idx = {};
  (sheet.header || []).forEach((h, i) => {
    const k = keyOfHeader(h);
    if (k && idx[k] === undefined) idx[k] = i;
  });
  const missing = COLUMNS.filter((c) => c.required && idx[c.key] === undefined).map((c) => c.key);
  if (missing.length) return { fileError: 'HEADER_MISSING', missing, rows: [] };
  const data = [];
  for (const r of sheet.rows || []) {
    const cells = {};
    for (const [k, i] of Object.entries(idx)) cells[k] = r.cells[i];
    if (Object.values(cells).every((v) => R.cellStr(v) === '')) continue;
    if (R.cellStr(cells.sku).startsWith('#')) continue; // намуна
    data.push({ rowNumber: r.rowNumber, cells });
  }
  if (data.length === 0) return { fileError: 'NO_ROWS', rows: [] };
  if (data.length > R.LIMITS.maxRows) return { fileError: 'TOO_MANY_ROWS', rows: [] };
  const rows = data.map((d) => ({ row: d.rowNumber, ...validateRow(d.cells) }));
  const count = new Map();
  for (const r of rows) if (r.sku) count.set(R.normSku(r.sku), (count.get(R.normSku(r.sku)) || 0) + 1);
  for (const r of rows) if (r.sku && count.get(R.normSku(r.sku)) > 1) r.errors.push('SKU_DUPLICATE');
  return { rows };
}

const canon = (v) => JSON.stringify(v === undefined ? null : v);
/** Мавжуд ҳужжат файлдаги қатордан фарқ қиладими (контент + расм манбалари). */
function contentChanged(existing, fields, imageSources) {
  const e = existing || {};
  if (String(e.title || '') !== fields.title) return true;
  if (Number(e.price || 0) !== fields.price) return true;
  if (String(e.priceUnit || '') !== fields.priceUnit) return true;
  if (String(e.kind || 'product') !== fields.kind) return true;
  if (String(e.description || '') !== fields.description) return true;
  const srcs = Array.isArray(e.importImages) ? e.importImages.map((x) => x && x.src) : null;
  // Импортсиз (қўлда) қўшилган ҳужжат + файлда расм йўқ — расмлар тегилмайди.
  if (srcs === null) return imageSources.length > 0;
  return canon(srcs) !== canon(imageSources);
}

async function buildTemplate() {
  const wb = new (X.loadExcelJs().Workbook)();
  wb.creator = 'AVA';
  const ws = wb.addWorksheet(X.SHEET_PRODUCTS, { views: [{ state: 'frozen', ySplit: 1 }] });
  ws.columns = COLUMNS.map((c) => ({ header: headerText(c), key: c.key, width: c.key.startsWith('image_') ? 30 : 22 }));
  const head = ws.getRow(1);
  head.font = { bold: true };
  head.alignment = { wrapText: true, vertical: 'top' };
  head.height = 48;
  const sample = ws.addRow({
    sku: '#NON-001', title: 'Тандир нон', price: 5000, priceUnit: 'piece', kind: 'product', description: 'Ҳар куни янги',
    image_1: 'https://example.com/non.jpg',
  });
  sample.font = { italic: true, color: { argb: 'FF888888' } };
  ws.getColumn('sku').numFmt = '@';
  ws.getColumn('price').numFmt = '0';
  const help = wb.addWorksheet(X.SHEET_HELP);
  help.columns = [
    { header: 'Устун / Ustun / Колонка', key: 'col', width: 34 },
    { header: 'Мажбурий / Majburiy / Обязательно', key: 'req', width: 14 },
    { header: 'Ўзбекча (кирилл)', key: 'cyr', width: 50 },
    { header: 'Özbekça (lotin)', key: 'lat', width: 50 },
    { header: 'Русский', key: 'ru', width: 50 },
  ];
  help.getRow(1).font = { bold: true };
  for (const c of COLUMNS) help.addRow({ col: headerText(c), req: c.required ? '✔' : '', cyr: c.help[0], lat: c.help[1], ru: c.help[2] });
  help.addRow({});
  for (const n of [
    ['«#» билан бошланган артикул — намуна, юкланмайди.', '«#» bilan boşlangan artikul — namuna, yuklanmaydi.', 'Артикул, начинающийся с «#», — образец, не загружается.'],
    [`Бир файлда ≤ ${R.LIMITS.maxRows} қатор, ≤ ${R.maxFileMb()} МБ.`, `Bir faylda ≤ ${R.LIMITS.maxRows} qator, ≤ ${R.maxFileMb()} MB.`, `В файле ≤ ${R.LIMITS.maxRows} строк, ≤ ${R.maxFileMb()} МБ.`],
    ['Янги ва ўзгарган маҳсулотлар текширувдан кейин кўринади.', 'Yangi va özgargan mahsulotlar tekşiruvdan keyin körinadi.', 'Новые и изменённые товары появятся после проверки.'],
  ]) help.addRow({ col: '', req: '', cyr: n[0], lat: n[1], ru: n[2] });
  return Buffer.from(await wb.xlsx.writeBuffer());
}

function attachBusinessCatalogImport(exportsObj, deps) {
  const { functions, db, admin, callerPhone, canonicalUid } = deps;
  const HttpsError = functions.https.HttpsError;
  const FieldValue = admin.firestore.FieldValue;
  const ts = () => FieldValue.serverTimestamp();
  const fail = (status, code, message, extra = {}) => new HttpsError(status, message || code, { code, ...extra });
  const log = (o) => console.log(JSON.stringify({ module: 'business_catalog_import', ...o }));
  const store = deps.fileStore || realFileStore(admin);
  const processImage = deps.processImage || ((url) => IMG.fetchAndProcess(url));
  const now = deps.now || (() => Date.now());

  function requireUser(context) {
    if (!context || !context.auth) throw new HttpsError('unauthenticated', 'Authentication required');
    const uid = canonicalUid(callerPhone(context));
    if (!uid || uid.length < 12) throw new HttpsError('unauthenticated', 'Phone token required');
    return uid;
  }

  /** Объект эгаси ва ҳолати (клиентга ишонилмайди, 18-банд). */
  async function requireOwnBusiness(uid, rawId) {
    const id = String(rawId == null ? '' : rawId).trim();
    if (!DOC_ID_RE.test(id)) throw fail('invalid-argument', 'BUSINESS_NOT_FOUND');
    const [b, shop] = await Promise.all([db.collection(BUSINESSES).doc(id).get(), db.collection(SHOPS).doc(uid).get()]);
    const d = b.exists ? (b.data() || {}) : null;
    if (!d || d.ownerId !== uid) throw fail('not-found', 'BUSINESS_NOT_FOUND');
    if (d.status === 'blocked') throw fail('failed-precondition', 'BUSINESS_BLOCKED');
    if (shop.exists && (shop.data() || {}).status === 'blocked') throw fail('permission-denied', 'SHOP_BLOCKED');
    return { id, name: String(d.name || '').trim(), districtId: String(d.districtId || ''), shopExists: shop.exists };
  }

  function decodeFile(b64) {
    const s = typeof b64 === 'string' ? b64 : '';
    if (!s) throw fail('invalid-argument', 'FILE_EMPTY');
    if (s.length > Math.ceil((R.LIMITS.maxFileBytes * 4) / 3) + 8) throw fail('invalid-argument', 'FILE_TOO_LARGE');
    const buf = Buffer.from(s, 'base64');
    if (buf.length === 0) throw fail('invalid-argument', 'FILE_EMPTY');
    if (buf.length > R.LIMITS.maxFileBytes) throw fail('invalid-argument', 'FILE_TOO_LARGE');
    return buf;
  }

  /** Файл → текширилган қаторлар + мавжуд ҳужжатлар билан солиштириш (ёзишсиз). */
  async function analyse(buf, uid, businessId) {
    const parsed = await X.parseXlsx(buf);
    if (!parsed.ok) return { fileError: parsed.code, rows: [] };
    const v = validateSheet(parsed.sheet);
    if (v.fileError) return v;
    for (const r of v.rows) r.productId = r.sku ? businessItemIdFor(uid, businessId, r.sku) : '';
    const withId = v.rows.filter((r) => r.productId && !r.errors.includes('SKU_DUPLICATE'));
    const snaps = withId.length ? await db.getAll(...withId.map((r) => db.collection(ITEMS).doc(r.productId))) : [];
    const existing = new Map();
    snaps.forEach((s, i) => existing.set(withId[i].row, s.exists ? (s.data() || {}) : null));
    for (const r of v.rows) {
      const e = existing.get(r.row);
      if (e && (e.ownerPhone !== uid || e.businessId !== businessId)) r.errors.push('SKU_NOT_OWNED');
      if (e && e.status === 'blocked') r.errors.push('ITEM_BLOCKED');
      const live = e && e.status !== 'deleted';
      r.action = !live ? 'create' : (contentChanged(e, r.fields, r.imageSources) ? 'update' : 'unchanged');
    }
    return { rows: v.rows };
  }

  const countsOf = (rows) => {
    const ok = rows.filter((r) => r.errors.length === 0);
    return {
      total: rows.length, ready: ok.length, errors: rows.length - ok.length,
      create: ok.filter((r) => r.action === 'create').length,
      update: ok.filter((r) => r.action === 'update').length,
      unchanged: ok.filter((r) => r.action === 'unchanged').length,
    };
  };
  const compactRow = (r) => ({
    row: r.row, sku: r.sku, title: r.fields.title, price: r.fields.price, action: r.errors.length ? 'error' : r.action, errors: r.errors,
  });

  exportsObj.businessCatalogImportTemplate = functions.https.onCall(async (data, context) => {
    const uid = requireUser(context);
    await requireOwnBusiness(uid, (data || {}).businessId);
    return { fileName: 'ava_business_catalog.xlsx', base64: (await buildTemplate()).toString('base64') };
  });

  exportsObj.businessCatalogImportPreview = functions.runWith({ timeoutSeconds: 120, memory: '1GB' }).https.onCall(async (data, context) => {
    const started = now();
    const uid = requireUser(context);
    const d = data || {};
    const biz = await requireOwnBusiness(uid, d.businessId);
    const clientRequestId = String(d.clientRequestId || '').trim();
    if (!REQ_RE.test(clientRequestId)) throw fail('invalid-argument', 'REQUEST_ID_INVALID');
    const batchId = `bci_${crypto.createHash('sha256').update(`${uid}|${biz.id}|${clientRequestId}`).digest('hex').slice(0, 24)}`;
    const batchRef = db.collection(BATCHES).doc(batchId);
    const prev = await batchRef.get();
    if (prev.exists && prev.data().preview) {
      const p = prev.data();
      if (p.ownerId !== uid || p.businessId !== biz.id) throw fail('permission-denied', 'NOT_OWNER');
      return { batchId, duplicate: true, ...p.preview };
    }
    const buf = decodeFile(d.fileBase64);
    const fileName = String(d.fileName || 'import.xlsx').slice(0, 120);
    const fileSha256 = crypto.createHash('sha256').update(buf).digest('hex');

    const day = R.tashkentDay(now());
    const quotaRef = db.collection(QUOTA).doc(uid);
    const q = await db.runTransaction(async (t) => {
      const s = await t.get(quotaRef);
      const step = R.quotaStep(s.exists ? s.data() : null, day);
      if (step.allowed) t.set(quotaRef, { ...step.next, updatedAt: ts() });
      return step;
    });
    if (!q.allowed) {
      log({ action: 'preview', userId: uid, businessId: biz.id, result: 'DAILY_LIMIT' });
      throw fail('resource-exhausted', 'DAILY_LIMIT', 'Бугунги юклаш чегараси тугади.', { max: R.LIMITS.maxUploadsPerDay });
    }
    const a = await analyse(buf, uid, biz.id);
    if (!a.fileError && R.storedRowsTooLarge(a.rows.map(compactRow))) a.fileError = 'TOO_MANY_ROWS';
    const quota = { used: q.count, max: R.LIMITS.maxUploadsPerDay };
    if (a.fileError) {
      await batchRef.set({
        ownerId: uid, businessId: biz.id, fileName, fileSha256, fileBytes: buf.length, clientRequestId,
        status: 'rejected', fileError: a.fileError, missing: a.missing || [], createdAt: ts(),
      });
      log({ action: 'preview', userId: uid, businessId: biz.id, batchId, result: a.fileError, duration: now() - started });
      throw fail('invalid-argument', a.fileError, a.fileError, { missing: a.missing || [], quota });
    }
    const storagePath = `${BATCHES}/${uid}/${batchId}.xlsx`;
    await store.saveFile(storagePath, buf, 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet');
    const preview = { counts: countsOf(a.rows), rows: a.rows.map(compactRow), quota };
    await batchRef.set({
      ownerId: uid, businessId: biz.id, fileName, fileSha256, fileBytes: buf.length, storagePath, clientRequestId,
      status: 'previewed', preview, createdAt: ts(), createdAtMs: now(),
    });
    log({ action: 'preview', userId: uid, businessId: biz.id, batchId, result: 'ok', counts: preview.counts, duration: now() - started });
    return { batchId, duplicate: false, ...preview };
  });

  /** Битта қатор: расмлар → каталог ҳужжати (транзакция). */
  async function writeRow(r, ctx) {
    const ref = db.collection(ITEMS).doc(r.productId);
    const pre = await ref.get();
    const before = pre.exists ? (pre.data() || {}) : null;
    if (before && (before.ownerPhone !== ctx.uid || before.businessId !== ctx.biz.id)) return { status: 'error', codes: ['SKU_NOT_OWNED'] };
    if (before && before.status === 'blocked') return { status: 'error', codes: ['ITEM_BLOCKED'] };
    const liveBefore = before && before.status !== 'deleted';
    if (liveBefore && !contentChanged(before, r.fields, r.imageSources)) return { status: 'unchanged' };

    // Аввал шу ҳужжат учун ишланган ва ҳали ишлатилаётган расм — қайта юклаб олинмайди.
    const cache = new Map();
    if (before && Array.isArray(before.importImages)) {
      const live = new Set(Array.isArray(before.photoUrls) ? before.photoUrls : []);
      for (const x of before.importImages) if (x && x.src && live.has(x.url)) cache.set(x.src, x.url);
    }
    const importImages = [];
    for (const src of r.imageSources) {
      let url = cache.get(src);
      if (!url) {
        try {
          const jpeg = await processImage(src);
          url = await store.saveImage(`${ctx.imagePrefix}${R.imageObjectName(r.productId, src)}`, jpeg);
        } catch (e) {
          return { status: 'error', codes: [e && e.code && /^IMAGE_/.test(e.code) ? e.code : 'IMAGE_FETCH_FAILED'] };
        }
      }
      importImages.push({ src, url });
    }

    const outcome = await db.runTransaction(async (t) => {
      const snap = await t.get(ref);
      const cur = snap.exists ? (snap.data() || {}) : null;
      const content = {
        title: r.fields.title,
        price: r.fields.price,
        kind: r.fields.kind,
        description: r.fields.description,
        ...(r.fields.priceUnit ? { priceUnit: r.fields.priceUnit } : {}),
        sku: r.sku,
        importBatchId: ctx.batchId,
        importedAt: ts(),
      };
      // Файлда расм бўлса — рўйхат файлдан; бўлмаса қўлда/оммавий қўшилган расмлар сақланади.
      const photos = importImages.length
        ? { photoUrls: importImages.map((x) => x.url), photoUrl: importImages[0].url, importImages }
        : {};
      if (!cur || cur.status === 'deleted') {
        t.set(ref, {
          ownerPhone: ctx.uid,
          ownerName: ctx.biz.name,
          photoUrl: '',
          photoUrls: [],
          clipIds: [],
          viewCount: 0,
          socialConsent: false,
          districtId: ctx.biz.districtId,
          districtLabel: '',
          businessId: ctx.biz.id,
          ...content,
          ...photos,
          importImages,
          // Модерация/авто-тасдиқ — onShopItemModeration (create_pending) — ягона манба.
          status: 'pending',
          createdAt: ts(),
        });
        return { status: 'created', old: cur && Array.isArray(cur.photoUrls) ? cur.photoUrls : [] };
      }
      if (cur.ownerPhone !== ctx.uid || cur.businessId !== ctx.biz.id) return { status: 'error', codes: ['SKU_NOT_OWNED'] };
      if (cur.status === 'blocked') return { status: 'error', codes: ['ITEM_BLOCKED'] };
      if (!contentChanged(cur, r.fields, r.imageSources)) return { status: 'unchanged' };
      // Ҳолат ёзилмайди: контент ўзгаргани учун триггер (edit_pending) қайта текширувга олади.
      const patch = { ...content, ...photos };
      if (!r.fields.priceUnit && cur.priceUnit) patch.priceUnit = FieldValue.delete();
      if (!importImages.length && Array.isArray(cur.importImages)) patch.importImages = FieldValue.delete();
      t.update(ref, patch);
      return { status: 'updated', old: importImages.length && Array.isArray(cur.photoUrls) ? cur.photoUrls : [] };
    });
    if (outcome.old && outcome.old.length) {
      const keep = new Set(importImages.map((x) => x.url));
      for (const u of outcome.old) {
        if (keep.has(u)) continue;
        try { await store.deleteByUrl(u, `${ctx.imagePrefix}${r.productId}_`); } catch (_) { /* best-effort */ }
      }
    }
    return { status: outcome.status, codes: outcome.codes };
  }

  exportsObj.businessCatalogImportConfirm = functions.runWith({ timeoutSeconds: 540, memory: '1GB' }).https.onCall(async (data, context) => {
    const started = now();
    const uid = requireUser(context);
    const d = data || {};
    const biz = await requireOwnBusiness(uid, d.businessId);
    const batchId = String(d.batchId || '');
    if (!BATCH_RE.test(batchId)) throw fail('invalid-argument', 'BATCH_NOT_FOUND');
    const batchRef = db.collection(BATCHES).doc(batchId);
    const claim = await db.runTransaction(async (t) => {
      const s = await t.get(batchRef);
      if (!s.exists) throw fail('not-found', 'BATCH_NOT_FOUND');
      const b = s.data() || {};
      if (b.ownerId !== uid || b.businessId !== biz.id) throw fail('not-found', 'BATCH_NOT_FOUND');
      if (b.status === 'done') return { done: true, b };
      if (!['previewed', 'partial', 'processing'].includes(b.status)) throw fail('failed-precondition', 'BATCH_NOT_FOUND');
      if (b.status === 'previewed' && now() - Number(b.createdAtMs || 0) > R.LIMITS.batchTtlMs) {
        throw fail('failed-precondition', 'BATCH_EXPIRED', 'Файл эскирди — қайта юкланг.');
      }
      if (b.status === 'processing' && Number(b.leaseUntilMs || 0) > now()) throw fail('aborted', 'BATCH_BUSY', 'Юклаш давом этмоқда.');
      t.update(batchRef, { status: 'processing', leaseUntilMs: now() + LEASE_MS, confirmStartedAt: ts() });
      return { done: false, b };
    });
    if (claim.done) return { batchId, status: 'done', duplicate: true, ...claim.b.result };
    const b = claim.b;

    let rows;
    try {
      const buf = await store.readFile(b.storagePath);
      if (crypto.createHash('sha256').update(buf).digest('hex') !== b.fileSha256) throw fail('failed-precondition', 'FILE_CHANGED');
      const a = await analyse(buf, uid, biz.id);
      if (a.fileError) throw fail('invalid-argument', a.fileError);
      rows = a.rows;
    } catch (e) {
      await batchRef.update({ status: b.status === 'partial' ? 'partial' : 'previewed', leaseUntilMs: 0 });
      throw e instanceof HttpsError ? e : fail('internal', 'IMPORT_READ_FAILED');
    }
    // Онлайн дўкон ҳужжати (қўлда қўшишдаги `ensureShop` билан бир хил шакл) — каталог эгаси дўкон саҳифасида кўринади.
    if (!biz.shopExists) {
      await db.collection(SHOPS).doc(uid).set({ name: biz.name, ownerPhone: uid, createdAt: ts() }, { merge: true });
    }
    const rowStatus = { ...(b.rowStatus || {}) };
    const ctx = { batchId, uid, biz, imagePrefix: `tv_shop/${uid}/` };
    for (const r of rows) if (r.errors.length) rowStatus[r.row] = { status: 'error', codes: r.errors };
    const todo = rows.filter((r) => !r.errors.length && !(rowStatus[r.row] && TERMINAL.has(rowStatus[r.row].status)));
    const deadline = started + CONFIRM_BUDGET_MS;
    await pool(todo, ROW_CONCURRENCY, async (r) => {
      if (now() > deadline) return;
      try {
        const res = await writeRow(r, ctx);
        rowStatus[r.row] = res.codes ? { status: res.status, codes: res.codes } : { status: res.status };
      } catch (e) {
        log({ action: 'confirm_row', batchId, userId: uid, row: r.row, result: 'WRITE_FAILED', errorCode: String((e && e.code) || '') });
        rowStatus[r.row] = { status: 'error', codes: ['WRITE_FAILED'] };
      }
    });
    const outRows = rows.map((r) => {
      const st = rowStatus[r.row] || { status: 'pending' };
      return { row: r.row, sku: r.sku, title: r.fields.title, status: st.status, errors: st.codes || [] };
    });
    const counts = { total: outRows.length };
    for (const k of ['created', 'updated', 'unchanged', 'error', 'pending']) counts[k] = outRows.filter((x) => x.status === k).length;
    const status = counts.pending > 0 ? 'partial' : 'done';
    let autoApprove = false;
    try { autoApprove = await moderationModes.readModeAuto(db, 'shopItem'); } catch (_) { /* фақат матн учун */ }
    const result = { counts, rows: outRows, autoApprove };
    await batchRef.update({
      status, rowStatus, result, leaseUntilMs: 0, lastConfirmAt: ts(), ...(status === 'done' ? { finishedAt: ts() } : {}),
    });
    log({ action: 'confirm', batchId, userId: uid, businessId: biz.id, result: status, counts, duration: now() - started });
    return { batchId, status, duplicate: false, ...result };
  });
}

module.exports = {
  attachBusinessCatalogImport, businessItemIdFor, validateRow, validateSheet, contentChanged, buildTemplate,
  headerText, keyOfHeader, COLUMNS, MAX_IMAGES,
};
