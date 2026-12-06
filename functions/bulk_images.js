/**
 * «Расмларни оммавий юклаш» (эга 2026-11-29, «қур») — маҳсулот расмлари SKU файл номи бўйича.
 *
 * Callable'лар (default codebase, us-central1):
 *   wholesaleBulkImagesPreview({ market, clientRequestId })           — тасдиқланган Улгуржи/Хитой сотувчиси, ЎЗ товарлари
 *   wholesaleBulkImagesConfirm({ batchId })
 *   adminSupermarketBulkImagesPreview({ clientRequestId })            — admin/superadmin, барча супермаркет таклифлари
 *   adminSupermarketBulkImagesConfirm({ batchId })
 *   partnerSupermarketBulkImagesPreview({ clientRequestId })          — супермаркет ҳамкори, фақат ЎЗ таклифлари
 *   partnerSupermarketBulkImagesConfirm({ batchId })
 * Режали: cleanupImportStaging — кунига бир марта, 48 соатдан эски staging файлларини ўчиради.
 *
 * Оқим: мижоз файлларни Storage'га `import_staging/{phone}/{clientRequestId}/<ном>` (storage.rules: фақат эгаси, ≤ 10 МБ,
 * image/jpeg|png|webp; ўқиш ЁПИҚ) юклайди → Preview staging'ни СЕРВЕРДА рўйхатлайди (мижоз юборган ном рўйхатига
 * ишонилмайди, 18-банд), номни SKU+ўринга ажратади, маҳсулотни топади → ҳеч нарса ЁЗИЛМАЙДИ (фақат партия ҳужжати).
 * Confirm — ҳар файлни staging'дан ўқийди (preview'даги generation билан — алмаштирилган файл FILE_CHANGED), мавжуд
 * sharp қувури (`wholesale_import_images.reencodeImage`: EXIF буриш, ≤ 1600 px, JPEG 80, метамаълумотсиз) билан
 * қайта кодлайди, детерминистик номга (`<productId>_<hash>.jpg`, Excel импорти префикси) ёзади ва маҳсулот расм
 * рўйхатини транзакцияда янгилайди. ZIP — МИЖОЗДА очилади (серверга архив келмайди: zip-бомба хавфи 1 ГБ функцияда йўқ).
 *
 * Идемпотентлик (21-банд): партия ID = sha256(актёр|scope|бозор|сўров); confirm — ижара (lease) + ҳар файл якуний
 * ҳолати; транзакцияда йўли аллақачон рўйхатда бўлган расм қайта қўшилмайди; бир хил расм → бир хил объект йўли.
 * Ҳолат: Улгуржида расм ўзгариши = контент → `pending` (сотувчи яширган бўлса `inactive`) — Excel импорти ва
 * rules `wholesaleProductOwnerUpdateOk` билан бир хил. Супермаркетда модерация ўзгармайди (partnerUpsertSupermarketOffer
 * билан бир хил: тасдиқланган таклиф таҳрири қайта модерациясиз).
 *
 * Коллекциялар (client-write ЁПИҚ — rules'да match йўқ = рад): bulk_image_imports/{batchId}, bulk_image_quota/{scope}_{актёр}.
 * Аудит: admin_audit/bulk_images_{batchId} (якунланганда).
 * Диагностика кодлари: SELLER_NOT_APPROVED, SHIP_FROM_REQUIRED, PARTNER_NOT_APPROVED, PERMISSION_DENIED, MARKET_INVALID,
 * REQUEST_ID_INVALID, NO_FILES, TOO_MANY_FILES, DAILY_LIMIT, BATCH_NOT_FOUND, BATCH_EXPIRED, BATCH_BUSY + файл кодлари
 * (bulk_images_rules.js; IMAGE_NOT_IMAGE — wholesale_import_images).
 */
'use strict';

const crypto = require('crypto');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const B = require('./bulk_images_rules');
const R = require('./wholesale_import_rules');
const IMG = require('./wholesale_import_images');
const { realFileStore, pathFromDownloadUrl, pool } = require('./wholesale_import');

