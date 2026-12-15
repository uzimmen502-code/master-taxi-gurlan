'use strict';
/**
 * AVA AI воситаси `my.orders_active` — фойдаланувчининг фаол буюртмалари (эга 2026-12-15). ФАҚАТ ЎҚИШ.
 *
 * Ҳар модул — алоҳида адаптер (коллекция · мижоз майдони · фаол ҳолатлар — иловадаги манбалар билан бир хил):
 *   trips (local)          userPhone ∈ {канон, 9 хона} · taxiType · status in [searching, accepted]   индекс (userPhone, taxiType, status)
 *                          — rides_repository.watchActiveLocalTripsForUser; муддати ўтган `searching` чиқарилади
 *   trips (marshrut)       ... status in [pending, accepted]                                         ўша индекс
 *   intercity_bookings     userPhone == канон · status in [pending, confirmed] · createdAt desc     индекс (userPhone, status, createdAt)
 *   orders                 userPhone in телефон шакллари · createdAt desc                          индекс (userPhone, createdAt)
 *                          → type platform+subtype supermarket · restaurant · business · bread (тур йўқ = нон)
 *   wholesale_orders       buyerId == канон · createdAt desc                                       индекс (buyerId, createdAt)
 *   logistics_orders       ownerId == канон · createdAt desc                                       индекс (ownerId, createdAt)
 *   demands                ownerId == канон · status in [active, accepted, in_progress] · createdAt desc  индекс (ownerId, status, createdAt)
 *   restaurant_bookings    userPhone == канон · startAt desc                                       индекс (userPhone, startAt)
 *   carpet_wash_orders     customerPhone == канон · createdAt desc                                 индекс (customerPhone, createdAt)
 *   agro_pickup_orders     customerPhone == канон · createdAt desc (productType milk — хотирада)   индекс (customerPhone, createdAt)
 *   insurance_requests     uid == personKeyOf(канон) (фақат тенглик — композит шарт эмас)
 * Ҳар коллекциядан ≤ 5 ҳужжат, охирги 30 кун (ҳолат хотирада қайта текширилади). Янги индекс КЕРАК ЭМАС.
 * Моделга: модул, ҳолат, кун, сумма (бутун) — телефон/манзил/исм йўқ (С6).
 */

const C = require('../domain/common');
const { t } = require('../domain/texts');
// Суғурта аризаси `uid` — car_insurance.js:581 билан бир хил калит (family_links.personKeyOf).
const { personKeyOf } = require('../../family_links');

const PER_COLLECTION = 5;
const WINDOW_DAYS = 30;

const SM_ACTIVE = ['new', 'accepted', 'ready', 'courier', 'in_delivery'];
const REST_ACTIVE = ['placed', 'accepted', 'ready', 'picked', 'arrived'];
const BREAD_ACTIVE = ['new', 'accepted', 'ready', 'in_delivery'];
const WS_ACTIVE = ['placed', 'in_delivery', 'payment_dispute', 'refused', 'returning'];
const LOG_ACTIVE = ['awaiting_payment', 'ready', 'in_transit', 'disputed', 'problem'];
const DEMAND_ACTIVE = ['active', 'accepted', 'in_progress'];
const BOOKING_ACTIVE = ['requested', 'confirmed'];
const INSURANCE_ACTIVE = ['requested', 'paid', 'in_progress'];
const CLOSED = ['completed', 'cancelled', 'canceled', 'rejected', 'delivered', 'closed'];

/** Ҳолат → матн калити + нишон. */
const STATUS_VIEW = Object.freeze({
  local_taxi: { searching: ['st_searching', 'info'], accepted: ['st_driver_on_way', 'ok'] },
  marshrut: { pending: ['st_searching', 'info'], accepted: ['st_driver_on_way', 'ok'] },
  intercity: { pending: ['st_wait_driver_confirm', 'info'], confirmed: ['st_confirmed', 'ok'] },
  supermarket: { new: ['st_wait_accept', 'info'], accepted: ['st_preparing', 'info'], ready: ['st_ready', 'ok'], courier: ['st_on_way', 'ok'], in_delivery: ['st_on_way', 'ok'] },
  restaurants: { placed: ['st_wait_accept', 'info'], accepted: ['st_preparing', 'info'], ready: ['st_ready', 'ok'], picked: ['st_on_way', 'ok'], arrived: ['st_arrived', 'ok'] },
  business: { placed: ['st_wait_seller', 'info'], accepted: ['st_preparing', 'info'], ready: ['st_ready', 'ok'], picked: ['st_on_way', 'ok'], arrived: ['st_arrived', 'ok'] },
  bread: { new: ['st_wait_accept', 'info'], accepted: ['st_preparing', 'info'], ready: ['st_ready', 'ok'], in_delivery: ['st_on_way', 'ok'] },
  wholesale_market: { placed: ['st_wait_seller', 'info'], in_delivery: ['st_on_way', 'ok'], payment_dispute: ['st_payment_dispute', 'warn'], refused: ['st_refused', 'warn'], returning: ['st_returning', 'warn'] },
  logistics: { awaiting_payment: ['st_wait_payment', 'warn'], ready: ['st_ready_to_ship', 'info'], in_transit: ['st_on_way', 'ok'], disputed: ['st_disputed', 'warn'], problem: ['st_problem', 'warn'] },
  demand_intent: { active: ['st_wait_offers', 'info'], accepted: ['st_accepted', 'ok'], in_progress: ['st_in_progress', 'ok'] },
  restaurant_booking: { requested: ['st_wait_accept', 'info'], confirmed: ['st_confirmed', 'ok'] },
  car_insurance: { requested: ['st_requested', 'info'], paid: ['st_paid', 'ok'], in_progress: ['st_processing', 'info'] },
});

