/**
 * MAHSULOT VIDEOSI — ixtiyoriy qisqa (≤10 s) video mahsulot rasmlari yonida (ega qarori 2026-12-07, B-variant:
 * «маҳсулот расмини жойлаштирадиган барча бозорларда»). Hujjat: docs/product_video_proposal_2026-12-07_uz.md.
 *
 * Yangi video quvuri QURILMAYDI — mavjud AVAGram quvuri (`tv_clips` → transcode → R2 → Cloudflare CDN, Worker
 * proxy yo'q, CLAUDE.md 38) qayta ishlatiladi. Bu modul faqat:
 *   1. Bosqichli flag (CLAUDE.md 42): `product_video_config/main` = {stage: off|internal|pilot|public, internalPhones,
 *      pilotDistrictIds}; default — off. `getProductVideoAccess` (ilova shakldagi «＋ Видео» plitkasini ko'rsatadimi),
 *      `adminGetProductVideoConfig` / `adminSetProductVideoConfig` (admin_audit bilan).
 *   2. Denormal belgi: mahsulot hujjatiga `video = {clipId, posterUrl, seconds, at}` — FAQAT server (Admin SDK) yozadi,
 *      katalog qo'shimcha o'qishsiz «▶ 0:10» ko'rsatadi. Qayerga: `platform_products` (Supermarket hamkor taklifi,
 *      `linkKind == 'sm_offer'`), `tv_shop_items` (klipda `shopItemId`), `wholesale_products`
 *      (`linkKind == 'wholesale_product'`). Taom (`restaurant_item`) — denormal QILINMAYDI: menyu kliplarni bitta
 *      so'rovda o'qiydi (`fetchRestaurantItemClips`), qoidasi ham o'zgarmaydi.
 *      Shart (hammasi serverda tekshiriladi, klientga ishonilmaydi — 18-band): klip mahsulot videosi
 *      (`productVideo == true` / `sm_offer`), `status == 'active'`, `processingStatus == 'ready'`, o'lchangan
 *      davomiylik ≤ 10 s (+0.25 s tolerans; noma'lum — 0), klip egasi = mahsulot egasi (SM: `private/partner.sellerId`,
 *      taklif o'chirilmagan), bosqich klip egasiga ruxsat beradi. Aks holda belgi yozilmaydi; shu klipning belgisi
 *      bo'lsa — olib tashlanadi.
 *   3. Tozalash: mahsulot o'chirilsa — uning MAHSULOT VIDEOLARI (`productVideo == true`) o'chiriladi; klip hujjati
 *      o'chgach mavjud `onTvClipDeleted` fayllarni (Storage/R2), CDN keshini va hisoblagichlarni o'zi tozalaydi.
 *      Eski (belgisiz) kliplar — egasining mustaqil AVAGram postlari — TEGILMAYDI (avvalgi xatti-harakat).
 *
 * Chaqiruv joylari (yangi tv_clips triggeri YO'Q — har yozuvda (layk/ko'rish) uyg'onib xarajat qilmasin, 37-band):
 *   transcode tugashi (`transcodeTvClipVideo`), `onTvClipApproved`, `onTvClipRejected`, `onTvClipDeleted`,
 *   `partnerDeleteSupermarketOffer`, `onShopItemModeration` (status → deleted / o'chirish), `onWholesaleProductDeleted`.
 * Idempotent (21-band): belgi faqat farq qilsa yoziladi (tranzaksiyada); qayta ishga tushish hech narsani ikkilamaydi.
 * Sikl yo'q: mahsulot hujjatidagi triggerlar `tv_clips`ga yozmaydi; `video` hech bir qayta-moderatsiya ro'yxatida emas.
 * Log: `module: 'product_video'`, action, clipId, target, result, errorCode; telefon yozilmaydi (40-band).
 */
'use strict';
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const { personKeyOf, stageAllows } = require('./family_links');
const limits = require('./tv_clip_limits');

const MODULE = 'product_video';
const CONFIG = 'product_video_config';
const CONFIG_DOC = 'main';
const CLIPS = 'tv_clips';
const ADMIN_AUDIT = 'admin_audit';
const ADMIN_ROLES = Object.freeze(['admin', 'superadmin']);
const STAGES = Object.freeze(['off', 'internal', 'pilot', 'public']);
/** Mahsulot hujjatidagi denormal belgi maydoni (firestore.rules: klient yoza olmaydi). */
const BADGE_FIELD = 'video';
const LIMITS = Object.freeze({ phones: 200, districts: 300 });
const DOC_ID_RE = /^[A-Za-z0-9_-]{1,128}$/;
const GEO_RE = /^[a-z0-9_-]{2,40}$/;
/** Tozalashda bir o'qishda eng ko'pi (mahsulotda odatda 1 ta; qolgani — himoya). */
const PAGE = 100;
const MAX_ROUNDS = 5;

