'use strict';
/**
 * AVA AI амал карточкалари (шартнома §4.2, L4 call) — эга 2026-12-15. СЕРВЕР ҲЕЧ НАРСА ЁЗМАЙДИ ВА ЧАҚИРМАЙДИ:
 * восита фақат шартларни қайта текширади ва `confirm` карточкасини қайтаради; «Тасдиқлайман»ни фойдаланувчи босади,
 * ИЛОВА мавжуд callable'ни ўз токени билан чақиради (callable барибир ўзи қайта текширади — бу ерда фақат олдиндан).
 *
 *   demand.prepare_create     → demand.create (createDemand, europe-west1) — майдонлар demand_input.schema.json дан
 *   sm.prepare_waitlist       → sm.waitlist (smWaitlistSubscribe) — таклиф ҳозир сотувда БЎЛМАСА
 *   realty.prepare_alert      → realty.alert (createRealtyAlert) — нуқта фақат фойдаланувчи берган ёки ЎЗ манзили
 *   sm.prepare_list_save      → sm.list_save (илова FirestoreSmListsStore)
 *   order.prepare_cancel      → order.cancel (customerCancelOrder) — фақат ЎЗ СМ буюртмаси ва `new` ҳолатида
 *   restaurant.prepare_cancel → restaurant.cancel (customerCancelRestaurantOrder) — фақат ЎЗИ ва `placed`
 *   intercity.prepare_cancel  → intercity.cancel (intercityCancelBooking) — фақат ЎЗИ ва pending|confirmed
 * Идемпотентлик майдони (clientRequestId / idempotencyKey) payload'га ЁЗИЛМАЙДИ — илова card.action.idemKey'дан қўяди.
 */

const sm = require('../../supermarket');
const realtyAlerts = require('../../realty_alerts');
const C = require('../domain/common');
const { t, fmtSum } = require('../domain/texts');

/** demand_input.schema.json (functions_demand/core/schemas, v1) — фақат ишлатиладиган майдонлар чегаралари (нусха, runtime'да юкланмайди). */
// rawText/description схемада ≤ 2000, лекин srv-core карточка валидатори payload матнини ≤ 200 белгида чеклайди (cards.js cleanJson) —
// узунроғи бутун карточкани ташлатарди, шунинг учун AI йўлида 200 (PROPOSED: валидатор чегарасини шу майдонлар учун кенгайтириш).
const DEMAND_LIMITS = Object.freeze({ titleMin: 3, titleMax: 120, rawTextMax: 200, descriptionMax: 200, qtyMax: 1000000, budgetMax: 10000000000 });
/** Иловада composer adapter'и бор модул (kDemandUiAdapters: service; logistics — ижрочи томони). Курьер — оферта/контакт керак, йўқ. */
const DEMAND_MODULES = Object.freeze(['service']);
const DEMAND_TIME_MODES = Object.freeze(['now', 'today']);
const REALTY_DEFAULT_MAX_ACTIVE = 3; // realty_alerts.js DEFAULT_MAX_ACTIVE_ALERTS (settings/app.realtyAlertMaxActive устун)
const LIST_NAME_MAX = 40;
// Рўйхат дўкони ≤ 100 қабул қилади, лекин srv-core валидатори payload массивини ≤ 30 да чеклайди (cards.js cleanJson).
const LIST_ITEMS_MAX = 30;
const ID_RE = /^[A-Za-z0-9_-]{1,128}$/;

function clean(o) {
  const out = {};
  for (const [k, v] of Object.entries(o)) if (v !== undefined && v !== null && v !== '') out[k] = v;
  return out;
}

function confirmCard(ctx, { id, module, title, subtitle, note, lines, action, target }) {
  return clean({
    id, type: 'confirm', module, title, subtitle, note, lines, action, target,
    expiresAt: C.nowMsOf(ctx) + C.ACTION_TTL_MS, state: 'new',
  });
}

// ══════════════════════ demand.create ══════════════════════

