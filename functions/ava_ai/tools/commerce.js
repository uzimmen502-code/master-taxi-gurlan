'use strict';
/**
 * AVA AI савдо воситалари (эга 2026-12-15, С1–С10 / Қ1–Қ24). ҲАММАСИ ФАҚАТ ЎҚИШ — серверда ҳеч нарса ёзилмайди.
 * Пул қадами — МАВЖУД checkout экранларида (prefill, L3): sm.checkout · restaurant.checkout · wholesale.checkout ·
 * holiday.checkout; intercity.book — L4 (мавжуд intercityCreateBooking, илова ўз токени билан).
 * Нархлар фақат сервер маълумотидан (бутун сўм); модел нарх ҳисобламайди ва ёзмайди.
 *
 *   sm.search            — platform_products (smStatus, searchTokens) индекси; нарх = placeSupermarketOrder функциялари
 *   price.compare        — price_search.js (tv_shop_items + wholesale; ЭСКИ assistantPriceSearch ЖАВОБИ ЎЗГАРМАЙДИ)
 *                          + СМ манбаси ФАҚАТ шу AI воситасида
 *   holiday.basket_build — holiday.buildHolidayBasketCore (callable билан ягона ядро)
 *   restaurant.find      — restaurant_dish_index (sections, geo4) индекси + menu_items қайта ўқиш (нарх менюдан)
 *   intercity.drivers    — intercity_drivers (isActive, scheduleDate) — иловадаги йўловчи қидируви билан бир хил сўров
 *   wholesale.find       — wholesale_products (status + searchTokens array-contains-any) — price_search билан бир хил
 */

const sm = require('../../supermarket');
const smOffers = require('../domain/sm_offers');
const C = require('../domain/common');
const { t, fmtSum } = require('../domain/texts');
const priceSearchLib = require('../../price_search');
const platformPricing = require('../../platform_pricing');
const { packIdsOf } = require('../../product_promo');
const holiday = require('../../holiday');
const restaurantOrders = require('../../restaurant_orders');
const qtyTiers = require('../../restaurant_qty_tiers');
const preorder = require('../../restaurant_preorder');
const { neighborCells, haversineKm } = require('../../realty_alerts');
const searchText = require('../../market_search_tokens');
const { ASSISTANT_DEFAULTS, tashkentDayKey } = require('../../assistant_chat');

const NEARBY_KM = 20; // иловадаги RestaurantsRepository.nearbyRadiusKm
const DISH_FETCH = 150;
const IC_FETCH = 60;
const WS_FETCH = 30;
const WS_MAX_QTY = 1000000; // functions_demand wholesale_stock MAX_QTY

/** Бўш (undefined/null/'') майдонларни олиб ташлаш — карточка шартномаси ихтиёрий майдонлари. */
function clean(o) {
  const out = {};
  for (const [k, v] of Object.entries(o)) if (v !== undefined && v !== null && v !== '') out[k] = v;
  return out;
}

const unitLabelOf = (unit, lang) => ((sm.UNIT_LABELS[sm.UNITS.includes(unit) ? unit : 'piece'] || {})[lang]) || '';
const qtyText = (milli) => String(sm.fromMilli(milli));

// ══════════════════════ sm.search ══════════════════════

function smOfferRow(lang, o, i) {
  return clean({
    id: `r${i + 1}`,
    title: C.clip(o.d.name || o.id, 60),
    subtitle: C.clip(o.d.packLabel || '', 60),
    value: t(lang, 'per_unit', { p: fmtSum(o.buyerPrice), u: unitLabelOf(o.d.unit, lang) }),
    amount: o.buyerPrice,
    badge: i === 0 ? 'best' : undefined,
    target: C.target('supermarket.group', { groupId: String(o.d.smGroupId) }),
  });
}

/**
 * Энг арзон таклиф учун checkout ҳисоби (placeSupermarketOrder функциялари). → {lines, total, action, data} | {note}.
 */
function smCheckoutFor(lang, r, best, qty) {
  const qMilli = smOffers.qtyMilliFor(best.d, qty);
  const stockMilli = sm.toMilli(Number(best.d.stock));
  if (stockMilli == null || qMilli > stockMilli) return { note: t(lang, 'sm_stock_low') };
  const q = smOffers.quoteLines(r.pc, [{ productId: best.id, qMilli }], { [best.id]: best.d });
  if (!q.ok) return { note: '', code: q.code };
  const unit = unitLabelOf(best.d.unit, lang);
  const lines = [
    { label: `${t(lang, 'line_goods')} · ${qtyText(qMilli)} ${unit}`.trim(), value: t(lang, 'sum', { p: fmtSum(q.goods) }), amount: q.goods },
    { label: t(lang, 'line_delivery'), value: t(lang, 'sum', { p: fmtSum(q.fee) }), amount: q.fee },
  ];
  if (q.extras > 0) lines.push({ label: t(lang, 'line_hold'), value: t(lang, 'sum', { p: fmtSum(q.extras) }), amount: q.extras });
  return {
    lines,
    total: q.hold,
    weighed: best.d.weighed === true,
    action: C.action('sm.checkout', { items: [{ productId: best.id, qtyMilli: qMilli }], origin: 'ai' }, q.hold),
    data: { productId: best.id, qty: sm.fromMilli(qMilli), goods: q.goods, deliveryFee: q.fee, weighHold: q.extras, total: q.hold },
  };
}

