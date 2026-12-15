'use strict';
/**
 * AVA Супермаркет — AI учун матн бўйича таклиф қидируви ва нарх (эга 2026-12-15). ЁЗИШ ЙЎҚ.
 *
 * Манбалар (ҳаммаси мавжуд, параллел тизим йўқ):
 *  - сўров: `platform_products where smStatus == 'active' && searchTokens array-contains <токен>` —
 *    индекс firestore.indexes.json (smStatus ASC, searchTokens CONTAINS) бор; токенлар `offerSearchTokens` →
 *    `market_search_tokens.buildSearchTokens` билан ёзилади, сўров ҳам ШУ нормализация (`words` + `toLatin`);
 *  - сотувда: `supermarket.offerSellable` (active, нарх > 0, қолдиқ > 0, гуруҳ бор) + намуна (smSample) эмас;
 *  - вилоят: `placeSupermarketOrder` транзакциясидаги қоида (OFFER_REGION_MISMATCH): ҳамкор таклифининг
 *    `smRegionId`и бор бўлса — харидор хизмат вилоятига тенг бўлиши шарт (вилоят номаълум бўлса — бундай таклиф
 *    чиқарилмайди; иловадаги каталог фильтридан ҚАТЪИЙРОҚ, чунки буюртма барибир рад этиларди);
 *  - нарх: `sm_markup.applyMarkupToOffer` (settings/sm_markup) + `supermarket.priceSupermarketOrder` + етказиш ҳақи
 *    `settings/app.platformDeliveryFeePercent` + тортиш ушлаб туриши `settings/supermarket` — буюртма транзакцияси
 *    билан АЙНАН бир хил функциялар (математика такрорланмайди).
 *  Фарқ (маълум): «деҳқондан тўғридан-тўғри» шартномали қаторга буюртмада бошқа хизмат ҳақи (farmerBp) — бу ерда
 *  оддий % кўрсатилади, карточкада «тахминий» изоҳи бор; якуний сумма — checkout экранида сервер.
 */

const sm = require('../../supermarket');
const smMarkup = require('../../sm_markup');
const smPartners = require('../../sm_partners');
const searchText = require('../../market_search_tokens');
const { parseQuery } = require('../../price_search');
const { feeConfigFromApp } = require('../../platform_delivery_fee');
const C = require('./common');

const PRODUCTS = 'platform_products';
const FETCH_LIMIT = 40;

/** Сўз вариантлари (price_search.parseQuery: асл + лотин + кирилл, ≤4 сўз) ва индекс токени. */
function smQueryOf(text) {
  const { words } = parseQuery(text);
  if (!words.length) return null;
  // Энг узун сўз — энг аниқ; токен — унинг лотин шакли (сақланган токенларда ҳар сўзнинг toLatin шакли бор).
  const main = words.slice().sort((a, b) => b[0].length - a[0].length)[0];
  const token = searchText.toLatin(main[0]);
  return { words, token: token.length >= 2 ? token : main[0] };
}

/** Ҳужжат токенлари барча сўзларга мосми (сони). */
function matchedWords(words, doc) {
  const tokens = new Set(Array.isArray(doc.searchTokens) ? doc.searchTokens.map(String) : []);
  let n = 0;
  for (const vs of words) if (vs.some((v) => tokens.has(v))) n += 1;
  return n;
}

/** Харидор хизмат вилояти (supermarket.serviceRegionOfDistrict нусхаси эмас — ўша соф функциялар). */
async function buyerRegionOf(db, districtId) {
  if (!C.DISTRICT_RE.test(String(districtId || ''))) return '';
  const [d, sr] = await Promise.all([
    db.collection('geo_districts').doc(districtId).get(),
    db.collection(smPartners.SERVICE_REGIONS_DOC[0]).doc(smPartners.SERVICE_REGIONS_DOC[1]).get(),
  ]);
  const geo = d.exists ? String((d.data() || {}).regionId || '') : '';
  return geo ? smPartners.serviceRegionOf(districtId, geo, smPartners.serviceRegionsOf(sr.exists ? sr.data() : null)) : '';
}