const SERVICE_KEY = Object.freeze({
  local_taxi: 'svc_local_taxi', marshrut: 'svc_marshrut', intercity: 'svc_intercity', supermarket: 'svc_supermarket',
  restaurants: 'svc_restaurant', business: 'svc_business', bread: 'svc_bread', wholesale_market: 'svc_wholesale',
  logistics: 'svc_logistics', demand_intent: 'svc_demand', restaurant_booking: 'svc_restaurant_booking',
  carpet_wash: 'svc_carpet', milk: 'svc_milk', car_insurance: 'svc_insurance',
});

/** Буюртма суммаси — фақат ҳужжатда бутун сон бўлса (тахмин йўқ). */
function amountOf(d) {
  for (const k of ['total', 'totalAmount', 'grandTotal']) if (Number.isInteger(d[k]) && d[k] >= 0) return d[k];
  if (Number.isInteger(d.itemsTotal) && Number.isInteger(d.deliveryFee)) return d.itemsTotal + d.deliveryFee;
  return null;
}

/** `orders` ҳужжати → модул ва унинг ҳолати (фаол бўлмаса null). */
function classifyOrder(d) {
  const type = String(d.type || '');
  const status = String(d.status || '');
  if (type === 'platform' && d.subtype === 'supermarket') return SM_ACTIVE.includes(status) ? { module: 'supermarket', status } : null;
  if (type === 'restaurant') {
    const s = String(d.restaurantStatus || '');
    return REST_ACTIVE.includes(s) ? { module: 'restaurants', status: s } : null;
  }
  if (type === 'business') {
    const s = String(d.businessStatus || '');
    return REST_ACTIVE.includes(s) ? { module: 'business', status: s } : null;
  }
  // Нон/бозор: тур йўқ = нон (илова OrderModel); бошқа номаълум турлар — тахмин қилинмайди (чиқарилмайди).
  if (type === 'bread' || type === '') {
    const fs = String(d.fulfillmentStatus || '').toLowerCase();
    if (fs === 'cancelled' || fs === 'completed') return null;
    return BREAD_ACTIVE.includes(status) ? { module: 'bread', status } : null;
  }
  return null;
}

/** Ҳолат → мавжуд `order.*` нишони (бўлмаса — модул бош саҳифаси ёки null). */
function targetFor(module, id, d) {
  switch (module) {
    case 'local_taxi': return C.target('order.local_taxi', { tripId: id });
    case 'marshrut': return C.target('marshrut.home', {});
    case 'intercity': return C.target('order.intercity', { bookingId: id });
    case 'supermarket': return C.target('order.supermarket', { orderId: id });
    case 'restaurants': return C.target('order.restaurant', { orderId: id });
    case 'business': return C.target('order.business', { orderId: id });
    case 'bread': return C.target('orders.all', {});
    case 'wholesale_market': return C.target('order.wholesale', { orderId: id });
    case 'logistics': return C.target('logistics.order', { orderId: id });
    case 'restaurant_booking': return d && d.restaurantId ? C.target('restaurant.page', { restaurantId: String(d.restaurantId) }) : null;
    case 'carpet_wash': return C.target('carpet.home', {});
    case 'milk': return C.target('milk.home', {});
    case 'car_insurance': return C.target('car_insurance.home', {});
    default: return null;
  }
}