async function smSearch(ctx, args) {
  const lang = C.langOf(ctx.lang);
  const canon = C.canonOf(ctx);
  const query = C.clip(args && args.query, 100);
  const u = await C.userDocOf(ctx.db, canon);
  const districtId = C.districtOf(ctx, u && u.data);
  if (!districtId) {
    return { data: { ok: false, reason: 'district_required' }, cards: [{ id: 'sm', type: 'open', module: 'supermarket', title: t(lang, 'svc_supermarket'), target: C.target('supermarket.home', {}), expiresAt: C.nowMsOf(ctx) + C.QUOTE_TTL_MS, state: 'new' }] };
  }
  const r = await smOffers.searchSmOffers(ctx, { query, districtId, limit: 8 });
  if (!r.ok) return { data: { ok: false, reason: r.reason } };
  C.logOf(ctx, { action: 'tool', tool: 'sm.search', result: 'ok', uidHash: C.uidHash(canon), found: r.offers.length, partial: r.partial });
  if (!r.offers.length) {
    return {
      data: { ok: true, query, results: [], currency: 'UZS' },
      cards: [{ id: 'sm', type: 'open', module: 'supermarket', title: t(lang, 'nothing_found'), target: C.target('supermarket.home', {}), expiresAt: C.nowMsOf(ctx) + C.QUOTE_TTL_MS, state: 'new' }],
    };
  }
  const nowMs = C.nowMsOf(ctx);
  const co = smCheckoutFor(lang, r, r.offers[0], args && args.qty);
  const notes = [];
  if (co.weighed) notes.push(t(lang, 'sm_weighed'));
  if (co.note) notes.push(co.note);
  const card = clean({
    id: 'sm_search',
    type: 'compare',
    module: 'supermarket',
    title: t(lang, 'sm_title', { q: query }),
    subtitle: r.partial ? t(lang, 'sm_partial') : undefined,
    note: notes.join(' ') || undefined,
    rows: C.capRows(r.offers.map((o, i) => smOfferRow(lang, o, i))),
    lines: co.lines,
    total: Number.isInteger(co.total) ? { amount: co.total, currency: 'UZS' } : undefined,
    action: co.action,
    expiresAt: nowMs + C.QUOTE_TTL_MS,
    state: 'new',
  });
  return {
    data: {
      ok: true,
      query,
      partial: r.partial,
      currency: 'UZS',
      results: r.offers.map((o) => ({
        productId: o.id, groupId: String(o.d.smGroupId), name: C.clip(o.d.name || o.id, 60), price: o.buyerPrice,
        unit: sm.UNITS.includes(o.d.unit) ? o.d.unit : 'piece', packLabel: C.clip(o.d.packLabel || '', 40) || null, weighed: o.d.weighed === true,
      })),
      checkout: co.data || null,
    },
    cards: [card],
  };
}

// ══════════════════════ price.compare ══════════════════════

/**
 * «Нарх қидириш» ҳуқуқи — ЭСКИ assistantPriceSearch қоидаси билан бир хил (босқич + Plus + кунлик чегара), FAIL-CLOSED.
 * Ҳисоблагич бу ерда ОШИРИЛМАЙДИ (агент сервер номидан ёзмайди) — PROPOSED, ҳисоботда.
 * → 'ok' | 'stage_off' | 'plus_required' | 'limit'.
 */
async function priceSearchAccess(ctx, canon, userData) {
  const D = ASSISTANT_DEFAULTS;
  const snap = await ctx.db.collection('settings').doc('assistant').get();
  const raw = snap.exists ? (snap.data() || {}) : {};
  if (raw.enabled === false) return 'stage_off';
  const st = String(raw.priceSearchStage || '').trim().toLowerCase();
  const stage = ['off', 'internal', 'public'].includes(st) ? st : D.priceSearchStage;
  const free = new Set([...D.freeProPhones, ...(Array.isArray(raw.freeProPhones) ? raw.freeProPhones.map((p) => C.digits(p)) : [])]);
  const testers = new Set(Array.isArray(raw.priceSearchTesterIds) ? raw.priceSearchTesterIds.map((p) => C.canonOf({ phone: p })) : []);
  const stageOk = stage === 'public' || (stage === 'internal' && (testers.has(canon) || free.has(canon)));
  if (!stageOk) return 'stage_off';
  const nowMs = C.nowMsOf(ctx);
  const pro = free.has(canon) || C.msOf(userData && userData.assistantPaidUntil) > nowMs;
  if (!pro) return 'plus_required';
  const limit = Number.isInteger(raw.priceSearchDailyLimit) && raw.priceSearchDailyLimit >= 0 ? raw.priceSearchDailyLimit : D.priceSearchDailyLimit;
  const usage = await ctx.db.collection('users').doc(canon).collection('assistant_usage').doc(tashkentDayKey(nowMs)).get();
  const used = Number((usage.exists ? usage.data() : {}).priceSearches) || 0;
  return used >= limit ? 'limit' : 'ok';
}