/** Belgi yoziladigan bozorlar: kalit — mahsulot kolleksiyasi. */
const TARGETS = Object.freeze({
  platform_products: 'sm_offer',
  tv_shop_items: 'shop_item',
  wholesale_products: 'wholesale_product',
});

// ───────────────────────── Sof funksiyalar (emulator kerak emas) ─────────────────────────

/** `ffmpeg -i` stderr'idan «Duration: HH:MM:SS.xx» → soniya; topilmasa null. */
function parseFfmpegDurationSeconds(stderr) {
  const m = /Duration:\s*(\d+):(\d{2}):(\d{2}(?:\.\d+)?)/.exec(String(stderr || ''));
  if (!m) return null;
  const s = Number(m[1]) * 3600 + Number(m[2]) * 60 + Number(m[3]);
  return Number.isFinite(s) && s > 0 ? s : null;
}

/**
 * Klip qaysi mahsulot hujjatiga belgi beradi: {collection, docId} yoki null.
 * Faqat mahsulot videosi (`productVideo`/`sm_offer`) — boshqa kliplar hech qachon belgi bermaydi.
 */
function badgeTargetOf(clip) {
  if (!limits.isProductVideoClip(clip)) return null;
  const kind = String(clip.linkKind || '');
  const linkId = String(clip.linkId || '');
  if (kind === limits.PRODUCT_LINK_KIND_SM) {
    return DOC_ID_RE.test(linkId) ? { collection: 'platform_products', docId: linkId } : null;
  }
  if (kind === 'wholesale_product') {
    return DOC_ID_RE.test(linkId) ? { collection: 'wholesale_products', docId: linkId } : null;
  }
  const shopItemId = String(clip.shopItemId || '').trim();
  if (shopItemId && DOC_ID_RE.test(shopItemId)) return { collection: 'tv_shop_items', docId: shopItemId };
  return null;
}

/**
 * Klipning belgisi (sof): {ok, badge, reason}. reason: NOT_PRODUCT | NOT_ACTIVE | NOT_READY | TOO_LONG.
 * O'lchangan davomiylik (`productVideoSeconds`, faqat server yozadi) bo'lmasa — seconds 0 (noma'lum;
 * transcode `-t 10` baribir kesadi).
 */
function badgeOf(clipId, clip) {
  if (!clip || !limits.isProductVideoClip(clip)) return { ok: false, reason: 'NOT_PRODUCT' };
  if (clip.status !== 'active') return { ok: false, reason: 'NOT_ACTIVE' };
  if (clip.processingStatus !== 'ready') return { ok: false, reason: 'NOT_READY' };
  let seconds = 0;
  const measured = clip.productVideoSeconds;
  if (typeof measured === 'number' && Number.isFinite(measured)) {
    if (!limits.productVideoSecondsOk(measured)) return { ok: false, reason: 'TOO_LONG' };
    seconds = Math.min(limits.TV_CLIP_PRODUCT_MAX_SECONDS, Math.max(1, Math.round(measured)));
  }
  const posterUrl = typeof clip.posterUrl === 'string' && clip.posterUrl.startsWith('https://') ? clip.posterUrl : '';
  return { ok: true, badge: { clipId: String(clipId), posterUrl, seconds } };
}

/**
 * Klip egasi shu mahsulotga belgi bera oladimi (sof). [product] — mahsulot hujjati, [partner] — SM uchun
 * `platform_products/{id}/private/partner` (boshqalarda null), [ownerKey] — klip egasining `998…` kaliti.
 */
function ownerAllowed(collection, product, partner, ownerKey) {
  if (!product || !ownerKey) return false;
  if (collection === 'tv_shop_items') {
    return personKeyOf(product.ownerPhone) === ownerKey && product.status !== 'deleted';
  }
  if (collection === 'wholesale_products') return personKeyOf(product.sellerId) === ownerKey;
  if (collection === 'platform_products') {
    return !!partner && personKeyOf(partner.sellerId) === ownerKey
        && typeof product.smPartnerKey === 'string' && product.smPartnerKey !== ''
        && product.smPartnerKey === partner.partnerKey && product.smDeleted !== true;
  }
  return false;
}