/** Адаптерлар: ҳар бири → [{module, id, status, createdMs, amount, d}]. Сўровлар фақат мавжуд индекслар бўйича. */
function adapters(db, canon, aliases, sinceMs, nowMs) {
  const recent = (ms) => !ms || ms >= sinceMs;
  const take = (snap, fn) => snap.docs.map((s) => fn(s.id, s.data() || {})).filter(Boolean);
  const nine = canon.length === 12 ? canon.slice(3) : canon;
  const tripPhones = [...new Set([canon, nine])];
  const trips = async (taxiType, statuses, expiredStatus, module) => {
    const snaps = await Promise.all(tripPhones.map((p) => db.collection('trips')
      .where('userPhone', '==', p).where('taxiType', '==', taxiType).where('status', 'in', statuses)
      .limit(PER_COLLECTION).get()));
    const out = [];
    const seen = new Set();
    for (const snap of snaps) {
      for (const r of take(snap, (id, d) => {
        if (seen.has(id)) return null;
        seen.add(id);
        const exp = C.msOf(d.expiresAt);
        if (d.status === expiredStatus && exp && exp <= nowMs) return null; // илова _isExpiredTripData
        return { module, id, status: String(d.status), createdMs: C.msOf(d.createdAt), amount: null, d };
      })) out.push(r);
    }
    return out;
  };
  return {
    local_taxi: () => trips('local', ['searching', 'accepted'], 'searching', 'local_taxi'),
    marshrut: () => trips('marshrut', ['pending', 'accepted'], 'pending', 'marshrut'),
    intercity: async () => take(await db.collection('intercity_bookings')
      .where('userPhone', '==', canon).where('status', 'in', ['pending', 'confirmed'])
      .orderBy('createdAt', 'desc').limit(PER_COLLECTION).get(), (id, d) => ({
      module: 'intercity', id, status: String(d.status), createdMs: C.msOf(d.createdAt), amount: amountOf(d), d,
    })),
    orders: async () => take(await db.collection('orders')
      .where('userPhone', 'in', aliases).orderBy('createdAt', 'desc').limit(PER_COLLECTION).get(), (id, d) => {
      const c = classifyOrder(d);
      const ms = C.msOf(d.createdAt);
      return c && recent(ms) ? { module: c.module, id, status: c.status, createdMs: ms, amount: amountOf(d), d } : null;
    }),
    wholesale_market: async () => take(await db.collection('wholesale_orders')
      .where('buyerId', '==', canon).orderBy('createdAt', 'desc').limit(PER_COLLECTION).get(), (id, d) => {
      const ms = C.msOf(d.createdAt);
      return WS_ACTIVE.includes(String(d.status)) && recent(ms) ? { module: 'wholesale_market', id, status: String(d.status), createdMs: ms, amount: amountOf(d), d } : null;
    }),
    logistics: async () => take(await db.collection('logistics_orders')
      .where('ownerId', '==', canon).orderBy('createdAt', 'desc').limit(PER_COLLECTION).get(), (id, d) => {
      const ms = C.msOf(d.createdAt);
      return LOG_ACTIVE.includes(String(d.status)) && recent(ms) ? { module: 'logistics', id, status: String(d.status), createdMs: ms, amount: null, d } : null;
    }),
    demand_intent: async () => take(await db.collection('demands')
      .where('ownerId', '==', canon).where('status', 'in', DEMAND_ACTIVE)
      .orderBy('createdAt', 'desc').limit(PER_COLLECTION).get(), (id, d) => {
      const ms = C.msOf(d.createdAt);
      const exp = C.msOf(d.timeWindow && d.timeWindow.expiresAt);
      if (exp && exp <= nowMs) return null; // илова myDemands: муддати ўтгани кўрсатилмайди
      return recent(ms) ? { module: 'demand_intent', id, status: String(d.status), createdMs: ms, amount: null, d } : null;
    }),
    restaurant_booking: async () => take(await db.collection('restaurant_bookings')
      .where('userPhone', '==', canon).orderBy('startAt', 'desc').limit(PER_COLLECTION).get(), (id, d) => {
      const start = C.msOf(d.startAt);
      return BOOKING_ACTIVE.includes(String(d.status)) && (!start || start >= nowMs - 3 * 3600000)
        ? { module: 'restaurant_booking', id, status: String(d.status), createdMs: C.msOf(d.createdAt) || start, amount: null, d } : null;
    }),
    carpet_wash: async () => take(await db.collection('carpet_wash_orders')
      .where('customerPhone', '==', canon).orderBy('createdAt', 'desc').limit(PER_COLLECTION).get(), (id, d) => {
      const ms = C.msOf(d.createdAt);
      return !CLOSED.includes(String(d.status)) && recent(ms) ? { module: 'carpet_wash', id, status: 'processing', createdMs: ms, amount: null, d } : null;
    }),
    milk: async () => take(await db.collection('agro_pickup_orders')
      .where('customerPhone', '==', canon).orderBy('createdAt', 'desc').limit(PER_COLLECTION).get(), (id, d) => {
      const ms = C.msOf(d.createdAt);
      return d.productType === 'milk' && !CLOSED.includes(String(d.status)) && recent(ms)
        ? { module: 'milk', id, status: 'processing', createdMs: ms, amount: null, d } : null;
    }),
    car_insurance: async () => take(await db.collection('insurance_requests')
      .where('uid', '==', personKeyOf(canon)).limit(PER_COLLECTION).get(), (id, d) => {
      const ms = C.msOf(d.createdAt);
      return INSURANCE_ACTIVE.includes(String(d.status)) && recent(ms)
        ? { module: 'car_insurance', id, status: String(d.status), createdMs: ms, amount: Number.isInteger(d.price) ? d.price : null, d } : null;
    }),
  };
}