async function priceCompare(ctx, args) {
  const lang = C.langOf(ctx.lang);
  const canon = C.canonOf(ctx);
  const nowMs = C.nowMsOf(ctx);
  const query = C.clip(args && args.query, priceSearchLib.MAX_QUERY_CHARS);
  if (query.length < 2) return { data: { ok: false, reason: 'query_too_short' } };
  const u = await C.userDocOf(ctx.db, canon);
  const userData = (u && u.data) || {};
  const districtId = C.districtOf(ctx, userData);
  const [smOpen, retailOpen, wsOpen] = await Promise.all([
    C.aiModuleOpen(ctx, 'supermarket'), C.aiModuleOpen(ctx, 'tv_market'), C.aiModuleOpen(ctx, 'wholesale_market'),
  ]);
  const results = [];
  // ── СМ (фақат шу AI воситасида; эски нарх қидируви экрани СМ таклифини оча олмайди) ──
  if (smOpen && districtId) {
    const r = await smOffers.searchSmOffers(ctx, { query, districtId, limit: 4 });
    for (const o of (r.ok ? r.offers : [])) {
      const qMilli = smOffers.qtyMilliFor(o.d, null);
      const q = smOffers.quoteLines(r.pc, [{ productId: o.id, qMilli }], { [o.id]: o.d });
      if (!q.ok) continue;
      results.push({
        source: 'supermarket', id: o.id, title: C.clip(o.d.name || o.id, 60), goods: q.goods, deliveryFee: q.fee,
        total: q.goods + q.fee, approx: o.d.weighed === true, unit: unitLabelOf(o.d.unit, lang), qty: qtyText(qMilli),
        target: C.target('supermarket.group', { groupId: String(o.d.smGroupId) }),
      });
    }
  }
  // ── Бозор + Улгуржи (мавжуд price_search.js, ўзгартирилмаган) ──
  let marketSources = 'closed';
  if (retailOpen || wsOpen) {
    marketSources = await priceSearchAccess(ctx, canon, userData);
    if (marketSources === 'ok') {
      const point = C.userPointOf(userData);
      try {
        const res = await priceSearchLib.createPriceSearch({ db: ctx.db, now: () => new Date(nowMs) }).search({
          query,
          buyer: { districtId, lat: point ? point.lat : null, lng: point ? point.lng : null },
          fetchLimit: 30,
          resultLimit: 8,
        });
        for (const o of res.offers) {
          const retail = o.kind === priceSearchLib.RETAIL;
          if ((retail && !retailOpen) || (!retail && !wsOpen)) continue;
          results.push({
            source: retail ? 'market' : 'wholesale', id: o.id, title: C.clip(o.title, 60), goods: o.goodsTotal,
            deliveryFee: o.delivery.fee, total: o.total, approx: !!o.totalFrom || !!o.priceFrom,
            unit: retail ? '' : C.clip(o.unit || '', 20), qty: String(o.qty), moq: o.moq || null,
            target: retail ? C.target('shop.item', { itemId: o.id }) : C.target('wholesale.home', {}),
          });
        }
      } catch (e) {
        marketSources = e && e.reason === 'location_required' ? 'location_required' : 'error';
        if (marketSources === 'error') C.logOf(ctx, { action: 'tool', tool: 'price.compare', result: 'error', errorCode: 'PRICE_SEARCH_FAILED' });
      }
    }
  }
  // Тартиб: жами маълумлари (ўсиш), кейин етказиш номаълумлари (товар суммаси бўйича).
  results.sort((a, b) => {
    const ah = Number.isInteger(a.total); const bh = Number.isInteger(b.total);
    if (ah !== bh) return ah ? -1 : 1;
    return (ah ? a.total - b.total : a.goods - b.goods) || a.id.localeCompare(b.id);
  });
  const shown = results.slice(0, 8);
  const bestIdx = shown.findIndex((x) => Number.isInteger(x.total));
  const rows = shown.map((x, i) => {
    const amount = Number.isInteger(x.total) ? x.total : x.goods;
    const priced = t(lang, x.approx ? 'sum_from' : 'sum', { p: fmtSum(amount) });
    const sub = x.source === 'supermarket' ? t(lang, 'price_src_sm')
      : (x.source === 'market' ? t(lang, 'price_src_retail') : t(lang, 'price_src_wholesale', { moq: x.moq || x.qty, u: x.unit }));
    return clean({
      id: `r${i + 1}`,
      title: x.title,
      subtitle: sub,
      value: `${priced} · ${t(lang, Number.isInteger(x.total) ? 'price_with_delivery' : 'price_delivery_unknown')}`,
      amount,
      badge: i === bestIdx ? 'best' : (Number.isInteger(x.total) ? undefined : 'gray'),
      target: x.target,
    });
  });
  C.logOf(ctx, { action: 'tool', tool: 'price.compare', result: 'ok', uidHash: C.uidHash(canon), found: results.length, marketSources });
  const card = clean({
    id: 'price_compare',
    type: 'compare',
    module: 'chatgpt',
    title: t(lang, rows.length ? 'price_title' : 'nothing_found', { q: query }),
    note: rows.length ? t(lang, 'price_note') : undefined,
    rows,
    expiresAt: nowMs + C.QUOTE_TTL_MS,
    state: 'new',
  });
  return {
    data: {
      ok: true,
      query,
      currency: 'UZS',
      marketSources,
      results: shown.map((x) => ({
        source: x.source, id: x.id, title: x.title, goods: x.goods,
        deliveryFee: Number.isInteger(x.deliveryFee) ? x.deliveryFee : null,
        total: Number.isInteger(x.total) ? x.total : null, approx: x.approx,
      })),
    },
    cards: rows.length ? [card] : [],
  };
}

// ══════════════════════ holiday.basket_build ══════════════════════

const namesIn = (names, lang) => (names && typeof names === 'object' ? C.clip(names[lang] || names.uz_Cyrl || '', 60) : '');

async function holidayList(ctx, occasionId) {
  const lang = C.langOf(ctx.lang);
  const db = ctx.db;
  const canon = C.canonOf(ctx);
  const nowMs = C.nowMsOf(ctx);
  const [stSnap, occSnap, u] = await Promise.all([
    db.collection(sm.SETTINGS_DOC[0]).doc(sm.SETTINGS_DOC[1]).get(), db.collection(holiday.OCCASIONS).get(), C.userDocOf(db, canon),
  ]);
  const settings = stSnap.exists ? (stSnap.data() || {}) : null;
  const role = String((u && u.data.role) || 'user');
  const smOpen = (await sm.supermarketGate(db, { uid: canon, districtId: String((u && u.data.districtId) || ''), requireDistrict: false, nowMs, role })).allowed;
  const occasions = occSnap.docs.map((d) => d.data() || {})
    .filter((o) => holiday.occasionVisibleFor(o, settings, canon, role, smOpen) && (!occasionId || o.id === occasionId))
    .sort((a, b) => ((a.order || 0) - (b.order || 0)) || String(a.id).localeCompare(String(b.id)))
    .slice(0, 30);
  const byId = Object.fromEntries(occasions.map((o) => [o.id, o]));
  const baskets = [];
  if (occasions.length) {
    const s = await db.collection(holiday.BASKETS).where('occasionId', 'in', occasions.map((o) => o.id)).where('active', '==', true).get();
    s.docs.forEach((d) => { const b = d.data() || {}; if (byId[b.occasionId]) baskets.push(b); });
  }
  baskets.sort((a, b) => (occasions.indexOf(byId[a.occasionId]) - occasions.indexOf(byId[b.occasionId]))
    || (holiday.TIERS.indexOf(a.tier) - holiday.TIERS.indexOf(b.tier)));
  const rows = C.capRows(baskets.map((b, i) => clean({
    id: `r${i + 1}`,
    title: [namesIn(byId[b.occasionId].names, lang), namesIn(b.names, lang)].filter(Boolean).join(' · '),
    subtitle: Number.isInteger(b.baseGuests) ? t(lang, 'holiday_guests', { n: b.baseGuests }) : undefined,
    target: C.target('holiday.basket', { occasionId: b.occasionId }),
  })));
  return {
    data: {
      ok: true,
      baskets: baskets.slice(0, 12).map((b) => ({
        basketId: b.id, occasionId: b.occasionId, occasion: namesIn(byId[b.occasionId].names, lang), name: namesIn(b.names, lang),
        tier: b.tier, baseGuests: Number.isInteger(b.baseGuests) ? b.baseGuests : null,
      })),
    },
    cards: rows.length ? [{ id: 'holiday_list', type: 'compare', module: 'supermarket', title: t(lang, 'holiday_list_title'), rows, expiresAt: nowMs + C.QUOTE_TTL_MS, state: 'new' }] : [],
  };
}