const BATCHES = 'bulk_image_imports';
const QUOTA = 'bulk_image_quota';
const LEASE_MS = 9 * 60 * 1000;
const CONFIRM_BUDGET_MS = 470 * 1000;
const PRODUCT_CONCURRENCY = 3;
const TERMINAL = new Set(['replaced', 'added', 'unchanged', 'error']);
const SM_PRODUCTS = 'platform_products';
const SM_IMAGE_PREFIX = 'platform_products/sm/';
const WS_PRODUCTS = 'wholesale_products';
const TV_ITEMS = 'tv_shop_items';
const { businessItemIdFor } = require('./business_catalog_import');

/** Бизнес каталоги ҳужжати шу эга ва объектники, ўчирилмаган/блокланмаган. */
function ownsBusinessItem(d, actor) {
  return d.ownerPhone === actor.id && d.businessId === actor.businessId && d.status !== 'deleted' && d.status !== 'blocked';
}

/** Ҳақиқий Storage (admin SDK): Excel импорти қатлами + staging рўйхати/ўқиш/тозалаш. Тестда алмаштирилади. */
function realBulkStore(admin) {
  const base = realFileStore(admin);
  const bucket = () => admin.storage().bucket();
  return {
    ...base,
    bucketName: () => bucket().name,
    async listStaged(prefix, max) {
      const [files] = await bucket().getFiles({ prefix, maxResults: max, autoPaginate: false });
      return files.map((f) => ({
        path: f.name,
        size: Number(f.metadata.size || 0),
        contentType: String(f.metadata.contentType || ''),
        generation: String(f.metadata.generation || ''),
      }));
    },
    async readStaged(path, generation) {
      const [buf] = await bucket().file(path, generation ? { generation } : {}).download();
      return buf;
    },
    async deletePrefix(prefix) {
      await bucket().deleteFiles({ prefix, force: true });
    },
    async listOlderThan(prefix, cutoffMs, max) {
      const out = [];
      let query = { prefix, maxResults: 1000, autoPaginate: false };
      while (query && out.length < max) {
        const [files, next] = await bucket().getFiles(query);
        for (const f of files) {
          const created = Date.parse(f.metadata.timeCreated || '');
          if (Number.isFinite(created) && created < cutoffMs) out.push(f.name);
          if (out.length >= max) break;
        }
        query = next;
      }
      return out;
    },
    async deletePath(path) {
      await bucket().file(path).delete({ ignoreNotFound: true });
    },
  };
}