/** placeSupermarketOrder'даги вилоят шарти (соф). */
function regionAllows(d, buyerRegionId) {
  const offerRegion = d && d.smPartnerKey ? String(d.smRegionId || '') : '';
  return !offerRegion || offerRegion === buyerRegionId;
}

/** Буюртма нархи контексти: устама, етказиш %, тортиш ушлаб туриши — бир марта ўқилади. */
async function pricingContext(db) {
  const [mk, app, st] = await Promise.all([
    db.collection(smMarkup.MARKUP_DOC[0]).doc(smMarkup.MARKUP_DOC[1]).get(),
    db.collection('settings').doc('app').get(),
    db.collection(sm.SETTINGS_DOC[0]).doc(sm.SETTINGS_DOC[1]).get(),
  ]);
  return {
    markupCfg: smMarkup.markupOf(mk.exists ? mk.data() : null),
    feeConfig: feeConfigFromApp(app.exists ? app.data() : {}),
    hold: sm.holdSpecOfSettings(st.exists ? st.data() : null),
  };
}

/**
 * Битта ёки бир нечта қатор учун харидор суммаси — placeSupermarketOrder транзакциясидаги ўша функциялар.
 * items: [{productId, qMilli}], offers: {productId: data}. → {ok, goods, fee, extras, hold, lines} | {ok:false, code}.
 */
function quoteLines(pc, items, offers) {
  if (!pc.feeConfig) return { ok: false, code: 'TARIFF_NOT_CONFIGURED' };
  const products = {};
  for (const it of items) products[it.productId] = smMarkup.applyMarkupToOffer(pc.markupCfg, it.productId, offers[it.productId] || null);
  const r = sm.priceSupermarketOrder({ items, products, feeBp: pc.feeConfig.bps, hold: pc.hold });
  if (!r.ok) return r;
  return { ok: true, goods: r.goods, fee: r.fee, extras: r.extras, hold: r.hold, lines: r.lines };
}

/** Миқдор → милли, таклиф қадамига юқорига яхлитланган (step 0.5 кг → 1.2 → 1.5). */
function qtyMilliFor(d, qty) {
  const step = sm.stepMilliOf(d);
  const want = typeof qty === 'number' && Number.isFinite(qty) && qty > 0 ? Math.round(qty * 1000) : step;
  return Math.max(step, Math.ceil(want / step) * step);
}

/**
 * Қидирув. → { ok, reason?, offers:[{id, d, buyerPrice, matched}], partial, pc, buyerRegionId }.
 * offers — сотувда, вилоятга мос, харидор нархи бўйича ўсиш тартибида.
 */
async function searchSmOffers(ctx, { query, districtId, limit = 8 }) {
  const q = smQueryOf(query);
  if (!q) return { ok: false, reason: 'query_too_short', offers: [] };
  const db = ctx.db;
  const [snap, buyerRegionId, pc] = await Promise.all([
    db.collection(PRODUCTS).where('smStatus', '==', 'active').where('searchTokens', 'array-contains', q.token).limit(FETCH_LIMIT).get(),
    buyerRegionOf(db, districtId),
    pricingContext(db),
  ]);
  let rows = [];
  for (const doc of snap.docs) {
    const d = doc.data() || {};
    if (d.smSample === true || !sm.offerSellable(d) || !regionAllows(d, buyerRegionId)) continue;
    const applied = smMarkup.applyMarkupToOffer(pc.markupCfg, doc.id, d);
    rows.push({ id: doc.id, d, buyerPrice: applied.price, matched: matchedWords(q.words, d) });
  }
  const full = rows.filter((r) => r.matched >= q.words.length);
  const partial = full.length === 0 && rows.length > 0;
  rows = (partial ? rows : full).sort((a, b) => (a.buyerPrice - b.buyerPrice) || a.id.localeCompare(b.id)).slice(0, limit);
  return { ok: true, offers: rows, partial, pc, buyerRegionId, words: q.words.length };
}

module.exports = {
  PRODUCTS, FETCH_LIMIT, smQueryOf, matchedWords, buyerRegionOf, regionAllows, pricingContext, quoteLines, qtyMilliFor, searchSmOffers,
};