async function holidayBuild(ctx, args) {
  const lang = C.langOf(ctx.lang);
  const canon = C.canonOf(ctx);
  const a = args || {};
  if (!a.basket_id) return holidayList(ctx, typeof a.occasion_id === 'string' ? a.occasion_id.trim() : '');
  const r = await holiday.buildHolidayBasketCore(ctx.db, {
    uid: canon, basketId: a.basket_id, guests: a.guests == null ? null : a.guests, budget: a.budget == null ? null : a.budget, nowMs: C.nowMsOf(ctx),
  });
  if (r.error) return { data: { ok: false, reason: r.error.code } };
  const res = r.result;
  const bSnap = await ctx.db.collection(holiday.BASKETS).doc(res.basketId).get();
  const bName = namesIn((bSnap.data() || {}).names, lang) || t(lang, 'holiday_title');
  const lines = res.lines.slice(0, 6).map((l) => ({
    label: C.clip(l.name, 60),
    value: `${l.qty} ${unitLabelOf(l.unit, lang)} · ${t(lang, 'sum', { p: fmtSum(l.total) })}`,
    amount: l.total,
  }));
  lines.push({ label: t(lang, 'line_delivery'), value: t(lang, 'sum', { p: fmtSum(res.fee) }), amount: res.fee });
  const notes = [];
  if (res.changes.length) notes.push(t(lang, 'holiday_changes', { n: res.changes.length }));
  if (res.budget != null && !res.withinBudget) notes.push(t(lang, 'holiday_budget_over'));
  const payload = clean({ basketId: res.basketId, guests: a.guests == null ? undefined : res.guests, budget: res.budget == null ? undefined : res.budget });
  C.logOf(ctx, { action: 'tool', tool: 'holiday.basket_build', result: 'ok', uidHash: C.uidHash(canon), basketId: res.basketId, lines: res.lines.length });
  return {
    data: {
      ok: true, basketId: res.basketId, occasionId: res.occasionId, guests: res.guests, goods: res.goods, deliveryFee: res.fee,
      total: res.total, currency: 'UZS', items: res.lines.length, changes: res.changes.length,
      ...(res.budget != null ? { budget: res.budget, withinBudget: res.withinBudget } : {}),
    },
    cards: [clean({
      id: 'holiday_basket',
      // confirm — фақат амал бўлса (валидатор: CONFIRM_NEEDS_ACTION); сават бўш — саватча экранини очиш.
      type: res.lines.length ? 'confirm' : 'open',
      module: 'supermarket',
      title: bName,
      subtitle: t(lang, 'holiday_guests', { n: res.guests }),
      note: notes.join(' ') || undefined,
      lines,
      total: { amount: res.total, currency: 'UZS' },
      target: C.target('holiday.basket', { occasionId: res.occasionId }),
      action: res.lines.length ? C.action('holiday.checkout', payload, res.total) : undefined,
      expiresAt: C.nowMsOf(ctx) + C.QUOTE_TTL_MS,
      state: 'new',
    })],
  };
}

// ══════════════════════ restaurant.find ══════════════════════

const foldLatin = (s) => searchText.toLatin(String(s == null ? '' : s));

/** Сўров сўзлари (лотин шакли) — номда қисм сифатида бўлса мос. */
function textWords(text) {
  return priceSearchLib.parseQuery(text).words.map((vs) => searchText.toLatin(vs[0]));
}
const matchesAll = (words, hay) => words.length > 0 && words.every((w) => hay.includes(w));

function openNowOf(d, nowMs) {
  const paused = C.msOf(d.pausedUntil) > nowMs;
  const stopped = C.msOf(d.stopUntil) > nowMs;
  return !paused && !stopped && restaurantOrders.isOpenAt(d.openingHours, new Date(nowMs));
}

/**
 * Танланган ресторан учун checkout prefill: ресторан ва таомлар ҚАЙТА ўқилади, нарх — менюдан (placeRestaurantOrder
 * текширувлари: approved, намуна эмас, ўз ресторани эмас, ҳозир очиқ/пауза йўқ, таом мавжуд/тўхтатилмаган, нарх бутун,
 * миқдор чегараси, миқдор поғонаси). Минимал буюртма — изоҳ. Етказиш — checkout'да (манзил керак).
 */
