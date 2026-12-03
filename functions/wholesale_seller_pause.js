/**
 * УЛГУРЖИ СОТУВЧИ — «Сотишни тўхтатиш / қайта бошлаш» (эга 2026-12-03, «ўчириш» вазифаси 3-банд).
 *
 * `wholesaleSellerSetSelling` data { selling: false | true } → { ok, changed, selling, products }.
 *   - эгалик: ҳужжат id = чақирувчи каноник телефони (`wholesale_sellers/{phone}`), клиентга ишонилмайди;
 *   - тўхтатиш: тугалланмаган улгуржи буюртма бор бўлса — `WHOLESALE_SELLER_HAS_OPEN_ORDERS`, ҳеч нарса ёзилмайди
 *     (ҳолатлар — demand `core/wholesale_orders.js` STATUS жадвали: якунийлари cancelled/delivered/returned/lost);
 *   - сотувчи: `sellingPaused: true` (+ `sellingPausedAt`) — фақат сервер ёзади (rules эга update рўйхатида йўқ);
 *   - маҳсулотлар ЎЧИРИЛМАЙДИ: active/pending → `inactive` + `sellerPausePrevStatus` (харидор сўрови
 *     `status == active` — кўринмайди; эски иловаларда ҳам). Қайта бошлашда фақат шу белгилилари тикланади;
 *     тўхтатилганидан кейин таҳрирланган (`updatedAt > sellerPausedAt`) аввал фаол маҳсулот — `pending`
 *     (модерациясиз қайтмасин). Белгисиз (эга ўзи яширган) маҳсулотга тегилмайди;
 *   - `admin_audit` (`wholesale_seller_selling`) фақат ҳолат ўзгарганда; маҳсулот каскади ҲАР чақирувда юради —
 *     ярим қолган иш қайта чақирувда тугайди (21-банд, `patchPaged` идемпотент).
 * Тўхтатилган сотувчи янги маҳсулот қўша олмайди ва маҳсулотни қайта модерацияга юбора олмайди (firestore.rules).
 */
'use strict';

const { patchPaged } = require('./business_directory');

const SELLERS = 'wholesale_sellers';
const PRODUCTS = 'wholesale_products';
const ORDERS = 'wholesale_orders';
const ADMIN_AUDIT = 'admin_audit';
/** Якуний бўлмаган ҳолатлар (паритет: functions/wholesale_orders.js STATUS). */
const OPEN_ORDER_STATUSES = Object.freeze(['placed', 'in_delivery', 'payment_dispute', 'refused', 'returning']);
const PAUSABLE = Object.freeze(['active', 'pending']);

const toMs = (v) => (v && typeof v.toMillis === 'function' ? v.toMillis() : 0);

/** Соф: тўхтатишда маҳсулот патчи (ёки `null`). */
function pausePatchOf(x, FieldValue) {
  const s = String(x.status || '');
  if (!PAUSABLE.includes(s) || x.sellerPausePrevStatus) return null;
  return { status: 'inactive', sellerPausePrevStatus: s, sellerPausedAt: FieldValue.serverTimestamp() };
}

/** Соф: қайта бошлашда маҳсулот патчи (ёки `null`). */
function resumePatchOf(x, FieldValue) {
  const prev = String(x.sellerPausePrevStatus || '');
  if (!prev) return null;
  const del = FieldValue.delete();
  if (String(x.status || '') !== 'inactive') {
    // Шу орада админ ўзгартирган — ҳолатга тегилмайди, фақат белги олинади.
    return { sellerPausePrevStatus: del, sellerPausedAt: del };
  }
  const editedAfter = toMs(x.updatedAt) > toMs(x.sellerPausedAt) && toMs(x.sellerPausedAt) > 0;
  const status = prev === 'active' && editedAfter ? 'pending' : (PAUSABLE.includes(prev) ? prev : 'pending');
  return { status, sellerPausePrevStatus: del, sellerPausedAt: del };
}

function attachWholesaleSellerPause(exportsObj, deps) {
  const { functions, db, admin, callerPhone, canonicalUid } = deps;
  const HttpsError = functions.https.HttpsError;
  const FV = admin.firestore.FieldValue;
  const ts = () => FV.serverTimestamp();
  const fail = (status, code) => new HttpsError(status, code, { code });
  const log = (o) => console.log(JSON.stringify({ module: 'wholesale_seller_pause', ...o }));

  exportsObj.wholesaleSellerSetSelling = functions.https.onCall(async (data, context) => {
    const started = Date.now();
    if (!context || !context.auth) throw fail('unauthenticated', 'UNAUTHENTICATED');
    const uid = canonicalUid(callerPhone(context));
    if (!uid || uid.length < 12) throw fail('unauthenticated', 'PHONE_TOKEN_REQUIRED');
    if (!data || typeof data.selling !== 'boolean') throw fail('invalid-argument', 'INVALID_REQUEST');
    const selling = data.selling;
    const ref = db.collection(SELLERS).doc(uid);
    let out;
    try {
      out = await db.runTransaction(async (t) => {
        const snap = await t.get(ref);
        if (!snap.exists) throw fail('not-found', 'WHOLESALE_SELLER_NOT_FOUND');
        const cur = snap.data() || {};
        const paused = cur.sellingPaused === true;
        if (!selling && !paused) {
          const open = await t.get(db.collection(ORDERS).where('sellerId', '==', uid)
            .where('status', 'in', [...OPEN_ORDER_STATUSES]).limit(1));
          if (!open.empty) throw fail('failed-precondition', 'WHOLESALE_SELLER_HAS_OPEN_ORDERS');
        }
        if (paused === !selling) return { changed: false };
        t.update(ref, selling
          ? { sellingPaused: false, sellingResumedAt: ts(), updatedAt: ts() }
          : { sellingPaused: true, sellingPausedAt: ts(), updatedAt: ts() });
        t.set(db.collection(ADMIN_AUDIT).doc(), {
          kind: 'wholesale_seller_selling', actor: uid, target: `${SELLERS}/${uid}`,
          before: paused ? 'paused' : 'selling', after: selling ? 'selling' : 'paused', at: ts(),
        });
        return { changed: true };
      });
    } catch (e) {
      log({ action: 'wholesaleSellerSetSelling', sellerTail: uid.slice(-4), selling, result: 'error',
        errorCode: (e && e.details && e.details.code) || 'INTERNAL', durationMs: Date.now() - started });
      throw e;
    }
    const q = db.collection(PRODUCTS).where('sellerId', '==', uid);
    const products = await patchPaged(db, admin, q, (x) => (selling ? resumePatchOf(x, FV) : pausePatchOf(x, FV)));
    log({
      action: 'wholesaleSellerSetSelling', sellerTail: uid.slice(-4), selling, result: out.changed ? 'changed' : 'noop',
      products: products.updated, durationMs: Date.now() - started,
    });
    return { ok: true, changed: out.changed, selling, products: products.updated };
  });
}

module.exports = {
  attachWholesaleSellerPause, pausePatchOf, resumePatchOf, OPEN_ORDER_STATUSES,
};