async function demandPrepare(ctx, args) {
  const lang = C.langOf(ctx.lang);
  const canon = C.canonOf(ctx);
  const a = args || {};
  const module = DEMAND_MODULES.includes(a.module) ? a.module : '';
  if (!module) return { data: { ok: false, reason: 'module_not_supported' } };
  const title = C.clip(a.title, DEMAND_LIMITS.titleMax);
  const rawText = C.clip(a.text, DEMAND_LIMITS.rawTextMax);
  if (title.length < DEMAND_LIMITS.titleMin || !rawText) return { data: { ok: false, reason: 'text_required' } };
  const u = await C.userDocOf(ctx.db, canon);
  const ud = (u && u.data) || {};
  const point = C.userPointOf(ud);
  // createDemand: users.regionId бўлмаса рад; илова composer'и манзил (GPS)сиз очилмайди (home_screen intent_need_address).
  if (!point || !String(ud.regionId || '').trim()) {
    return {
      data: { ok: false, reason: 'address_required' },
      // `intent` — ФОЙДАЛАНУВЧИНИНГ ЎЗ матни (илова уни қурилмадаги IntentRouter'дан ўтказади; категория id эмас).
      cards: [{ id: 'demand', type: 'open', module: 'demand_intent', title: t(lang, 'demand_title'), note: t(lang, 'demand_need_address'), target: C.target('demand.composer', { intent: C.clip(rawText, 80) }), state: 'new' }],
    };
  }
  const payload = clean({
    module,
    input: { type: 'text', rawText },
    title,
    description: C.clip(a.description, DEMAND_LIMITS.descriptionMax) || undefined,
    location: { lat: point.lat, lng: point.lng },
    timeWindow: DEMAND_TIME_MODES.includes(a.when) ? { mode: a.when } : undefined,
    budget: Number.isInteger(a.budget_max) && a.budget_max > 0 && a.budget_max <= DEMAND_LIMITS.budgetMax ? { max: a.budget_max, currency: 'UZS' } : undefined,
    quantity: Number.isInteger(a.quantity) && a.quantity >= 1 && a.quantity <= DEMAND_LIMITS.qtyMax ? a.quantity : undefined,
  });
  const lines = [];
  if (payload.budget) lines.push({ label: t(lang, 'budget_max'), value: t(lang, 'sum', { p: fmtSum(payload.budget.max) }), amount: payload.budget.max });
  C.logOf(ctx, { action: 'tool', tool: 'demand.prepare_create', result: 'ok', uidHash: C.uidHash(canon), module });
  return {
    // Моделга манзил/нуқта қайтарилмайди (С6).
    data: { ok: true, module, title, hasLocation: true, budgetMax: payload.budget ? payload.budget.max : null },
    cards: [confirmCard(ctx, {
      id: 'demand_create', module: 'demand_intent', title: t(lang, 'demand_title'), subtitle: title, note: C.clip(rawText, 200),
      lines: lines.length ? lines : undefined, action: C.action('demand.create', payload),
    })],
  };
}

// ══════════════════════ sm.waitlist ══════════════════════

async function waitlistPrepare(ctx, args) {
  const lang = C.langOf(ctx.lang);
  const productId = String((args && args.product_id) || '').trim();
  if (!sm.PRODUCT_ID_RE.test(productId)) return { data: { ok: false, reason: 'product_invalid' } };
  const snap = await ctx.db.collection('platform_products').doc(productId).get();
  const x = snap.exists ? (snap.data() || {}) : null;
  // smWaitlistSubscribe шартлари: бор, СМ гуруҳи, намуна эмас; сотувда (active + қолдиқ > 0) бўлса — ALREADY_AVAILABLE.
  if (!x || !x.smGroupId || x.smSample === true) return { data: { ok: false, reason: 'PRODUCT_NOT_FOUND' } };
  const stock = sm.toMilli(Number(x.stock));
  if (x.smStatus === 'active' && stock != null && stock > 0) {
    return {
      data: { ok: false, reason: 'ALREADY_AVAILABLE', groupId: String(x.smGroupId) },
      cards: [{ id: 'sm_avail', type: 'open', module: 'supermarket', title: t(lang, 'waitlist_available'), subtitle: C.clip(x.name, 60), target: C.target('supermarket.group', { groupId: String(x.smGroupId) }), state: 'new' }],
    };
  }
  return {
    data: { ok: true, productId, name: C.clip(x.name, 60) },
    cards: [confirmCard(ctx, {
      id: 'sm_waitlist', module: 'supermarket', title: t(lang, 'waitlist_title'), subtitle: C.clip(x.name, 60),
      action: C.action('sm.waitlist', { productId }),
    })],
  };
}