async function restaurantCheckout(ctx, restaurantId, wanted, lang) {
  const db = ctx.db;
  const nowMs = C.nowMsOf(ctx);
  const rRef = db.collection(restaurantOrders.RESTAURANTS).doc(restaurantId);
  const rSnap = await rRef.get();
  if (!rSnap.exists) return { reason: 'RESTAURANT_NOT_FOUND' };
  const r = rSnap.data() || {};
  if (r.status !== 'approved') return { reason: 'RESTAURANT_NOT_APPROVED' };
  if (r.isDemo === true) return { reason: 'RESTAURANT_DEMO' };
  if (C.samePhone(r.ownerUid, C.canonOf(ctx))) return { reason: 'OWN_RESTAURANT' };
  if (C.msOf(r.pausedUntil) > nowMs || !restaurantOrders.isOpenAt(r.openingHours, new Date(nowMs))) return { reason: 'RESTAURANT_CLOSED' };
  const ids = [...wanted.keys()];
  const snaps = await db.getAll(...ids.map((id) => rRef.collection(restaurantOrders.MENU_ITEMS).doc(id)));
  // placeRestaurantOrder: intOr(r.maxQtyPerItem, DEFAULT_MAX_QTY 50, 1, MAX_QTY_CEILING 500) — чегарадан ташқари → 50.
  const mq = Number(r.maxQtyPerItem);
  const maxQty = r.maxQtyPerItem == null || r.maxQtyPerItem === '' || !Number.isInteger(mq) || mq < 1 || mq > 500 ? 50 : mq;
  const lines = [];
  const items = [];
  let itemsTotal = 0;
  for (const s of snaps) {
    if (!s.exists) return { reason: 'MENU_ITEM_NOT_FOUND' };
    const m = s.data() || {};
    if (m.available === false || C.msOf(m.stopUntil) > nowMs) return { reason: 'MENU_ITEM_UNAVAILABLE' };
    // Ҳозирги (олдиндан эмас) буюртма учун таом шарти — мавжуд restaurant_preorder.dishPreorderProblem (placeRestaurantOrder).
    const pre = preorder.dishPreorderProblem(m, nowMs, null);
    if (pre) return { reason: pre.code };
    const price = typeof m.price === 'number' ? m.price : NaN;
    if (!Number.isInteger(price) || price <= 0 || price > 50000000) return { reason: 'MENU_PRICE_INVALID' };
    const qty = wanted.get(s.id);
    if (qty > maxQty) return { reason: 'QTY_LIMIT_EXCEEDED' };
    const { unitPrice } = qtyTiers.unitPriceFor(price, m.qtyTiers, qty);
    const lineTotal = unitPrice * qty;
    itemsTotal += lineTotal;
    items.push({ itemId: s.id, qty });
    lines.push({ label: `${C.clip(m.name, 50)} × ${qty}`, value: t(lang, 'sum', { p: fmtSum(lineTotal) }), amount: lineTotal });
  }
  const minOrder = Number.isInteger(r.minOrderAmount) && r.minOrderAmount > 0 ? r.minOrderAmount : 0;
  return { restaurant: r, items, lines, itemsTotal, minOrder, belowMin: itemsTotal < minOrder };
}

async function restaurantFind(ctx, args) {
  const lang = C.langOf(ctx.lang);
  const db = ctx.db;
  const canon = C.canonOf(ctx);
  const nowMs = C.nowMsOf(ctx);
  const a = args || {};
  const query = C.clip(a.query, 100);
  // Ресторанлар модули босқичи/тестерлари — placeRestaurantOrder билан бир хил (restaurantsAccessOf).
  const [cfgSnap, u] = await Promise.all([
    db.collection(restaurantOrders.MODULE_CONFIG[0]).doc(restaurantOrders.MODULE_CONFIG[1]).get(), C.userDocOf(db, canon),
  ]);
  const access = restaurantOrders.restaurantsAccessOf(cfgSnap.exists ? (cfgSnap.data() || {}) : null, canon, (x) => C.canonOf({ phone: x }));
  if (!access.allowed) return { data: { ok: false, reason: access.reason } };
  const point = C.userPointOf(u && u.data);
  if (!point) {
    return {
      data: { ok: false, reason: 'location_unknown' },
      cards: [{ id: 'rest', type: 'open', module: 'restaurants', title: t(lang, 'svc_restaurant'), note: t(lang, 'rest_need_location'), target: C.target('restaurants.list', {}), expiresAt: nowMs + C.QUOTE_TTL_MS, state: 'new' }],
    };
  }
  const cells = neighborCells(point.lat, point.lng, 4);
  const snap = await db.collection('restaurant_dish_index')
    .where('sections', 'array-contains', 'all').where('geo4', 'in', cells).limit(DISH_FETCH).get();
  const qWords = textWords(query);
  // ≤ 8 — карточка қаторлари (lines) чегараси (шартнома §5: ≤ 8).
  const named = (Array.isArray(a.items) ? a.items : []).slice(0, 8)
    .map((x) => ({ words: textWords(x && x.name), qty: Number.isInteger(x && x.qty) && x.qty > 0 ? Math.min(x.qty, 500) : 1 }))
    .filter((x) => x.words.length);
  const byRest = new Map();
  for (const doc of snap.docs) {
    const d = doc.data() || {};
    const km = haversineKm(point.lat, point.lng, Number(d.restaurantLat), Number(d.restaurantLng));
    if (!(km <= NEARBY_KM)) continue;
    const dishHay = foldLatin(d.name);
    const restHay = foldLatin(d.restaurantName);
    const rid = String(d.restaurantId || '');
    if (!rid) continue;
    let e = byRest.get(rid);
    if (!e) {
      e = { rid, name: C.clip(d.restaurantName, 60), km, openNow: openNowOf(d, nowMs), restMatch: matchesAll(qWords, restHay), dishes: [], named: new Map() };
      byRest.set(rid, e);
    }
    const dish = { itemId: String(d.itemId || doc.id), name: C.clip(d.name, 60), price: d.price };
    if (matchesAll(qWords, dishHay) || matchesAll(qWords, `${restHay} ${dishHay}`)) e.dishes.push(dish);
    named.forEach((n, i) => { if (!e.named.has(i) && matchesAll(n.words, dishHay)) e.named.set(i, dish); });
  }
  const list = [...byRest.values()]
    .filter((e) => e.restMatch || e.dishes.length || e.named.size)
    .sort((x, y) => (y.named.size - x.named.size) || (Number(y.openNow) - Number(x.openNow)) || (y.dishes.length - x.dishes.length) || (x.km - y.km));
  const rows = C.capRows(list.map((e, i) => {
    const top = e.dishes[0] || [...e.named.values()][0] || null;
    const minPrice = e.dishes.length ? Math.min(...e.dishes.map((x) => x.price)) : null;
    return clean({
      id: `r${i + 1}`,
      title: e.name,
      subtitle: [e.dishes.slice(0, 2).map((x) => x.name).join(', '), `${Math.round(e.km * 10) / 10} км`].filter(Boolean).join(' · '),
      value: Number.isInteger(minPrice) ? t(lang, 'sum_from', { p: fmtSum(minPrice) }) : undefined,
      amount: Number.isInteger(minPrice) ? minPrice : undefined,
      badge: e.openNow ? undefined : 'gray',
      target: C.target('restaurant.page', { restaurantId: e.rid, itemId: top ? top.itemId : undefined }),
    });
  }));
  const cards = [];
  if (rows.length) {
    cards.push({ id: 'rest_find', type: 'compare', module: 'restaurants', title: t(lang, 'rest_title', { q: query }), rows, expiresAt: nowMs + C.QUOTE_TTL_MS, state: 'new' });
  }
  // Номи айтилган таомлар — БИТТА ресторанда ҳаммаси топилса, prefill.
  let checkout = null;
  if (named.length) {
    const chosen = typeof a.restaurant_id === 'string' ? byRest.get(a.restaurant_id.trim()) : null;
    // Намуна/ёпиқ ресторан индексда бўлиши мумкин — ≤3 номзод кетма-кет қайта текширилади (биринчи яроқлиси).
    const candidates = (chosen ? [chosen] : list.filter((e) => e.openNow)).filter((e) => e.named.size === named.length).slice(0, 3);
    let pick = null;
    let co = null;
    for (const e of candidates) {
      const wanted = new Map();
      named.forEach((n, i) => { const dsh = e.named.get(i); wanted.set(dsh.itemId, (wanted.get(dsh.itemId) || 0) + n.qty); });
      pick = e;
      co = await restaurantCheckout(ctx, e.rid, wanted, lang);
      if (co.items) break;
    }
    if (pick && co) {
      if (co.items) {
        const notes = [t(lang, 'line_delivery_at_checkout')];
        if (co.belowMin) notes.unshift(t(lang, 'rest_min_order', { p: fmtSum(co.minOrder) }));
        cards.unshift(clean({
          id: 'rest_checkout',
          // Минимал буюртмадан кам — амалсиз: ресторан саҳифасини очиш (confirm амалсиз бўлмайди).
          type: co.belowMin ? 'open' : 'confirm',
          module: 'restaurants',
          title: t(lang, 'rest_checkout_title', { r: pick.name }),
          note: notes.join(' '),
          lines: co.lines,
          total: { amount: co.itemsTotal, currency: 'UZS' },
          target: C.target('restaurant.page', { restaurantId: pick.rid }),
          action: co.belowMin ? undefined : C.action('restaurant.checkout', { restaurantId: pick.rid, items: co.items }, co.itemsTotal),
          expiresAt: nowMs + C.QUOTE_TTL_MS,
          state: 'new',
        }));
        checkout = { restaurantId: pick.rid, itemsTotal: co.itemsTotal, items: co.items, belowMinOrder: co.belowMin };
      } else {
        checkout = { restaurantId: pick.rid, refused: co.reason };
      }
    }
  }
  C.logOf(ctx, { action: 'tool', tool: 'restaurant.find', result: 'ok', uidHash: C.uidHash(canon), found: list.length, checkout: !!(checkout && checkout.items) });
  return {
    data: {
      ok: true,
      query,
      currency: 'UZS',
      restaurants: list.slice(0, 8).map((e) => ({
        restaurantId: e.rid, name: e.name, distanceKm: Math.round(e.km * 10) / 10, openNow: e.openNow,
        dishes: e.dishes.slice(0, 4).map((x) => ({ itemId: x.itemId, name: x.name, price: x.price })),
      })),
      checkout,
    },
    cards,
  };
}