/** Ikki belgi bir xilmi (`at`siz). */
function sameBadge(a, b) {
  if (!a || !b) return false;
  return a.clipId === b.clipId && (a.posterUrl || '') === (b.posterUrl || '') && (a.seconds || 0) === (b.seconds || 0);
}

/** Admin kiritgan sozlama (sof): {ok, errors, value}. */
function validateConfig(raw) {
  const errors = [];
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return { ok: false, errors: ['config'], value: null };
  if (!STAGES.includes(raw.stage)) errors.push('stage');
  const rawPhones = raw.internalPhones === undefined ? [] : raw.internalPhones;
  let phones = null;
  if (Array.isArray(rawPhones) && rawPhones.every((p) => personKeyOf(p))) {
    phones = [...new Set(rawPhones.map((p) => personKeyOf(p)))];
  }
  if (!phones || phones.length > LIMITS.phones) errors.push('internalPhones');
  const rawPilot = raw.pilotDistrictIds === undefined ? [] : raw.pilotDistrictIds;
  let pilot = null;
  if (Array.isArray(rawPilot) && rawPilot.every((d) => typeof d === 'string' && GEO_RE.test(d.trim()))) {
    pilot = [...new Set(rawPilot.map((d) => d.trim()))];
  }
  if (!pilot || pilot.length > LIMITS.districts) errors.push('pilotDistrictIds');
  if (errors.length) return { ok: false, errors, value: null };
  return { ok: true, errors, value: { stage: raw.stage, internalPhones: phones, pilotDistrictIds: pilot } };
}

/** Saqlangan sozlama → xavfsiz shakl (yo'q/buzuq — off). */
function configOf(raw) {
  const d = raw && typeof raw === 'object' ? raw : {};
  return {
    stage: STAGES.includes(d.stage) ? d.stage : 'off',
    internalPhones: Array.isArray(d.internalPhones) ? d.internalPhones.filter((p) => typeof p === 'string') : [],
    pilotDistrictIds: Array.isArray(d.pilotDistrictIds) ? d.pilotDistrictIds.filter((p) => typeof p === 'string') : [],
  };
}

// ───────────────────────── Server xizmati (Admin SDK) ─────────────────────────

/**
 * Holatsiz xizmat: istalgan modul o'z nusxasini yaratadi (index.js, supermarket.js, market_moderation.js).
 * [deps] = {db, admin}.
 */