// ══════════════════════ realty.alert ══════════════════════

async function realtyPrepare(ctx, args) {
  const lang = C.langOf(ctx.lang);
  const canon = C.canonOf(ctx);
  const a = args || {};
  // Нуқта: фойдаланувчи ўзи берган координата ёки ЎЗ сақланган манзили — тахмин йўқ.
  let point = C.validLatLng(a.lat, a.lng) ? { lat: a.lat, lng: a.lng } : null;
  let fromProfile = false;
  if (!point) {
    const u = await C.userDocOf(ctx.db, canon);
    point = C.userPointOf(u && u.data);
    fromProfile = !!point;
  }
  if (!point) {
    return {
      data: { ok: false, reason: 'location_required' },
      cards: [{ id: 'realty', type: 'open', module: 'realty', title: t(lang, 'realty_title'), note: t(lang, 'realty_need_location'), target: C.target('realty.home', {}), state: 'new' }],
    };
  }
  const input = {
    deal: a.deal, lat: point.lat, lng: point.lng, radiusKm: a.radius_km,
    roomsMin: a.rooms_min, roomsMax: a.rooms_max, priceMax: a.price_max,
  };
  // Мавжуд соф текширувчи (createRealtyAlert билан бир хил).
  const parsed = realtyAlerts.parseAlertInput(input);
  if (parsed.reason) return { data: { ok: false, reason: parsed.reason, radiusOptionsKm: realtyAlerts.RADIUS_OPTIONS_KM } };
  // Чегара (createRealtyAlert.countActive): фаол + муддати ўтмаган; settings/app.realtyAlertMaxActive.
  const [appSnap, activeSnap] = await Promise.all([
    ctx.db.collection('settings').doc('app').get(),
    ctx.db.collection('realty_alerts').where('ownerId', '==', canon).where('status', '==', 'active').limit(50).get(),
  ]);
  const n = Number(((appSnap.exists ? appSnap.data() : {}) || {}).realtyAlertMaxActive);
  const maxActive = Number.isInteger(n) && n > 0 ? n : REALTY_DEFAULT_MAX_ACTIVE;
  const nowMs = C.nowMsOf(ctx);
  const active = activeSnap.docs.filter((d) => { const e = C.msOf((d.data() || {}).expiresAt); return !e || e > nowMs; }).length;
  if (active >= maxActive) return { data: { ok: false, reason: 'alert_limit_reached', limit: maxActive } };
  const v = parsed.value;
  const payload = clean({
    deal: v.deal, lat: v.centerLat, lng: v.centerLng, radiusKm: v.radiusKm,
    roomsMin: v.roomsMin, roomsMax: v.roomsMax, priceMax: v.priceMax,
  });
  const lines = [{ label: t(lang, v.deal === 'sale' ? 'realty_deal_sale' : 'realty_deal_rent'), value: t(lang, 'realty_radius', { n: v.radiusKm }) }];
  if (v.priceMax != null) lines.push({ label: t(lang, 'budget_max'), value: t(lang, 'sum', { p: fmtSum(v.priceMax) }), amount: v.priceMax });
  return {
    data: {
      ok: true, deal: v.deal, radiusKm: v.radiusKm, roomsMin: v.roomsMin, roomsMax: v.roomsMax, priceMax: v.priceMax,
      location: fromProfile ? 'saved_address' : 'user_given',
    },
    cards: [confirmCard(ctx, { id: 'realty_alert', module: 'realty', title: t(lang, 'realty_title'), lines, action: C.action('realty.alert', payload) })],
  };
}

// ══════════════════════ sm.list_save ══════════════════════

