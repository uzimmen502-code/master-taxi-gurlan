/**
 * Ресторан/кафе/уй ошпазини ЭГАСИ ЁПИШИ (эга 2026-12-03, «ўчириш» вазифаси 1-банд).
 *
 * Юмшоқ ёпиш: `restaurants/{rid}.status = 'closed'` (админ ҳолатлари жадвалидаги мавжуд қиймат —
 * `RESTAURANT_STATUS.closed`). Харидорга кўринмайди: рўйхатлар `status == approved` сўрайди, таом индекси ва
 * қидирув ёзуви ҳам `approved` эмас ресторанни чиқармайди. Буюртмалар, тарих, аъзолар — САҚЛАНАДИ.
 *
 * Тўсиқ (фаол иш бор — ёпилмайди, ҳеч нарса ёзилмайди):
 *   - `orders` — `restaurantStatus` ∈ ACTIVE.restaurantStatus (`account_deletion_core.js` — ягона рўйхат);
 *   - `restaurant_bookings` — `status` ∈ ACTIVE.tableBooking (стол брони, мижоз келиши кутилмоқда).
 * Сўровлар фақат тенглик филтрлари (композит индекс керак эмас), `limit(1)`.
 *
 * Иккита чақирувчи: `restaurantOwnerClose` (restaurant_orders.js) ва `deleteMyBusiness` (business_directory.js —
 * уланган ресторан объект билан бирга ёпилади). Иккаласи ҳам шу функцияларни ТРАНЗАКЦИЯ ичида ишлатади.
 */
'use strict';

const { ACTIVE } = require('./account_deletion_core');

const RESTAURANTS = 'restaurants';
const ORDERS = 'orders';
const BOOKINGS = 'restaurant_bookings';
const ADMIN_AUDIT = 'admin_audit';
const CLOSED = 'closed';
/** Эга ёпа оладиган ҳолатлар (рад этилган/ёпиқ — ўзгармайди; `closed` — идемпотент). */
const OWNER_CLOSABLE = Object.freeze(['approved', 'applied', 'suspended']);

/**
 * READ фазаси: ресторан ва фаол иш. Қайтаради `{ rRef, r, exists, activeOrder, activeBooking }`.
 * Ресторан йўқ бўлса — `exists: false` (тўсиқ сўровлари ўқилмайди).
 */
async function readCloseStateInTx(t, db, restaurantId) {
  const rRef = db.collection(RESTAURANTS).doc(restaurantId);
  const rSnap = await t.get(rRef);
  if (!rSnap.exists) return { rRef, r: null, exists: false, activeOrder: false, activeBooking: false };
  const [orders, bookings] = await Promise.all([
    t.get(db.collection(ORDERS).where('restaurantId', '==', restaurantId)
      .where('restaurantStatus', 'in', [...ACTIVE.restaurantStatus]).limit(1)),
    t.get(db.collection(BOOKINGS).where('restaurantId', '==', restaurantId)
      .where('status', 'in', [...ACTIVE.tableBooking]).limit(1)),
  ]);
  return { rRef, r: rSnap.data() || {}, exists: true, activeOrder: !orders.empty, activeBooking: !bookings.empty };
}

/** Соф: тўсиқ коди ёки `null`. */
function closeBlockerOf(state) {
  if (state.activeOrder) return 'RESTAURANT_HAS_ACTIVE_ORDERS';
  if (state.activeBooking) return 'RESTAURANT_HAS_ACTIVE_BOOKINGS';
  return null;
}

/**
 * WRITE фазаси: ёпиш + audit. Аллақачон `closed` бўлса — ҳеч нарса ёзилмайди (`changed: false`).
 * `actor` — эга телефони; `via` — 'owner' | 'business_delete'.
 */
function writeCloseInTx(t, db, state, { actor, via, ts, businessId }) {
  const from = String(state.r.status || '');
  if (from === CLOSED) return { changed: false, from };
  t.update(state.rRef, {
    status: CLOSED, closedAt: ts(), closedBy: actor, closedVia: via, updatedAt: ts(),
  });
  t.set(db.collection(ADMIN_AUDIT).doc(), {
    kind: 'restaurant_owner_close', actor, target: state.rRef.id, from, to: CLOSED, via,
    ...(businessId ? { businessId } : {}), at: ts(),
  });
  return { changed: true, from };
}

module.exports = {
  CLOSED, OWNER_CLOSABLE, readCloseStateInTx, closeBlockerOf, writeCloseInTx,
};