function createProductVideoService(deps) {
  const { db, admin } = deps;
  const FV = admin.firestore.FieldValue;
  const log = (o) => console.log(JSON.stringify({ module: MODULE, ...o }));
  const warn = (o) => console.warn(JSON.stringify({ module: MODULE, ...o }));

  async function loadConfig() {
    const s = await db.collection(CONFIG).doc(CONFIG_DOC).get();
    return configOf(s.exists ? s.data() : null);
  }

  /**
   * Klip holatiga qarab mahsulot belgisini yozadi/olib tashlaydi. Natija: 'set' | 'same' | 'cleared' | 'skip:<sabab>'.
   * Xato tashlamaydi (chaqiruvchi triggerni yiqitmasin) — log yozadi.
   */
  async function syncForClip(clipId, clipData) {
    const t0 = Date.now();
    try {
      let clip = clipData;
      if (!clip) {
        const s = await db.collection(CLIPS).doc(clipId).get();
        if (!s.exists) return 'skip:clip_gone';
        clip = s.data() || {};
      }
      const target = badgeTargetOf(clip);
      if (!target) return 'skip:no_target';
      const ref = db.collection(target.collection).doc(target.docId);
      const partnerRef = target.collection === 'platform_products' ? ref.collection('private').doc('partner') : null;
      const ownerKey = personKeyOf(clip.ownerPhone);
      const b = badgeOf(clipId, clip);
      const cfg = b.ok ? await loadConfig() : null;
      const stageOk = !!cfg && stageAllows(cfg, ownerKey, clip.districtId);
      const result = await db.runTransaction(async (t) => {
        const [pSnap, partnerSnap] = await Promise.all([t.get(ref), partnerRef ? t.get(partnerRef) : Promise.resolve(null)]);
        if (!pSnap.exists) return 'skip:product_gone';
        const product = pSnap.data() || {};
        const cur = product[BADGE_FIELD] && typeof product[BADGE_FIELD] === 'object' ? product[BADGE_FIELD] : null;
        const allowed = ownerAllowed(target.collection, product, partnerSnap && partnerSnap.exists ? partnerSnap.data() : null, ownerKey);
        const mine = !!cur && cur.clipId === String(clipId);
        if (!allowed || !b.ok || !stageOk) {
          if (mine) {
            t.update(ref, { [BADGE_FIELD]: FV.delete() });
            return 'cleared';
          }
          if (!allowed) return 'skip:PRODUCT_VIDEO_LINK_FORBIDDEN';
          if (!b.ok) return `skip:${b.reason}`;
          return 'skip:STAGE_OFF';
        }
        if (sameBadge(cur, b.badge)) return 'same';
        t.update(ref, { [BADGE_FIELD]: { ...b.badge, at: FV.serverTimestamp() } });
        return 'set';
      });
      const entry = { action: 'product_video_sync', clipId, target: target.collection, docId: target.docId, result, durationMs: Date.now() - t0 };
      if (result === 'skip:PRODUCT_VIDEO_LINK_FORBIDDEN' || result === 'skip:TOO_LONG') {
        warn({ ...entry, errorCode: result.slice(5) });
      } else {
        log(entry);
      }
      return result;
    } catch (e) {
      console.error(JSON.stringify({
        module: MODULE, action: 'product_video_sync', clipId, result: 'error', errorCode: 'PRODUCT_VIDEO_SYNC_FAILED',
        message: String((e && e.message) || e).slice(0, 160),
      }));
      return 'error';
    }
  }

  /** Klip o'chdi/rad etildi: shu klipning belgisi bo'lsa — olib tashlaydi. [clip] — oxirgi ma'lum hujjat. */
  async function clearForClip(clipId, clip) {
    try {
      const target = badgeTargetOf(clip);
      if (!target) return 'skip:no_target';
      const ref = db.collection(target.collection).doc(target.docId);
      const result = await db.runTransaction(async (t) => {
        const s = await t.get(ref);
        if (!s.exists) return 'skip:product_gone';
        const cur = (s.data() || {})[BADGE_FIELD];
        if (!cur || cur.clipId !== String(clipId)) return 'skip:not_mine';
        t.update(ref, { [BADGE_FIELD]: FV.delete() });
        return 'cleared';
      });
      log({ action: 'product_video_clear', clipId, target: target.collection, docId: target.docId, result });
      return result;
    } catch (e) {
      console.error(JSON.stringify({
        module: MODULE, action: 'product_video_clear', clipId, result: 'error', errorCode: 'PRODUCT_VIDEO_CLEAR_FAILED',
        message: String((e && e.message) || e).slice(0, 160),
      }));
      return 'error';
    }
  }

  /**
   * Mahsulot o'chirildi: unga bog'langan MAHSULOT VIDEOLARINI (`productVideo == true`) o'chiradi; soni.
   * [where] — [[field, value], ...] tenglik filtrlari (indekssiz: faqat tengliklar).
   */
  async function deleteClipsWhere(where) {
    let deleted = 0;
    for (let round = 0; round < MAX_ROUNDS; round += 1) {
      let q = db.collection(CLIPS).where('productVideo', '==', true);
      for (const [f, v] of where) q = q.where(f, '==', v);
      const snap = await q.limit(PAGE).get();
      if (snap.empty) break;
      const batch = db.batch();
      snap.docs.forEach((d) => batch.delete(d.ref));
      await batch.commit();
      deleted += snap.size;
      if (snap.size < PAGE) break;
    }
    return deleted;
  }

  /** [collection]/[docId] mahsulotining mahsulot videolarini o'chiradi. Xato tashlamaydi; natija — soni yoki -1. */
  async function deleteProductClips(collection, docId, source) {
    const t0 = Date.now();
    try {
      let where;
      if (collection === 'platform_products') where = [['linkKind', limits.PRODUCT_LINK_KIND_SM], ['linkId', docId]];
      else if (collection === 'wholesale_products') where = [['linkKind', 'wholesale_product'], ['linkId', docId]];
      else if (collection === 'tv_shop_items') where = [['shopItemId', docId]];
      else return 0;
      const deleted = await deleteClipsWhere(where);
      log({ action: 'product_video_cleanup', target: collection, docId, source, deleted, result: 'ok', durationMs: Date.now() - t0 });
      return deleted;
    } catch (e) {
      // Mahsulot allaqachon o'chgan/yashirilgan — xato uni tiklamaydi; klip yetim qolishi mumkin, admin ko'radi.
      console.error(JSON.stringify({
        module: MODULE, action: 'product_video_cleanup', target: collection, docId, source, result: 'error',
        errorCode: 'PRODUCT_VIDEO_CLEANUP_FAILED', message: String((e && e.message) || e).slice(0, 160),
      }));
      return -1;
    }
  }

  return { loadConfig, syncForClip, clearForClip, deleteProductClips };
}