async function listPrepare(ctx, args) {
  const lang = C.langOf(ctx.lang);
  const a = args || {};
  const name = C.clip(a.name, LIST_NAME_MAX);
  const rawItems = Array.isArray(a.items) ? a.items : [];
  if (!name || !rawItems.length) return { data: { ok: false, reason: 'name_and_items_required' } };
  // Жимгина қисқартирилмайди — модел фойдаланувчига айтади (рўйхатни иловада тўлдириш мумкин).
  if (rawItems.length > LIST_ITEMS_MAX) return { data: { ok: false, reason: 'too_many_items', max: LIST_ITEMS_MAX } };
  const items = [];
  for (const it of rawItems) {
    const qMilli = sm.toMilli(typeof it.qty === 'number' ? it.qty : NaN);
    if (qMilli == null || qMilli <= 0) return { data: { ok: false, reason: 'qty_invalid' } };
    items.push({ groupId: String(it.group_id || '').trim(), varietyId: String(it.variety_id || '').trim(), offerId: String(it.offer_id || '').trim(), qty: qMilli / 1000 });
  }
  // Таклиф берилса — мавжудлиги ва гуруҳи серверда (гуруҳ таклифдан олинади); фақат гуруҳ — таксономияда бўлиши шарт.
  const offerIds = [...new Set(items.map((x) => x.offerId).filter(Boolean))];
  if (offerIds.some((id) => !sm.PRODUCT_ID_RE.test(id))) return { data: { ok: false, reason: 'offer_invalid' } };
  const offers = {};
  if (offerIds.length) {
    const snaps = await ctx.db.getAll(...offerIds.map((id) => ctx.db.collection('platform_products').doc(id)));
    snaps.forEach((s) => { offers[s.id] = s.exists ? (s.data() || {}) : null; });
  }
  let taxonomy = null;
  for (const x of items) {
    if (x.offerId) {
      const o = offers[x.offerId];
      if (!o || !o.smGroupId || o.smSample === true) return { data: { ok: false, reason: 'offer_not_found', offerId: x.offerId } };
      x.groupId = String(o.smGroupId);
      continue;
    }
    if (!ID_RE.test(x.groupId)) return { data: { ok: false, reason: 'group_invalid' } };
    if (!taxonomy) {
      const ts = await ctx.db.collection(sm.TAXONOMY_DOC[0]).doc(sm.TAXONOMY_DOC[1]).get();
      taxonomy = ts.exists ? (ts.data() || {}) : {};
    }
    if (!sm.findGroup(taxonomy, x.groupId)) return { data: { ok: false, reason: 'group_not_found', groupId: x.groupId } };
  }
  // Шартнома шакли (SmListItem.toMap): бўш ихтиёрий майдон ёзилмайди.
  const payloadItems = items.map((x) => clean({ groupId: x.groupId, varietyId: x.varietyId || undefined, offerId: x.offerId || undefined, qty: x.qty }));
  return {
    // ≤10 рўйхат чегараси — илова дўкони (FirestoreSmListsStore, Firebase Auth uid) — серверда санаб бўлмайди.
    data: { ok: true, name, items: payloadItems.length },
    cards: [confirmCard(ctx, {
      id: 'sm_list_save', module: 'supermarket', title: t(lang, 'list_title', { name }), subtitle: t(lang, 'list_items', { n: payloadItems.length }),
      action: C.action('sm.list_save', { name, items: payloadItems }),
    })],
  };
}

// ══════════════════════ бекор қилишлар ══════════════════════

/** customerCancelOrder шартлари (index.js:4486-4539) — СМ учун: эгаси, `new`, бекор қилинмаган, блокли fs эмас. */
function smCancelAllowed(od, canon) {
  if (!C.samePhone(od.userPhone || od.phone, canon)) return 'not_owner';
  if (String(od.type || '') !== 'platform' || String(od.subtype || '') !== 'supermarket') return 'not_supermarket';
  const status = String(od.status || '');
  const fs = String(od.fulfillmentStatus || '').toLowerCase();
  if (status === 'cancelled' || status === 'rejected' || fs === 'cancelled') return 'already_cancelled';
  if (status !== 'new') return 'SUPERMARKET_CANCEL_ONLY_NEW';
  if (['courier_picked', 'arrived', 'completed', 'in_delivery'].includes(fs)) return 'status_blocked';
  if (!['', 'pending', 'confirmed', 'ready'].includes(fs)) return 'status_blocked';
  return '';
}