// ══════════════════════ intercity.drivers ══════════════════════

/** Жой номи вариантлари (иловадаги IntercityRouteMatch._variants нинг сервер яқинлашуви: лотин + шаҳар/туман қисми). */
function placeVariants(raw) {
  const s = String(raw == null ? '' : raw).trim();
  if (!s) return [];
  const key = (x) => foldLatin(x).replace(/[^a-z0-9']+/g, ' ').trim();
  const parts = s.split('•');
  const left = parts[0].replace(/\s*ш\.\s*$/u, '');
  return [...new Set([key(s), key(left), parts.length > 1 ? key(parts[parts.length - 1]) : ''])].filter((x) => x.length >= 3);
}

function stopMatches(stop, pv) {
  const sv = placeVariants(stop);
  return sv.some((a) => pv.some((p) => a === p || a.includes(p) || p.includes(a)));
}

/** Ҳайдовчи маршрути йўловчи бўлагини қамрайдими (from олдин, to кейин). INFERRED: иловадаги жой рўйхатисиз. */
function routeCovers(stops, from, to) {
  if (!Array.isArray(stops) || stops.length < 2) return false;
  const fv = placeVariants(from);
  const tv = placeVariants(to);
  if (!fv.length || !tv.length || fv.some((x) => tv.includes(x))) return false;
  let fi = -1;
  for (let i = 0; i < stops.length; i += 1) if (stopMatches(stops[i], fv)) { fi = i; break; }
  let ti = -1;
  for (let i = stops.length - 1; i >= 0; i -= 1) if (stopMatches(stops[i], tv)) { ti = i; break; }
  return fi >= 0 && ti >= 0 && fi < ti;
}

/** Рейс вақти: scheduleDate (Тошкент куни) + hour:minute (сукут 8:00 — IntercityRide.fromDoc). */
function departureMsOf(dateKey, d) {
  const [y, m, day] = dateKey.split('-').map(Number);
  const hour = Number.isFinite(Number(d.hour)) ? Math.trunc(Number(d.hour)) : 8;
  const minute = Math.min(59, Math.max(0, Number.isFinite(Number(d.minute)) ? Math.trunc(Number(d.minute)) : 0));
  return Date.UTC(y, m - 1, day, hour, minute) - C.TZ_OFFSET_MS;
}

async function intercityDrivers(ctx, args) {
  const lang = C.langOf(ctx.lang);
  const canon = C.canonOf(ctx);
  const nowMs = C.nowMsOf(ctx);
  const a = args || {};
  const from = C.clip(a.from, 60);
  const to = C.clip(a.to, 60);
  if (!from || !to) return { data: { ok: false, reason: 'route_required' } };
  const passengers = Number.isInteger(a.passengers) && a.passengers >= 1 && a.passengers <= 8 ? a.passengers : 1;
  const dateKey = C.dayKeyOf(nowMs + (a.date === 'tomorrow' ? C.DAY_MS : 0));
  const snap = await ctx.db.collection('intercity_drivers')
    .where('isActive', '==', true).where('scheduleDate', '==', dateKey).limit(IC_FETCH).get();
  const rides = [];
  for (const doc of snap.docs) {
    const d = doc.data() || {};
    if (C.samePhone(doc.id, canon) || C.samePhone(d.phone, canon)) continue; // ўз эълони
    const stops = Array.isArray(d.stops) && d.stops.length >= 2 ? d.stops.map(String) : [d.from, d.to].filter(Boolean).map(String);
    if (!routeCovers(stops, from, to)) continue;
    const price = Number(d.price);
    const seats = Number.isFinite(Number(d.seats)) ? Math.trunc(Number(d.seats)) : 0;
    if (!Number.isInteger(price) || price <= 0 || seats < passengers) continue;
    rides.push({ id: doc.id, price, seats, dep: departureMsOf(dateKey, d), car: C.clip(d.car, 30), rating: Number(d.avgRating || d.rating) || null });
  }
  rides.sort((x, y) => (x.dep - y.dep) || (x.price - y.price));
  const shown = rides.slice(0, 8);
  const cheapest = shown.length ? Math.min(...shown.map((r) => r.price)) : null;
  const rows = shown.map((r, i) => clean({
    id: `r${i + 1}`,
    title: `${C.hhmmOf(r.dep)}${r.car ? ` · ${r.car}` : ''}`,
    subtitle: `${t(lang, 'ic_seats', { n: r.seats })} · ${t(lang, 'ic_per_seat', { p: fmtSum(r.price) })}`,
    value: `${t(lang, 'sum', { p: fmtSum(r.price * passengers) })} · ${t(lang, 'ic_passengers', { n: passengers })}`,
    amount: r.price * passengers,
    badge: r.price === cheapest ? 'best' : undefined,
    action: C.action('intercity.book', {
      driverId: r.id, passengers, pricePerSeat: r.price, fromCity: from, toCity: to, departureTimeMs: r.dep,
    }, r.price * passengers),
  }));
  C.logOf(ctx, { action: 'tool', tool: 'intercity.drivers', result: 'ok', uidHash: C.uidHash(canon), found: rides.length, date: dateKey });
  return {
    data: {
      ok: true, from, to, date: dateKey, passengers, currency: 'UZS',
      rides: shown.map((r) => ({ driverId: r.id, departure: C.hhmmOf(r.dep), seats: r.seats, pricePerSeat: r.price, total: r.price * passengers, car: r.car || null })),
    },
    cards: [clean({
      id: 'ic_rides',
      // Рейс йўқ — қаторсиз compare бўлмайди: иловадаги қидирув экранини шу йўналиш билан очиш.
      type: rows.length ? 'compare' : 'open',
      module: 'intercity',
      title: t(lang, 'ic_title', { from, to }),
      subtitle: rows.length ? undefined : t(lang, 'ic_none'),
      rows: rows.length ? rows : undefined,
      target: C.target('intercity.search', { from, to }),
      expiresAt: nowMs + C.QUOTE_TTL_MS,
      state: 'new',
    })],
  };
}

// ══════════════════════ wholesale.find ══════════════════════

/** Қадоқ варианти (functions_demand resolvePack/effectiveMoq билан бир хил қоида; packIdsOf — product_promo нусхаси). */
function wholesaleOptions(d) {
  const out = [];
  for (const packId of packIdsOf(d)) {
    const src = packId === 'default'
      ? { label: '', priceTiers: d.priceTiers, minOrderQty: d.minOrderQty }
      : (d.packs || []).find((x) => x && typeof x.id === 'string' && x.id.trim() === packId);
    if (!src) continue;
    const tiers = platformPricing.cleanTiers(src.priceTiers);
    if (!tiers.length) continue;
    const own = Number.isInteger(src.minOrderQty) && src.minOrderQty > 0 && src.minOrderQty <= WS_MAX_QTY ? src.minOrderQty : 0;
    out.push({ packId, label: C.clip(src.label || '', 40), tiers, moq: Math.max(tiers[0].minQty, own) });
  }
  return out;
}

function bestWholesale(d, qty) {
  let best = null;
  for (const o of wholesaleOptions(d)) {
    const q = Math.min(WS_MAX_QTY, Math.max(o.moq, Number.isInteger(qty) && qty > 0 ? qty : o.moq));
    const unitPrice = platformPricing.tierUnitPrice(o.tiers, q);
    const goods = unitPrice * q;
    if (!Number.isSafeInteger(goods)) continue;
    if (!best || goods < best.goods || (goods === best.goods && unitPrice < best.unitPrice)) best = { ...o, qty: q, unitPrice, goods };
  }
  return best;
}

async function wholesaleFind(ctx, args) {
  const lang = C.langOf(ctx.lang);
  const canon = C.canonOf(ctx);
  const nowMs = C.nowMsOf(ctx);
  const a = args || {};
  const query = C.clip(a.query, priceSearchLib.MAX_QUERY_CHARS);
  const { words, tokens } = priceSearchLib.parseQuery(query);
  if (!words.length) return { data: { ok: false, reason: 'query_too_short' } };
  // Индекс керак эмас (тенглик + array-contains-any, тартибсиз) — price_search.fetchCandidates билан бир хил.
  const snap = await ctx.db.collection('wholesale_products')
    .where('status', '==', 'active').where('searchTokens', 'array-contains-any', tokens).limit(WS_FETCH).get();
  let found = [];
  for (const doc of snap.docs) {
    const d = doc.data() || {};
    if (String(d.market || '') === 'china' || C.samePhone(d.sellerId, canon)) continue;
    const b = bestWholesale(d, a.qty);
    if (!b) continue;
    found.push({ id: doc.id, d, b, matched: priceSearchLib.matchCount(words, d) });
  }
  const full = found.filter((x) => x.matched >= words.length);
  found = (full.length ? full : found).sort((x, y) => (x.b.unitPrice - y.b.unitPrice) || x.id.localeCompare(y.id)).slice(0, 8);
  const rows = found.map((x, i) => {
    const unit = C.clip(x.d.unit || '', 20);
    return clean({
      id: `r${i + 1}`,
      title: C.clip(x.d.title, 60),
      subtitle: t(lang, 'ws_row_sub', { pack: x.b.label ? `${x.b.label} · ` : '', moq: x.b.moq, u: unit }),
      value: `${t(lang, 'ws_qty', { n: x.b.qty, u: unit })} · ${t(lang, 'sum', { p: fmtSum(x.b.goods) })}`,
      amount: x.b.goods,
      badge: i === 0 ? 'best' : undefined,
      action: C.action('wholesale.checkout', { productId: x.id, packId: x.b.packId, qty: x.b.qty }, x.b.goods),
    });
  });
  C.logOf(ctx, { action: 'tool', tool: 'wholesale.find', result: 'ok', uidHash: C.uidHash(canon), found: found.length });
  return {
    data: {
      ok: true, query, currency: 'UZS', partial: full.length === 0 && found.length > 0,
      results: found.map((x) => ({
        productId: x.id, title: C.clip(x.d.title, 60), packId: x.b.packId, pack: x.b.label || null, moq: x.b.moq,
        qty: x.b.qty, unitPrice: x.b.unitPrice, goods: x.b.goods, unit: C.clip(x.d.unit || '', 20) || null,
      })),
    },
    cards: rows.length ? [{
      id: 'ws_find', type: 'compare', module: 'wholesale_market', title: t(lang, 'ws_title', { q: query }),
      note: t(lang, 'line_delivery_at_checkout'), rows, target: C.target('wholesale.home', {}), expiresAt: nowMs + C.QUOTE_TTL_MS, state: 'new',
    }] : [],
  };
}

// ══════════════════════ таърифлар ══════════════════════

const NULLABLE_INT = { type: ['integer', 'null'] };
const NULLABLE_NUM = { type: ['number', 'null'] };
const NULLABLE_STR = { type: ['string', 'null'] };

module.exports = [
  {
    id: 'sm.search',
    kind: 'quote',
    level: 3,
    modules: ['supermarket'],
    stageMin: 'public',
    description: 'Search AVA Supermarket offers by product text (e.g. "guruch", "sut 1 l") in the user\'s delivery area. Returns server prices (UZS) and a checkout card for the cheapest offer with the requested quantity. Never state prices yourself — show the card.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['query', 'qty'],
      properties: {
        query: { type: 'string', description: 'Product words, 2-100 chars.' },
        qty: { ...NULLABLE_NUM, description: 'Wanted quantity in the offer unit (kg, l, piece); null = one step.' },
      },
    },
    handler: smSearch,
  },
  {
    id: 'price.compare',
    kind: 'quote',
    level: 2,
    modules: ['chatgpt'],
    stageMin: 'public',
    description: 'Compare prices for a product across AVA Supermarket, markets (bozor) and wholesale, with delivery estimate where the tariff allows. Market/wholesale part follows the AVA AI Plus price-search rules. Returns a compare card sorted by total.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['query'],
      properties: { query: { type: 'string', description: 'Product words, 2-100 chars.' } },
    },
    handler: priceCompare,
  },
  {
    id: 'holiday.basket_build',
    kind: 'quote',
    level: 3,
    modules: ['supermarket'],
    stageMin: 'public',
    description: 'Holiday/birthday baskets. Without basket_id: list available baskets (ids, names, base guests). With basket_id: build the basket from the current catalog for guests/budget and return a summary card with a checkout button.',
    parameters: {
      type: 'object', additionalProperties: false, required: ['basket_id', 'occasion_id', 'guests', 'budget'],
      properties: {
        basket_id: { ...NULLABLE_STR, description: 'Basket id from the list; null to list baskets.' },
        occasion_id: { ...NULLABLE_STR, description: 'Limit the list to one occasion; null = all.' },
        guests: { ...NULLABLE_INT, description: 'Number of guests (1-500) or null for the basket default.' },
        budget: { ...NULLABLE_INT, description: 'User budget in UZS (integer) or null.' },
      },
    },
    handler: holidayBuild,
  },
  {
    id: 'restaurant.find',
    kind: 'quote',
    level: 3,
    modules: ['restaurants'],
    stageMin: 'public',
    description: 'Find nearby cafes/restaurants (by the user\'s saved address) and dishes matching text. If the user named dishes with quantities, also returns a checkout card for one restaurant that has all of them (menu prices from the server; delivery is computed at checkout).',
    parameters: {
      type: 'object', additionalProperties: false, required: ['query', 'items', 'restaurant_id'],
      properties: {
        query: { type: 'string', description: 'Dish or restaurant words.' },
        items: {
          type: ['array', 'null'],
          description: 'Dishes the user wants to order, or null.',
          items: {
            type: 'object', additionalProperties: false, required: ['name', 'qty'],
            properties: { name: { type: 'string' }, qty: { type: 'integer' } },
          },
        },
        restaurant_id: { ...NULLABLE_STR, description: 'Restaurant id from a previous result, or null.' },
      },
    },
    handler: restaurantFind,
  },
  {
    id: 'intercity.drivers',
    kind: 'quote',
    level: 4,
    modules: ['intercity'],
    stageMin: 'public',
    description: 'List intercity taxi rides for a route today or tomorrow with free seats and the driver\'s price per seat. Each row has a booking button (the app fills the passenger profile).',
    parameters: {
      type: 'object', additionalProperties: false, required: ['from', 'to', 'date', 'passengers'],
      properties: {
        from: { type: 'string', description: 'From city/district as the user said it.' },
        to: { type: 'string', description: 'To city/district.' },
        date: { type: 'string', enum: ['today', 'tomorrow'] },
        passengers: { ...NULLABLE_INT, description: 'Seats needed 1-8; null = 1.' },
      },
    },
    handler: intercityDrivers,
  },
  {
    id: 'wholesale.find',
    kind: 'quote',
    level: 3,
    modules: ['wholesale_market'],
    stageMin: 'public',
    description: 'Search wholesale (Ulgurji) products by text; returns pack, minimum order and seller tier price for the quantity, each with a checkout button (delivery is quoted at checkout).',
    parameters: {
      type: 'object', additionalProperties: false, required: ['query', 'qty'],
      properties: {
        query: { type: 'string', description: 'Product words.' },
        qty: { ...NULLABLE_INT, description: 'Wanted quantity (integer) or null = minimum order.' },
      },
    },
    handler: wholesaleFind,
  },
];

Object.defineProperty(module.exports, '_test', {
  enumerable: false,
  value: { clean, priceSearchAccess, placeVariants, routeCovers, departureMsOf, wholesaleOptions, bestWholesale, textWords, matchesAll, restaurantCheckout, smCheckoutFor },
});