/**
 * Callable'lar va `wholesale_products` o'chirish triggeri. [deps] = {functions, db, admin, callerPhone, canonicalUid,
 * requireCallerRoles}. Qaytaradi: xizmat ([createProductVideoService]).
 */
function attachProductVideo(exportsObj, deps) {
  const { functions, db, admin, callerPhone, canonicalUid, requireCallerRoles } = deps;
  const HttpsError = functions.https.HttpsError;
  const FV = admin.firestore.FieldValue;
  const svc = createProductVideoService({ db, admin });
  const fail = (status, code, extra = {}) => new HttpsError(status, code, { code, ...extra });

  /** Ilova: shaklda «＋ Видео (10 сониягача)» plitkasi ko'rsatiladimi. Xato — klient «yo'q» deb hisoblaydi. */
  exportsObj.getProductVideoAccess = functions.https.onCall(async (data, context) => {
    if (!context || !context.auth) throw fail('unauthenticated', 'UNAUTHENTICATED');
    const key = personKeyOf(canonicalUid(callerPhone(context) || ''));
    const cfg = await svc.loadConfig();
    let enabled = false;
    if (key && cfg.stage !== 'off') {
      let districtId = '';
      if (cfg.stage === 'pilot' && !cfg.internalPhones.includes(key)) {
        for (const id of [key, key.slice(3)]) {
          const s = await db.collection('users').doc(id).get();
          if (s.exists) { districtId = String((s.data() || {}).districtId || ''); break; }
        }
      }
      enabled = stageAllows(cfg, key, districtId);
    }
    return { ok: true, enabled, stage: cfg.stage, maxSeconds: limits.TV_CLIP_PRODUCT_MAX_SECONDS };
  });

  const requireAdmin = (context) => requireCallerRoles(context, ADMIN_ROLES, 'Admin role required');

  exportsObj.adminGetProductVideoConfig = functions.https.onCall(async (data, context) => {
    await requireAdmin(context);
    const cfg = await svc.loadConfig();
    return { ok: true, ...cfg, maxSeconds: limits.TV_CLIP_PRODUCT_MAX_SECONDS };
  });

  /** { stage, internalPhones, pilotDistrictIds } → sozlama + admin_audit (41-band). */
  exportsObj.adminSetProductVideoConfig = functions.https.onCall(async (data, context) => {
    const actor = await requireAdmin(context);
    const v = validateConfig(data);
    if (!v.ok) throw fail('invalid-argument', 'CONFIG_INVALID', { errors: v.errors });
    const ref = db.collection(CONFIG).doc(CONFIG_DOC);
    await db.runTransaction(async (t) => {
      const s = await t.get(ref);
      const prev = configOf(s.exists ? s.data() : null);
      t.set(ref, { ...v.value, updatedAt: FV.serverTimestamp(), updatedBy: String(actor) }, { merge: true });
      t.create(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'product_video_config', actor: String(actor), target: `${CONFIG}/${CONFIG_DOC}`,
        before: { stage: prev.stage, internalPhones: prev.internalPhones.length, pilotDistrictIds: prev.pilotDistrictIds.length },
        after: { stage: v.value.stage, internalPhones: v.value.internalPhones.length, pilotDistrictIds: v.value.pilotDistrictIds.length },
        at: FV.serverTimestamp(),
      });
    });
    console.log(JSON.stringify({ module: MODULE, action: 'adminSetProductVideoConfig', result: 'ok', stage: v.value.stage }));
    return { ok: true };
  });

  // ── AVAGram lentasiga ruxsat (ega 2026-12-08): SM taklifi videosi Supermarketda darhol, lentaga — admin ruxsati bilan ──
  const FEED_SCAN_PAGE = 100;
  const FEED_SCAN_MAX = 300;
  const tsMs = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : null);

  /**
   * { state?: 'pending'|'approved'|'rejected' (default pending), cursor? } → { clips:[…], nextCursor }.
   * `linkKind == 'sm_offer'` bo'yicha id tartibida (bitta tenglik filtri — yangi indeks yo'q), bir chaqiruvda ≤ 300 hujjat.
   */
  exportsObj.adminListSmFeedClips = functions.https.onCall(async (data, context) => {
    await requireAdmin(context);
    const state = limits.FEED_APPROVALS.includes(data && data.state) ? data.state : 'pending';
    let last = typeof (data && data.cursor) === 'string' && DOC_ID_RE.test(data.cursor) ? data.cursor : null;
    const clips = [];
    let scanned = 0;
    let more = true;
    while (more && scanned < FEED_SCAN_MAX && clips.length < 50) {
      let q = db.collection(CLIPS).where('linkKind', '==', limits.PRODUCT_LINK_KIND_SM)
        .orderBy(admin.firestore.FieldPath.documentId()).limit(FEED_SCAN_PAGE);
      if (last) q = q.startAfter(last);
      const snap = await q.get();
      more = snap.size === FEED_SCAN_PAGE;
      for (const d of snap.docs) {
        scanned += 1;
        last = d.id;
        const c = d.data() || {};
        if (c.status !== 'active' || limits.feedApprovalOf(c) !== state) continue;
        clips.push({
          clipId: d.id, title: String(c.title || ''), ownerName: String(c.ownerName || ''), productId: String(c.linkId || ''),
          posterUrl: String(c.posterUrl || ''), videoUrl: String(c.videoUrl || ''), hlsUrl: String(c.hlsUrl || ''),
          districtId: String(c.districtId || ''), createdAtMs: tsMs(c.createdAt), feedApproval: limits.feedApprovalOf(c),
          feedApprovalReason: String(c.feedApprovalReason || ''),
        });
      }
    }
    return { ok: true, clips, nextCursor: more && last ? last : null };
  });

  /**
   * { clipId, decision: 'approve'|'reject', reason? } — faqat SM taklifi videosi; idempotent (bir xil holat — changed:false,
   * audit yo'q); har o'zgarish — admin_audit. Mahsulot belgisi / Supermarketda ko'rinish bunga bog'liq EMAS.
   */
  exportsObj.adminSetTvClipFeedApproval = functions.https.onCall(async (data, context) => {
    const actor = String(await requireAdmin(context));
    const clipId = String((data && data.clipId) || '').trim();
    const decision = data && data.decision;
    const reason = String((data && data.reason) || '').trim().slice(0, 300);
    if (!DOC_ID_RE.test(clipId) || !['approve', 'reject'].includes(decision)) throw fail('invalid-argument', 'INVALID_REQUEST');
    const next = decision === 'approve' ? 'approved' : 'rejected';
    const ref = db.collection(CLIPS).doc(clipId);
    const out = await db.runTransaction(async (t) => {
      const s = await t.get(ref);
      if (!s.exists) throw fail('not-found', 'CLIP_NOT_FOUND');
      const c = s.data() || {};
      if (c.linkKind !== limits.PRODUCT_LINK_KIND_SM) throw fail('failed-precondition', 'CLIP_NOT_SM_OFFER');
      const prev = limits.feedApprovalOf(c);
      if (c.feedApproval === next) return { changed: false, prev };
      t.update(ref, {
        feedApproval: next, feedApprovalReason: next === 'rejected' ? reason : '', feedApprovalBy: actor, feedApprovalAt: FV.serverTimestamp(),
      });
      t.create(db.collection(ADMIN_AUDIT).doc(), {
        kind: 'tv_clip_feed_approval', actor, target: `${CLIPS}/${clipId}`, before: prev, after: next, reason, at: FV.serverTimestamp(),
      });
      return { changed: true, prev };
    });
    console.log(JSON.stringify({ module: MODULE, action: 'adminSetTvClipFeedApproval', clipId, result: 'ok', feedApproval: next, changed: out.changed }));
    return { ok: true, changed: out.changed, feedApproval: next };
  });

  // Ulgurji/Xitoy mahsuloti o'chirilsa (egasi — klientdan qattiq o'chirish, yoki admin) — mahsulot videolari ham.
  exportsObj.onWholesaleProductDeleted = functions.runWith(fnCaps.trigger()).firestore
    .document('wholesale_products/{id}')
    .onDelete(async (snap, context) => {
      await svc.deleteProductClips('wholesale_products', context.params.id, 'wholesale_deleted');
      return null;
    });

  return svc;
}

module.exports = {
  attachProductVideo, createProductVideoService,
  parseFfmpegDurationSeconds, badgeTargetOf, badgeOf, ownerAllowed, sameBadge, validateConfig, configOf,
  STAGES, BADGE_FIELD, CONFIG, CONFIG_DOC, TARGETS,
};