async function orderCancelPrepare(ctx, args) {
  const lang = C.langOf(ctx.lang);
  const canon = C.canonOf(ctx);
  const orderId = String((args && args.order_id) || '').trim();
  if (!ID_RE.test(orderId)) return { data: { ok: false, reason: 'order_invalid' } };
  const snap = await ctx.db.collection('orders').doc(orderId).get();
  if (!snap.exists) return { data: { ok: false, reason: 'not_found' } };
  const od = snap.data() || {};
  const why = smCancelAllowed(od, canon);
  // Бегона буюртма ҳақида ҳеч нарса айтилмайди (мавжудлиги ҳам).
  if (why === 'not_owner') return { data: { ok: false, reason: 'not_found' } };
  if (why) return { data: { ok: false, reason: why } };
  const total = Number.isInteger(od.total) ? od.total : null;
  return {
    data: { ok: true, orderId, module: 'supermarket', status: 'new', amount: total },
    cards: [confirmCard(ctx, {
      id: 'order_cancel', module: 'supermarket', title: t(lang, 'cancel_title'), subtitle: t(lang, 'svc_supermarket'),
      lines: Number.isInteger(total) ? [{ label: t(lang, 'line_goods'), value: t(lang, 'sum', { p: fmtSum(total) }), amount: total }] : undefined,
      target: C.target('order.supermarket', { orderId }),
      action: C.action('order.cancel', { orderId, reason: 'ai_user' }),
    })],
  };
}

async function restaurantCancelPrepare(ctx, args) {
  const lang = C.langOf(ctx.lang);
  const canon = C.canonOf(ctx);
  const orderId = String((args && args.order_id) || '').trim();
  if (!ID_RE.test(orderId)) return { data: { ok: false, reason: 'order_invalid' } };
  const snap = await ctx.db.collection('orders').doc(orderId).get();
  const od = snap.exists ? (snap.data() || {}) : null;
  // customerCancelRestaurantOrder: эгаси (канон userPhone) ва ФАҚАТ `placed`.
  if (!od || String(od.type || '') !== 'restaurant' || !C.samePhone(od.userPhone, canon)) return { data: { ok: false, reason: 'not_found' } };
  if (od.restaurantStatus !== 'placed') return { data: { ok: false, reason: 'CANCEL_NOT_ALLOWED', status: String(od.restaurantStatus || '') } };
  return {
    data: { ok: true, orderId, module: 'restaurants', status: 'placed' },
    cards: [confirmCard(ctx, {
      id: 'rest_cancel', module: 'restaurants', title: t(lang, 'cancel_title'), subtitle: C.clip(od.restaurantName, 60) || t(lang, 'svc_restaurant'),
      target: C.target('order.restaurant', { orderId }),
      // Сабаб матни ресторанга хом кўринади (rejectReason, эски илова) — шунинг учун юборилмайди.
      action: C.action('restaurant.cancel', { orderId }),
    })],
  };
}

async function intercityCancelPrepare(ctx, args) {
  const lang = C.langOf(ctx.lang);
  const canon = C.canonOf(ctx);
  const bookingId = String((args && args.booking_id) || '').trim();
  if (!ID_RE.test(bookingId)) return { data: { ok: false, reason: 'booking_invalid' } };
  const snap = await ctx.db.collection('intercity_bookings').doc(bookingId).get();
  const b = snap.exists ? (snap.data() || {}) : null;
  // intercityCancelBooking: йўловчи (userPhone) ва ҳолат pending|confirmed.
  if (!b || !C.samePhone(b.userPhone, canon)) return { data: { ok: false, reason: 'not_found' } };
  const status = String(b.status || '');
  if (status !== 'pending' && status !== 'confirmed') return { data: { ok: false, reason: 'not_active', status } };
  const route = [C.clip(b.fromCity, 40), C.clip(b.toCity, 40)].filter(Boolean).join(' → ');
  return {
    data: { ok: true, bookingId, status, route: route || null },
    cards: [confirmCard(ctx, {
      id: 'ic_cancel', module: 'intercity', title: t(lang, 'cancel_booking_title'), subtitle: route || t(lang, 'svc_intercity'),
      target: C.target('order.intercity', { bookingId }),
      // Йўловчи бекори сабаби серверда 'passenger' (intercityCancelCause); эркин матн юборилмайди.
      action: C.action('intercity.cancel', { bookingId }),
    })],
  };
}

// ══════════════════════ таърифлар ══════════════════════

const NS = { type: ['string', 'null'] };
const NI = { type: ['integer', 'null'] };
const NN = { type: ['number', 'null'] };

