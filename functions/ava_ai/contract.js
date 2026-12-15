'use strict';
/**
 * AVA AI агенти — сервер ↔ илова шартномаси v1 (эга 2026-12-15, С1–С10 / Қ1–Қ24).
 * Ягона манба ҳужжати: docs/ava_ai_contract_v1.md. Иловадаги нусха:
 * lib/features/assistant/agent/ava_ai_contract.dart — id ёки майдон номи
 * ўзгарса, учаласи бир merge'да ўзгаради.
 *
 * Тамойил: AI таклиф қилади → фойдаланувчи босади → ИЛОВА мавжуд callable'ни
 * ўз токени билан чақиради. Сервер агенти буюртма/пул/бекор callable'ини ўзи
 * ҳеч қачон чақирмайди.
 */

const CARDS_VERSION = 1;

const CARD_TYPES = Object.freeze(['open', 'compare', 'confirm', 'status', 'plan']);
const CARD_STATES = Object.freeze(['new', 'done', 'failed', 'cancelled']);
const ROW_BADGES = Object.freeze(['best', 'ok', 'warn', 'info', 'gray']);
const AGENT_STAGES = Object.freeze(['off', 'internal', 'pilot', 'public']);
const LANGS = Object.freeze(['uz_Cyrl', 'uz_Latn', 'ru']);

/** Навигация нишонлари (L2). params: рухсат этилган калитлар; req: мажбурийлари. */
/* Ўз буюртмаси (order.*) модул ёпилган бўлса ҳам очилади — push_navigation билан бир хил (merge 2026-12-15). */
const TARGETS = Object.freeze({
  'intercity.search': { module: 'intercity', params: ['from', 'to'] },
  'local_taxi.home': { module: 'local_taxi', params: [] },
  'marshrut.home': { module: 'marshrut', params: [] },
  'yuk_local.home': { module: 'yuk_local', params: ['listingId'] },
  'yuk_intercity.home': { module: 'yuk_intercity', params: ['listingId', 'from', 'to'] },
  'supermarket.home': { module: 'supermarket', params: ['groupId', 'weeklyListId'] },
  'supermarket.group': { module: 'supermarket', params: ['groupId'], req: ['groupId'] },
  'supermarket.basket': { module: 'supermarket', params: ['listId'] },
  'food_city.home': { module: 'supermarket', params: [] },
  'holiday.basket': { module: 'supermarket', params: ['occasionId'] },
  'market.home': { module: null, params: ['marketId', 'category'], req: ['marketId'] },
  'wholesale.home': { module: 'wholesale_market', params: [] },
  'restaurants.list': { module: 'restaurants', params: [] },
  'restaurant.page': { module: 'restaurants', params: ['restaurantId', 'itemId'], req: ['restaurantId'] },
  'realty.home': { module: 'realty', params: [] },
  'realty.listing': { module: 'realty', params: ['listingId'], req: ['listingId'] },
  'realty.my': { module: 'realty', params: ['listingId'] },
  'shop.item': { module: 'tv_market', params: ['itemId'], req: ['itemId'] },
  'jobs.home': { module: 'jobs', params: ['kind', 'adId'] },
  'vacancies.home': { module: 'jobs', params: ['adId'] },
  'car_insurance.home': { module: 'car_insurance', params: [] },
  'logistics.home': { module: 'logistics', params: [] },
  'logistics.order': { module: 'logistics', params: ['orderId'], req: ['orderId'] },
  'demand.composer': { module: 'demand_intent', params: ['intent'] },
  'tutors.home': { module: 'tutors', params: ['subject'] },
  'relatives.home': { module: 'circles', params: [] },
  'ev.map': { module: 'ev_charging', params: [] },
  'wallet.home': { module: null, params: [] },
  'price_search.home': { module: 'chatgpt', params: ['query'] },
  'aralash.home': { module: 'cheap_products_home', params: ['query'] },
  'bread.home': { module: 'bread', params: ['productId'] },
  'carpet.home': { module: 'carpet_wash', params: [] },
  'milk.home': { module: 'milk', params: [] },
  'oil_change.home': { module: 'oil_change', params: [] },
  'order.supermarket': { module: null, params: ['orderId'], req: ['orderId'] },
  'order.restaurant': { module: null, params: ['orderId'], req: ['orderId'] },
  'order.wholesale': { module: null, params: ['orderId'], req: ['orderId'] },
  'order.business': { module: null, params: ['orderId'], req: ['orderId'] },
  'order.courier': { module: null, params: ['orderId'], req: ['orderId'] },
  'order.intercity': { module: null, params: ['bookingId'], req: ['bookingId'] },
  'order.local_taxi': { module: null, params: ['tripId'], req: ['tripId'] },
  'orders.all': { module: null, params: [] },
});

/**
 * Амаллар. prefill (L3): илова мавжуд сават/шаклни тўлдириб мавжуд checkout'ни
 * очади — пул қадами ўша экранда. call (L4): «Тасдиқлайман» мавжуд callable'ни
 * чақиради; idemField'ни ИЛОВА card.action.idemKey'дан қўяди.
 */
const ACTIONS = Object.freeze({
  'sm.checkout': { kind: 'prefill', level: 3, module: 'supermarket' },
  'restaurant.checkout': { kind: 'prefill', level: 3, module: 'restaurants' },
  'wholesale.checkout': { kind: 'prefill', level: 3, module: 'wholesale_market' },
  'holiday.checkout': { kind: 'prefill', level: 3, module: 'supermarket' },
  'intercity.book': { kind: 'call', level: 4, module: 'intercity', callable: 'intercityCreateBooking', region: 'us-central1', idemField: 'idempotencyKey' },
  'restaurant.book': { kind: 'call', level: 4, module: 'restaurants', callable: 'placeRestaurantBooking', region: 'us-central1', idemField: 'idempotencyKey' },
  'demand.create': { kind: 'call', level: 4, module: 'demand_intent', callable: 'createDemand', region: 'europe-west1', idemField: 'clientRequestId' },
  'sm.waitlist': { kind: 'call', level: 4, module: 'supermarket', callable: 'smWaitlistSubscribe', region: 'us-central1', idemField: null },
  'realty.alert': { kind: 'call', level: 4, module: 'realty', callable: 'createRealtyAlert', region: 'us-central1', idemField: 'idempotencyKey' },
  'sm.list_save': { kind: 'call', level: 4, module: 'supermarket', callable: null, region: null, idemField: null },
  'order.cancel': { kind: 'call', level: 4, module: null, callable: 'customerCancelOrder', region: 'us-central1', idemField: null },
  'intercity.cancel': { kind: 'call', level: 4, module: 'intercity', callable: 'intercityCancelBooking', region: 'us-central1', idemField: null },
  'restaurant.cancel': { kind: 'call', level: 4, module: 'restaurants', callable: 'customerCancelRestaurantOrder', region: 'us-central1', idemField: null },
});

const LIMITS = Object.freeze({
  maxRounds: 3,
  maxToolCalls: 5,
  maxCardsPerMessage: 4,
  maxRowsPerCard: 8,
  idemKeyRe: /^ai_[0-9a-f]{16}$/,
  cardIdRe: /^[a-z0-9_]{1,24}$/,
  refIdRe: /^[A-Za-z0-9_-]{1,64}$/,
});

module.exports = {
  CARDS_VERSION,
  CARD_TYPES,
  CARD_STATES,
  ROW_BADGES,
  AGENT_STAGES,
  LANGS,
  TARGETS,
  ACTIONS,
  LIMITS,
};