function attachBulkImages(exportsObj, deps) {
  const { functions, db, admin, callerPhone, canonicalUid, smApi } = deps;
  const HttpsError = functions.https.HttpsError;
  const FieldValue = admin.firestore.FieldValue;
  const ts = () => FieldValue.serverTimestamp();
  const fail = (status, code, message, extra = {}) => new HttpsError(status, message || code, { code, ...extra });
  const log = (o) => console.log(JSON.stringify({ module: 'bulk_images', ...o }));
  const store = deps.fileStore || realBulkStore(admin);
  const reencode = deps.reencode || ((buf) => IMG.reencodeImage(buf));
  const now = deps.now || (() => Date.now());
  const bucketName = () => (typeof store.bucketName === 'function' ? store.bucketName() : (deps.bucketName || ''));
  const pathOf = (url) => pathFromDownloadUrl(bucketName(), url);

  /** Staging папкаси = токендаги телефон рақамлари (Storage қоидаси `phone_number` билан бир хил). */
  function phoneOf(context) {
    if (!context || !context.auth) throw fail('unauthenticated', 'UNAUTHENTICATED', 'Authentication required');
    const p = callerPhone(context);
    if (!/^\d{9,15}$/.test(p)) throw fail('unauthenticated', 'UNAUTHENTICATED', 'Phone token required');
    return p;
  }

  async function requireSeller(context) {
    const uid = canonicalUid(phoneOf(context));
    for (const id of [uid, uid.slice(3)]) {
      const snap = await db.collection('wholesale_sellers').doc(id).get();
      if (!snap.exists) continue;
      const s = snap.data() || {};
      if (s.approvalStatus !== 'approved') break;
      if (!String(s.districtId || '').trim()) throw fail('failed-precondition', 'SHIP_FROM_REQUIRED', 'Аввал жўнатиш манзилини киритинг.');
      return id;
    }
    throw fail('permission-denied', 'SELLER_NOT_APPROVED', 'Фақат тасдиқланган сотувчи юклай олади.');
  }

  /** Актёр: { key (эгалик/квота), id (аудит), scope, market, partner? }. */
  async function actorFor(scope, context, data) {
    phoneOf(context);
    if (scope === 'business') {
      // «Менинг бизнесим» каталоги (эга 2026-11-29): объект ЭГАСИ, объект ва онлайн дўкон блокланмаган.
      const uid = canonicalUid(phoneOf(context));
      const bizId = String((data && data.businessId) == null ? '' : data.businessId).trim();
      if (!/^[A-Za-z0-9_-]{1,128}$/.test(bizId)) throw fail('invalid-argument', 'BUSINESS_NOT_FOUND');
      const [b, shop] = await Promise.all([db.collection('businesses').doc(bizId).get(), db.collection('tv_shops').doc(uid).get()]);
      const d = b.exists ? (b.data() || {}) : null;
      if (!d || d.ownerId !== uid) throw fail('not-found', 'BUSINESS_NOT_FOUND');
      if (d.status === 'blocked') throw fail('failed-precondition', 'BUSINESS_BLOCKED');
      if (shop.exists && (shop.data() || {}).status === 'blocked') throw fail('permission-denied', 'SHOP_BLOCKED');
      return { key: uid, id: uid, scope, market: bizId, businessId: bizId };
    }
    if (scope === 'wholesale') {
      const m = String((data && data.market) == null ? 'wholesale' : data.market);
      if (!R.MARKETS.includes(m)) throw fail('invalid-argument', 'MARKET_INVALID');
      const id = await requireSeller(context);
      return { key: id, id, scope, market: m };
    }
    if (scope === 'sm_admin') {
      const id = await smApi.requireAdmin(context);
      return { key: id, id, scope, market: 'supermarket' };
    }
    const partner = await smApi.requirePartner(context);
    return { key: partner.key, id: partner.id, scope, market: 'supermarket', partner };
  }

  // ───────────────────────── Маҳсулотларни топиш ─────────────────────────
  /** rawSkus (файл номидаги шаклда) → Map<normSku, {productId,title,images}|{ambiguous}>. */
  async function resolveProducts(actor, rawSkus) {
    const found = new Map();
    if (!rawSkus.length) return found;
    if (actor.scope === 'business') {
      // ID = business_catalog_import.businessItemIdFor(эга|объект|normSku) — Excel импорти билан ягона қоида.
      const keys = [...new Set(rawSkus.map(R.normSku))];
      const snaps = await db.getAll(...keys.map((k) => db.collection(TV_ITEMS).doc(businessItemIdFor(actor.id, actor.businessId, k))));
      snaps.forEach((s, i) => {
        if (!s.exists) return;
        const d = s.data() || {};
        if (!ownsBusinessItem(d, actor)) return;
        found.set(keys[i], { productId: s.id, title: String(d.title || ''), images: B.currentImages(d) });
      });
      return found;
    }
    if (actor.scope === 'wholesale') {
      // ID = sha256(сотувчи|бозор|normSku) — регистрдан мустақил, 1 ўқиш/SKU.
      const keys = [...new Set(rawSkus.map(R.normSku))];
      const refs = keys.map((k) => db.collection(WS_PRODUCTS).doc(R.productIdFor(actor.id, actor.market, k)));
      const snaps = await db.getAll(...refs);
      snaps.forEach((s, i) => {
        if (!s.exists) return;
        const d = s.data() || {};
        if (d.sellerId !== actor.id) return;
        found.set(keys[i], { productId: s.id, title: String(d.title || ''), images: B.currentImages(d) });
      });
      return found;
    }
    // Супермаркет: аввал аниқ ID (арзон: 1 ўқиш/SKU); топилмаганлари — бир марта рўйхат (регистрдан мустақил).
    const prefix = actor.partner ? `ps_${actor.partner.key}_` : '';
    const ownOk = (d) => !!d.smGroupId && (!actor.partner || (d.smPartnerKey === actor.partner.key && d.smSample !== true));
    const asHit = (s) => {
      const d = s.data() || {};
      return { productId: s.id, title: String(d.name || ''), images: B.currentImages(d) };
    };
    const put = (k, s) => {
      const prevHit = found.get(k);
      if (prevHit && !prevHit.ambiguous && prevHit.productId !== s.id) found.set(k, { ambiguous: true });
      else if (!prevHit) found.set(k, asHit(s));
    };
    const raws = [...new Set(rawSkus.map((s) => String(s).trim()))].filter((s) => /^[A-Za-z0-9_-]{6,64}$/.test(`${prefix}${s}`));
    const exact = raws.length ? await db.getAll(...raws.map((s) => db.collection(SM_PRODUCTS).doc(`${prefix}${s}`))) : [];
    exact.forEach((s) => { if (s.exists && ownOk(s.data() || {})) put(R.normSku(s.id.slice(prefix.length)), s); });
    const missing = [...new Set(rawSkus.map(R.normSku))].filter((k) => !found.has(k));
    if (!missing.length) return found;
    const q = actor.partner
      ? db.collection(SM_PRODUCTS).where('smPartnerKey', '==', actor.partner.key)
      : db.collection(SM_PRODUCTS).where('smGroupId', '>', '');
    const snap = await q.limit(5000).get();
    const byNorm = new Map();
    for (const s of snap.docs) {
      if (!ownOk(s.data() || {})) continue;
      if (prefix && !s.id.startsWith(prefix)) continue;
      const k = R.normSku(s.id.slice(prefix.length));
      byNorm.set(k, [...(byNorm.get(k) || []), s]);
    }
    for (const k of missing) {
      const list = byNorm.get(k) || [];
      if (list.length === 1) found.set(k, asHit(list[0]));
      else if (list.length > 1) found.set(k, { ambiguous: true });
    }
    return found;
  }

  /** files (staging метамаълумоти) → қаторлар (амал/ўрин/хато). Ёзишсиз. */
  async function analyse(actor, files) {
    const parsed = files.map((f) => {
      const p = B.parseFileName(f.path.slice(f.path.lastIndexOf('/') + 1));
      const problem = p.error ? '' : B.stagedFileProblem(f);
      return problem ? { ...p, error: problem } : p;
    });
    const raws = [...new Set(parsed.flatMap((p) => (p.error ? [] : p.candidates
      .filter((c) => B.skuShapeOk(actor.scope, c.sku))
      .map((c) => c.sku))))];
    const found = await resolveProducts(actor, raws);
    const imagesByPid = new Map();
    for (const v of found.values()) if (v.productId) imagesByPid.set(v.productId, v.images.length);
    const rows = parsed.map((p, i) => ({ i, file: p.name, ...B.resolveRow(actor.scope, p, found) }));
    const byPid = new Map();
    for (const r of rows) if (r.productId) byPid.set(r.productId, [...(byPid.get(r.productId) || []), r]);
    for (const [pid, list] of byPid) B.planProduct(list, imagesByPid.get(pid) || 0);
    for (const r of rows) if (!r.productId) { r.action = 'error'; r.position = 0; }
    return rows;
  }

  const compact = (r) => ({
    i: r.i, file: r.file, sku: r.sku, slot: r.slot, title: r.title, action: r.action, position: r.position || 0, errors: r.errors,
  });

  // ───────────────────────── Preview ─────────────────────────
  async function preview(scope, data, context) {
    const started = now();
    const actor = await actorFor(scope, context, data);
    const d = data || {};
    const clientRequestId = String(d.clientRequestId || '').trim();
    if (!B.REQ_RE.test(clientRequestId)) throw fail('invalid-argument', 'REQUEST_ID_INVALID');
    const batchId = B.batchIdFor(actor.key, scope, actor.market, clientRequestId);
    const batchRef = db.collection(BATCHES).doc(batchId);
    const prev = await batchRef.get();
    if (prev.exists && prev.data().preview) {
      const p = prev.data();
      if (p.actorKey !== actor.key || p.scope !== scope) throw fail('permission-denied', 'NOT_OWNER');
      return { batchId, duplicate: true, ...p.preview };
    }

    const prefix = B.stagingPrefix(phoneOf(context), clientRequestId);
    const files = await store.listStaged(prefix, B.LIMITS.maxFilesPerBatch + 1);
    if (!files.length) throw fail('invalid-argument', 'NO_FILES', 'Файл топилмади — қайта юкланг.');
    if (files.length > B.LIMITS.maxFilesPerBatch) {
      throw fail('invalid-argument', 'TOO_MANY_FILES', 'Файллар жуда кўп.', { max: B.LIMITS.maxFilesPerBatch });
    }

    // Кунлик чегара — ҳар preview санайди (транзакция: параллел чақирувлар чегарадан ўтмайди).
    const day = R.tashkentDay(now());
    const quotaRef = db.collection(QUOTA).doc(`${scope}_${actor.key}`);
    const q = await db.runTransaction(async (t) => {
      const s = await t.get(quotaRef);
      const step = R.quotaStep(s.exists ? s.data() : null, day, B.LIMITS.maxUploadsPerDay);
      if (step.allowed) t.set(quotaRef, { ...step.next, updatedAt: ts() });
      return step;
    });
    if (!q.allowed) {
      log({ action: 'preview', scope, userId: actor.key, result: 'DAILY_LIMIT' });
      throw fail('resource-exhausted', 'DAILY_LIMIT', 'Бугунги юклаш чегараси тугади.', { max: B.LIMITS.maxUploadsPerDay });
    }

    const sorted = files.slice().sort((a, b) => (a.path < b.path ? -1 : a.path > b.path ? 1 : 0));
    const rows = await analyse(actor, sorted);
    const quota = { used: q.count, max: B.LIMITS.maxUploadsPerDay };
    const out = { scope, market: actor.market, counts: B.countsOf(rows), rows: rows.map(compact), quota, maxSlots: B.LIMITS.maxSlots[scope] };
    await batchRef.set({
      actorKey: actor.key, actorId: actor.id, scope, market: actor.market, clientRequestId, stagingPrefix: prefix,
      files: sorted.map((f) => ({ path: f.path, size: f.size, contentType: f.contentType, generation: f.generation })),
      status: 'previewed', preview: out, createdAt: ts(), createdAtMs: now(),
    });
    log({ action: 'preview', scope, userId: actor.key, batchId, result: 'ok', counts: out.counts, duration: now() - started });
    return { batchId, duplicate: false, ...out };
  }

  // ───────────────────────── Confirm ─────────────────────────
  /** Бир маҳсулот: файллар → JPEG → объект → транзакцияда расм рўйхати. Қайтаради: { [i]: {status, codes?, position} }. */
  async function writeProduct(pid, rows, files, ctx) {
    const out = {};
    const isWs = ctx.actor.scope === 'wholesale';
    const isBiz = ctx.actor.scope === 'business';
    const ref = db.collection(isBiz ? TV_ITEMS : isWs ? WS_PRODUCTS : SM_PRODUCTS).doc(pid);
    // Бизнес каталоги: қўлда қўшилган расмлар билан бир папка (`tv_shop/{эга}/`, storage.rules ўзгармайди).
    const imagePrefix = isBiz ? `tv_shop/${ctx.actor.id}/` : isWs ? `${WS_PRODUCTS}/${ctx.actor.id}/` : SM_IMAGE_PREFIX;
    const ownPrefix = `${imagePrefix}${pid}_`;
    const owns = (d) => (isBiz
      ? ownsBusinessItem(d, ctx.actor)
      : isWs
        ? d.sellerId === ctx.actor.id
        : !!d.smGroupId && (!ctx.actor.partner || (d.smPartnerKey === ctx.actor.partner.key && d.smSample !== true)));

    const pre = await ref.get();
    if (!pre.exists || !owns(pre.data() || {})) {
      for (const r of rows) out[r.i] = { status: 'error', codes: ['SKU_NOT_FOUND'] };
      return out;
    }
    const livePaths = new Set(B.currentImages(pre.data()).map(pathOf).filter(Boolean));
    const items = [];
    for (const r of rows) {
      const f = files[r.i];
      try {
        const raw = await store.readStaged(f.path, f.generation);
        if (!raw || raw.length === 0 || raw.length > B.LIMITS.maxFileBytes) { out[r.i] = { status: 'error', codes: ['FILE_TOO_LARGE'] }; continue; }
        const sha = crypto.createHash('sha256').update(raw).digest('hex');
        const path = `${imagePrefix}${B.bulkObjectName(pid, sha)}`;
        // Шу расм аллақачон маҳсулотда — қайта ёзилмайди (қайта ёзиш download token'ни алмаштириб эски ҳаволани синдиради).
        if (livePaths.has(path)) { items.push({ i: r.i, slot: r.slot, url: '', path }); continue; }
        const jpeg = await reencode(raw);
        const url = await store.saveImage(path, jpeg);
        items.push({ i: r.i, slot: r.slot, url, path });
      } catch (e) {
        const code = e && e.code && /^IMAGE_/.test(e.code) ? e.code : (e && (e.code === 404 || e.code === 412) ? 'FILE_CHANGED' : 'IMAGE_PROCESS_FAILED');
        out[r.i] = { status: 'error', codes: [code] };
      }
    }
    if (!items.length) return out;

    const res = await db.runTransaction(async (t) => {
      const s = await t.get(ref);
      const cur = s.exists ? (s.data() || {}) : null;
      if (!cur || !owns(cur)) return { lost: true };
      const applied = B.applySlots(B.currentImages(cur), items, B.LIMITS.maxSlots[ctx.actor.scope], pathOf);
      const changed = applied.outcomes.some((o) => o.status === 'replaced' || o.status === 'added');
      if (changed) {
        // Бизнес каталоги: photoUrls/photoUrl; ҳолат ёзилмайди — контент ўзгариши onShopItemModeration'да (ягона манба).
        const patch = isBiz ? { photoUrls: applied.images, photoUrl: applied.images[0] || '' } : { imageUrls: applied.images, updatedAt: ts() };
        if (isBiz) {
          patch.imagesBatchId = ctx.batchId;
        } else if (isWs) {
          patch.status = R.statusAfterUpdate(cur.status, false);
          patch.imagesBatchId = ctx.batchId;
        } else {
          patch.imageUrl = applied.images[0] || '';
          patch.smImagesBatchId = ctx.batchId;
        }
        t.update(ref, patch);
      }
      return { applied, changed };
    });
    if (res.lost) {
      for (const it of items) out[it.i] = { status: 'error', codes: ['SKU_NOT_FOUND'] };
      return out;
    }
    const sortedItems = items.slice().sort((a, b) => a.slot - b.slot);
    sortedItems.forEach((it, k) => {
      const o = res.applied.outcomes[k];
      out[it.i] = o.codes ? { status: o.status, codes: o.codes, position: o.position } : { status: o.status, position: o.position };
    });
    // Алмаштирилган эски расм — фақат сервер ёзган (шу маҳсулот префикси) ва рўйхатда қолмаган бўлса ўчирилади.
    const keep = new Set(res.applied.images.map(pathOf));
    for (const u of res.applied.replaced) {
      const p = pathOf(u);
      if (!p || keep.has(p) || !p.startsWith(ownPrefix)) continue;
      try { await store.deleteByUrl(u, ownPrefix); } catch (_) { /* best-effort */ }
    }
    return out;
  }

  async function confirm(scope, data, context) {
    const started = now();
    const actor = await actorFor(scope, context, scope === 'wholesale' ? { market: 'wholesale' } : data);
    const batchId = String((data || {}).batchId || '');
    if (!B.BATCH_RE.test(batchId)) throw fail('invalid-argument', 'BATCH_NOT_FOUND');
    const batchRef = db.collection(BATCHES).doc(batchId);
    const claim = await db.runTransaction(async (t) => {
      const s = await t.get(batchRef);
      if (!s.exists) throw fail('not-found', 'BATCH_NOT_FOUND');
      const b = s.data() || {};
      if (b.actorKey !== actor.key || b.scope !== scope) throw fail('not-found', 'BATCH_NOT_FOUND');
      if (scope === 'business' && b.market !== actor.businessId) throw fail('not-found', 'BATCH_NOT_FOUND');
      if (b.status === 'done') return { done: true, b };
      if (!['previewed', 'partial', 'processing'].includes(b.status)) throw fail('failed-precondition', 'BATCH_NOT_FOUND');
      if (b.status === 'previewed' && now() - Number(b.createdAtMs || 0) > B.LIMITS.batchTtlMs) {
        throw fail('failed-precondition', 'BATCH_EXPIRED', 'Файллар эскирди — қайта юкланг.');
      }
      if (b.status === 'processing' && Number(b.leaseUntilMs || 0) > now()) throw fail('aborted', 'BATCH_BUSY', 'Юклаш давом этмоқда.');
      t.update(batchRef, { status: 'processing', leaseUntilMs: now() + LEASE_MS, confirmStartedAt: ts() });
      return { done: false, b };
    });
    if (claim.done) return { batchId, status: 'done', duplicate: true, ...claim.b.result };
    const b = claim.b;
    const act = { ...actor, market: b.market }; // бозор — партиядан (preview'да текширилган)

    let rows;
    try {
      rows = await analyse(act, b.files || []);
    } catch (e) {
      await batchRef.update({ status: b.status === 'partial' ? 'partial' : 'previewed', leaseUntilMs: 0 });
      log({ action: 'confirm', scope, batchId, userId: actor.key, result: 'ANALYSE_FAILED', errorCode: String(e && e.code || '') });
      throw fail('internal', 'IMPORT_READ_FAILED');
    }
    const rowStatus = { ...(b.rowStatus || {}) };
    for (const r of rows) if (r.errors.length) rowStatus[r.i] = { status: 'error', codes: r.errors };
    const todo = rows.filter((r) => !r.errors.length && !(rowStatus[r.i] && TERMINAL.has(rowStatus[r.i].status)));
    const byPid = new Map();
    for (const r of todo) byPid.set(r.productId, [...(byPid.get(r.productId) || []), r]);
    const deadline = started + CONFIRM_BUDGET_MS;
    const ctx = { batchId, actor: act };
    await pool([...byPid.entries()], PRODUCT_CONCURRENCY, async ([pid, list]) => {
      if (now() > deadline) return;
      try {
        Object.assign(rowStatus, await writeProduct(pid, list, b.files, ctx));
      } catch (e) {
        log({ action: 'confirm_product', scope, batchId, userId: actor.key, productId: pid, result: 'WRITE_FAILED', errorCode: String(e && e.code || '') });
        for (const r of list) rowStatus[r.i] = { status: 'error', codes: ['WRITE_FAILED'] };
      }
    });

    const outRows = rows.map((r) => {
      const st = rowStatus[r.i] || { status: 'pending' };
      return { i: r.i, file: r.file, sku: r.sku, slot: r.slot, title: r.title, status: st.status, position: st.position || 0, errors: st.codes || [] };
    });
    const counts = { total: outRows.length };
    for (const k of ['replaced', 'added', 'unchanged', 'error', 'pending']) counts[k] = outRows.filter((x) => x.status === k).length;
    const status = counts.pending > 0 ? 'partial' : 'done';
    const result = { scope, market: b.market, counts, rows: outRows };
    await batchRef.update({
      status, rowStatus, result, leaseUntilMs: 0, lastConfirmAt: ts(), ...(status === 'done' ? { finishedAt: ts() } : {}),
    });
    if (status === 'done') {
      await db.collection('admin_audit').doc(`bulk_images_${batchId}`).set({
        kind: 'bulk_images', actor: actor.id, scope, market: b.market, target: `${BATCHES}/${batchId}`, counts, at: ts(),
      });
      try { await store.deletePrefix(b.stagingPrefix); } catch (_) { /* best-effort; cleanupImportStaging тозалайди */ }
    }
    log({ action: 'confirm', scope, batchId, userId: actor.key, result: status, counts, duration: now() - started });
    return { batchId, status, duplicate: false, ...result };
  }

  const PREVIEW_OPTS = { timeoutSeconds: 120, memory: '512MB' };
  const CONFIRM_OPTS = { timeoutSeconds: 540, memory: '1GB' };
  exportsObj.wholesaleBulkImagesPreview = functions.runWith(PREVIEW_OPTS).https.onCall((d, c) => preview('wholesale', d, c));
  exportsObj.wholesaleBulkImagesConfirm = functions.runWith(CONFIRM_OPTS).https.onCall((d, c) => confirm('wholesale', d, c));
  exportsObj.adminSupermarketBulkImagesPreview = functions.runWith(PREVIEW_OPTS).https.onCall((d, c) => preview('sm_admin', d, c));
  exportsObj.adminSupermarketBulkImagesConfirm = functions.runWith(CONFIRM_OPTS).https.onCall((d, c) => confirm('sm_admin', d, c));
  exportsObj.partnerSupermarketBulkImagesPreview = functions.runWith(PREVIEW_OPTS).https.onCall((d, c) => preview('sm_partner', d, c));
  exportsObj.partnerSupermarketBulkImagesConfirm = functions.runWith(CONFIRM_OPTS).https.onCall((d, c) => confirm('sm_partner', d, c));
  // «Менинг бизнесим» каталоги (эга 2026-11-29): data { businessId, clientRequestId } / { businessId, batchId }.
  exportsObj.businessBulkImagesPreview = functions.runWith(PREVIEW_OPTS).https.onCall((d, c) => preview('business', d, c));
  exportsObj.businessBulkImagesConfirm = functions.runWith(CONFIRM_OPTS).https.onCall((d, c) => confirm('business', d, c));

  /** 48 соатдан эски staging файллари (тасдиқланмаган/ташлаб кетилган юклашлар). Бир ишга ≤ 5000 ўчириш. */
  async function cleanupStaging() {
    const cutoff = now() - B.LIMITS.stagingTtlMs;
    const paths = await store.listOlderThan(`${B.STAGING_ROOT}/`, cutoff, 5000);
    let deleted = 0;
    await pool(paths, 8, async (p) => {
      try { await store.deletePath(p); deleted += 1; } catch (_) { /* кейинги ишда */ }
    });
    log({ action: 'cleanupImportStaging', result: 'ok', found: paths.length, deleted });
    return { found: paths.length, deleted };
  }
  exportsObj.cleanupImportStaging = functions
    .runWith(fnCaps.scheduler({ timeoutSeconds: 300, memory: '256MB' }))
    .pubsub.schedule('40 4 * * *')
    .timeZone('Asia/Tashkent')
    .onRun(() => cleanupStaging());

  return { cleanupStaging, analyse, resolveProducts };
}

module.exports = { attachBulkImages, realBulkStore, SM_IMAGE_PREFIX };