module.exports = [
  {
    id: 'demand.prepare_create',
    kind: 'prepare', level: 4, modules: ['demand_intent'], stageMin: 'public',
    description: 'Prepare a service request ("I need a plumber tomorrow") that providers will answer. Returns a confirm card; nothing is sent until the user taps confirm. Needs the user\'s saved address.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['module', 'title', 'text', 'description', 'when', 'budget_max', 'quantity'],
      properties: {
        module: { type: 'string', enum: [...DEMAND_MODULES] },
        title: { type: 'string', description: 'Short title 3-120 chars in the user\'s words.' },
        text: { type: 'string', description: 'The user\'s request text.' },
        description: { ...NS, description: 'Extra details or null.' },
        when: { type: ['string', 'null'], enum: ['now', 'today', null] },
        budget_max: { ...NI, description: 'User-stated maximum budget in UZS, or null. Never invent.' },
        quantity: { ...NI },
      },
    },
    handler: demandPrepare,
  },
  {
    id: 'sm.prepare_waitlist',
    kind: 'prepare', level: 4, modules: ['supermarket'], stageMin: 'public',
    description: 'Offer to notify the user when an out-of-stock supermarket product is back (by productId from sm.search). Returns a confirm card.',
    parameters: { type: 'object', additionalProperties: false, required: ['product_id'], properties: { product_id: { type: 'string' } } },
    handler: waitlistPrepare,
  },
  {
    id: 'realty.prepare_alert',
    kind: 'prepare', level: 4, modules: ['realty'], stageMin: 'public',
    description: 'Prepare a notification for new housing listings (sale or rent) around the user\'s saved address (or coordinates the user gave). Radius must be 1, 3, 5 or 10 km. Returns a confirm card.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['deal', 'radius_km', 'rooms_min', 'rooms_max', 'price_max', 'lat', 'lng'],
      properties: {
        deal: { type: 'string', enum: ['sale', 'rent'] },
        radius_km: { type: 'integer', enum: [...realtyAlerts.RADIUS_OPTIONS_KM] },
        rooms_min: { ...NI }, rooms_max: { ...NI },
        price_max: { ...NI, description: 'User-stated maximum price in UZS or null.' },
        lat: { ...NN, description: 'Only if the user gave coordinates; otherwise null.' },
        lng: { ...NN },
      },
    },
    handler: realtyPrepare,
  },
  {
    id: 'sm.prepare_list_save',
    kind: 'prepare', level: 4, modules: ['supermarket'], stageMin: 'public',
    description: 'Prepare saving a supermarket shopping list (name + items with offer_id or group_id and qty). Returns a confirm card; the app saves it.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['name', 'items'],
      properties: {
        name: { type: 'string' },
        items: {
          type: 'array',
          items: {
            type: 'object', additionalProperties: false, required: ['group_id', 'variety_id', 'offer_id', 'qty'],
            properties: { group_id: NS, variety_id: NS, offer_id: NS, qty: { type: 'number' } },
          },
        },
      },
    },
    handler: listPrepare,
  },
  {
    id: 'order.prepare_cancel',
    kind: 'prepare', level: 4, modules: ['supermarket'], stageMin: 'public',
    description: 'Prepare cancelling the user\'s own AVA Supermarket order (only while it is still new). Returns a confirm card.',
    parameters: { type: 'object', additionalProperties: false, required: ['order_id'], properties: { order_id: { type: 'string' } } },
    handler: orderCancelPrepare,
  },
  {
    id: 'restaurant.prepare_cancel',
    kind: 'prepare', level: 4, modules: ['restaurants'], stageMin: 'public',
    description: 'Prepare cancelling the user\'s own restaurant order (only before the restaurant accepted it). Returns a confirm card.',
    parameters: { type: 'object', additionalProperties: false, required: ['order_id'], properties: { order_id: { type: 'string' } } },
    handler: restaurantCancelPrepare,
  },
  {
    id: 'intercity.prepare_cancel',
    kind: 'prepare', level: 4, modules: ['intercity'], stageMin: 'public',
    description: 'Prepare cancelling the user\'s own active intercity taxi booking. Returns a confirm card.',
    parameters: { type: 'object', additionalProperties: false, required: ['booking_id'], properties: { booking_id: { type: 'string' } } },
    handler: intercityCancelPrepare,
  },
];

Object.defineProperty(module.exports, '_test', {
  enumerable: false,
  value: { smCancelAllowed, DEMAND_LIMITS, DEMAND_MODULES },
});