/** Модул фильтри → адаптер калитлари (`orders` коллекцияси 4 модулни қамрайди). */
const FILTER_SOURCES = Object.freeze({
  all: null,
  taxi: ['local_taxi', 'marshrut', 'intercity'],
  supermarket: ['orders'],
  restaurants: ['orders', 'restaurant_booking'],
  wholesale_market: ['wholesale_market'],
  logistics: ['logistics'],
  demand_intent: ['demand_intent'],
  other: ['orders', 'carpet_wash', 'milk', 'car_insurance'],
});

async function activeOrders(ctx, args) {
  const db = ctx.db;
  const canon = C.canonOf(ctx);
  const lang = C.langOf(ctx.lang);
  const nowMs = C.nowMsOf(ctx);
  if (canon.length < 9) return { data: { ok: false, reason: 'phone_required' } };
  const filter = Object.prototype.hasOwnProperty.call(FILTER_SOURCES, args && args.filter) ? args.filter : 'all';
  const all = adapters(db, canon, C.phoneAliases(canon), nowMs - WINDOW_DAYS * C.DAY_MS, nowMs);
  const keys = FILTER_SOURCES[filter] || Object.keys(all);
  const settled = await Promise.allSettled(keys.map((k) => all[k]()));
  let items = [];
  const failed = [];
  settled.forEach((r, i) => {
    if (r.status === 'fulfilled') items.push(...r.value);
    else failed.push(keys[i]);
  });
  if (failed.length) C.logOf(ctx, { action: 'tool', tool: 'my.orders_active', result: 'partial', errorCode: 'SOURCE_FAILED', sources: failed });
  items.sort((a, b) => b.createdMs - a.createdMs);
  items = items.slice(0, 8);
  const rows = items.map((it, i) => {
    const sv = (STATUS_VIEW[it.module] || {})[it.status] || ['st_processing', 'info'];
    const row = {
      id: `r${i + 1}`,
      title: t(lang, SERVICE_KEY[it.module] || 'svc_supermarket'),
      subtitle: t(lang, sv[0]),
      badge: sv[1],
    };
    if (Number.isInteger(it.amount)) row.amount = it.amount;
    const tg = targetFor(it.module, it.id, it.d);
    if (tg) row.target = tg;
    return row;
  });
  const data = {
    ok: true,
    count: items.length,
    partial: failed.length > 0,
    orders: items.map((it) => ({
      module: it.module === 'restaurant_booking' ? 'restaurants' : it.module,
      kind: it.module,
      id: it.id,
      status: it.status,
      createdDay: it.createdMs ? C.dayKeyOf(it.createdMs) : null,
      amount: Number.isInteger(it.amount) ? it.amount : null,
      currency: 'UZS',
    })),
  };
  // Шартнома валидатори: status — қаторли бўлиши шарт; бўш бўлса — «Буюртмаларим» очиш карточкаси.
  const card = rows.length
    ? { id: 'orders', type: 'status', module: null, title: t(lang, 'orders_title'), rows, target: C.target('orders.all', {}), state: 'new' }
    : { id: 'orders', type: 'open', module: null, title: t(lang, 'orders_none'), target: C.target('orders.all', {}), state: 'new' };
  C.logOf(ctx, { action: 'tool', tool: 'my.orders_active', result: 'ok', uidHash: C.uidHash(canon), count: items.length, filter });
  return { data, cards: [card] };
}

module.exports = [
  {
    id: 'my.orders_active',
    kind: 'read',
    level: 2,
    modules: [],
    stageMin: 'public',
    description: 'List the user\'s own ACTIVE orders/bookings across AVA services (taxi, intercity, supermarket, restaurants, wholesale, logistics, requests, insurance, carpet, milk) from the last 30 days, with status. Read-only. Use filter to narrow.',
    parameters: {
      type: 'object',
      additionalProperties: false,
      required: ['filter'],
      properties: {
        filter: { type: 'string', enum: Object.keys(FILTER_SOURCES), description: 'Which services to check; "all" by default.' },
      },
    },
    handler: activeOrders,
  },
];

// Тестлар учун (registry фақат массивни ўқийди).
Object.defineProperty(module.exports, '_test', {
  enumerable: false,
  value: { classifyOrder, amountOf, targetFor, STATUS_VIEW, SERVICE_KEY, FILTER_SOURCES, PER_COLLECTION },
});
