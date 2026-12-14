'use strict';

/**
 * ULGURJI BUYURTMA ZANJIRI — 2-bosqich, default codebase (us-central1).
 * Hujjat: docs/ulgurji_buyurtma_zanjiri_uz.md (ega qarorlari Q-1…Q-8, 2026-10-31).
 *
 * NEGA SHU CODEBASE: pul faqat `settlement_ledger.js` orqali (43-band: ikkinchi
 * ledger yo'q) — u shu yerda. Kvota, rad/bekor va holatlar jadvali
 * `functions_demand` da (`api/wholesale_orders.js`, `core/wholesale_orders.js`).
 * Ikkisi Firestore hujjatlari orqali bog'lanadi (relay `shipments.paymentStatus` naqshi):
 *
 *   demand  → wholesale_quotes/{id} (muhrlangan narx), wholesale_orders.status
 *             (placed → cancelled) + refundStatus: 'pending'
 *   default → wholesale_orders/{id} yaratadi (placed + pul ushlandi),
 *             refundStatus: 'done' (pul qaytdi + qoldiq tiklandi)
 *
 * ── HISOB REJASI (mavjud nomlar, relay_escrow.js bilan bir xil) ─────────
 *   passenger_credit:{uid}          xaridor AVA hamyoni (mavjud)
 *   escrow:wholesale:{orderId}      xaridorning DEPONENTLANGAN puli (liability)
 *
 *   HOLD    Dr passenger_credit:{xaridor}     Cr escrow:wholesale:{id}   total   (placeWholesaleOrder)
 *   REFUND  Dr escrow:wholesale:{id}          Cr passenger_credit:{xaridor} total (cancelled)
 *   SHIP_FUND (3-bosqich) Dr escrow:wholesale:{id}  Cr escrow:{shipmentId}   deliveryFee
 *           → shipment `escrow_funded`/`ready` (relay FUND maydonlari) + buyurtma
 *             placed → in_delivery; relay `onShipmentFunded` LEG'ni ochadi, yetkazilganda
 *             relay RELEASE escrow:{shipmentId} ni kuryer/AVA ga odatdagidek yopadi.
 *   RELEASE (3-bosqich, custody `deliversShipment`) Dr escrow:wholesale:{id}  goodsTotal
 *           Cr passenger_credit:{sotuvchi} sellerPayout · Cr earnings:ava_wholesale_fee avaFee
 *           → escrow:wholesale:{id} AYNAN 0; buyurtma in_delivery → delivered.
 *
 * Jurnal kalitlari: `journal_entries/bonus:{kalit}` (`prepareBonusInTx` naqshi) —
 *   wholesaleHold:{orderId}, wholesaleRefund:{orderId}; `journal_entries/{kalit}`
 *   (`postEntry`, 3+ oyoq) — wholesaleShipFund:{orderId}, wholesaleRelease:{orderId}.
 *
 * ── INVARIANTLAR ───────────────────────────────────────────────────────
 *   - Bitta tranzaksiya: kvota (used) + qoldiq −N + ledger HOLD + hamyon ko'zgusi
 *     + buyurtma + history + idempotentlik hujjati (22-band). O'qishlar — yozuvdan oldin.
 *   - `clientRequestId` — `wallet_idempotency/wholesale_place_{xaridor}_{id}`:
 *     takror chaqiruv o'sha buyurtmani qaytaradi, ikkinchi yechim yo'q (21-band).
 *   - REFUND: holat (`refundStatus`) tranzaksiya ichida tekshiriladi — trigger,
 *     takror hodisa va reconcile bir vaqtda ishlasa ham pul ham, qoldiq ham bir marta.
 *   - Butun so'm; total === goodsTotal + deliveryFee (8-band).
 *   - Log — telefon/manzil YO'Q (24, 40-band).
 *
 * ── 3b-BOSQICH: «YETKAZILGANDA KARTA ORQALI» (ega, 2026-10-31) ─────────
 * Xaridor eshik oldida hammasini (tovar + yetkazish) SOTUVCHI KARTASIGA to'laydi (AVA
 * orqali emas). Kuryer haqi + AVA ulushi SOTUVCHI hamyonidan ushlanadi:
 *   CARD HOLD   Dr passenger_credit:{sotuvchi}  Cr escrow:wholesale:{id}   deliveryFee+avaFee
 *               (`wholesaleHold:{id}`, placeWholesaleOrder; xaridor hamyoniga TEGILMAYDI)
 *   SHIP_FUND   o'zgarmagan (deliveryFee → escrow:{shipmentId}); eskrouda avaFee qoladi
 *   RELEASE     Dr escrow:wholesale:{id} avaFee / Cr earnings:ava_wholesale_fee (sotuvchiga 0 —
 *               tovar puli unga to'g'ridan-to'g'ri tushgan); `wholesaleRelease:{id}`; eskrou 0
 *   CANCEL      (yetkazish haqi o'tmasdan) to'lovchiga — SOTUVCHIGA — to'liq (`wholesaleRefund:{id}`)
 *   REFUSED     eskrouda qolgan avaFee → sotuvchiga (sotuv yo'q — PROPOSED; `wholesaleRefused:{id}`);
 *               yetkazish haqi escrow:{shipmentId} da kuryerlar uchun qoladi (qaytarilmaydi)
 *   RETURN HOLD Dr passenger_credit:{sotuvchi} Cr escrow:wholesale_return:{id}  qaytish haqi
 *               (`wholesaleReturnHold:{id}`); yetmasa — MANFIYGA TUSHMAYDI: `order.returnDebt`,
 *               `wholesale_seller_stats/{sotuvchi}.cardBlocked = true`, reconcile qayta urinadi
 *   RETURN FUND Dr escrow:wholesale_return:{id} Cr escrow:{qaytishShipmentId} (`wholesaleReturnFund:{id}`)
 *               → qaytish jo'natmasi `escrow_funded`/`ready`, buyurtma refused → returning
 *   RETURNED    qaytish jo'natmasi sotuvchiga yetdi (custody `deliversShipment`) → returned + qoldiq +N
 *
 * ── YO'QOLGAN POSILKA (ega, 2026-10-31: custody'dagi kuryer javobgar) ───
 * Admin `adminMarkShipmentLost` (demand) → relay `settleLoss` (jonli, O'ZGARMAYDI): tugagan LEG
 * kuryerlariga haq, escrow:{shipmentId} yopiladi, tovar qiymati G (= goodsTotal, declaredValue)
 * kuryer hamyonidan jo'natma EGASIGA = SOTUVCHIGA (yetmasa — kuryer qarzi) → `loss_settled`.
 * Shundan KEYIN shu fayl (`settleLost`, trigger `onWholesaleShipmentLoss` + reconcile), BITTA
 * tranzaksiya, kalit `bonus:wholesaleLost:{id}`:
 *   HAMYON  Dr escrow:wholesale:{id} goodsTotal / Cr passenger_credit:{xaridor} (wallet_ledger
 *           `wholesale_lost_refund`); relay eskrousidagi yetkazish haqi kuryer/AVA ga taqsimlangan — TEGILMAYDI
 *   HAMYON, YETKAZISH HAQI (ega, 2026-10-31: xaridor to'laganini to'liq oladi; haqni MAS'UL KURYER to'laydi —
 *           relay incident `courier`): AYNI tranzaksiyada, kalit `bonus:wholesaleLostFee:{id}`:
 *           Dr passenger_credit:{kuryer} take / Cr passenger_credit:{xaridor} take, take = min(deliveryFee,
 *           kuryer hamyoni) (manfiyga TUSHMAYDI; wallet_ledger `wholesale_lost_fee_charge` / `_refund`);
 *           qolgani — relay qarz mexanizmi `provider_capabilities/{accountId}.debt.logistics += qoldiq` +
 *           `order.lost.deliveryFeeOutstanding`. Kuryer to'laganda admin `adminRecordWholesaleLostFeePayment`
 *           (relay `adminRecordLostParcelPayment` nusxasi) → xaridor hamyoni, qarz va qoldiq kamayadi.
 *           Kuryer = xaridor — pul yo'q (`fee_same_account`). Karta buyurtmasi — haq qaytarilmaydi (xaridor
 *           AVA orqali to'lamagan).
 *   KARTA   (xaridor to'lamagan, `cardPayment.awaiting`) Dr escrow:wholesale:{id} avaFee /
 *           Cr passenger_credit:{sotuvchi} (rad mantiqi bilan bir xil)
 *   KARTA   (chek/tasdiq/nizo — xaridor to'lagan bo'lishi mumkin) pul YO'Q, `lost_review` (admin)
 *   → buyurtma `lost`, eskrou 0 (review'dan tashqari), qoldiq TIKLANMAYDI. Sotuvchiga tovar puli
 *   escrow:wholesale dan HECH QACHON berilmaydi (uni kuryer kompensatsiyasi qoplaydi).
 *   NAQD yetkazish haqi (S57, ega 2026-11-14): relay `settleCashLoss` (G kuryerdan sotuvchiga, oldingi LEG'lar
 *   haqi kuryer/AVA dan) → `loss_settled`; shu yerda yetkazish haqi qismi YO'Q (xaridor naqd to'lamagan va
 *   to'lamaydi), tovar puli yuqoridagi qoida: hamyon — goodsTotal xaridorga; bank — pul yo'q; S6 yangi karta —
 *   sellerFeeHold sotuvchiga (review bo'lmasa); `cashDelivery.status: lost`.
 *
 * ── HAMYON BUYURTMASI «ЕТКАЗИЛМАДИ» (ega, 2026-11-01: «тавсияларга розиман») ───
 * Demand (`wholesale_failed.js`) — xaridor tasdig'i / sotuvchi-admin qarori, sabab kodi
 * `order.refusal.reasonCode` (hamyonda `other` YO'Q — demand rad etadi). Pul — SHU fayl, mavjud kalitlar:
 *   AYB  customer_absent | customer_refused → xaridor; courier_problem → mas'ul kuryer (`refusal.by` —
 *        «етказилмади» ni bosgan oxirgi LEG kuryeri; yo'qolish precedenti «yetkazish haqi mas'ul kuryerdan»)
 *   REFUND   Dr escrow:wholesale:{id} goodsTotal / Cr passenger_credit:{xaridor} (`bonus:wholesaleRefused:{id}`,
 *            wallet_ledger `wholesale_refusal_refund`). Yetkazish haqi QAYTARILMAYDI (SHIP_FUND da relay eskrouga
 *            o'tgan → kuryer/AVA; chiqish jo'natmasi `settleOutboundOnRefusal` bilan yopiladi — o'zgarmagan qoida).
 *            Xaridor aybida — qaytish narxi F ma'lum bo'lgach (demand qaytish jo'natmasini bog'laydi), AYNI
 *            tranzaksiyada qaytish haqi ushlanadi:
 *   RETURN HOLD (xaridor) Dr passenger_credit:{xaridor} take / Cr escrow:wholesale_return:{id} (`bonus:wholesaleReturnHold:{id}`,
 *            `wholesale_return_hold`), take = min(F, xaridor hamyoni refunddan keyin) — MANFIYGA TUSHMAYDI; F > take
 *            bo'lsa (tovar summasi + hamyon yetmadi) — `returnDebt {payer: 'buyer'}`, qolgan qism keyin
 *            (`bonus:wholesaleReturnHoldRest:{id}`, faqat to'liq, reconcile har aylanishda — karta sotuvchi qarzi naqshi).
 *   RETURN HOLD (kuryer) refund darhol (F kutilmaydi); F — kuryer hamyonidan (`fundReturn`): take = min(F, balans)
 *            (`wholesaleReturnHold`); qolgani (ega, 2026-11-01) — KURYER QARZI `provider_capabilities/{accountId}.debt.logistics`
 *            (+= qoldiq, yo'qolish precedenti; accountId — `users/{12|9}.accountId`) va AVA VAQTINCHA qoplaydi:
 *            Dr admin_clearing / Cr escrow:wholesale_return:{id} (`wholesaleReturnAvaCover:{id}`) — qaytish DARHOL.
 *            Buyurtmada `courierReturnDebt`, history `return_fee_courier_debt` + `return_fee_ava_covered`, `logistics_audit`.
 *   RETURN FUND / RETURNED — karta bilan AYNAN bir xil (`wholesaleReturnFund`, `completeReturn`, qoldiq +N).
 * Sotuvchiga pul YO'Q (sotuv bo'lmadi; avaFee olinmaydi — eskrou AYNAN goodsTotal, hammasi xaridorga).
 *
 * ── BANK O'TKAZMASI (`bank_transfer`, ega qarorlari 2026-11-13/14) ─────────
 * Tovar puli ILOVADAN TASHQARIDA (hisob-faktura bo'yicha bank o'tkazmasi). Ilova tovar puliga UMUMAN
 * aralashmaydi (ega, 2026-11-14): ushlamaydi, chiqarmaydi, qaytarmaydi; «tashqarida qaytaring» belgisi ham
 * yo'q. Ilovadagi pul — FAQAT kuryer (yetkazish) haqi, XARIDOR hamyonidan (`deliveryPaymentMethod: 'wallet'`):
 *   HOLD     Dr passenger_credit:{xaridor} / Cr escrow:wholesale:{id} = deliveryFee (`wholesaleHold:{id}`,
 *            kind `wholesale_delivery_hold`); `payment {status: held, amount: deliveryFee, payer: buyer,
 *            covers: delivery_fee}` — hamyon buyurtmasi bilan bir xil shakl, shuning uchun:
 *   CANCEL   (sotuvchi rad / muddat / bank to'lovi muddati / xaridor) — mavjud `refundOrder`: deliveryFee
 *            xaridorga (`wholesaleRefund:{id}`) + qoldiq +N;
 *   SHIP_FUND o'zgarmagan (deliveryFee → escrow:{shipmentId}) — eskrou AYNAN 0 qoladi;
 *   DELIVERED `releaseBank`: ledger yozuvi YO'Q (eskrou 0 ekani tranzaksiyada tekshiriladi), buyurtma
 *            delivered; AVA ulushi (muhr `private/settlement.avaFee`, `avaFeeCollection: 'statement'`) —
 *            buyurtma paytida OLINMAYDI, 10 kunlik admin hisoboti orqali (demand `adminGetWholesaleFeeStatement`);
 *   REFUSED  hamyon qoidasi (`settleWalletRefusalInTx`, `goods: false`): tovar summasi qaytarilmaydi (u ilovada
 *            yo'q), qaytish haqi aybdordan (xaridor hamyoni / mas'ul kuryer + AVA qoplamasi), chiqish
 *            jo'natmasi `settleOutboundOnRefusal` (ishlanmagan LEG ulushi — xaridorga);
 *   LOST     `settleLost`: tovar puli yo'q (refunded 0), yetkazish haqi mas'ul kuryerdan xaridorga (hamyon qoidasi).
 *
 * ── S6: KARTA — YETKAZISH HAQINI XARIDOR TO'LAYDI (ega CONFIRMED 2026-11-13) ─────────────────
 * Yangi karta buyurtmasi belgisi `deliveryPaidBy: 'buyer'` (kvota muhridan). Xaridor eshik oldida FAQAT tovar
 * summasini sotuvchi kartasiga to'laydi. AVA ulushi — avvalgidek SOTUVCHI hamyonidan buyurtma paytida (avtomatik
 * yig'ilishi saqlanadi; sotuvchi balansi sharti endi faqat avaFee uchun):
 *   HOLD     Dr passenger_credit:{xaridor} deliveryFee / Cr escrow:wholesale:{id}   (`bonus:wholesaleHold:{id}`)
 *            Dr passenger_credit:{sotuvchi} avaFee     / Cr escrow:wholesale:{id}   (`bonus:wholesaleSellerFeeHold:{id}`, avaFee>0)
 *            `payment {status: held, amount: deliveryFee, payer: buyer, covers: delivery_fee, sellerFeeHold{amount,payerWalletUid}}`
 *   SHIP_FUND / RELEASE — eski karta bilan AYNI eskrou summalari (SHIP_FUND dan keyin eskrouda avaFee; RELEASE → AVA).
 *   CANCEL   deliveryFee → xaridor (`wholesaleRefund`), avaFee → sotuvchi (`wholesaleSellerFeeRefund`) + qoldiq +N.
 *   REFUSED  yetkazish/qaytish haqi — HAMYON ayb qoidalari (`settleWalletRefusalInTx` `newCard`), avaFee → sotuvchi
 *            (`wholesaleRefused`); sotuvchi qaytish haqini to'lamaydi (returnDebt/cardBlocked faqat ESKI karta).
 *            Xaridor rad hisoblagichi (`cardRefusals`, demand) — o'zgarmagan.
 *   LOST     yetkazish haqi mas'ul kuryerdan xaridorga (hamyon qoidasi, review bo'lsa ham); avaFee → sotuvchi (review'siz).
 * Belgisiz karta buyurtmasi (deploydan oldingi) — yuqoridagi 3b ESKI semantika, o'zgarmagan.
 *
 * ── S4: SOTUVCHINING O'Z YETKAZISHI (`deliveryMethod: 'self'`, ega CONFIRMED 2026-11-13/14) ────────────
 * deliveryFee 0 (narx tovar ichida), jo'natma/kuryer YO'Q. Demand: qabul → `startWholesaleSelfDelivery` (in_delivery)
 * → `completeWholesaleSelfDelivery` (xaridor kodi) → `selfDelivery.status: completed` → shu fayl `releaseSelf`:
 *   hamyon  — HOLD goodsTotal (xaridor) → RELEASE sotuvchiga sellerPayout + AVA avaFee (odatdagi);
 *   karta/bank — ilovada pul YO'Q (`payment.status: none`), AVA ulushi — 10 kunlik hisobot (`avaFeeCollection: statement`).
 *   Rad (`markWholesaleSelfDeliveryRefused`) — hamyon: goodsTotal xaridorga; karta/bank: pul yo'q; qoldiq — sotuvchi
 *   tovar qaytganini tasdiqlaganda (demand `completeWholesaleSelfReturn`).
 */

const { planBuyerDebtPayment } = require('./relay_cash');
const fnCaps = require('./function_caps'); // maxInstances чегаралари (эга 2026-12-06)
const i18n = require('./notif_i18n');
const { createFcmTokenCleanup } = require('./fcm_token_cleanup');
// Narx qoidasi — YAGONA manba (demand `quoteWholesaleOrder` nusxasi shunga paritet-testlangan).
const platformPricing = require('./platform_pricing');

const ORDERS = 'wholesale_orders';
const QUOTES = 'wholesale_quotes';
const STOCK = 'wholesale_stock';
const PRODUCTS = 'wholesale_products';
const HISTORY = 'history';
const PRIVATE = 'private';
const IDEMPOTENCY = 'wallet_idempotency';
const GATE_DOC = ['module_config', 'wholesale_orders_all'];

/**
 * Holat nomlari — manba `functions_demand/core/wholesale_orders.js` (yagona jadval).
 * Bu yerda faqat o'qiladi/boshlang'ich holat yoziladi; paritet testi:
 * functions/test/wholesale_orders.test.js.
 */
// Sotuvchi qabul/rad QILMAYDI (ega, 2026-10-31) — 'rejected' holati yo'q.
// 3-bosqich: `in_delivery`, `delivered` — faqat SYSTEM o'tishlari (shu fayl yozadi).
const STATUS = Object.freeze({
  PLACED: 'placed',
  CANCELLED: 'cancelled',
  IN_DELIVERY: 'in_delivery',
  DELIVERED: 'delivered',
  // 3b (karta): refused/returning/returned — shu fayl va demand; payment_dispute — faqat demand.
  REFUSED: 'refused',
  PAYMENT_DISPUTE: 'payment_dispute',
  RETURNING: 'returning',
  RETURNED: 'returned',
  // Yo'qolgan posilka (ega, 2026-10-31): faqat SYSTEM (`settleLost`, shu fayl).
  LOST: 'lost',
});
const REFUND_STATUSES = Object.freeze([STATUS.CANCELLED, STATUS.REFUSED]);
/** Paritet: demand `LOST_FROM_STATUSES` / `LOST_PAYMENT`. */
const LOST_FROM_STATUSES = Object.freeze([STATUS.IN_DELIVERY, STATUS.PAYMENT_DISPUTE]);
const LOST_PAYMENT = Object.freeze({ REFUNDED: 'refunded_lost', REVIEW: 'lost_review' });
/** relay `settleLoss` yakuniy holati (`functions/relay_escrow.js` LOSS_SETTLED bilan bir xil). */
const SHIPMENT_LOSS_SETTLED = 'loss_settled';
const REFUND_STATUS = Object.freeze({ PENDING: 'pending', DONE: 'done' });
/** Paritet: demand `core/wholesale_orders.js` (yagona jadval) — functions/test/wholesale_orders.test.js. */
const PAYMENT_METHOD = Object.freeze({ WALLET: 'wallet', CARD: 'card_on_delivery', BANK: 'bank_transfer' });
/**
 * Yetkazish haqini to'lash usuli (paritet: demand `DELIVERY_PAYMENT_METHODS`). S57 (ega 2026-11-14, S5): HAMMA
 * usulda (hamyon/karta/bank, AVA kuryeri) `wallet` (AVA hamyonidan ushlanadi) yoki `cash` (kuryerga naqd —
 * yetkazish haqi eskrouga TUSHMAYDI, SHIP_FUND YO'Q; jo'natmani demand `openWholesaleCashShipment` ochadi;
 * kuryer/AVA hisobi — `relay_cash.js`). Maydon yo'q (eski buyurtma) = `wallet`.
 */
const DELIVERY_PAYMENT_METHODS = Object.freeze(['wallet', 'cash']);
const DELIVERY_CASH = 'cash';
const CARD_PAYMENT = Object.freeze({
  AWAITING: 'awaiting', RECEIPT_SUBMITTED: 'receipt_submitted', CONFIRMED: 'confirmed', DISPUTED: 'disputed',
});
const CARD_REFUSAL_LIMIT = 2;
const RETURN_STATUS = Object.freeze({
  PENDING_SHIPMENT: 'pending_shipment', AWAITING_PAYMENT: 'awaiting_payment', IN_TRANSIT: 'in_transit', RETURNED: 'returned',
});
const methodOf = (doc) => {
  const m = (doc || {}).paymentMethod;
  if (m === PAYMENT_METHOD.CARD) return PAYMENT_METHOD.CARD;
  if (m === PAYMENT_METHOD.BANK) return PAYMENT_METHOD.BANK;
  return PAYMENT_METHOD.WALLET;
};
/**
 * Yetkazish haqini XARIDOR hamyonidan to'laganmi (hamyon + bank o'tkazmasi). Rad/yo'qolishda yetkazish va
 * qaytish haqi qoidalari (ayb, kuryer qarzi, ishlanmagan LEG ulushi xaridorga) — ikkalasida AYNAN bir xil.
 * Paritet: demand `deliveryPaidByBuyer`.
 */
/**
 * S6 (ega, 2026-11-13): yetkazish haqini HAMMA usulda XARIDOR to'laydi. Karta buyurtmasida yangi belgi
 * `deliveryPaidBy: 'buyer'` (kvota → buyurtma). Belgisiz (deploydan OLDIN yaratilgan) karta buyurtmasi —
 * ESKI semantika (kuryer haqi + AVA ulushi sotuvchi hamyonidan, `held_seller`) oxirigacha.
 * Paritet: demand `DELIVERY_PAID_BY` / `deliveryPaidByBuyer`.
 */
const DELIVERY_PAID_BY = Object.freeze({ BUYER: 'buyer' });
const isNewCard = (doc) => methodOf(doc) === PAYMENT_METHOD.CARD && (doc || {}).deliveryPaidBy === DELIVERY_PAID_BY.BUYER;
const buyerPaysDelivery = (doc) => methodOf(doc) !== PAYMENT_METHOD.CARD || isNewCard(doc);
/**
 * S4 (ega, 2026-11-13/14): SOTUVCHINING O'Z YETKAZISHI (`deliveryMethod: 'self'`). Yetkazish narxi tovar
 * narxi ICHIDA — deliveryFee 0, kuryer/relay jo'natmasi YO'Q. Maydon yo'q = `ava_courier` (eski buyurtma).
 * Paritet: demand `DELIVERY_METHOD` / `deliveryMethodOf`.
 */
const DELIVERY_METHOD = Object.freeze({ AVA_COURIER: 'ava_courier', SELF: 'self' });
const deliveryMethodOf = (doc) => ((doc || {}).deliveryMethod === DELIVERY_METHOD.SELF ? DELIVERY_METHOD.SELF : DELIVERY_METHOD.AVA_COURIER);
const isSelf = (doc) => deliveryMethodOf(doc) === DELIVERY_METHOD.SELF;
/** S57: yetkazish haqi kuryerga NAQD. Paritet: demand `WO.isCashDelivery`. */
const isCashDelivery = (doc) => !isSelf(doc) && (doc || {}).deliveryPaymentMethod === DELIVERY_CASH;
/**
 * Yetkazish BOSHLANGANMI (tovar puli/rad hisob-kitobi shartidan): hamyon usuli — SHIP_FUND o'tgan
 * (`payment.deliveryFunded`); naqd — relay jo'natmasi ochilgan (`cashDelivery.openedAt`, demand yozadi).
 */
const deliveryStarted = (doc) => (isCashDelivery(doc)
  ? !!(((doc || {}).cashDelivery || {}).openedAt)
  : ((doc || {}).payment || {}).deliveryFunded === true);
/** `order.selfDelivery.status` (demand yozadi; `completed` — default RELEASE ni ishga tushiradi). Paritet: demand. */
const SELF_STATUS = Object.freeze({
  PENDING: 'pending', IN_DELIVERY: 'in_delivery', COMPLETED: 'completed', REFUSED: 'refused', RETURNED: 'returned',
});
const SELF_COVERAGES = Object.freeze(['district', 'region', 'nation']);
const SELF_DROPOFFS = Object.freeze(['district_center', 'buyer_address']);
/** Kvotadagi o'z yetkazishi muhri → buyurtma (`status: pending`; noma'lum qiymat — null, o'ylab topilmaydi). */
function selfDeliverySnapshot(raw) {
  const r = raw && typeof raw === 'object' ? raw : {};
  return {
    status: SELF_STATUS.PENDING,
    coverage: SELF_COVERAGES.includes(r.coverage) ? r.coverage : null,
    dropoff: SELF_DROPOFFS.includes(r.dropoff) ? r.dropoff : null,
  };
}
/** Ushlanma holati: hamyon — xaridor (`held`), karta — sotuvchi (`held_seller`). */
const HELD_STATUSES = Object.freeze(['held', 'held_seller']);
/** O'z yetkazishi, karta/bank: ilovada pul YO'Q (tovar puli tashqarida, AVA ulushi — hisobot). */
const PAYMENT_NONE = 'none';
const SELLERS = 'wholesale_sellers';
const BUYER_STATS = 'wholesale_buyer_stats';
const SELLER_STATS = 'wholesale_seller_stats';
const RETURN_SOURCE = 'wholesale_return';

/** Reconcile: shundan eski `pending` qaytarishlar qayta ishlanadi (topshiriq: 10 daqiqa). */
const RECONCILE_MIN_AGE_MS = 10 * 60 * 1000;
const RECONCILE_LIMIT = 100;

/** relay `escrow:{shipmentId}` — `functions/relay_escrow.js` bilan BIR XIL nom. */
const SHIPMENTS = 'shipments';
const AVA_FEE_ACCOUNT = 'earnings:ava_wholesale_fee';
const shipmentEscrowAccount = (shipmentId) => `escrow:${shipmentId}`;

const escrowAccount = (orderId) => `escrow:wholesale:${orderId}`;
const holdKey = (orderId) => `wholesaleHold:${orderId}`;
const refundKey = (orderId) => `wholesaleRefund:${orderId}`;
/**
 * S6 yangi karta: AVA ulushi SOTUVCHI hamyonidan ALOHIDA ushlanma (xaridor yetkazish haqi — `holdKey`), ikkalasi
 * AYNI eskrouga (`escrow:wholesale:{id}`) — SHIP_FUND/RELEASE/rad eskrou summalari eski karta bilan bir xil qoladi.
 * Bekor qilinganda — `sellerFeeRefundKey` (xaridorga yetkazish haqi — `refundKey`).
 */
const sellerFeeHoldKey = (orderId) => `wholesaleSellerFeeHold:${orderId}`;
const sellerFeeRefundKey = (orderId) => `wholesaleSellerFeeRefund:${orderId}`;
/** 3-bosqich jurnal kalitlari (`journal_entries/{kalit}`, `postEntry` — `bonus:` prefiksisiz). */
const shipFundKey = (orderId) => `wholesaleShipFund:${orderId}`;
const releaseKey = (orderId) => `wholesaleRelease:${orderId}`;
/** 3b kalitlari: `bonus:` prefiksli (prepareBonusInTx) — refused, returnHold; `postEntry` — returnFund. */
const refusedKey = (orderId) => `wholesaleRefused:${orderId}`;
const returnHoldKey = (orderId) => `wholesaleReturnHold:${orderId}`;
const returnFundKey = (orderId) => `wholesaleReturnFund:${orderId}`;
const returnEscrowAccount = (orderId) => `escrow:wholesale_return:${orderId}`;
/** Hamyon rad: qaytish haqining qolgan qismi (birinchi ushlanma `returnHoldKey` qisman bo'lgan bo'lsa). */
const returnHoldRestKey = (orderId) => `wholesaleReturnHoldRest:${orderId}`;
/**
 * Hamyon rad, kuryer aybi (ega, 2026-11-01): kuryer hamyoni yetmasa qolgan qaytish haqini AVA VAQTINCHA qoplaydi
 * (qaytish darhol boshlanadi), qarz — `provider_capabilities/{accountId}.debt.logistics` (yo'qolish precedenti).
 * Hisob — `admin_clearing` (`prepareBonusInTx` standart moliyalash hisobi, kompaniya puli; yangi tur YO'Q).
 */
const returnAvaCoverKey = (orderId) => `wholesaleReturnAvaCover:${orderId}`;
const AVA_COVER_ACCOUNT = 'admin_clearing';
/**
 * Hamyon buyurtmasi rad etilganda AYB (ega, 2026-11-01) — sabab kodi → kim qaytish haqini to'laydi.
 * Kalitlar — demand `api/wholesale_failed.js` WALLET_REASONS bilan AYNAN bir xil (paritet testi:
 * functions_demand/test/wholesale_failed.test.js). `other` yo'q — demand hamyonda rad etadi.
 */
const WALLET_REFUSAL_FAULT = Object.freeze({
  customer_absent: 'buyer', customer_refused: 'buyer', courier_problem: 'courier',
});
/** Yo'qolish: `bonus:` prefiksli (prepareBonusInTx) — eskrou qoldig'i to'lovchiga. */
const lostKey = (orderId) => `wholesaleLost:${orderId}`;
/**
 * Yo'qolish, yetkazish haqi (ega, 2026-10-31): `bonus:` prefiksli (prepareBonusInTx) — mas'ul kuryer
 * hamyonidan xaridorga; admin yozgan kuryer to'lovi — `postEntry` (relay `relayLostPayment:{id}:{opId}` naqshi).
 */
const lostFeeKey = (orderId) => `wholesaleLostFee:${orderId}`;
const lostFeePaymentKey = (orderId, opId) => `wholesaleLostFeePayment:${orderId}:${opId}`;
/**
 * S57 (PROPOSED): relay zanjiri yig'ilmadi (shipment `wholesale_refund_pending`) — yetkazish haqi relay
 * eskrousidan BUYURTMA eskrousiga qaytadi: Dr escrow:{shipmentId} / Cr escrow:wholesale:{orderId} (`postEntry`).
 * Shundan keyin buyurtma `cancelled` (`courier_chain_expired`) va odatdagi `refundOrder` hammasini qaytaradi.
 */
const chainExpiredKey = (orderId) => `wholesaleChainExpired:${orderId}`;
/**
 * XARIDOR QARZINI HAMYONDAN TO'LASH (ega CONFIRMED 2026-11-15, A varianti — «Тўлаш» tugmasi), callable
 * `payWholesaleBuyerDebt({orderId})`. Qarz turlari:
 *   `returnDebt.kind == 'cash_refusal'` (S57 naqd rad, to'lanmadi) — BITTA `postEntry`, kalit `wholesaleBuyerDebtPay:{id}`:
 *     Dr passenger_credit:{xaridor} amount / Cr admin_clearing avaCovered / Cr passenger_credit:{yig'uvchi} keep − serviceFee /
 *     Cr earnings:ava_courier_service_fee serviceFee / Cr earnings:ava_logistics_fee platformShare (`relay_cash.planBuyerDebtPayment`);
 *     AYNI tranzaksiyada `returnDebt: null` + `returnDebtPaid {status: paid, paidAt, paidEntryId, components}`,
 *     shipment `deliveryPayment.buyerDebt.status: paid`, history `buyer_debt_paid`, `logistics_audit`, wallet_ledger.
 *     `returnDebt` NULL qilinadi (hamyon radi bilan bir xil: `returnDebtSettledAt`) — demand `buyerHasOpenDebt`
 *     (`returnDebt.payer == 'buyer'`) shu bilan naqdni qayta ochadi (demand o'zgarmaydi).
 *   hamyon/bank/yangi karta radi (`returnDebt.payer == 'buyer'`, kind yo'q) — MAVJUD mexanizm `fundReturn` (reconcile
 *     har 10 daqiqada qiladigan ish: `wholesaleReturnHoldRest` → `wholesaleReturnFund`), faqat darhol.
 */
const buyerDebtPayKey = (orderId) => `wholesaleBuyerDebtPay:${orderId}`;
const DEBT_KIND_CASH = 'cash_refusal';
const CHAIN_EXPIRED_REASON = 'courier_chain_expired';
const SHIPMENT_WHOLESALE_REFUND_PENDING = 'wholesale_refund_pending';
/** Relay yo'qolish hujjatlari — `functions/relay_escrow.js` bilan AYNAN bir xil nomlar (o'sha fayl O'ZGARMAYDI). */
const LOSS_INCIDENTS = 'logistics_incidents';
const PROVIDER_CAPS = 'provider_capabilities';
const LOGISTICS_AUDIT = 'logistics_audit';
/**
 * Relay hisob/kalitlari — `functions/relay_escrow.js` bilan AYNAN bir xil (o'sha fayl O'ZGARMAYDI;
 * paritet + «ikki yo'l bir vaqtda» testi: functions/test/wholesale_card_cf.test.js). Rad etilgan karta
 * buyurtmasining CHIQISH jo'natmasi shu kalitlar bilan yopiladi — relay keyinroq o'z EARNED/RELEASE'ini
 * yursa ham ledger idempotentligi ikkinchi to'lovni bermaydi; kuryer to'lovi triggeri
 * `relayEarned:*` yozuvlarini ko'radi.
 */
const RELAY_ACCRUAL_ACCOUNT = 'platform_accrual';
const RELAY_FEE_ACCOUNT = 'earnings:ava_logistics_fee';
const relayEarnedKey = (shipmentId, legId) => `relayEarned:${shipmentId}:${legId}`;
const relayReleaseKey = (shipmentId) => `relayRelease:${shipmentId}`;
/**
 * Sotuvchi kartasi bormi (`wholesale_sellers/{tel}/private/payout`, server-only). Karta
 * 2026-10-31 dan Cloud KMS bilan SHIFRLANGAN (demand `setWholesaleSellerCard`):
 * `cardNumberEnc` + `holderNameEnc` = `kms:v1:<base64>`, `last4` = 4 raqam. Shifrlashdan
 * oldingi ochiq hujjat (`cardNumber` 16 raqam + `holderName`) ham qabul qilinadi (migratsiya
 * `functions_demand/tools/encrypt_seller_cards.js`). Bu yerda DEKRIPT YO'Q — faqat «bor/yo'q».
 * Demand `api/wholesale_card.js payoutCardShape` bilan AYNAN bir xil qoida
 * (paritet testi: functions_demand/test/wholesale_card.test.js).
 */
const CARD_ENC_PREFIX = 'kms:v1:';
const CARD_ENC_MAX = 4096;
function isCardEncValue(v) {
  return typeof v === 'string' && v.startsWith(CARD_ENC_PREFIX) && v.length > CARD_ENC_PREFIX.length
    && v.length <= CARD_ENC_MAX && /^[A-Za-z0-9+/]+={0,2}$/.test(v.slice(CARD_ENC_PREFIX.length));
}
function payoutDocHasCard(d) {
  const x = d || {};
  if (isCardEncValue(x.cardNumberEnc) && isCardEncValue(x.holderNameEnc) && typeof x.last4 === 'string' && /^\d{4}$/.test(x.last4)) {
    return true;
  }
  return typeof x.cardNumber === 'string' && /^\d{16}$/.test(x.cardNumber) && typeof x.holderName === 'string' && x.holderName !== '';
}
const OUTBOUND_SETTLE_STATUSES = Object.freeze([STATUS.REFUSED, STATUS.RETURNING, STATUS.RETURNED]);
/**
 * Relay jo'natmasi qabul qiluvchiga HAQIQATAN topshirilganmi (tovar puli shundan keyin).
 * `closed` yolg'iz yetmaydi: yo'qolgan posilka ham `lost → closed` bo'ladi — shuning uchun
 * `deliveredAt` (faqat `confirmDelivery` yozadi) SHART, yo'qolish/nizo to'lov holatlari — YO'Q.
 */
const SHIPMENT_HOLD_PAYMENT = Object.freeze(['loss_pending', 'loss_settled', 'escrow_frozen']);
function isShipmentDelivered(s) {
  const d = s || {};
  return (d.status === 'delivered' || d.status === 'closed')
    && d.deliveredAt != null
    && !SHIPMENT_HOLD_PAYMENT.includes(d.paymentStatus);
}

const isInt = (n) => typeof n === 'number' && Number.isInteger(n);
const isPosInt = (n) => isInt(n) && n > 0;

function msOf(v) {
  if (v == null) return null;
  if (typeof v.toMillis === 'function') return v.toMillis();
  if (v instanceof Date) return v.getTime();
  return null;
}

/** Muhrlangan kvota summalari izchilmi (server yozgan, lekin pul yechishdan oldin qayta tekshiriladi). */
function quoteAmountsOk(q) {
  const d = q || {};
  return isPosInt(d.qty) && isPosInt(d.unitPrice) && isPosInt(d.goodsTotal)
    && isInt(d.deliveryFee) && d.deliveryFee >= 0 && isPosInt(d.total)
    && d.goodsTotal === d.unitPrice * d.qty
    && d.total === d.goodsTotal + d.deliveryFee
    && Number.isSafeInteger(d.total)
    && isInt(d.avaFee) && d.avaFee >= 0 && isInt(d.sellerPayout)
    && d.avaFee + d.sellerPayout === d.goodsTotal
    && isInt(d.avaFeeBps) && isInt(d.feeVersion);
}

/**
 * Qadoqning HOZIRGI bir dona narxi (ega, 2026-11-20: kvotadan keyin narx o'zgarsa — eskirgan kvota bilan
 * pul yechilmaydi, narx qayta hisoblanadi). Qadoq tanlash — demand `resolvePack` (`packIdsOf`) bilan AYNAN
 * bir xil: haqiqiy qadoq = id p1..p9 (default emas), yorliq va pog'ona bor, takrorsiz, ko'pi bilan 5; qadoqsiz
 * eski mahsulotda faqat `default` (mahsulot darajasidagi `priceTiers`). Narx — `platform_pricing`
 * (`cleanTiers` + `unitPriceForQty`, pog'onali). Paritet testi: test/wholesale_orders.test.js.
 * @returns {number|null} qadoq/narx yo'q bo'lsa null.
 */
const WS_PACK_ID_RE = /^(p[1-9]|default)$/;
const WS_DEFAULT_PACK = 'default';
const WS_MAX_PACKS = 5;
function currentPackUnitPrice(product, packId, qty) {
  const p = product || {};
  const raw = Array.isArray(p.packs) ? p.packs : [];
  const valid = [];
  for (const x of raw) {
    const id = x && typeof x.id === 'string' ? x.id.trim() : '';
    const label = x && typeof x.label === 'string' ? x.label.trim() : '';
    const tiers = x && Array.isArray(x.priceTiers) ? x.priceTiers : [];
    if (!WS_PACK_ID_RE.test(id) || id === WS_DEFAULT_PACK || !label || !tiers.length) continue;
    if (valid.includes(id)) continue;
    valid.push(id);
    if (valid.length >= WS_MAX_PACKS) break;
  }
  let rawTiers;
  if (!valid.length) {
    if (packId !== WS_DEFAULT_PACK) return null;
    rawTiers = p.priceTiers;
  } else {
    if (!valid.includes(packId)) return null;
    // demand `resolvePack` kabi: shu ID li BIRINCHI yozuv.
    const hit = raw.find((x) => x && typeof x.id === 'string' && x.id.trim() === packId);
    rawTiers = (hit || {}).priceTiers;
  }
  const tiers = platformPricing.cleanTiers(rawTiers);
  if (!tiers.length) return null;
  return platformPricing.unitPriceForQty({ priceTiers: tiers }, qty, platformPricing.PRICING_VERSION_TIERED);
}

function attachWholesaleOrders(exportsObj, deps) {
  const {
    functions, db, admin, callerPhone, canonicalUid, settlementLedger, requireCallerRoles, now: nowFn,
    // S57: `attachRelayCash` natijasi (ixtiyoriy) — naqd raddagi qaytish eskrousini darhol o'tkazish uchun.
    relayCash,
  } = deps;
  const now = () => (nowFn ? nowFn() : new Date());
  const HttpsError = functions.https.HttpsError;
  const inc = (n) => admin.firestore.FieldValue.increment(n);
  /** User-facing matn (uz) + ichki `details.reason` (25-band). */
  const fail = (status, message, reason, extra) => new HttpsError(status, message, { reason, ...(extra || {}) });

  function log(action, fields) {
    console.log(JSON.stringify({ module: 'wholesale_orders', action, ...fields }));
  }
  function logError(action, fields) {
    console.error(JSON.stringify({ module: 'wholesale_orders', action, result: 'failed', ...fields }));
  }
  // Ўлик FCM токенини тозалаш (эга 2026-12-14).
  const fcmCleanup = createFcmTokenCleanup({ db, FieldValue: admin.firestore.FieldValue });

  /** `users/{12}` yoki eski `users/{9}` — hamyon egasi hujjati ID'si. */
  async function walletUidOf(uid12) {
    for (const id of [uid12, uid12.slice(3)]) {
      const s = await db.collection('users').doc(id).get();
      if (s.exists) return id;
    }
    return null;
  }

  /** Hamyon ko'zgusi — restoran `commitFeeInTx` / `postEntry(mirrorBonus)` bilan bir xil. */
  function mirrorWallet(t, walletUid, delta, type, orderId, when, meta) {
    const userRef = db.collection('users').doc(walletUid);
    t.set(userRef, { bonusBalance: inc(delta), balanceUpdatedAt: when }, { merge: true });
    t.set(userRef.collection('wallet_ledger').doc(), {
      type, amount: delta, module: 'wholesale', refType: 'wholesale_order', refId: orderId,
      meta: meta || {}, createdAt: when, createdBy: 'server',
    });
  }

  function replay(idem, quoteId) {
    if (String(idem.quoteId || '') !== quoteId) {
      throw fail('failed-precondition', 'Bu so\'rov boshqa buyurtma uchun ishlatilgan', 'idempotency_key_reused');
    }
    return { ok: true, orderId: String(idem.orderId), status: STATUS.PLACED, idempotent: true };
  }

  // ── BUYURTMA: kvota → pul ushlash → qoldiq −N (bitta tranzaksiya) ─────
  async function place(data, context) {
    const started = Date.now();
    if (!context || !context.auth) throw fail('unauthenticated', 'Telefon bilan kiring', 'auth_required');
    const uid = canonicalUid(callerPhone(context));
    if (!/^998\d{9}$/.test(uid)) throw fail('unauthenticated', 'Telefon bilan kiring', 'phone_token_required');
    const d = data || {};
    const quoteId = String(d.quoteId || '').trim();
    if (!/^[A-Za-z0-9_-]{1,128}$/.test(quoteId)) throw fail('invalid-argument', 'Narx so\'rovi topilmadi', 'quote_required');
    const clientRequestId = String(d.clientRequestId || '').trim();
    if (!/^[A-Za-z0-9_-]{8,80}$/.test(clientRequestId)) {
      throw fail('invalid-argument', 'So\'rov identifikatori noto\'g\'ri', 'client_request_id_invalid');
    }
    const idemRef = db.collection(IDEMPOTENCY).doc(`wholesale_place_${uid}_${clientRequestId}`);
    const quoteRef = db.collection(QUOTES).doc(quoteId);

    try {
      // 1) Tez yo'l: takror chaqiruv (tarmoq qayta urinishi) — o'sha buyurtma.
      const idem0 = await idemRef.get();
      if (idem0.exists) {
        const r = replay(idem0.data() || {}, quoteId);
        log('place', { result: 'already', orderId: r.orderId, quoteId, durationMs: Date.now() - started });
        return r;
      }
      // 2) Kill switch (42-band). Bosqich/sinovchi — kvotada tekshirilgan (15 daqiqa ichida).
      const gate = await db.collection(GATE_DOC[0]).doc(GATE_DOC[1]).get();
      if (!gate.exists || (gate.data() || {}).enabled !== true) {
        throw fail('unavailable', 'Ulgurji buyurtma hozir ishlamayapti', 'module_disabled');
      }
      const walletUid = await walletUidOf(uid);
      if (!walletUid) throw fail('failed-precondition', 'Hisob topilmadi', 'user_not_found');

      // 3b: to'lov usuli kvotada muhrlangan. Karta — ushlanma SOTUVCHI hamyonidan: uning
      // hujjati tranzaksiyadan oldin aniqlanadi (ledger o'qishi uchun), tekshiruv — ichida.
      const q0s = await quoteRef.get();
      const q0 = q0s.exists ? (q0s.data() || {}) : {};
      const method = methodOf(q0);
      const isCard = method === PAYMENT_METHOD.CARD;
      // Bank o'tkazmasi: xaridor hamyonidan FAQAT yetkazish haqi (tovar puli ilovadan tashqarida).
      const isBank = method === PAYMENT_METHOD.BANK;
      // S4: o'z yetkazishi (deliveryFee 0, jo'natma yo'q). S6: yangi karta — yetkazish haqi XARIDORdan,
      // AVA ulushi sotuvchidan (alohida ushlanma). Belgisiz karta kvotasi (deploydan oldingi) — ESKI karta.
      const self = isSelf(q0);
      const newCard = isCard && !self && q0.deliveryPaidBy === DELIVERY_PAID_BY.BUYER;
      const legacyCard = isCard && !self && !newCard;
      // S57: yetkazish haqi kuryerga NAQD — hamyondan ushlanmaydi (kvota muhri).
      const cash = !self && q0.deliveryPaymentMethod === DELIVERY_CASH;
      // Ilovada pul YO'Q: o'z yetkazishi + karta/bank (tovar puli tashqarida, AVA ulushi — hisobot); S57: bank + naqd.
      const noMoney = (self && (isCard || isBank)) || (cash && isBank);
      const needSellerWallet = legacyCard || (newCard && isPosInt(q0.avaFee));
      const sellerKey = isCard ? canonicalUid(q0.sellerId || '') : '';
      const sellerWalletUid = needSellerWallet && /^998\d{9}$/.test(sellerKey) ? await walletUidOf(sellerKey) : null;

      const orderRef = db.collection(ORDERS).doc();
      const orderId = orderRef.id;
      const when = now();

      const out = await db.runTransaction(async (t) => {
        // ── READ fazasi ──
        const [idemSnap, qSnap] = await Promise.all([t.get(idemRef), t.get(quoteRef)]);
        if (idemSnap.exists) return { replay: idemSnap.data() || {} };
        if (!qSnap.exists) throw fail('not-found', 'Narx so\'rovi topilmadi', 'quote_not_found');
        const q = qSnap.data() || {};
        if (canonicalUid(q.buyerId) !== uid) throw fail('permission-denied', 'Bu narx so\'rovi sizniki emas', 'quote_not_yours');
        if (q.used === true) throw fail('failed-precondition', 'Narx so\'rovi allaqachon ishlatilgan', 'quote_used');
        const exp = msOf(q.expiresAt);
        if (exp == null || exp <= when.getTime()) {
          throw fail('failed-precondition', 'Narx eskirdi. Qaytadan hisoblang', 'quote_expired');
        }
        if (!quoteAmountsOk(q) || !q.productId || !q.packId || !q.sellerId) {
          throw fail('failed-precondition', 'Narx so\'rovi yaroqsiz. Qaytadan hisoblang', 'quote_invalid');
        }
        // Muhr tranzaksiyadan oldingi o'qish bilan bir xil bo'lishi shart (usul / sotuvchi).
        const invalidQuote = () => fail('failed-precondition', 'Narx so\'rovi yaroqsiz. Qaytadan hisoblang', 'quote_invalid');
        if (methodOf(q) !== method || (isCard && canonicalUid(q.sellerId) !== sellerKey)
          || isSelf(q) !== self || (isCard && !self && (q.deliveryPaidBy === DELIVERY_PAID_BY.BUYER) !== newCard)
          || (!self && (q.deliveryPaymentMethod === DELIVERY_CASH) !== cash)) {
          throw invalidQuote();
        }
        // S57: naqd faqat yetkazish haqini xaridor to'laydigan usullarda (eski karta — yo'q) va haq musbat.
        if (cash && (legacyCard || !isPosInt(q.deliveryFee))) throw invalidQuote();
        // S4: o'z yetkazishi — yetkazish haqi AYNAN 0 (narx tovar ichida), jami = tovar summasi.
        if (self && (q.deliveryFee !== 0 || q.total !== q.goodsTotal)) throw invalidQuote();
        // Eski karta: bitta ushlanma sotuvchidan (deliveryFee + avaFee).
        const cardHold = legacyCard ? q.deliveryFee + q.avaFee : 0;
        if (legacyCard && (!isPosInt(cardHold) || (q.cardHold !== undefined && q.cardHold !== cardHold))) throw invalidQuote();
        // S6 yangi karta: xaridordan yetkazish haqi (musbat — relay eskrouga o'tadi), sotuvchidan AVA ulushi (0 bo'lishi mumkin).
        // S57 naqd: yetkazish haqi xaridor hamyonidan USHLANMAYDI (0), AVA ulushi — sotuvchidan avvalgidek.
        const buyerDeliveryHold = newCard && !cash ? q.deliveryFee : 0;
        const sellerFeeHold = newCard ? q.avaFee : 0;
        if (newCard && ((!cash && !isPosInt(buyerDeliveryHold)) || q.cardHold !== undefined
          || (q.sellerFeeHold !== undefined && q.sellerFeeHold !== sellerFeeHold))) {
          throw invalidQuote();
        }
        if ((legacyCard || (newCard && sellerFeeHold > 0)) && !sellerWalletUid) {
          throw fail('failed-precondition', 'Bu buyurtmani karta orqali to\'lab bo\'lmaydi', 'seller_balance_insufficient');
        }
        // Bank: yetkazish haqi musbat (u ushlanadi va relay eskrouga o'tadi), kvota muhri mos, to'lash usuli
        // hozircha FAQAT hamyon (naqd kuryerga — keyingi bosqich, aniq kod bilan rad). O'z yetkazishida — ushlanma yo'q.
        const bankHold = isBank && !self && !cash ? q.deliveryFee : 0;
        if (isBank && !self && ((!cash && !isPosInt(bankHold)) || (q.bankHold !== undefined && q.bankHold !== bankHold))) {
          throw invalidQuote();
        }
        // Bank — avvalgidek (yo'q = wallet); S57: naqd — har usulda buyurtmaga yoziladi.
        let deliveryPaymentMethod = null;
        if (cash) deliveryPaymentMethod = DELIVERY_CASH;
        else if (isBank && !self) {
          deliveryPaymentMethod = q.deliveryPaymentMethod === undefined || q.deliveryPaymentMethod === null ? 'wallet' : q.deliveryPaymentMethod;
        }
        if (deliveryPaymentMethod !== null && !DELIVERY_PAYMENT_METHODS.includes(deliveryPaymentMethod)) {
          throw fail('failed-precondition', 'Yetkazish haqini to\'lash usuli noto\'g\'ri', 'delivery_payment_method_unsupported');
        }
        const productRef = db.collection(PRODUCTS).doc(String(q.productId));
        const stockRef = db.collection(STOCK).doc(String(q.productId));
        const [pSnap, sSnap] = await Promise.all([t.get(productRef), t.get(stockRef)]);
        // Karta: sotuvchi kartasi, qaytish qarzi bloki, xaridor rad hisoblagichi — kvotadan
        // keyin o'zgargan bo'lishi mumkin, shuning uchun tranzaksiyada QAYTA o'qiladi.
        let cardCtx = null;
        if (isCard) {
          const payoutIds = [...new Set([String(q.sellerId), sellerKey, sellerKey.slice(3)])];
          const [payoutSnaps, sStatsSnap, bStatsSnap] = await Promise.all([
            Promise.all(payoutIds.map((id) => t.get(db.collection(SELLERS).doc(id).collection(PRIVATE).doc('payout')))),
            t.get(db.collection(SELLER_STATS).doc(sellerKey)),
            t.get(db.collection(BUYER_STATS).doc(uid)),
          ]);
          cardCtx = {
            hasCard: payoutSnaps.some((p) => p.exists && payoutDocHasCard(p.data())),
            blocked: sStatsSnap.exists && (sStatsSnap.data() || {}).cardBlocked === true,
            refusals: bStatsSnap.exists && isInt((bStatsSnap.data() || {}).cardRefusals) ? (bStatsSnap.data() || {}).cardRefusals : 0,
          };
        }
        // Ushlanma kimning hamyonidan: hamyon/bank/yangi karta — xaridor, eski karta — sotuvchi; o'z yetkazishi
        // karta/bank — ushlanma YO'Q. Yangi karta: + sotuvchidan AVA ulushi (AYNI eskrou, alohida kalit).
        const payerWalletUid = legacyCard ? sellerWalletUid : walletUid;
        const ledger = noMoney ? null : await settlementLedger.prepareBonusInTx(t, db, payerWalletUid, {
          fundingAccount: escrowAccount(orderId), idempotencyKey: holdKey(orderId),
        });
        const sellerLedger = newCard && sellerFeeHold > 0
          ? await settlementLedger.prepareBonusInTx(t, db, sellerWalletUid, {
            fundingAccount: escrowAccount(orderId), idempotencyKey: sellerFeeHoldKey(orderId),
          })
          : null;

        // ── TEKSHIRUVLAR (kvota eskirgan bo'lishi mumkin) ──
        if (!pSnap.exists || (pSnap.data() || {}).status !== 'active') {
          throw fail('failed-precondition', 'Mahsulot hozir sotuvda emas', 'product_unavailable');
        }
        // Ega (2026-11-20): kvotadan keyin narx o'zgargan bo'lsa (chegirma boshlandi/tugadi, sotuvchi tahriri) —
        // eskirgan kvota bilan pul YECHILMAYDI. Narx tranzaksiyada o'qilgan mahsulotdan kvota bilan AYNI qoida
        // bo'yicha qayta hisoblanadi. Sabab kodi ataylab `quote_expired`: eski va hozirgi ilova uni allaqachon
        // «kvota eskirdi → qayta hisoblash» deb ishlaydi (yangi kvota yangi narxni ko'rsatadi); yangi ilova
        // `details.priceChanged` / `errorCode: QUOTE_PRICE_CHANGED` bo'yicha «Нарх ўзгарди» matnini ko'rsatadi.
        const nowUnitPrice = currentPackUnitPrice(pSnap.data(), String(q.packId), q.qty);
        const nowGoodsTotal = nowUnitPrice === null ? null : nowUnitPrice * q.qty;
        if (nowGoodsTotal !== q.goodsTotal) {
          throw fail('failed-precondition', 'Narx o\'zgardi. Yangi narx bilan qayta tasdiqlang', 'quote_expired', {
            priceChanged: true,
            errorCode: 'QUOTE_PRICE_CHANGED',
            quoteUnitPrice: q.unitPrice,
            quoteGoodsTotal: q.goodsTotal,
            unitPrice: nowUnitPrice,
            goodsTotal: Number.isSafeInteger(nowGoodsTotal) ? nowGoodsTotal : null,
          });
        }
        const st = sSnap.exists ? (sSnap.data() || {}) : {};
        const packs = st.packs && typeof st.packs === 'object' ? st.packs : {};
        const available = packs[q.packId];
        if (!isInt(available) || available < 0) {
          throw fail('failed-precondition', 'Sotuvchi qoldiqni kiritmagan', 'stock_unknown');
        }
        if (available < q.qty) {
          throw fail('failed-precondition', 'Omborda yetarli emas', 'insufficient_stock', { available });
        }
        if ((ledger && ledger.jExists) || (sellerLedger && sellerLedger.jExists)) throw fail('aborted', 'Qayta urinib ko\'ring', 'hold_conflict');
        // Xaridordan ushlanadigan summa (hamyon — jami; bank/yangi karta — yetkazish haqi).
        // S57: hamyon + naqd — FAQAT tovar summasi (yetkazish haqi eshik oldida kuryerga).
        let buyerHold = cash ? q.goodsTotal : q.total;
        if (isCard) buyerHold = buyerDeliveryHold;
        else if (isBank) buyerHold = bankHold;
        if (isCard) {
          const no = (reason) => fail('failed-precondition', 'Bu buyurtmani karta orqali to\'lab bo\'lmaydi', reason);
          if (!cardCtx.hasCard) throw no('seller_no_card');
          if (cardCtx.blocked) throw no('seller_debt');
          if (cardCtx.refusals >= CARD_REFUSAL_LIMIT) throw no('buyer_limited');
          // Sotuvchi balansi xaridorga OSHKOR QILINMAYDI (faqat sabab kodi).
          if (legacyCard && ledger.pcPrev < cardHold) throw no('seller_balance_insufficient');
          if (sellerLedger && sellerLedger.pcPrev < sellerFeeHold) throw no('seller_balance_insufficient');
        }
        if (!noMoney && !legacyCard && ledger.pcPrev < buyerHold) {
          throw fail('failed-precondition', 'Hamyonda mablag\' yetarli emas', 'insufficient_balance', {
            required: buyerHold, balance: ledger.pcPrev,
          });
        }

        // ── WRITE fazasi ──
        const nextPacks = { ...packs, [q.packId]: available - q.qty };
        const version = (isInt(st.version) ? st.version : 0) + 1;
        t.set(stockRef, {
          productId: String(q.productId),
          sellerId: String(st.sellerId || q.sellerId),
          packs: nextPacks,
          version,
          updatedAt: when,
        });
        t.set(stockRef.collection(HISTORY).doc(`v${version}`), {
          kind: 'order_hold', from: packs, to: nextPacks, packId: q.packId, qty: q.qty,
          orderId, by: 'system', at: when, version,
        });
        t.update(quoteRef, { used: true, usedAt: when, orderId });

        if (noMoney) {
          // O'z yetkazishi, karta/bank: ilovada pul harakati YO'Q (ledger yozuvi yo'q).
        } else if (newCard) {
          // S6 (ega, 2026-11-13): yetkazish haqi — XARIDOR hamyonidan; AVA ulushi — SOTUVCHI hamyonidan (avtomatik
          // yig'iladi, eski karta bilan bir xil). Ikkalasi AYNI eskrouga — eskrou = deliveryFee + avaFee.
          // S57 naqd: xaridor ushlanmasi YO'Q (yetkazish haqi kuryerga), eskrou = avaFee.
          if (buyerDeliveryHold > 0) settlementLedger.commitBonusInTx(t, ledger, {
            delta: -buyerDeliveryHold,
            kind: 'wholesale_delivery_hold',
            refType: 'wholesale_order',
            refId: orderId,
            meta: {
              module: 'wholesale', paymentMethod: method, deliveryPaidBy: DELIVERY_PAID_BY.BUYER, productId: q.productId, packId: q.packId, qty: q.qty,
              deliveryFee: q.deliveryFee,
            },
            postedBy: uid,
            postedRole: 'client',
          });
          if (buyerDeliveryHold > 0) {
            mirrorWallet(t, walletUid, -buyerDeliveryHold, 'wholesale_delivery_hold', orderId, when, {
              deliveryFee: q.deliveryFee, paymentMethod: method,
            });
          }
          if (sellerLedger) {
            // Eskrou shu tranzaksiyada ikkinchi marta: birinchi yozuvdan keyingi balansdan (liability: + haq).
            sellerLedger.fundPrev = ledger.fundPrev + buyerDeliveryHold;
            settlementLedger.commitBonusInTx(t, sellerLedger, {
              delta: -sellerFeeHold,
              kind: 'wholesale_seller_fee_hold',
              refType: 'wholesale_order',
              refId: orderId,
              meta: { module: 'wholesale', paymentMethod: method, avaFee: q.avaFee, avaFeeBps: q.avaFeeBps },
              postedBy: 'system',
              postedRole: 'system',
            });
            mirrorWallet(t, sellerWalletUid, -sellerFeeHold, 'wholesale_seller_fee_hold', orderId, when, { avaFee: q.avaFee });
          }
        } else if (legacyCard) {
          // Kuryer haqi + AVA ulushi — SOTUVCHI hamyonidan (ega, 2026-10-31). Xaridor hamyoniga tegilmaydi.
          settlementLedger.commitBonusInTx(t, ledger, {
            delta: -cardHold,
            kind: 'wholesale_card_hold',
            refType: 'wholesale_order',
            refId: orderId,
            meta: {
              module: 'wholesale', paymentMethod: method, productId: q.productId, packId: q.packId, qty: q.qty,
              deliveryFee: q.deliveryFee, avaFee: q.avaFee,
            },
            postedBy: 'system',
            postedRole: 'system',
          });
          mirrorWallet(t, sellerWalletUid, -cardHold, 'wholesale_card_hold', orderId, when, {
            deliveryFee: q.deliveryFee, avaFee: q.avaFee,
          });
        } else if (isBank && !self) {
          // Bank o'tkazmasi: FAQAT yetkazish haqi — xaridor hamyonidan (tovar puli ilovaga kirmaydi).
          settlementLedger.commitBonusInTx(t, ledger, {
            delta: -bankHold,
            kind: 'wholesale_delivery_hold',
            refType: 'wholesale_order',
            refId: orderId,
            meta: {
              module: 'wholesale', paymentMethod: method, deliveryPaymentMethod, productId: q.productId, packId: q.packId, qty: q.qty,
              deliveryFee: q.deliveryFee,
            },
            postedBy: uid,
            postedRole: 'client',
          });
          mirrorWallet(t, walletUid, -bankHold, 'wholesale_delivery_hold', orderId, when, {
            deliveryFee: q.deliveryFee, paymentMethod: method,
          });
        } else {
          // Hamyon: tovar + yetkazish (avvalgidek); S57 naqd — FAQAT tovar summasi (`buyerHold`).
          settlementLedger.commitBonusInTx(t, ledger, {
            delta: -buyerHold,
            kind: 'wholesale_hold',
            refType: 'wholesale_order',
            refId: orderId,
            meta: {
              module: 'wholesale', productId: q.productId, packId: q.packId, qty: q.qty,
              goodsTotal: q.goodsTotal, deliveryFee: q.deliveryFee, ...(cash ? { deliveryPaymentMethod: DELIVERY_CASH } : {}),
            },
            postedBy: uid,
            postedRole: 'client',
          });
          mirrorWallet(t, walletUid, -buyerHold, 'wholesale_hold', orderId, when, {
            goodsTotal: q.goodsTotal, deliveryFee: q.deliveryFee, ...(cash ? { deliveryPaymentMethod: DELIVERY_CASH } : {}),
          });
        }

        t.set(orderRef, {
          buyerId: uid,
          buyerWalletUid: walletUid,
          sellerId: String(q.sellerId),
          productId: String(q.productId),
          productTitle: String(q.productTitle || ''),
          packId: q.packId,
          packLabel: String(q.packLabel || ''),
          qty: q.qty,
          unitPrice: q.unitPrice,
          goodsTotal: q.goodsTotal,
          deliveryFee: q.deliveryFee,
          total: q.total,
          currency: 'UZS',
          delivery: q.delivery || null,
          origin: q.origin || null,
          destination: q.destination || null,
          quoteId,
          clientRequestId,
          status: STATUS.PLACED,
          historySeq: 1,
          paymentMethod: method,
          ...(deliveryPaymentMethod !== null ? { deliveryPaymentMethod } : {}),
          deliveryMethod: self ? DELIVERY_METHOD.SELF : DELIVERY_METHOD.AVA_COURIER,
          ...(newCard ? { deliveryPaidBy: DELIVERY_PAID_BY.BUYER } : {}),
          ...(self ? { selfDelivery: selfDeliverySnapshot(q.selfDelivery) } : {}),
          payment: noMoney ? {
            status: PAYMENT_NONE,
            amount: 0,
            payer: null,
            heldAt: when,
            escrowAccount: null,
            holdEntryId: null,
          } : newCard ? {
            status: 'held',
            amount: buyerDeliveryHold,
            payer: 'buyer',
            // S57 naqd: xaridor ushlanmasi 0 — yetkazish haqi eshik oldida kuryerga (`covers: none`).
            covers: cash ? 'none' : 'delivery_fee',
            heldAt: when,
            escrowAccount: escrowAccount(orderId),
            holdEntryId: buyerDeliveryHold > 0 ? `bonus:${holdKey(orderId)}` : null,
            sellerFeeHold: sellerFeeHold > 0 ? {
              status: 'held', amount: sellerFeeHold, payerWalletUid: sellerWalletUid, holdEntryId: `bonus:${sellerFeeHoldKey(orderId)}`,
            } : null,
          } : legacyCard ? {
            status: 'held_seller',
            amount: cardHold,
            payer: 'seller',
            payerWalletUid: sellerWalletUid,
            heldAt: when,
            escrowAccount: escrowAccount(orderId),
            holdEntryId: `bonus:${holdKey(orderId)}`,
          } : {
            status: 'held',
            amount: buyerHold,
            payer: 'buyer',
            ...(isBank ? { covers: 'delivery_fee' } : {}),
            ...(cash && !isBank ? { covers: 'goods' } : {}),
            heldAt: when,
            escrowAccount: escrowAccount(orderId),
            holdEntryId: `bonus:${holdKey(orderId)}`,
          },
          ...(isCard ? { cardPayment: { status: CARD_PAYMENT.AWAITING, confirmedAt: null } } : {}),
          stock: { packId: q.packId, qty: q.qty, decremented: true, restored: false },
          // 3-bosqich (relay) shu yerga `{shipmentId, ...}` yozadi.
          shipment: null,
          refundStatus: null,
          createdAt: when,
          updatedAt: when,
          statusUpdatedAt: when,
        });
        // Ichki qatlam (14-band): AVA ulushi va sotuvchi puli — klientga yopiq,
        // 3-bosqich RELEASE shu muhrdan o'qiydi.
        t.set(orderRef.collection(PRIVATE).doc('settlement'), {
          goodsTotal: q.goodsTotal,
          avaFeeBps: q.avaFeeBps,
          feeVersion: q.feeVersion,
          avaFee: q.avaFee,
          sellerPayout: q.sellerPayout,
          // Bank (va o'z yetkazishi karta/bank): AVA ulushi buyurtma/yetkazish paytida OLINMAYDI — 10 kunlik
          // hisobot orqali (demand). O'z yetkazishi hamyon — RELEASE da ushlanadi (odatdagidek).
          ...(isBank || noMoney ? { avaFeeCollection: 'statement' } : {}),
          createdAt: when,
        });
        t.set(orderRef.collection(HISTORY).doc('1'), {
          seq: 1, from: null, to: STATUS.PLACED, actor: 'buyer', actorId: uid, reason: '',
          meta: {
            quoteId,
            total: q.total,
            paymentMethod: method,
            ...(legacyCard ? { sellerHold: cardHold } : {}),
            ...(newCard ? { walletHold: buyerDeliveryHold, sellerHold: sellerFeeHold, deliveryPaidBy: DELIVERY_PAID_BY.BUYER } : {}),
            ...(isBank && !self ? { walletHold: bankHold, deliveryPaymentMethod } : {}),
            ...(cash ? { deliveryPaymentMethod: DELIVERY_CASH, cashToCourier: q.deliveryFee, walletHold: noMoney ? 0 : buyerHold } : {}),
            deliveryMethod: self ? DELIVERY_METHOD.SELF : DELIVERY_METHOD.AVA_COURIER,
          },
          at: when,
        });
        t.set(idemRef, {
          kind: 'wholesale_place', orderId, quoteId, buyerId: uid, createdAt: when,
        });
        let held = buyerHold;
        if (legacyCard) held = cardHold;
        else if (noMoney) held = 0;
        return {
          orderId, total: q.total, productId: q.productId, packId: q.packId, qty: q.qty, held, sellerHeld: sellerFeeHold,
        };
      });

      if (out.replay) {
        const r = replay(out.replay, quoteId);
        log('place', { result: 'already', orderId: r.orderId, quoteId, durationMs: Date.now() - started });
        return r;
      }
      log('place', {
        result: 'ok', orderId: out.orderId, quoteId, productId: out.productId, packId: out.packId,
        qty: out.qty, amount: out.total, held: out.held, sellerHeld: out.sellerHeld, paymentMethod: method,
        deliveryMethod: self ? DELIVERY_METHOD.SELF : DELIVERY_METHOD.AVA_COURIER, deliveryPaidByBuyer: !legacyCard, durationMs: Date.now() - started,
      });
      return {
        ok: true,
        orderId: out.orderId,
        status: STATUS.PLACED,
        total: out.total,
        paymentMethod: method,
        deliveryMethod: self ? DELIVERY_METHOD.SELF : DELIVERY_METHOD.AVA_COURIER,
        idempotent: false,
      };
    } catch (e) {
      log('place', {
        result: 'denied', quoteId,
        errorCode: (e && e.details && (e.details.errorCode || e.details.reason)) || (e && e.code) || 'UNKNOWN',
        ...(e && e.details && e.details.priceChanged ? {
          quoteGoodsTotal: e.details.quoteGoodsTotal, goodsTotal: e.details.goodsTotal,
        } : {}),
        durationMs: Date.now() - started,
      });
      if (e instanceof HttpsError) throw e;
      // Kutilmagan xato (tranzaksiya to'qnashuvi va h.k.): tafsilot foydalanuvchiga berilmaydi.
      logError('place', { quoteId, errorCode: 'PLACE_UNEXPECTED', message: String((e && e.message) || e).slice(0, 200) });
      throw fail('internal', 'Buyurtma berib bo\'lmadi. Qayta urinib ko\'ring', 'internal');
    }
  }

  /** Buyurtma ushlagan qoldiqni qaytarish kerakmi (`stock.decremented` va hali tiklanmagan). */
  function stockToRestore(o) {
    const so = (o || {}).stock || {};
    const restore = so.decremented === true && so.restored !== true
      && isPosInt(so.qty) && typeof so.packId === 'string' && so.packId !== '';
    return { so, restore };
  }

  /** Qoldiq +N + versiya + history (o'qish — chaqiruvchida, yozuvdan oldin). */
  function writeStockRestore(t, stockRef, sSnap, o, so, when, kind) {
    const st = sSnap && sSnap.exists ? (sSnap.data() || {}) : {};
    const packs = st.packs && typeof st.packs === 'object' ? st.packs : {};
    const cur = isInt(packs[so.packId]) && packs[so.packId] >= 0 ? packs[so.packId] : 0;
    const nextPacks = { ...packs, [so.packId]: cur + so.qty };
    const version = (isInt(st.version) ? st.version : 0) + 1;
    t.set(stockRef, {
      productId: String(o.productId),
      sellerId: String(st.sellerId || o.sellerId || ''),
      packs: nextPacks,
      version,
      updatedAt: when,
    });
    t.set(stockRef.collection(HISTORY).doc(`v${version}`), {
      kind, from: packs, to: nextPacks, packId: so.packId, qty: so.qty,
      orderId: o.__id || null, by: 'system', at: when, version,
    });
  }

  /**
   * 3b REFUSED: karta buyurtmasi rad etildi (yetkazish haqi allaqachon escrow:{shipmentId} da —
   * kuryerlar uchun QOLADI). escrow:wholesale:{id} da qolgan avaFee → SOTUVCHI hamyoniga
   * (sotuv bo'lmadi — PROPOSED). Eskrou AYNAN avaFee bo'lishi shart (aks holda anomaliya).
   * Qoldiq bu yerda TIKLANMAYDI — faqat tovar sotuvchiga qaytganda (`returned`).
   */
  async function settleRefusalInTx(t, orderRef, o, orderId, when) {
    const pay = o.payment || {};
    const payerWalletUid = String(pay.payerWalletUid || '');
    if (methodOf(o) !== PAYMENT_METHOD.CARD || pay.status !== 'held_seller' || !payerWalletUid) {
      return { skipped: 'refusal_payment_invalid', anomaly: true };
    }
    if (pay.deliveryFunded !== true) return { skipped: 'refusal_not_funded', anomaly: true };
    const amount = pay.amount - o.deliveryFee;
    if (!isInt(amount) || amount < 0) return { skipped: 'refusal_amount_invalid', anomaly: true };
    const ledger = await settlementLedger.prepareBonusInTx(t, db, payerWalletUid, {
      fundingAccount: escrowAccount(orderId), idempotencyKey: refusedKey(orderId),
    });
    if (!ledger.jExists && ledger.fundPrev !== amount) {
      return { skipped: 'escrow_mismatch', anomaly: true, escrow: ledger.fundPrev };
    }
    if (amount > 0 && !ledger.jExists) {
      settlementLedger.commitBonusInTx(t, ledger, {
        delta: amount,
        kind: 'wholesale_refusal_refund',
        refType: 'wholesale_order',
        refId: orderId,
        meta: { module: 'wholesale', status: o.status, payer: 'seller', reason: 'buyer_refused' },
        postedBy: 'system',
        postedRole: 'system',
      });
      mirrorWallet(t, payerWalletUid, amount, 'wholesale_refusal_refund', orderId, when, { reason: 'buyer_refused' });
    }
    const seq = (isInt(o.historySeq) ? o.historySeq : 0) + 1;
    t.update(orderRef, {
      refundStatus: REFUND_STATUS.DONE,
      refundedAt: when,
      'payment.status': 'refusal_settled',
      'payment.refusalRefund': amount,
      'payment.refusalEntryId': amount > 0 ? `bonus:${refusedKey(orderId)}` : null,
      'payment.refundedAt': when,
      historySeq: seq,
      updatedAt: when,
    });
    t.set(orderRef.collection(HISTORY).doc(String(seq)), {
      seq, from: o.status, to: o.status, event: 'refusal_settled', actor: 'system', actorId: null,
      reason: '', meta: { avaFeeRefunded: amount, payer: 'seller' }, at: when,
    });
    return { refunded: amount, refusal: true, stockRestored: false, ledgerExisted: ledger.jExists };
  }

  /**
   * HAMYON REFUSED (ega, 2026-11-01) — tepadagi «HAMYON BUYURTMASI «ЕТКАЗИЛМАДИ»» bo'limi. Tranzaksiya
   * `refundOrder` niki (holat `refundStatus: pending` ichida tekshirilgan). Xaridor aybida qaytish narxi
   * (`order.returnShipment.fee`, demand yozadi) hali yo'q bo'lsa — PUL YO'Q, `awaiting_return_fee` (anomaliya
   * EMAS): demand bog'lagach buyurtma yangilanadi → trigger qayta keladi (yoki reconcile A).
   * Eskrou AYNAN goodsTotal bo'lishi shart (aks holda anomaliya, pul yo'q).
   */
  /*
   * `goods: false` — BANK O'TKAZMASI (ega, 2026-11-14): tovar puli ilovadan tashqarida, eskrouda faqat
   * yetkazish haqi bo'lgan (SHIP_FUND da ketgan → eskrou AYNAN 0). Tovar summasi QAYTARILMAYDI (refund yozuvi
   * yo'q, `walletRefusal.goodsRefunded: null`); qaytish haqi (aybdor) va qolgan hamma qoida — hamyon bilan bir xil.
   */
  /*
   * `newCard: true` — S6 YANGI KARTA (`deliveryPaidBy: 'buyer'`, ega 2026-11-13): yetkazish/qaytish haqi qismi — hamyon
   * ayb qoidalari (bank kabi `goods: false` — tovar puli sotuvchi kartasiga, ilovada yo'q); eskrouda qolgan AVA ulushi
   * (sotuvchi ushlanmasi `payment.sellerFeeHold`) — SOTUVCHIGA qaytadi (sotuv bo'lmadi; eski karta qoidasi bilan bir xil),
   * kalit `bonus:wholesaleRefused:{id}`. Sotuvchi qaytish haqini TO'LAMAYDI (qarz/cardBlocked yo'q).
   */
  async function settleWalletRefusalInTx(t, orderRef, o, orderId, when, { goods = true, newCard = false } = {}) {
    const pay = o.payment || {};
    const buyerWalletUid = String(o.buyerWalletUid || '');
    const G = o.goodsTotal;
    const expectedHold = goods ? G + o.deliveryFee : o.deliveryFee;
    if (pay.status !== 'held' || !buyerWalletUid || !isPosInt(G) || !isPosInt(pay.amount) || pay.amount !== expectedHold) {
      return { skipped: 'wallet_refusal_payment_invalid', anomaly: true };
    }
    const sfh = newCard ? (pay.sellerFeeHold || null) : null;
    const sellerFee = sfh && isPosInt(sfh.amount) ? sfh.amount : 0;
    const sellerFeeUid = sellerFee > 0 ? String(sfh.payerWalletUid || '') : '';
    if (sellerFee > 0 && !sellerFeeUid) return { skipped: 'wallet_refusal_payment_invalid', anomaly: true };
    // Eskrouda qolishi kerak bo'lgan summa: hamyon — tovar summasi; bank — 0 (tovar puli ilovaga kirmagan);
    // yangi karta — sotuvchining AVA ulushi ushlanmasi (0 bo'lishi mumkin).
    const escrowExpected = goods ? G : sellerFee;
    if (pay.deliveryFunded !== true) return { skipped: 'refusal_not_funded', anomaly: true };
    const reasonCode = String((o.refusal || {}).reasonCode || '');
    const fault = WALLET_REFUSAL_FAULT[reasonCode];
    if (!fault) return { skipped: 'wallet_refusal_reason_invalid', anomaly: true };
    const rs = o.returnShipment || {};
    let fee = null;
    if (fault === 'buyer') {
      if (!rs.shipmentId) return { skipped: 'awaiting_return_fee' };
      if (!isPosInt(rs.fee)) return { skipped: 'return_fee_invalid', anomaly: true };
      fee = rs.fee;
    }
    // ── READ fazasi ──
    // Yangi karta: refund konteksti — SOTUVCHI hamyoni (AVA ulushi unga qaytadi).
    const refund = await settlementLedger.prepareBonusInTx(t, db, sellerFee > 0 ? sellerFeeUid : buyerWalletUid, {
      fundingAccount: escrowAccount(orderId), idempotencyKey: refusedKey(orderId),
    });
    const hold = fault === 'buyer'
      ? await settlementLedger.prepareBonusInTx(t, db, buyerWalletUid, {
        fundingAccount: returnEscrowAccount(orderId), idempotencyKey: returnHoldKey(orderId),
      })
      : null;
    // Jurnal bor, holat esa hali pending — bitta tranzaksiyada yoziladi, demak bo'lishi mumkin emas: anomaliya, pul YO'Q.
    if (refund.jExists || (hold && hold.jExists)) return { skipped: 'wallet_refusal_journal_exists', anomaly: true };
    if (refund.fundPrev !== escrowExpected) return { skipped: 'escrow_mismatch', anomaly: true, escrow: refund.fundPrev };
    if (hold && hold.fundPrev !== 0) return { skipped: 'return_escrow_not_empty', anomaly: true, escrow: hold.fundPrev };

    // ── WRITE fazasi ──
    // Bank (`goods: false`): tovar summasi refund YO'Q — `refund` konteksti faqat eskrou 0 tekshiruvi uchun o'qildi.
    const c1 = goods ? settlementLedger.commitBonusInTx(t, refund, {
      delta: G,
      kind: 'wholesale_refusal_refund',
      refType: 'wholesale_order',
      refId: orderId,
      meta: { module: 'wholesale', status: o.status, paymentMethod: PAYMENT_METHOD.WALLET, payee: 'buyer', reasonCode, fault },
      postedBy: 'system',
      postedRole: 'system',
    }) : null;
    if (goods) mirrorWallet(t, buyerWalletUid, G, 'wholesale_refusal_refund', orderId, when, { reasonCode, fault });
    if (sellerFee > 0) {
      settlementLedger.commitBonusInTx(t, refund, {
        delta: sellerFee,
        kind: 'wholesale_refusal_refund',
        refType: 'wholesale_order',
        refId: orderId,
        meta: {
          module: 'wholesale', status: o.status, paymentMethod: PAYMENT_METHOD.CARD, payee: 'seller', reason: 'buyer_refused', reasonCode, fault,
        },
        postedBy: 'system',
        postedRole: 'system',
      });
      mirrorWallet(t, sellerFeeUid, sellerFee, 'wholesale_refusal_refund', orderId, when, { reason: 'buyer_refused', reasonCode });
    }
    let take = 0;
    if (hold) {
      // Xaridor hisobi shu tranzaksiyada ikkinchi marta: refunddan keyingi balansdan (settleLost naqshi).
      if (c1) hold.pcPrev = c1.pcBalance;
      take = Math.min(fee, Math.max(0, hold.pcPrev));
      if (take > 0) {
        settlementLedger.commitBonusInTx(t, hold, {
          delta: -take,
          kind: 'wholesale_return_hold',
          refType: 'wholesale_order',
          refId: orderId,
          meta: { module: 'wholesale', returnShipmentId: String(rs.shipmentId), payer: 'buyer', fee, reasonCode },
          postedBy: 'system',
          postedRole: 'system',
        });
        mirrorWallet(t, buyerWalletUid, -take, 'wholesale_return_hold', orderId, when, { returnShipmentId: String(rs.shipmentId), fee });
      }
    }
    const outstanding = fee === null ? null : fee - take;
    const patch = {
      refundStatus: REFUND_STATUS.DONE,
      refundedAt: when,
      'payment.status': goods ? 'refusal_refunded' : 'refusal_settled',
      'payment.refusalRefund': goods ? G : 0,
      'payment.refusalEntryId': goods ? `bonus:${refusedKey(orderId)}` : null,
      'payment.refundedAt': when,
      ...(newCard ? {
        'payment.sellerFeeRefund': sellerFee,
        'payment.sellerFeeRefundEntryId': sellerFee > 0 ? `bonus:${refusedKey(orderId)}` : null,
      } : {}),
      walletRefusal: {
        reasonCode,
        fault,
        goodsRefunded: goods ? G : null,
        ...(newCard ? { sellerFeeRefunded: sellerFee } : {}),
        deliveryFeeRefunded: 0,
        returnFee: fee,
        returnFeeCharged: fee === null ? null : take,
        returnFeeOutstanding: outstanding,
        returnFeePayer: fault,
        at: when,
      },
      updatedAt: when,
    };
    if (hold) {
      patch.returnPayment = {
        status: outstanding === 0 ? 'held' : 'partial',
        amount: fee,
        held: take,
        payer: 'buyer',
        payerWalletUid: buyerWalletUid,
        heldAt: when,
        escrowAccount: returnEscrowAccount(orderId),
        holdEntryId: take > 0 ? `bonus:${returnHoldKey(orderId)}` : null,
      };
      if (outstanding > 0) {
        patch.returnDebt = { amount: outstanding, payer: 'buyer', at: when, attempts: 1, lastTriedAt: when };
        patch.returnStatus = RETURN_STATUS.AWAITING_PAYMENT;
      }
    }
    const seq = (isInt(o.historySeq) ? o.historySeq : 0) + 1;
    t.update(orderRef, { ...patch, historySeq: seq });
    t.set(orderRef.collection(HISTORY).doc(String(seq)), {
      seq, from: o.status, to: o.status, event: 'refusal_settled', actor: 'system', actorId: null, reason: '',
      meta: {
        paymentMethod: methodOf(o), reasonCode, fault, goodsRefunded: goods ? G : null, returnFee: fee, returnFeeCharged: fee === null ? null : take, returnFeeOutstanding: outstanding,
      },
      at: when,
    });
    return {
      refunded: goods ? G : 0,
      refusal: true,
      wallet: true,
      bank: !goods && !newCard,
      newCard,
      sellerFeeRefunded: sellerFee,
      fault,
      returnFeeCharged: take,
      returnFeeOutstanding: outstanding,
      stockRestored: false,
      ledgerExisted: false,
    };
  }

  /** History + `refundStatus: done` (S4/S6 yordamchilari uchun umumiy yozuv). */
  function writeRefundDone(t, orderRef, o, when, patch, event, meta) {
    const seq = (isInt(o.historySeq) ? o.historySeq : 0) + 1;
    t.update(orderRef, {
      refundStatus: REFUND_STATUS.DONE, refundedAt: when, 'payment.refundedAt': when, ...patch, historySeq: seq, updatedAt: when,
    });
    t.set(orderRef.collection(HISTORY).doc(String(seq)), {
      seq, from: o.status, to: o.status, event, actor: 'system', actorId: null, reason: '', meta, at: when,
    });
  }

  /**
   * S6 YANGI KARTA bekor qilindi (yetkazish haqi relay eskrouga o'tmasdan): BITTA tranzaksiyada
   *   Dr escrow:wholesale:{id} deliveryFee / Cr passenger_credit:{xaridor}  (`bonus:wholesaleRefund:{id}`)
   *   Dr escrow:wholesale:{id} avaFee      / Cr passenger_credit:{sotuvchi} (`bonus:wholesaleSellerFeeRefund:{id}`, avaFee > 0)
   * + qoldiq +N. Eskrou ≥ ikkalasi bo'lishi shart (aks holda anomaliya, pul YO'Q).
   */
  async function refundNewCardInTx(t, orderRef, o, orderId, when) {
    const pay = o.payment || {};
    const buyerUid = String(o.buyerWalletUid || '');
    const fee = pay.amount;
    const sfh = pay.sellerFeeHold || null;
    const sellerFee = sfh && isPosInt(sfh.amount) ? sfh.amount : 0;
    const sellerUid = sellerFee > 0 ? String(sfh.payerWalletUid || '') : '';
    // S57 naqd: xaridor ushlanmasi 0 (yetkazish haqi kuryerga) — faqat AVA ulushi sotuvchiga qaytadi.
    const cash = isCashDelivery(o);
    const feeOk = cash ? fee === 0 : (isPosInt(fee) && fee === o.deliveryFee);
    if (pay.status !== 'held' || !feeOk || !buyerUid || (sellerFee > 0 && !sellerUid)) {
      return { skipped: 'payment_invalid', anomaly: true };
    }
    const sfSnap = await t.get(db.collection(settlementLedger.COL_JOURNAL).doc(shipFundKey(orderId)));
    // S57: zanjir yig'ilmagan (`courier_chain_expired`) — yetkazish haqi relay eskrousidan QAYTGAN (`deliveryReturnEntryId`).
    if ((sfSnap.exists && !pay.deliveryReturnEntryId) || pay.deliveryFunded === true) return { skipped: 'delivery_funded', anomaly: true };
    const { so, restore } = stockToRestore(o);
    const stockRef = db.collection(STOCK).doc(String(o.productId || ''));
    const sSnap = restore ? await t.get(stockRef) : null;
    const bl = await settlementLedger.prepareBonusInTx(t, db, buyerUid, {
      fundingAccount: escrowAccount(orderId), idempotencyKey: refundKey(orderId),
    });
    const sl = sellerFee > 0 ? await settlementLedger.prepareBonusInTx(t, db, sellerUid, {
      fundingAccount: escrowAccount(orderId), idempotencyKey: sellerFeeRefundKey(orderId),
    }) : null;
    // Jurnal bor, holat esa pending — ikkalasi bitta tranzaksiyada yoziladi: anomaliya, pul YO'Q.
    if (bl.jExists || (sl && sl.jExists)) return { skipped: 'refund_journal_exists', anomaly: true };
    if (bl.fundPrev < fee + sellerFee) return { skipped: 'escrow_short', anomaly: true, escrow: bl.fundPrev };
    if (fee > 0) {
      settlementLedger.commitBonusInTx(t, bl, {
        delta: fee,
        kind: 'wholesale_refund',
        refType: 'wholesale_order',
        refId: orderId,
        meta: { module: 'wholesale', status: o.status, paymentMethod: PAYMENT_METHOD.CARD, payee: 'buyer', covers: 'delivery_fee' },
        postedBy: 'system',
        postedRole: 'system',
      });
      mirrorWallet(t, buyerUid, fee, 'wholesale_refund', orderId, when, { status: o.status });
    }
    if (sl) {
      sl.fundPrev = bl.fundPrev - fee; // eskrou shu tranzaksiyada ikkinchi marta (liability: − haq)
      settlementLedger.commitBonusInTx(t, sl, {
        delta: sellerFee,
        kind: 'wholesale_seller_fee_refund',
        refType: 'wholesale_order',
        refId: orderId,
        meta: { module: 'wholesale', status: o.status, paymentMethod: PAYMENT_METHOD.CARD, payee: 'seller' },
        postedBy: 'system',
        postedRole: 'system',
      });
      mirrorWallet(t, sellerUid, sellerFee, 'wholesale_seller_fee_refund', orderId, when, { status: o.status });
    }
    if (restore) writeStockRestore(t, stockRef, sSnap, { ...o, __id: orderId }, so, when, 'order_refund');
    writeRefundDone(t, orderRef, o, when, {
      'payment.status': 'refunded',
      'payment.refundEntryId': fee > 0 ? `bonus:${refundKey(orderId)}` : null,
      'payment.sellerFeeRefund': sellerFee,
      'payment.sellerFeeRefundEntryId': sl ? `bonus:${sellerFeeRefundKey(orderId)}` : null,
      'stock.restored': restore || so.restored === true,
      'stock.restoredAt': restore ? when : (so.restoredAt || null),
    }, 'refund_done', { amount: fee, sellerFeeRefund: sellerFee, stockRestored: restore });
    return { refunded: fee, sellerFeeRefunded: sellerFee, stockRestored: restore, ledgerExisted: false };
  }

  /**
   * S4 o'z yetkazishi, karta/bank (`payment.status: none`) bekor qilindi: pul YO'Q (ilovaga kirmagan) — faqat
   * qoldiq +N. Eskrou 0 bo'lishi shart (aks holda anomaliya).
   */
  async function cancelNoMoneyInTx(t, orderRef, o, orderId, when) {
    const pay = o.payment || {};
    // S57: bank + naqd yetkazish — ham ilovada pul yo'q (o'z yetkazishi bilan bir xil yo'l).
    if (pay.amount !== 0 || !(isSelf(o) || (isCashDelivery(o) && methodOf(o) === PAYMENT_METHOD.BANK))) {
      return { skipped: 'payment_invalid', anomaly: true };
    }
    const { so, restore } = stockToRestore(o);
    const stockRef = db.collection(STOCK).doc(String(o.productId || ''));
    const escRef = db.collection(settlementLedger.COL_ACCOUNTS).doc(escrowAccount(orderId));
    const [sSnap, es] = await Promise.all([restore ? t.get(stockRef) : Promise.resolve(null), t.get(escRef)]);
    const bal = es.exists ? ((es.data() || {}).balance || 0) : 0;
    if (bal !== 0) return { skipped: 'escrow_mismatch', anomaly: true, escrow: bal };
    if (restore) writeStockRestore(t, stockRef, sSnap, { ...o, __id: orderId }, so, when, 'order_refund');
    writeRefundDone(t, orderRef, o, when, {
      'payment.status': 'cancelled',
      'stock.restored': restore || so.restored === true,
      'stock.restoredAt': restore ? when : (so.restoredAt || null),
    }, 'refund_done', { amount: 0, noMoney: true, stockRestored: restore });
    return { refunded: 0, noMoney: true, stockRestored: restore };
  }

  /**
   * S4 o'z yetkazishi RAD etildi (sotuvchi eshik oldida belgiladi, demand `markWholesaleSelfDeliveryRefused`):
   *   hamyon — eskrou (AYNAN goodsTotal) → xaridorga (`bonus:wholesaleRefused:{id}`), sotuvchiga/AVA ga 0;
   *   karta/bank — ilova tovar puliga TEGMAYDI (ega qoidasi), pul yozuvi yo'q.
   * Qoldiq bu yerda TIKLANMAYDI — sotuvchi tovar qaytganini tasdiqlaganda (demand `completeWholesaleSelfReturn`).
   */
  async function settleSelfRefusalInTx(t, orderRef, o, orderId, when) {
    const pay = o.payment || {};
    if (pay.status === PAYMENT_NONE) {
      if (pay.amount !== 0) return { skipped: 'refusal_payment_invalid', anomaly: true };
      writeRefundDone(t, orderRef, o, when, {
        'payment.status': 'refusal_settled', 'payment.refusalRefund': 0, 'payment.refusalEntryId': null,
      }, 'refusal_settled', { paymentMethod: methodOf(o), deliveryMethod: DELIVERY_METHOD.SELF, goodsRefunded: null });
      return { refusal: true, refunded: 0, self: true, stockRestored: false };
    }
    const buyerUid = String(o.buyerWalletUid || '');
    const G = o.goodsTotal;
    if (methodOf(o) !== PAYMENT_METHOD.WALLET || pay.status !== 'held' || !buyerUid || !isPosInt(G) || pay.amount !== G || o.deliveryFee !== 0) {
      return { skipped: 'refusal_payment_invalid', anomaly: true };
    }
    const ctx = await settlementLedger.prepareBonusInTx(t, db, buyerUid, {
      fundingAccount: escrowAccount(orderId), idempotencyKey: refusedKey(orderId),
    });
    if (ctx.jExists) return { skipped: 'wallet_refusal_journal_exists', anomaly: true };
    if (ctx.fundPrev !== G) return { skipped: 'escrow_mismatch', anomaly: true, escrow: ctx.fundPrev };
    settlementLedger.commitBonusInTx(t, ctx, {
      delta: G,
      kind: 'wholesale_refusal_refund',
      refType: 'wholesale_order',
      refId: orderId,
      meta: { module: 'wholesale', status: o.status, paymentMethod: PAYMENT_METHOD.WALLET, deliveryMethod: DELIVERY_METHOD.SELF, payee: 'buyer' },
      postedBy: 'system',
      postedRole: 'system',
    });
    mirrorWallet(t, buyerUid, G, 'wholesale_refusal_refund', orderId, when, { deliveryMethod: DELIVERY_METHOD.SELF });
    writeRefundDone(t, orderRef, o, when, {
      'payment.status': 'refusal_refunded', 'payment.refusalRefund': G, 'payment.refusalEntryId': `bonus:${refusedKey(orderId)}`,
    }, 'refusal_settled', { paymentMethod: PAYMENT_METHOD.WALLET, deliveryMethod: DELIVERY_METHOD.SELF, goodsRefunded: G });
    return { refusal: true, refunded: G, self: true, stockRestored: false };
  }

  /**
   * S57 NAQD yetkazish RAD etildi (ega 2026-11-14: xaridor chiqish + qaytish haqini to'laydi — eshik oldida naqd
   * yoki xaridor qarzi; kuryerlar/AVA/qaytish eskrousi — `relay_cash.js`, bu yerda O'TKAZILMAYDI). Bu yerda faqat
   * Ulgurji eskrousida qolgan pul (ega shartnomasi 5: `wholesaleReturnHold/Fund` YO'Q):
   *   hamyon     — eskrou AYNAN goodsTotal → xaridorga (`bonus:wholesaleRefused:{id}`, `wholesale_refusal_refund`);
   *   yangi karta — eskrou AYNAN AVA ulushi ushlanmasi → sotuvchiga (sotuv bo'lmadi; `wholesaleRefused`);
   *   bank       — ilovada pul yo'q (eskrou 0 tekshiriladi).
   * Demand `cashRefusal` (relay o'zgarmas qaydidan) SHART; to'lanmagan bo'lsa `returnDebt {payer: buyer}` demand yozgan.
   * Qoldiq bu yerda TIKLANMAYDI (tovar sotuvchiga qaytganda — `completeReturn`).
   */
  async function settleCashRefusalInTx(t, orderRef, o, orderId, when) {
    const pay = o.payment || {};
    const cr = o.cashRefusal || null;
    if (!cr || typeof cr.paid !== 'boolean' || !isPosInt(cr.deliveryFee) || !isPosInt(cr.returnFee) || cr.total !== cr.deliveryFee + cr.returnFee) {
      return { skipped: 'cash_refusal_missing', anomaly: true };
    }
    const m = methodOf(o);
    const buyerUid = String(o.buyerWalletUid || '');
    const G = o.goodsTotal;
    let payeeUid = '';
    let amount = 0;
    let payee = null;
    if (m === PAYMENT_METHOD.WALLET) {
      if (pay.status !== 'held' || !buyerUid || !isPosInt(G) || pay.amount !== G) return { skipped: 'cash_refusal_payment_invalid', anomaly: true };
      payeeUid = buyerUid; amount = G; payee = 'buyer';
    } else if (isNewCard(o)) {
      const sfh = pay.sellerFeeHold || null;
      amount = sfh && isPosInt(sfh.amount) ? sfh.amount : 0;
      payeeUid = amount > 0 ? String(sfh.payerWalletUid || '') : '';
      payee = amount > 0 ? 'seller' : null;
      if (pay.status !== 'held' || pay.amount !== 0 || (amount > 0 && !payeeUid)) return { skipped: 'cash_refusal_payment_invalid', anomaly: true };
    } else if (m === PAYMENT_METHOD.BANK) {
      if (pay.status !== PAYMENT_NONE || pay.amount !== 0) return { skipped: 'cash_refusal_payment_invalid', anomaly: true };
    } else {
      return { skipped: 'cash_refusal_payment_invalid', anomaly: true };
    }
    // ── READ fazasi ──
    let ctx = null;
    if (amount > 0) {
      ctx = await settlementLedger.prepareBonusInTx(t, db, payeeUid, {
        fundingAccount: escrowAccount(orderId), idempotencyKey: refusedKey(orderId),
      });
      if (ctx.jExists) return { skipped: 'wallet_refusal_journal_exists', anomaly: true };
      if (ctx.fundPrev !== amount) return { skipped: 'escrow_mismatch', anomaly: true, escrow: ctx.fundPrev };
    } else {
      const es = await t.get(db.collection(settlementLedger.COL_ACCOUNTS).doc(escrowAccount(orderId)));
      const bal = es.exists ? ((es.data() || {}).balance || 0) : 0;
      if (bal !== 0) return { skipped: 'escrow_mismatch', anomaly: true, escrow: bal };
    }
    // ── WRITE fazasi ──
    if (ctx) {
      settlementLedger.commitBonusInTx(t, ctx, {
        delta: amount,
        kind: 'wholesale_refusal_refund',
        refType: 'wholesale_order',
        refId: orderId,
        meta: {
          module: 'wholesale', status: o.status, paymentMethod: m, payee, deliveryPaymentMethod: DELIVERY_CASH,
          reasonCode: (o.refusal || {}).reasonCode || null, cashPaid: cr.paid,
        },
        postedBy: 'system',
        postedRole: 'system',
      });
      mirrorWallet(t, payeeUid, amount, 'wholesale_refusal_refund', orderId, when, { deliveryPaymentMethod: DELIVERY_CASH, payee });
    }
    const goods = m === PAYMENT_METHOD.WALLET;
    writeRefundDone(t, orderRef, o, when, {
      'payment.status': goods ? 'refusal_refunded' : 'refusal_settled',
      'payment.refusalRefund': goods ? amount : 0,
      'payment.refusalEntryId': ctx ? `bonus:${refusedKey(orderId)}` : null,
      ...(isNewCard(o) ? { 'payment.sellerFeeRefund': amount, 'payment.sellerFeeRefundEntryId': ctx ? `bonus:${refusedKey(orderId)}` : null } : {}),
      cashRefusalSettlement: {
        paid: cr.paid,
        goodsRefunded: goods ? amount : null,
        sellerFeeRefunded: isNewCard(o) ? amount : null,
        deliveryFee: cr.deliveryFee,
        returnFee: cr.returnFee,
        total: cr.total,
        buyerDebt: cr.paid ? 0 : cr.total,
        at: when,
      },
    }, 'refusal_settled', {
      paymentMethod: m, deliveryPaymentMethod: DELIVERY_CASH, cashPaid: cr.paid, refunded: amount, payee, buyerDebt: cr.paid ? 0 : cr.total,
    });
    return {
      refusal: true, cash: true, refunded: amount, payee, cashPaid: cr.paid, stockRestored: false, ledgerExisted: false,
    };
  }

  // ── QAYTARISH: cancelled → to'lovchiga to'liq + qoldiq +N; refused → AVA ulushi sotuvchiga ──
  /**
   * Idempotent (holat tranzaksiya ichida): `refundStatus === 'done'` bo'lsa hech narsa
   * yozilmaydi. Jurnal yozuvi allaqachon bo'lsa (`jExists`) — pul qayta yozilmaydi.
   * To'lovchi: hamyon buyurtmasi — xaridor (`buyerWalletUid`, o'zgarmagan); karta — sotuvchi
   * (`payment.payerWalletUid`).
   */
  async function refundOrder(orderId) {
    const started = Date.now();
    const orderRef = db.collection(ORDERS).doc(orderId);
    const when = now();
    const out = await db.runTransaction(async (t) => {
      const s = await t.get(orderRef);
      if (!s.exists) return { skipped: 'order_missing' };
      const o = s.data() || {};
      if (o.refundStatus === REFUND_STATUS.DONE) return { skipped: 'already_refunded' };
      if (o.refundStatus !== REFUND_STATUS.PENDING || !REFUND_STATUSES.includes(o.status)) {
        return { skipped: `state_${o.status || 'none'}_${o.refundStatus || 'none'}` };
      }
      if (o.status === STATUS.REFUSED) {
        // S4: o'z yetkazishi radi — jo'natma/kuryer yo'q (alohida qoida).
        if (isSelf(o)) return settleSelfRefusalInTx(t, orderRef, o, orderId, when);
        // S57: naqd yetkazish — yetkazish/qaytish haqi eshik oldida (yoki xaridor qarzi), relay_cash hisoblaydi.
        if (isCashDelivery(o)) return settleCashRefusalInTx(t, orderRef, o, orderId, when);
        const m = methodOf(o);
        if (m === PAYMENT_METHOD.WALLET) return settleWalletRefusalInTx(t, orderRef, o, orderId, when);
        // Bank: hamyon qoidasi, faqat yetkazish/qaytish haqi qismi (tovar puli ilovada yo'q — qaytarilmaydi).
        if (m === PAYMENT_METHOD.BANK) return settleWalletRefusalInTx(t, orderRef, o, orderId, when, { goods: false });
        // S6 yangi karta: hamyon ayb qoidalari (yetkazish/qaytish haqi) + AVA ulushi sotuvchiga.
        if (isNewCard(o)) return settleWalletRefusalInTx(t, orderRef, o, orderId, when, { goods: false, newCard: true });
        return settleRefusalInTx(t, orderRef, o, orderId, when);
      }
      const pay = o.payment || {};
      // S4: o'z yetkazishi karta/bank — ilovada pul yo'q: faqat qoldiq tiklanadi.
      if (pay.status === PAYMENT_NONE) return cancelNoMoneyInTx(t, orderRef, o, orderId, when);
      // S6 yangi karta: ikki to'lovchi — yetkazish haqi xaridorga, AVA ulushi sotuvchiga.
      if (isNewCard(o)) return refundNewCardInTx(t, orderRef, o, orderId, when);
      const amount = pay.amount;
      const isCard = methodOf(o) === PAYMENT_METHOD.CARD;
      const walletUid = isCard ? String(pay.payerWalletUid || '') : String(o.buyerWalletUid || '');
      if (pay.status !== (isCard ? 'held_seller' : 'held') || !isPosInt(amount) || !walletUid) {
        return { skipped: 'payment_invalid', anomaly: true };
      }
      // 3-bosqich himoyasi: yetkazish haqi relay eskrouga O'TGAN bo'lsa — bu (to'liq
      // `total`) qaytarish ISHLAMAYDI: pul ikki marta qaytib ketardi. Bunday bekor
      // qilish — admin oqimi (5-bosqich). Belgi ham, jurnal yozuvi ham tekshiriladi.
      const sfSnap = await t.get(db.collection(settlementLedger.COL_JOURNAL).doc(shipFundKey(orderId)));
      // S57: zanjir yig'ilmagan — yetkazish haqi relay eskrousidan buyurtma eskrousiga QAYTGAN (`deliveryReturnEntryId`,
      // `onChainExpired`), shuning uchun to'liq ushlanma qaytarilishi xavfsiz.
      if ((sfSnap.exists && !pay.deliveryReturnEntryId) || pay.deliveryFunded === true) {
        return { skipped: 'delivery_funded', anomaly: true };
      }
      const { so, restore } = stockToRestore(o);
      const stockRef = db.collection(STOCK).doc(String(o.productId || ''));
      // READ fazasi (hammasi yozuvdan oldin).
      const sSnap = restore ? await t.get(stockRef) : null;
      const ledger = await settlementLedger.prepareBonusInTx(t, db, walletUid, {
        fundingAccount: escrowAccount(orderId), idempotencyKey: refundKey(orderId),
      });
      if (!ledger.jExists && ledger.fundPrev < amount) {
        // Eskrou yetmaydi — pulni o'ylab topmaymiz (anomaliya, admin ko'radi).
        return { skipped: 'escrow_short', anomaly: true, escrow: ledger.fundPrev };
      }

      // WRITE fazasi.
      if (!ledger.jExists) {
        settlementLedger.commitBonusInTx(t, ledger, {
          delta: amount,
          kind: 'wholesale_refund',
          refType: 'wholesale_order',
          refId: orderId,
          meta: { module: 'wholesale', status: o.status, ...(isCard ? { payer: 'seller' } : {}) },
          postedBy: 'system',
          postedRole: 'system',
        });
        mirrorWallet(t, walletUid, amount, 'wholesale_refund', orderId, when, { status: o.status });
      }
      if (restore) writeStockRestore(t, stockRef, sSnap, { ...o, __id: orderId }, so, when, 'order_refund');
      const seq = (isInt(o.historySeq) ? o.historySeq : 0) + 1;
      t.update(orderRef, {
        refundStatus: REFUND_STATUS.DONE,
        refundedAt: when,
        'payment.status': 'refunded',
        'payment.refundedAt': when,
        'payment.refundEntryId': `bonus:${refundKey(orderId)}`,
        'stock.restored': restore || so.restored === true,
        'stock.restoredAt': restore ? when : (so.restoredAt || null),
        historySeq: seq,
        updatedAt: when,
      });
      t.set(orderRef.collection(HISTORY).doc(String(seq)), {
        seq, from: o.status, to: o.status, event: 'refund_done', actor: 'system', actorId: null,
        reason: '', meta: { amount, stockRestored: restore }, at: when,
      });
      return { refunded: amount, stockRestored: restore, ledgerExisted: ledger.jExists };
    });
    if (out.anomaly) {
      const codes = {
        escrow_short: 'WHOLESALE_ESCROW_SHORT',
        delivery_funded: 'WHOLESALE_REFUND_AFTER_SHIP_FUND',
        escrow_mismatch: 'WHOLESALE_REFUSAL_ESCROW_MISMATCH',
        refusal_not_funded: 'WHOLESALE_REFUSAL_NOT_FUNDED',
        refusal_payment_invalid: 'WHOLESALE_REFUSAL_PAYMENT_INVALID',
        refusal_amount_invalid: 'WHOLESALE_REFUSAL_AMOUNT_INVALID',
        wallet_refusal_payment_invalid: 'WHOLESALE_WALLET_REFUSAL_PAYMENT_INVALID',
        wallet_refusal_reason_invalid: 'WHOLESALE_WALLET_REFUSAL_REASON_INVALID',
        wallet_refusal_journal_exists: 'WHOLESALE_WALLET_REFUSAL_JOURNAL_EXISTS',
        return_fee_invalid: 'WHOLESALE_WALLET_REFUSAL_RETURN_FEE_INVALID',
        return_escrow_not_empty: 'WHOLESALE_WALLET_REFUSAL_RETURN_ESCROW_NOT_EMPTY',
        refund_journal_exists: 'WHOLESALE_REFUND_JOURNAL_EXISTS',
        payment_invalid: 'WHOLESALE_PAYMENT_INVALID',
        cash_refusal_missing: 'WHOLESALE_CASH_REFUSAL_MISSING',
        cash_refusal_payment_invalid: 'WHOLESALE_CASH_REFUSAL_PAYMENT_INVALID',
      };
      logError('refund', { orderId, errorCode: codes[out.skipped] || 'WHOLESALE_PAYMENT_INVALID' });
    } else {
      log('refund', {
        // Bank radida tovar refund 0, lekin hisob-kitob bajarildi (`refusal: true`).
        orderId, result: out.refunded || out.refusal || out.noMoney ? 'ok' : 'skipped', skipped: out.skipped || null,
        sellerFeeRefunded: out.sellerFeeRefunded || 0,
        amount: out.refunded || 0, stockRestored: !!out.stockRestored, durationMs: Date.now() - started,
      });
    }
    return out;
  }

  // ── 3-BOSQICH: yetkazish haqi → relay eskrou; yetkazilganda tovar puli ──
  /** Tranzaksiya ichidagi to'xtash: pul yozilmaydi. `skip` — kutilgan holat, `anomaly` — admin ko'rsin. */
  const skipErr = (reason) => Object.assign(new Error(reason), { reason, wholesaleSkip: true });
  const anomalyErr = (reason, extra) => Object.assign(new Error(reason), { reason, wholesaleAnomaly: true, extra: extra || {} });

  /** Anomaliya belgisi buyurtmada (admin, 5-bosqich) — pul YO'Q, faqat kod va vaqt (PII yo'q). */
  async function markAnomaly(orderId, field, code) {
    try {
      await db.collection(ORDERS).doc(orderId).update({ [field]: { code, at: now() } });
    } catch (e) {
      logError(field, { orderId, errorCode: 'WHOLESALE_ANOMALY_MARK_FAILED' });
    }
  }

  /**
   * SHIP_FUND: Dr escrow:wholesale:{id} / Cr escrow:{shipmentId} = deliveryFee, BITTA
   * tranzaksiyada jo'natma `escrow_funded`+`ready` (relay FUND maydonlari:
   * fundedAt, escrowEntryId, escrowAmount) va buyurtma placed → in_delivery (system,
   * history). Shart: buyurtma `placed`, `payment.held`, jo'natma shu buyurtmaniki
   * (`source: wholesale`), `awaiting_payment/pending`, deliveryFee ===
   * customerPrice (aks holda anomaliya, pul YO'Q). Idempotent: `wholesaleShipFund:{id}`.
   * Xaridor bekor qilish tranzaksiyasi ham buyurtmani o'qiydi — bittasi g'olib.
   */
  async function shipFund(orderId) {
    const started = Date.now();
    const orderRef = db.collection(ORDERS).doc(orderId);
    const s0 = await orderRef.get();
    if (!s0.exists) return { skipped: 'order_missing' };
    const o0 = s0.data() || {};
    const shipmentId = String((o0.shipment || {}).shipmentId || '');
    if (!shipmentId) return { skipped: 'no_shipment' };
    if ((o0.payment || {}).deliveryFunded === true) return { skipped: 'already_funded' };
    // S57: naqd — yetkazish haqi eskrouda YO'Q, SHIP_FUND qilinmaydi (jo'natmani demand `openCashShipment` ochadi).
    if (isCashDelivery(o0)) return { skipped: 'cash_delivery' };
    if (o0.status !== STATUS.PLACED) return { skipped: `status_${o0.status || 'none'}` };
    const amount = o0.deliveryFee;
    if (!isPosInt(amount)) {
      logError('shipFund', { orderId, shipmentId, errorCode: 'WHOLESALE_SHIP_FUND_FEE_INVALID' });
      await markAnomaly(orderId, 'shipFundAnomaly', 'fee_invalid');
      return { skipped: 'fee_invalid', anomaly: true };
    }
    const key = shipFundKey(orderId);
    const shipRef = db.collection(SHIPMENTS).doc(shipmentId);
    const when = now();
    try {
      const res = await settlementLedger.postEntry(db, {
        idempotencyKey: key,
        kind: 'wholesale_ship_fund',
        refType: 'wholesale_order',
        refId: orderId,
        postedBy: 'system',
        postedRole: 'system',
        legs: [
          { account: escrowAccount(orderId), dr: amount },
          { account: shipmentEscrowAccount(shipmentId), cr: amount },
        ],
      }, {
        mirrorBonus: false,
        meta: { module: 'wholesale', shipmentId, deliveryFee: amount },
        precheck: async (tx) => {
          const [os, ss] = await Promise.all([tx.get(orderRef), tx.get(shipRef)]);
          if (!os.exists) throw skipErr('order_missing');
          const o = os.data() || {};
          if (o.status !== STATUS.PLACED) throw skipErr(`status_${o.status || 'none'}`);
          if (isCashDelivery(o)) throw skipErr('cash_delivery');
          if (String((o.shipment || {}).shipmentId || '') !== shipmentId) throw anomalyErr('shipment_mismatch');
          // Hamyon — `held` (xaridor), karta — `held_seller` (sotuvchi ushlanmasi): ikkalasida
          // eskrouda yetkazish haqi bor (karta: deliveryFee + avaFee).
          if (!HELD_STATUSES.includes((o.payment || {}).status)) throw anomalyErr('payment_invalid');
          if (!ss.exists) throw anomalyErr('shipment_missing');
          const s = ss.data() || {};
          if (s.source !== 'wholesale' || s.wholesaleOrderId !== orderId) throw anomalyErr('shipment_not_wholesale');
          if (s.status !== 'awaiting_payment' || s.paymentStatus !== 'pending') {
            throw anomalyErr('shipment_not_payable', { status: s.status || null, paymentStatus: s.paymentStatus || null });
          }
          const price = (s.priceSnapshot || {}).customerPrice;
          if (o.deliveryFee !== amount || price !== amount) {
            throw anomalyErr('delivery_fee_mismatch', { deliveryFee: o.deliveryFee, customerPrice: price === undefined ? null : price });
          }
          return { o };
        },
        assert: ({ accounts }) => {
          const st = accounts.get(escrowAccount(orderId));
          if (st && st.next < 0) throw anomalyErr('escrow_short', { escrow: st.prev });
        },
        onCommit: (tx, { pre }) => {
          tx.update(shipRef, {
            paymentStatus: 'escrow_funded', status: 'ready', fundedAt: when,
            escrowEntryId: key, escrowAmount: amount, updatedAt: when,
          });
          const seq = (isInt(pre.o.historySeq) ? pre.o.historySeq : 0) + 1;
          tx.update(orderRef, {
            status: STATUS.IN_DELIVERY,
            statusUpdatedAt: when,
            updatedAt: when,
            historySeq: seq,
            'payment.deliveryFunded': true,
            'payment.deliveryFundedAt': when,
            'payment.shipFundEntryId': key,
            shipFundAnomaly: null,
          });
          tx.set(orderRef.collection(HISTORY).doc(String(seq)), {
            seq, from: STATUS.PLACED, to: STATUS.IN_DELIVERY, event: 'ship_funded', actor: 'system', actorId: null,
            reason: '', meta: { shipmentId, amount }, at: when,
          });
        },
      });
      log('shipFund', {
        orderId, shipmentId, result: res.idempotent ? 'already' : 'ok', amount, durationMs: Date.now() - started,
      });
      return { funded: amount, shipmentId, idempotent: res.idempotent === true };
    } catch (e) {
      if (e && e.wholesaleSkip) return { skipped: e.reason };
      if (e && e.wholesaleAnomaly) {
        logError('shipFund', {
          orderId, shipmentId, errorCode: `WHOLESALE_SHIP_FUND_${e.reason.toUpperCase()}`, ...e.extra,
        });
        await markAnomaly(orderId, 'shipFundAnomaly', e.reason);
        return { skipped: e.reason, anomaly: true };
      }
      throw e;
    }
  }

  /**
   * RELEASE (tovar puli): relay jo'natmasi yetkazilgach (custody `deliversShipment`,
   * Q-5) BITTA tranzaksiyada: Dr escrow:wholesale:{id} goodsTotal / Cr
   * passenger_credit:{sotuvchi hamyoni} sellerPayout / Cr earnings:ava_wholesale_fee
   * avaFee (muhr — `private/settlement`) + sotuvchi hamyoni ko'zgusi (`wholesale_payout`)
   * + buyurtma in_delivery → delivered (system) + `payment.status: released`.
   * Eskrou yozuvdan keyin AYNAN 0 bo'lmasa — anomaliya, pul YO'Q. Idempotent:
   * `wholesaleRelease:{id}` (takror custody hodisasi / reconcile — bir marta).
   */
  async function releaseGoods(orderId) {
    const started = Date.now();
    const orderRef = db.collection(ORDERS).doc(orderId);
    const settleRef = orderRef.collection(PRIVATE).doc('settlement');
    const [s0, st0] = await Promise.all([orderRef.get(), settleRef.get()]);
    if (!s0.exists) return { skipped: 'order_missing' };
    const o0 = s0.data() || {};
    if (o0.status === STATUS.DELIVERED) return { skipped: 'already_released' };
    if (o0.status !== STATUS.IN_DELIVERY) return { skipped: `status_${o0.status || 'none'}` };
    const shipmentId = String((o0.shipment || {}).shipmentId || '');
    const fail0 = async (reason) => {
      logError('release', { orderId, shipmentId, errorCode: `WHOLESALE_RELEASE_${reason.toUpperCase()}` });
      await markAnomaly(orderId, 'releaseAnomaly', reason);
      return { skipped: reason, anomaly: true };
    };
    // S4: o'z yetkazishi — jo'natma yo'q; demand `selfDelivery.status: completed` (kod tasdiqlandi) bo'lsagina.
    if (!shipmentId && !isSelf(o0)) return fail0('no_shipment');
    const st = st0.exists ? (st0.data() || {}) : {};
    const { goodsTotal, avaFee, sellerPayout } = st;
    if (!isPosInt(goodsTotal) || !isInt(avaFee) || avaFee < 0 || !isInt(sellerPayout) || sellerPayout < 0
      || avaFee + sellerPayout !== goodsTotal || goodsTotal !== o0.goodsTotal) {
      return fail0('settlement_invalid');
    }
    if (isSelf(o0)) return releaseSelf(orderId, o0, st, started);
    if (methodOf(o0) === PAYMENT_METHOD.CARD) return releaseCard(orderId, shipmentId, st, started);
    if (methodOf(o0) === PAYMENT_METHOD.BANK) return releaseBank(orderId, shipmentId, st, started);
    const sellerWalletUid = await walletUidOf(canonicalUid(o0.sellerId || ''));
    if (!sellerWalletUid) return fail0('seller_wallet_missing');
    const key = releaseKey(orderId);
    const shipRef = db.collection(SHIPMENTS).doc(shipmentId);
    const legs = [{ account: escrowAccount(orderId), dr: goodsTotal }];
    if (sellerPayout > 0) legs.push({ account: settlementLedger.passengerCreditAccount(sellerWalletUid), cr: sellerPayout });
    if (avaFee > 0) legs.push({ account: AVA_FEE_ACCOUNT, cr: avaFee });
    const when = now();
    try {
      const res = await settlementLedger.postEntry(db, {
        idempotencyKey: key,
        kind: 'wholesale_release',
        refType: 'wholesale_order',
        refId: orderId,
        postedBy: 'system',
        postedRole: 'system',
        legs,
      }, {
        mirrorBonus: false, // ko'zgu — `mirrorWallet` (wholesale wallet_ledger shakli) onCommit'da
        meta: {
          module: 'wholesale', shipmentId, goodsTotal, sellerPayout, avaFee,
          avaFeeBps: isInt(st.avaFeeBps) ? st.avaFeeBps : null, feeVersion: isInt(st.feeVersion) ? st.feeVersion : null,
        },
        precheck: async (tx) => {
          const [os, ss, sts] = await Promise.all([tx.get(orderRef), tx.get(shipRef), tx.get(settleRef)]);
          if (!os.exists) throw skipErr('order_missing');
          const o = os.data() || {};
          if (o.status !== STATUS.IN_DELIVERY) throw skipErr(`status_${o.status || 'none'}`);
          if (String((o.shipment || {}).shipmentId || '') !== shipmentId) throw anomalyErr('shipment_mismatch');
          // S57: naqd — eskrouda AYNAN tovar summasi (yetkazish haqi umuman kirmagan), shart — jo'natma ochilgan.
          if (!deliveryStarted(o)) throw anomalyErr('delivery_not_funded');
          const s = ss.exists ? (ss.data() || {}) : {};
          if (s.wholesaleOrderId !== orderId) throw anomalyErr('shipment_not_wholesale');
          if (!isShipmentDelivered(s)) throw skipErr(`shipment_${s.status || 'none'}`);
          const cur = sts.exists ? (sts.data() || {}) : {};
          if (cur.goodsTotal !== goodsTotal || cur.avaFee !== avaFee || cur.sellerPayout !== sellerPayout) {
            throw anomalyErr('settlement_changed');
          }
          return { o };
        },
        assert: ({ accounts }) => {
          const e = accounts.get(escrowAccount(orderId));
          // Eskrou AYNAN 0 ga tushishi shart: ortiq/kam pul — anomaliya (o'ylab topilmaydi).
          if (!e || e.next !== 0) throw anomalyErr('escrow_not_zero', { escrowBefore: e ? e.prev : null });
        },
        onCommit: (tx, { pre }) => {
          if (sellerPayout > 0) {
            mirrorWallet(tx, sellerWalletUid, sellerPayout, 'wholesale_payout', orderId, when, {
              goodsTotal, avaFee, shipmentId,
            });
          }
          const seq = (isInt(pre.o.historySeq) ? pre.o.historySeq : 0) + 1;
          tx.update(orderRef, {
            status: STATUS.DELIVERED,
            deliveredAt: when,
            statusUpdatedAt: when,
            updatedAt: when,
            historySeq: seq,
            'payment.status': 'released',
            'payment.releasedAt': when,
            'payment.releaseEntryId': key,
            releaseAnomaly: null,
          });
          tx.set(orderRef.collection(HISTORY).doc(String(seq)), {
            seq, from: STATUS.IN_DELIVERY, to: STATUS.DELIVERED, event: 'goods_released', actor: 'system', actorId: null,
            reason: '', meta: { shipmentId, sellerPayout, avaFee }, at: when,
          });
        },
      });
      log('release', {
        orderId, shipmentId, result: res.idempotent ? 'already' : 'ok', amount: goodsTotal, sellerPayout, avaFee,
        durationMs: Date.now() - started,
      });
      return {
        released: goodsTotal, sellerPayout, avaFee, shipmentId, idempotent: res.idempotent === true,
      };
    } catch (e) {
      if (e && e.wholesaleSkip) return { skipped: e.reason };
      if (e && e.wholesaleAnomaly) {
        logError('release', { orderId, shipmentId, errorCode: `WHOLESALE_RELEASE_${e.reason.toUpperCase()}`, ...e.extra });
        await markAnomaly(orderId, 'releaseAnomaly', e.reason);
        return { skipped: e.reason, anomaly: true };
      }
      throw e;
    }
  }

  // ── 3b: KARTA buyurtmasi yetkazildi — faqat AVA ulushi (tovar puli sotuvchiga to'g'ridan-to'g'ri) ──
  /**
   * RELEASE (karta): eskrouda (SHIP_FUND dan keyin) AYNAN avaFee qolgan: Dr escrow:wholesale:{id}
   * / Cr earnings:ava_wholesale_fee (`wholesaleRelease:{id}`), AVA orqali sotuvchiga 0. avaFee = 0
   * bo'lsa — jurnal yozuvi YO'Q (nol yozuv taqiqlangan), eskrou 0 ekani tranzaksiyada tekshiriladi.
   * Sotuvchi «Pul tushdi» bosmagan bo'lsa ham (kod faqat tasdiqdan keyin beriladi — bunday
   * yetkazish relay egasi kodi orqali bo'lishi mumkin) AVA ulushi olinadi; holat history'da.
   */
  async function releaseCard(orderId, shipmentId, st, started) {
    const orderRef = db.collection(ORDERS).doc(orderId);
    const settleRef = orderRef.collection(PRIVATE).doc('settlement');
    const shipRef = db.collection(SHIPMENTS).doc(shipmentId);
    const escRef = db.collection(settlementLedger.COL_ACCOUNTS).doc(escrowAccount(orderId));
    const { avaFee } = st;
    const key = releaseKey(orderId);
    const when = now();
    const precheck = async (tx) => {
      const [os, ss, sts] = await Promise.all([tx.get(orderRef), tx.get(shipRef), tx.get(settleRef)]);
      if (!os.exists) throw skipErr('order_missing');
      const o = os.data() || {};
      if (o.status !== STATUS.IN_DELIVERY) throw skipErr(`status_${o.status || 'none'}`);
      if (String((o.shipment || {}).shipmentId || '') !== shipmentId) throw anomalyErr('shipment_mismatch');
      const pay = o.payment || {};
      if (!deliveryStarted(o)) throw anomalyErr('delivery_not_funded');
      // S6 yangi karta: xaridor ushlanmasi `held` (eskrouda sotuvchining AVA ulushi qolgan) — eski: `held_seller`.
      if (pay.status !== (isNewCard(o) ? 'held' : 'held_seller')) throw anomalyErr('payment_invalid');
      const s = ss.exists ? (ss.data() || {}) : {};
      if (s.wholesaleOrderId !== orderId) throw anomalyErr('shipment_not_wholesale');
      if (!isShipmentDelivered(s)) throw skipErr(`shipment_${s.status || 'none'}`);
      const cur = sts.exists ? (sts.data() || {}) : {};
      if (cur.avaFee !== avaFee) throw anomalyErr('settlement_changed');
      return { o };
    };
    const onCommit = (tx, { pre }, entryId) => {
      const cps = (pre.o.cardPayment || {}).status || null;
      const seq = (isInt(pre.o.historySeq) ? pre.o.historySeq : 0) + 1;
      tx.update(orderRef, {
        status: STATUS.DELIVERED,
        deliveredAt: when,
        statusUpdatedAt: when,
        updatedAt: when,
        historySeq: seq,
        'payment.status': 'released',
        'payment.releasedAt': when,
        'payment.releaseEntryId': entryId,
        'payment.sellerPayoutViaAva': 0,
        releaseAnomaly: null,
      });
      tx.set(orderRef.collection(HISTORY).doc(String(seq)), {
        seq, from: STATUS.IN_DELIVERY, to: STATUS.DELIVERED, event: 'goods_released', actor: 'system', actorId: null,
        reason: '', meta: {
          shipmentId, sellerPayout: 0, avaFee, paymentMethod: PAYMENT_METHOD.CARD, cardPaymentStatus: cps,
        },
        at: when,
      });
    };
    try {
      let idempotent = false;
      if (avaFee > 0) {
        const res = await settlementLedger.postEntry(db, {
          idempotencyKey: key,
          kind: 'wholesale_release',
          refType: 'wholesale_order',
          refId: orderId,
          postedBy: 'system',
          postedRole: 'system',
          legs: [{ account: escrowAccount(orderId), dr: avaFee }, { account: AVA_FEE_ACCOUNT, cr: avaFee }],
        }, {
          mirrorBonus: false,
          meta: {
            module: 'wholesale', paymentMethod: PAYMENT_METHOD.CARD, shipmentId, avaFee, sellerPayout: 0,
            avaFeeBps: isInt(st.avaFeeBps) ? st.avaFeeBps : null, feeVersion: isInt(st.feeVersion) ? st.feeVersion : null,
          },
          precheck,
          assert: ({ accounts }) => {
            const e = accounts.get(escrowAccount(orderId));
            if (!e || e.next !== 0) throw anomalyErr('escrow_not_zero', { escrowBefore: e ? e.prev : null });
          },
          onCommit: (tx, ctx) => onCommit(tx, ctx, key),
        });
        idempotent = res.idempotent === true;
      } else {
        await db.runTransaction(async (tx) => {
          const pre = await precheck(tx);
          const es = await tx.get(escRef);
          const bal = es.exists ? ((es.data() || {}).balance || 0) : 0;
          if (bal !== 0) throw anomalyErr('escrow_not_zero', { escrowBefore: bal });
          onCommit(tx, { pre }, null);
        });
      }
      log('release', {
        orderId, shipmentId, result: idempotent ? 'already' : 'ok', paymentMethod: PAYMENT_METHOD.CARD, amount: avaFee,
        sellerPayout: 0, avaFee, durationMs: Date.now() - started,
      });
      return { released: avaFee, sellerPayout: 0, avaFee, shipmentId, card: true, idempotent };
    } catch (e) {
      if (e && e.wholesaleSkip) return { skipped: e.reason };
      if (e && e.wholesaleAnomaly) {
        logError('release', { orderId, shipmentId, errorCode: `WHOLESALE_RELEASE_${e.reason.toUpperCase()}`, ...e.extra });
        await markAnomaly(orderId, 'releaseAnomaly', e.reason);
        return { skipped: e.reason, anomaly: true };
      }
      throw e;
    }
  }

  // ── BANK O'TKAZMASI yetkazildi — ledger yozuvi YO'Q (tovar puli ilovadan tashqarida) ──
  /**
   * Eskrouda faqat yetkazish haqi bo'lgan, SHIP_FUND uni relay eskrouga o'tkazgan — endi AYNAN 0 bo'lishi
   * shart (aks holda anomaliya, holat o'zgarmaydi). Kuryer haqi — relay o'z RELEASE'ida (o'zgarmagan).
   * Buyurtma in_delivery → delivered; AVA ulushi (muhr) — 10 kunlik hisobot orqali (`avaFeeCollection:
   * 'statement'`), bu yerda OLINMAYDI. Idempotent: holat tranzaksiyada tekshiriladi (ikkinchi chaqiruv — skip).
   */
  async function releaseBank(orderId, shipmentId, st, started) {
    const orderRef = db.collection(ORDERS).doc(orderId);
    const settleRef = orderRef.collection(PRIVATE).doc('settlement');
    const shipRef = db.collection(SHIPMENTS).doc(shipmentId);
    const escRef = db.collection(settlementLedger.COL_ACCOUNTS).doc(escrowAccount(orderId));
    const { avaFee } = st;
    const when = now();
    try {
      await db.runTransaction(async (tx) => {
        const [os, ss, sts, es] = await Promise.all([tx.get(orderRef), tx.get(shipRef), tx.get(settleRef), tx.get(escRef)]);
        if (!os.exists) throw skipErr('order_missing');
        const o = os.data() || {};
        if (o.status !== STATUS.IN_DELIVERY) throw skipErr(`status_${o.status || 'none'}`);
        if (String((o.shipment || {}).shipmentId || '') !== shipmentId) throw anomalyErr('shipment_mismatch');
        const pay = o.payment || {};
        if (!deliveryStarted(o)) throw anomalyErr('delivery_not_funded');
        // S57: bank + naqd — ilovada pul yo'q (`none`); hamyon usulida — `held` (eskrou SHIP_FUND dan keyin 0).
        if (pay.status !== (isCashDelivery(o) ? PAYMENT_NONE : 'held')) throw anomalyErr('payment_invalid');
        const s = ss.exists ? (ss.data() || {}) : {};
        if (s.wholesaleOrderId !== orderId) throw anomalyErr('shipment_not_wholesale');
        if (!isShipmentDelivered(s)) throw skipErr(`shipment_${s.status || 'none'}`);
        const cur = sts.exists ? (sts.data() || {}) : {};
        if (cur.avaFee !== avaFee) throw anomalyErr('settlement_changed');
        const bal = es.exists ? ((es.data() || {}).balance || 0) : 0;
        if (bal !== 0) throw anomalyErr('escrow_not_zero', { escrowBefore: bal });
        const seq = (isInt(o.historySeq) ? o.historySeq : 0) + 1;
        tx.update(orderRef, {
          status: STATUS.DELIVERED,
          deliveredAt: when,
          statusUpdatedAt: when,
          updatedAt: when,
          historySeq: seq,
          'payment.status': 'released',
          'payment.releasedAt': when,
          'payment.releaseEntryId': null,
          'payment.sellerPayoutViaAva': 0,
          releaseAnomaly: null,
        });
        tx.set(orderRef.collection(HISTORY).doc(String(seq)), {
          seq, from: STATUS.IN_DELIVERY, to: STATUS.DELIVERED, event: 'goods_released', actor: 'system', actorId: null,
          reason: '', meta: {
            shipmentId, sellerPayout: 0, paymentMethod: PAYMENT_METHOD.BANK, avaFeeDue: avaFee, avaFeeCollection: 'statement',
          },
          at: when,
        });
      });
      log('release', {
        orderId, shipmentId, result: 'ok', paymentMethod: PAYMENT_METHOD.BANK, amount: 0, sellerPayout: 0, avaFeeDue: avaFee,
        durationMs: Date.now() - started,
      });
      return {
        released: 0, sellerPayout: 0, avaFee: 0, avaFeeDue: avaFee, shipmentId, bank: true, idempotent: false,
      };
    } catch (e) {
      if (e && e.wholesaleSkip) return { skipped: e.reason };
      if (e && e.wholesaleAnomaly) {
        logError('release', { orderId, shipmentId, errorCode: `WHOLESALE_RELEASE_${e.reason.toUpperCase()}`, ...e.extra });
        await markAnomaly(orderId, 'releaseAnomaly', e.reason);
        return { skipped: e.reason, anomaly: true };
      }
      throw e;
    }
  }

  // ── S4: O'Z YETKAZISHI yetkazildi (sotuvchi xaridor kodini kiritdi — demand `completeWholesaleSelfDelivery`) ──
  /**
   * Shart: `in_delivery` + `deliveryMethod: self` + `selfDelivery.status == completed`. BITTA tranzaksiyada:
   *   hamyon  — Dr escrow:wholesale:{id} goodsTotal / Cr passenger_credit:{sotuvchi} sellerPayout /
   *             Cr earnings:ava_wholesale_fee avaFee (`wholesaleRelease:{id}`, releaseGoods bilan AYNI shakl), eskrou 0;
   *   karta/bank (`payment.status: none`) — ledger yozuvi YO'Q (eskrou 0 tekshiriladi); AVA ulushi — 10 kunlik
   *             hisobot (`avaFeeCollection: 'statement'`, ega: «харидорларнинг буюртмалари ҳисоботи бўйича 2%»).
   * + buyurtma → delivered. Idempotent: kalit / holat tranzaksiyada.
   */
  async function releaseSelf(orderId, o0, st, started) {
    const orderRef = db.collection(ORDERS).doc(orderId);
    const settleRef = orderRef.collection(PRIVATE).doc('settlement');
    const escRef = db.collection(settlementLedger.COL_ACCOUNTS).doc(escrowAccount(orderId));
    const { goodsTotal, avaFee, sellerPayout } = st;
    const noMoney = (o0.payment || {}).status === PAYMENT_NONE;
    const key = releaseKey(orderId);
    const when = now();
    const precheck = async (tx) => {
      const [os, sts] = await Promise.all([tx.get(orderRef), tx.get(settleRef)]);
      if (!os.exists) throw skipErr('order_missing');
      const o = os.data() || {};
      if (o.status !== STATUS.IN_DELIVERY) throw skipErr(`status_${o.status || 'none'}`);
      if (!isSelf(o)) throw anomalyErr('not_self_delivery');
      if ((o.selfDelivery || {}).status !== SELF_STATUS.COMPLETED) throw skipErr('self_not_completed');
      if ((o.payment || {}).status !== (noMoney ? PAYMENT_NONE : 'held')) throw anomalyErr('payment_invalid');
      const cur = sts.exists ? (sts.data() || {}) : {};
      if (cur.goodsTotal !== goodsTotal || cur.avaFee !== avaFee || cur.sellerPayout !== sellerPayout) throw anomalyErr('settlement_changed');
      return { o };
    };
    let sellerWalletUid = null;
    const onCommit = (tx, { pre }, entryId) => {
      if (!noMoney && sellerPayout > 0) {
        mirrorWallet(tx, sellerWalletUid, sellerPayout, 'wholesale_payout', orderId, when, { goodsTotal, avaFee, deliveryMethod: DELIVERY_METHOD.SELF });
      }
      const seq = (isInt(pre.o.historySeq) ? pre.o.historySeq : 0) + 1;
      tx.update(orderRef, {
        status: STATUS.DELIVERED,
        deliveredAt: when,
        statusUpdatedAt: when,
        updatedAt: when,
        historySeq: seq,
        'payment.status': 'released',
        'payment.releasedAt': when,
        'payment.releaseEntryId': entryId,
        'payment.sellerPayoutViaAva': noMoney ? 0 : sellerPayout,
        releaseAnomaly: null,
      });
      tx.set(orderRef.collection(HISTORY).doc(String(seq)), {
        seq, from: STATUS.IN_DELIVERY, to: STATUS.DELIVERED, event: 'goods_released', actor: 'system', actorId: null, reason: '',
        meta: noMoney
          ? {
            deliveryMethod: DELIVERY_METHOD.SELF, paymentMethod: methodOf(pre.o), sellerPayout: 0, avaFeeDue: avaFee, avaFeeCollection: 'statement',
          }
          : {
            deliveryMethod: DELIVERY_METHOD.SELF, paymentMethod: PAYMENT_METHOD.WALLET, sellerPayout, avaFee,
          },
        at: when,
      });
    };
    try {
      let idempotent = false;
      if (!noMoney) {
        sellerWalletUid = await walletUidOf(canonicalUid(o0.sellerId || ''));
        if (!sellerWalletUid) throw anomalyErr('seller_wallet_missing');
        const legs = [{ account: escrowAccount(orderId), dr: goodsTotal }];
        if (sellerPayout > 0) legs.push({ account: settlementLedger.passengerCreditAccount(sellerWalletUid), cr: sellerPayout });
        if (avaFee > 0) legs.push({ account: AVA_FEE_ACCOUNT, cr: avaFee });
        const res = await settlementLedger.postEntry(db, {
          idempotencyKey: key,
          kind: 'wholesale_release',
          refType: 'wholesale_order',
          refId: orderId,
          postedBy: 'system',
          postedRole: 'system',
          legs,
        }, {
          mirrorBonus: false,
          meta: {
            module: 'wholesale', deliveryMethod: DELIVERY_METHOD.SELF, goodsTotal, sellerPayout, avaFee,
            avaFeeBps: isInt(st.avaFeeBps) ? st.avaFeeBps : null, feeVersion: isInt(st.feeVersion) ? st.feeVersion : null,
          },
          precheck,
          assert: ({ accounts }) => {
            const e = accounts.get(escrowAccount(orderId));
            if (!e || e.next !== 0) throw anomalyErr('escrow_not_zero', { escrowBefore: e ? e.prev : null });
          },
          onCommit: (tx, ctx) => onCommit(tx, ctx, key),
        });
        idempotent = res.idempotent === true;
      } else {
        await db.runTransaction(async (tx) => {
          const pre = await precheck(tx);
          const es = await tx.get(escRef);
          const bal = es.exists ? ((es.data() || {}).balance || 0) : 0;
          if (bal !== 0) throw anomalyErr('escrow_not_zero', { escrowBefore: bal });
          onCommit(tx, { pre }, null);
        });
      }
      log('release', {
        orderId, result: idempotent ? 'already' : 'ok', deliveryMethod: DELIVERY_METHOD.SELF, paymentMethod: methodOf(o0),
        amount: noMoney ? 0 : goodsTotal, sellerPayout: noMoney ? 0 : sellerPayout, avaFee: noMoney ? 0 : avaFee, avaFeeDue: noMoney ? avaFee : 0,
        durationMs: Date.now() - started,
      });
      return {
        released: noMoney ? 0 : goodsTotal,
        sellerPayout: noMoney ? 0 : sellerPayout,
        avaFee: noMoney ? 0 : avaFee,
        avaFeeDue: noMoney ? avaFee : 0,
        self: true,
        idempotent,
      };
    } catch (e) {
      if (e && e.wholesaleSkip) return { skipped: e.reason };
      if (e && e.wholesaleAnomaly) {
        logError('release', { orderId, errorCode: `WHOLESALE_RELEASE_${e.reason.toUpperCase()}`, ...e.extra });
        await markAnomaly(orderId, 'releaseAnomaly', e.reason);
        return { skipped: e.reason, anomaly: true };
      }
      throw e;
    }
  }

  // ── 3b: RAD — CHIQISH jo'natmasini relay yetkazilgandagidek yopish (kuryer haqi kuryerlarga) ──
  /**
   * Ega qarori: rad etilganda kuryer haqi QAYTARILMAYDI = kuryerlarniki. Relay o'z EARNED/RELEASE'ini
   * faqat yetkazishda (custody `deliversShipment`) qiladi — rad etilgan jo'natmada pul abadiy
   * escrow:{shipmentId} da qolardi. Shu sabab Ulgurji moduli relay'ning AYNAN o'sha yozuvlarini
   * AYNAN o'sha kalitlar bilan yozadi (relay fayliga tegilmaydi):
   *   EARNED  (har ishlangan LEG) Dr platform_accrual / Cr supplier_payable:{ijrochi} = legPayout
   *           `relayEarned:{shipmentId}:{legId}` (kind `logistics_leg_earned`)
   *   RELEASE Dr escrow:{shipmentId} = customerPrice / Cr platform_accrual Σ ishlangan /
   *           Cr earnings:ava_logistics_fee platformShare / Cr passenger_credit:{sotuvchi} Σ ishlanmagan
   *           `relayRelease:{shipmentId}` (kind `logistics_escrow_release`) — eskrou AYNAN 0.
   * «Ishlangan LEG» = indeksi ≤ joriy LEG (`currentLegId`, posilka shu yerga yetgan) va ijrochisi bor.
   * Undan keyingi (posilka yetmagan) yoki ijrochisiz LEG ulushi — to'lovchiga (sotuvchiga) qaytadi
   * (PROPOSED). Holat (AYNI RELEASE tranzaksiyasida): jo'natma `paymentStatus: settled` (relay RELEASE
   * yozadigan qiymat) + `wholesaleOutcome: 'refused'` — `in_transit` dan relay mashinasida «rad» holati
   * YO'Q, shuning uchun `status` o'zgarmaydi; joriy LEG `in_progress → completed` (`outcome:
   * 'buyer_refused'`), posilka yetmagan LEG'lar `→ cancelled`; ijrochi match'idan kontakt (PII) olinadi.
   * Idempotent: relay kalitlari; `relayRelease` allaqachon bo'lsa (relay o'zi yopgan) — pul yozilmaydi.
   */
  async function settleOutboundOnRefusal(orderId) {
    const started = Date.now();
    const orderRef = db.collection(ORDERS).doc(orderId);
    const s0 = await orderRef.get();
    if (!s0.exists) return { skipped: 'order_missing' };
    const o0 = s0.data() || {};
    if (!OUTBOUND_SETTLE_STATUSES.includes(o0.status)) return { skipped: `status_${o0.status || 'none'}` };
    // Hamyon buyurtmasi ham (ega, 2026-11-01): kuryer haqi — AYNAN shu qoida (ishlangan LEG kuryerga).
    // Ishlanmagan LEG ulushi — yetkazish haqini TO'LAGANga: karta — sotuvchi, hamyon — xaridor.
    // Bank o'tkazmasi ham (2026-11-14): yetkazish haqini xaridor to'lagan — ishlanmagan ulush xaridorga.
    const isWallet = buyerPaysDelivery(o0);
    if ((o0.outboundSettlement || {}).status === 'settled') return { skipped: 'already_settled' };
    const shipmentId = String((o0.shipment || {}).shipmentId || '');
    const anomaly0 = async (reason, extra) => {
      logError('outboundSettle', { orderId, shipmentId, errorCode: `WHOLESALE_OUTBOUND_${reason.toUpperCase()}`, ...(extra || {}) });
      await markAnomaly(orderId, 'outboundAnomaly', reason);
      return { skipped: reason, anomaly: true };
    };
    if (!shipmentId) return anomaly0('no_shipment');
    // S57: naqd — PUL qismi YO'Q (ega shartnomasi 5: yig'uvchi hamyonidan oldingi LEG'lar/AVA, yoki AVA qoplamasi —
    // `relay_cash.js`); faqat pulsiz qism: joriy LEG `completed (buyer_refused)`, keyingilari `cancelled`, kontakt yopiladi.
    if (isCashDelivery(o0)) return settleOutboundCash(orderId, shipmentId, anomaly0, started);
    const shipRef = db.collection(SHIPMENTS).doc(shipmentId);
    const releaseKey0 = relayReleaseKey(shipmentId);
    const when = now();
    const markSettled = async (patch) => {
      await db.runTransaction(async (t) => {
        const s = await t.get(orderRef);
        const o = s.data() || {};
        if ((o.outboundSettlement || {}).status === 'settled') return;
        const seq = (isInt(o.historySeq) ? o.historySeq : 0) + 1;
        t.update(orderRef, {
          outboundSettlement: { status: 'settled', shipmentId, at: when, ...patch }, outboundAnomaly: null, historySeq: seq, updatedAt: when,
        });
        t.set(orderRef.collection(HISTORY).doc(String(seq)), {
          seq, from: o.status, to: o.status, event: 'outbound_settled', actor: 'system', actorId: null, reason: '', meta: { shipmentId, ...patch }, at: when,
        });
      });
    };
    // Relay o'zi yopgan (masalan keyin baribir «yetkazildi») — pul yozuvi yo'q, faqat belgi.
    if ((await db.collection(settlementLedger.COL_JOURNAL).doc(releaseKey0).get()).exists) {
      await markSettled({ byRelay: true, releaseEntryId: releaseKey0 });
      log('outboundSettle', { orderId, shipmentId, result: 'already_released' });
      return { skipped: 'relay_already_released' };
    }
    const [ss, is] = await Promise.all([shipRef.get(), shipRef.collection(PRIVATE).doc('internal').get()]);
    if (!ss.exists) return anomaly0('shipment_missing');
    const ship = ss.data() || {};
    if (ship.wholesaleOrderId !== orderId || ship.source !== 'wholesale') return anomaly0('shipment_not_wholesale');
    if (ship.paymentStatus !== 'escrow_funded') return anomaly0('outbound_not_funded', { paymentStatus: ship.paymentStatus || null });
    const internal = is.exists ? (is.data() || {}) : {};
    const amount = (ship.priceSnapshot || {}).customerPrice;
    const { platformShare, providerPool } = internal;
    const payouts = Array.isArray(internal.legPayouts) ? internal.legPayouts : [];
    const legIds = Array.isArray(ship.legIds) ? ship.legIds : [];
    if (!isPosInt(amount) || !isInt(platformShare) || platformShare < 0 || !isInt(providerPool) || providerPool < 0
      || platformShare + providerPool !== amount || !legIds.length) {
      return anomaly0('internal_invalid');
    }
    const legSnaps = await Promise.all(legIds.map((id) => db.collection('demands').doc(id).get()));
    const curIdx = legIds.indexOf(ship.currentLegId);
    const earned = [];
    let unearned = 0;
    for (let i = 0; i < legIds.length; i += 1) {
      const p = payouts.find((x) => x && x.index === i) || payouts[i] || {};
      if (!isInt(p.amount) || p.amount < 0) return anomaly0('leg_payout_invalid');
      const leg = legSnaps[i].exists ? (legSnaps[i].data() || {}) : {};
      const provider = canonicalUid((ship.legAssignments || {})[legIds[i]] || (leg.assignment || {}).providerId || '');
      if (i <= curIdx && /^998\d{9}$/.test(provider)) earned.push({ legId: legIds[i], index: i, providerId: provider, amount: p.amount });
      else unearned += p.amount;
    }
    const earnedSum = earned.reduce((s, e) => s + e.amount, 0);
    if (earnedSum + unearned !== providerPool) return anomaly0('leg_payouts_mismatch', { earnedSum, unearned, providerPool });
    // `sellerWalletUid` — ishlanmagan ulush oluvchisi (nomi tarixiy: karta — sotuvchi; hamyon — xaridor).
    const sellerWalletUid = isWallet ? String(o0.buyerWalletUid || '') : String((o0.payment || {}).payerWalletUid || '');
    if (unearned > 0 && !sellerWalletUid) return anomaly0(isWallet ? 'buyer_wallet_missing' : 'seller_wallet_missing');

    try {
      // a) EARNED — relay `postEarned` bilan AYNI yozuv/kalit.
      for (const e of earned) {
        if (e.amount <= 0) continue;
        await settlementLedger.postEntry(db, {
          idempotencyKey: relayEarnedKey(shipmentId, e.legId),
          kind: 'logistics_leg_earned',
          refType: 'shipment',
          refId: shipmentId,
          postedBy: 'system',
          postedRole: 'system',
          legs: [
            { account: RELAY_ACCRUAL_ACCOUNT, dr: e.amount },
            { account: settlementLedger.supplierPayableAccount(e.providerId), cr: e.amount },
          ],
        }, {
          mirrorBonus: false,
          meta: {
            shipmentId, legId: e.legId, providerId: e.providerId, legIndex: e.index, source: 'wholesale_refused', wholesaleOrderId: orderId,
          },
        });
      }
      // b) RELEASE — relay `releaseEscrow` kaliti; eskrou AYNAN 0.
      const legs = [{ account: shipmentEscrowAccount(shipmentId), dr: amount }];
      if (earnedSum > 0) legs.push({ account: RELAY_ACCRUAL_ACCOUNT, cr: earnedSum });
      if (platformShare > 0) legs.push({ account: RELAY_FEE_ACCOUNT, cr: platformShare });
      if (unearned > 0) legs.push({ account: settlementLedger.passengerCreditAccount(sellerWalletUid), cr: unearned });
      const legRefs = legIds.map((id) => db.collection('demands').doc(id));
      const res = await settlementLedger.postEntry(db, {
        idempotencyKey: releaseKey0,
        kind: 'logistics_escrow_release',
        refType: 'shipment',
        refId: shipmentId,
        postedBy: 'system',
        postedRole: 'system',
        legs,
      }, {
        mirrorBonus: false, // sotuvchi ko'zgusi — `mirrorWallet` onCommit'da
        meta: {
          shipmentId, platformShare, providerPool, earned: earnedSum, unearnedRefund: unearned, outcome: 'wholesale_refused', wholesaleOrderId: orderId,
        },
        precheck: async (tx) => {
          const reads = await Promise.all([tx.get(orderRef), tx.get(shipRef), ...legRefs.map((r) => tx.get(r))]);
          const o = reads[0].data() || {};
          const s = reads[1].exists ? (reads[1].data() || {}) : {};
          if (!OUTBOUND_SETTLE_STATUSES.includes(o.status)) throw skipErr(`status_${o.status || 'none'}`);
          if ((o.outboundSettlement || {}).status === 'settled') throw skipErr('already_settled');
          if (String((o.shipment || {}).shipmentId || '') !== shipmentId) throw anomalyErr('shipment_mismatch');
          if (s.paymentStatus !== 'escrow_funded') throw anomalyErr('outbound_not_funded', { paymentStatus: s.paymentStatus || null });
          if (s.currentLegId !== ship.currentLegId) throw skipErr('custody_changed');
          return { o, legs: reads.slice(2).map((x) => (x.exists ? (x.data() || {}) : null)) };
        },
        assert: ({ accounts }) => {
          const e = accounts.get(shipmentEscrowAccount(shipmentId));
          if (!e || e.next !== 0) throw anomalyErr('outbound_escrow_not_zero', { escrowBefore: e ? e.prev : null });
        },
        onCommit: (tx, { pre }) => {
          tx.update(shipRef, {
            paymentStatus: 'settled', settledAt: when, releaseEntryId: releaseKey0,
            wholesaleOutcome: 'refused', wholesaleOutcomeAt: when, updatedAt: when,
          });
          pre.legs.forEach((leg, i) => {
            if (!leg) return;
            const pid = (leg.assignment || {}).providerId || null;
            if (i === curIdx && leg.status === 'in_progress') {
              tx.update(legRefs[i], { status: 'completed', completedAt: when, outcome: 'buyer_refused', updatedAt: when });
              if (pid) {
                tx.set(db.collection('demand_matches').doc(`${legIds[i]}_${pid}`), {
                  status: 'completed', closedAt: when, contactUnlocked: null, outcome: 'buyer_refused',
                }, { merge: true });
              }
            } else if (i > curIdx && ['draft', 'active', 'accepted'].includes(leg.status)) {
              tx.update(legRefs[i], { status: 'cancelled', cancelledBy: 'wholesale_refused', cancelledAt: when, updatedAt: when });
              if (pid) {
                tx.set(db.collection('demand_matches').doc(`${legIds[i]}_${pid}`), {
                  status: 'cancelled', closedAt: when, contactUnlocked: null,
                }, { merge: true });
              }
            }
          });
          if (unearned > 0) {
            mirrorWallet(tx, sellerWalletUid, unearned, 'wholesale_unearned_delivery_refund', orderId, when, {
              shipmentId, ...(isWallet ? { payee: 'buyer' } : {}),
            });
          }
          const seq = (isInt(pre.o.historySeq) ? pre.o.historySeq : 0) + 1;
          tx.update(orderRef, {
            outboundSettlement: {
              status: 'settled', shipmentId, earned: earnedSum, platformShare, unearnedRefund: unearned,
              earnedLegs: earned.map((e) => ({ legId: e.legId, providerId: e.providerId, amount: e.amount })),
              releaseEntryId: releaseKey0, at: when,
            },
            outboundAnomaly: null,
            historySeq: seq,
            updatedAt: when,
          });
          tx.set(orderRef.collection(HISTORY).doc(String(seq)), {
            seq, from: pre.o.status, to: pre.o.status, event: 'outbound_settled', actor: 'system', actorId: null, reason: '',
            meta: {
              shipmentId, earned: earnedSum, platformShare, unearnedRefund: unearned,
            },
            at: when,
          });
        },
      });
      if (res.idempotent) await markSettled({ byRelay: true, releaseEntryId: releaseKey0 });
      log('outboundSettle', {
        orderId, shipmentId, result: res.idempotent ? 'already' : 'ok', earned: earnedSum, platformShare, unearnedRefund: unearned,
        legs: earned.length, durationMs: Date.now() - started,
      });
      return {
        settled: true, earned: earnedSum, platformShare, unearnedRefund: unearned, idempotent: res.idempotent === true,
      };
    } catch (e) {
      if (e && e.wholesaleSkip) return { skipped: e.reason };
      if (e && e.wholesaleAnomaly) return anomaly0(e.reason, e.extra);
      throw e;
    }
  }

  /**
   * S57: naqd buyurtma chiqish jo'natmasini PULSIZ yopish (tranzaksiyada). Shart: relay o'zgarmas naqd rad qaydi
   * (`deliveryPayment.refusal`) bor — pul `relay_cash` da (`refusal_collected` / `refusal_unpaid` → `settled`).
   * Jo'natmaning `paymentStatus` ga TEGILMAYDI (relay_cash `cash_on_delivery` ni kutadi). Idempotent.
   */
  async function settleOutboundCash(orderId, shipmentId, anomaly0, started) {
    const orderRef = db.collection(ORDERS).doc(orderId);
    const shipRef = db.collection(SHIPMENTS).doc(shipmentId);
    const s0 = await shipRef.get();
    if (!s0.exists) return anomaly0('shipment_missing');
    const legIds = Array.isArray((s0.data() || {}).legIds) ? s0.data().legIds : [];
    const legRefs = legIds.map((id) => db.collection('demands').doc(id));
    const when = now();
    try {
      const r = await db.runTransaction(async (t) => {
        const reads = await Promise.all([t.get(orderRef), t.get(shipRef), ...legRefs.map((x) => t.get(x))]);
        const o = reads[0].data() || {};
        const s = reads[1].exists ? (reads[1].data() || {}) : {};
        if (!OUTBOUND_SETTLE_STATUSES.includes(o.status)) throw skipErr(`status_${o.status || 'none'}`);
        if ((o.outboundSettlement || {}).status === 'settled') throw skipErr('already_settled');
        if (String((o.shipment || {}).shipmentId || '') !== shipmentId) throw anomalyErr('shipment_mismatch');
        if (s.wholesaleOrderId !== orderId || s.source !== 'wholesale') throw anomalyErr('shipment_not_wholesale');
        const dp = s.deliveryPayment || {};
        if (dp.method !== DELIVERY_CASH) throw anomalyErr('shipment_not_cash');
        if (!dp.refusal) throw skipErr('cash_refusal_not_recorded');
        const curIdx = legIds.indexOf(s.currentLegId);
        reads.slice(2).forEach((ls, i) => {
          if (!ls.exists) return;
          const leg = ls.data() || {};
          const pid = (leg.assignment || {}).providerId || null;
          if (i === curIdx && leg.status === 'in_progress') {
            t.update(legRefs[i], { status: 'completed', completedAt: when, outcome: 'buyer_refused', updatedAt: when });
            if (pid) {
              t.set(db.collection('demand_matches').doc(`${legIds[i]}_${pid}`), {
                status: 'completed', closedAt: when, contactUnlocked: null, outcome: 'buyer_refused',
              }, { merge: true });
            }
          } else if (i > curIdx && ['draft', 'active', 'accepted'].includes(leg.status)) {
            t.update(legRefs[i], { status: 'cancelled', cancelledBy: 'wholesale_refused', cancelledAt: when, updatedAt: when });
            if (pid) {
              t.set(db.collection('demand_matches').doc(`${legIds[i]}_${pid}`), { status: 'cancelled', closedAt: when, contactUnlocked: null }, { merge: true });
            }
          }
        });
        t.update(shipRef, { wholesaleOutcome: 'refused', wholesaleOutcomeAt: when, updatedAt: when });
        const seq = (isInt(o.historySeq) ? o.historySeq : 0) + 1;
        const settlement = {
          status: 'settled', shipmentId, cash: true, byRelayCash: true, cashPaid: dp.refusal.paid === true,
          deliveryFee: dp.refusal.deliveryFee, returnFee: dp.refusal.returnFee, at: when,
        };
        t.update(orderRef, { outboundSettlement: settlement, outboundAnomaly: null, historySeq: seq, updatedAt: when });
        t.set(orderRef.collection(HISTORY).doc(String(seq)), {
          seq, from: o.status, to: o.status, event: 'outbound_settled', actor: 'system', actorId: null, reason: '',
          meta: { shipmentId, cash: true, cashPaid: settlement.cashPaid }, at: when,
        });
        return settlement;
      });
      log('outboundSettle', { orderId, shipmentId, result: 'ok', cash: true, cashPaid: r.cashPaid, durationMs: Date.now() - started });
      return { settled: true, cash: true, idempotent: false };
    } catch (e) {
      if (e && e.wholesaleSkip) return { skipped: e.reason };
      if (e && e.wholesaleAnomaly) return anomaly0(e.reason, e.extra);
      throw e;
    }
  }

  /**
   * S57: naqd buyurtma QAYTISH jo'natmasi — pulni `relay_cash` o'tkazadi (`relayCashReturnFund:{qaytish}`:
   * yig'uvchi hamyoni / AVA). Shu yerda: relay_cash'ni darhol chaqirish (bir codebase, idempotent; aks holda
   * 15 daqiqalik reconcile kutiladi) va jo'natma `escrow_funded` (fundedBy `cash_refusal`) bo'lgach buyurtma
   * refused → returning (+ `returnPayment`). Xaridor qarzi (`returnDebt`, naqd) SAQLANADI — u yopilmagan.
   */
  async function markCashReturnFunded(orderId) {
    const started = Date.now();
    const orderRef = db.collection(ORDERS).doc(orderId);
    const s0 = await orderRef.get();
    if (!s0.exists) return { skipped: 'order_missing' };
    const o0 = s0.data() || {};
    if (o0.status !== STATUS.REFUSED) return { skipped: `status_${o0.status || 'none'}` };
    if (o0.refundStatus !== REFUND_STATUS.DONE) return { skipped: 'refund_pending' };
    const returnShipmentId = String((o0.returnShipment || {}).shipmentId || '');
    if (!returnShipmentId) return { skipped: 'no_return_shipment' };
    if ((o0.returnPayment || {}).status === 'funded') return { skipped: 'already_funded' };
    const outboundId = String((o0.shipment || {}).shipmentId || '');
    if (relayCash && outboundId) {
      try {
        await relayCash.processShipment(outboundId);
      } catch (e) {
        logError('returnFund', { orderId, errorCode: 'WHOLESALE_CASH_RETURN_RELAY_FAILED', message: String((e && e.message) || e).slice(0, 160) });
      }
    }
    const shipRef = db.collection(SHIPMENTS).doc(returnShipmentId);
    const when = now();
    const r = await db.runTransaction(async (t) => {
      const [os, ss] = await Promise.all([t.get(orderRef), t.get(shipRef)]);
      const o = os.data() || {};
      const s = ss.exists ? (ss.data() || {}) : {};
      if (o.status !== STATUS.REFUSED) return { skipped: `status_${o.status || 'none'}` };
      if ((o.returnPayment || {}).status === 'funded') return { skipped: 'already_funded' };
      if (s.source !== RETURN_SOURCE || s.wholesaleOrderId !== orderId || s.outboundShipmentId !== outboundId) {
        return { anomaly: 'shipment_not_return' };
      }
      if (s.paymentStatus !== 'escrow_funded' || s.fundedBy !== 'cash_refusal') return { skipped: 'awaiting_relay_cash' };
      const fee = (s.priceSnapshot || {}).customerPrice;
      if (fee !== (o.returnShipment || {}).fee || fee !== (o.cashRefusal || {}).returnFee) return { anomaly: 'return_fee_mismatch' };
      const paid = (o.cashRefusal || {}).paid === true;
      const seq = (isInt(o.historySeq) ? o.historySeq : 0) + 1;
      t.update(orderRef, {
        status: STATUS.RETURNING,
        statusUpdatedAt: when,
        updatedAt: when,
        historySeq: seq,
        returnStatus: RETURN_STATUS.IN_TRANSIT,
        returnPayment: {
          status: 'funded', amount: fee, payer: paid ? 'buyer_cash' : 'ava_cover', fundedBy: 'cash_refusal',
          fundEntryId: s.escrowEntryId || null, fundedAt: when,
        },
        returnAnomaly: null,
      });
      t.set(orderRef.collection(HISTORY).doc(String(seq)), {
        seq, from: STATUS.REFUSED, to: STATUS.RETURNING, event: 'return_funded', actor: 'system', actorId: null, reason: '',
        meta: { returnShipmentId, fee, cash: true, cashPaid: paid, entryId: s.escrowEntryId || null }, at: when,
      });
      return { funded: fee };
    });
    if (r.anomaly) {
      logError('returnFund', { orderId, returnShipmentId, errorCode: `WHOLESALE_CASH_RETURN_${r.anomaly.toUpperCase()}` });
      await markAnomaly(orderId, 'returnAnomaly', r.anomaly);
      return { skipped: r.anomaly, anomaly: true };
    }
    log('returnFund', { orderId, returnShipmentId, result: r.funded ? 'ok' : (r.skipped || 'skipped'), cash: true, durationMs: Date.now() - started });
    return r.funded ? { funded: r.funded, returnShipmentId, cash: true, idempotent: false } : r;
  }

  /**
   * S57 (PROPOSED): relay zanjiri (assemble_all) 48 soatda yig'ilmadi — buyurtma `courier_chain_expired` bilan BEKOR,
   * xaridorga hamma ushlanma (odatdagi `refundOrder`).
   *   hamyon usuli: jo'natma `wholesale_refund_pending` → BITTA `postEntry` (`wholesaleChainExpired:{id}`):
   *     Dr escrow:{shipmentId} / Cr escrow:wholesale:{id} = yetkazish haqi (relay eskrou AYNAN 0), jo'natma `refunded`,
   *     buyurtma in_delivery → cancelled (`refundStatus: pending`, `payment.deliveryReturnEntryId`) — AYNI tranzaksiyada;
   *   naqd: jo'natma `cancelled` + `chain.state: expired` (pul yo'q) → buyurtma in_delivery → cancelled.
   * Keyin trigger `refundOrder` (eskrou buyurtma paytidagi holatga qaytgan — tovar/haq/AVA ulushi to'lovchiga + qoldiq +N).
   * Idempotent: kalit + holat tranzaksiyada. Chaqiruvchilar: `onWholesaleShipmentLoss` (shipments onUpdate) + reconcile.
   */
  async function onChainExpired(shipmentId) {
    const started = Date.now();
    const shipRef = db.collection(SHIPMENTS).doc(String(shipmentId || ''));
    const ss0 = await shipRef.get();
    if (!ss0.exists) return { skipped: 'shipment_missing' };
    const ship0 = ss0.data() || {};
    const orderId = typeof ship0.wholesaleOrderId === 'string' ? ship0.wholesaleOrderId : '';
    if (!orderId || ship0.source !== 'wholesale') return { skipped: 'not_wholesale' };
    if ((ship0.chain || {}).state !== 'expired') return { skipped: `chain_${(ship0.chain || {}).state || 'none'}` };
    const orderRef = db.collection(ORDERS).doc(orderId);
    const when = now();
    const cancelPatch = (o, seq, extra) => ({
      status: STATUS.CANCELLED,
      statusUpdatedAt: when,
      updatedAt: when,
      historySeq: seq,
      cancelReason: CHAIN_EXPIRED_REASON,
      cancelledBy: 'system',
      cancelledAt: when,
      refundStatus: REFUND_STATUS.PENDING,
      ...extra,
    });
    const history = (t, o, seq, meta) => t.set(orderRef.collection(HISTORY).doc(String(seq)), {
      seq, from: o.status, to: STATUS.CANCELLED, event: CHAIN_EXPIRED_REASON, actor: 'system', actorId: null, reason: '', meta, at: when,
    });
    const anomaly0 = async (reason, extra) => {
      logError('chainExpired', { orderId, shipmentId, errorCode: `WHOLESALE_CHAIN_EXPIRED_${reason.toUpperCase()}`, ...(extra || {}) });
      await markAnomaly(orderId, 'chainExpiredAnomaly', reason);
      return { skipped: reason, anomaly: true };
    };
    // ── NAQD: pul yo'q ──
    if (ship0.paymentStatus === 'cash_on_delivery' && (ship0.deliveryPayment || {}).method === DELIVERY_CASH) {
      const r = await db.runTransaction(async (t) => {
        const [os, ss] = await Promise.all([t.get(orderRef), t.get(shipRef)]);
        const o = os.data() || {};
        const s = ss.data() || {};
        if (o.status !== STATUS.IN_DELIVERY) return { skipped: `status_${o.status || 'none'}` };
        if (!isCashDelivery(o) || String((o.shipment || {}).shipmentId || '') !== String(shipmentId)) return { anomaly: 'shipment_mismatch' };
        if (s.status !== 'cancelled' || (s.chain || {}).state !== 'expired') return { skipped: 'shipment_not_expired' };
        const seq = (isInt(o.historySeq) ? o.historySeq : 0) + 1;
        t.update(orderRef, cancelPatch(o, seq, { 'cashDelivery.status': 'chain_expired', 'cashDelivery.closedAt': when }));
        history(t, o, seq, { shipmentId: String(shipmentId), cash: true });
        return { cancelled: true };
      });
      if (r.anomaly) return anomaly0(r.anomaly);
      log('chainExpired', { orderId, shipmentId, result: r.cancelled ? 'ok' : (r.skipped || 'skipped'), cash: true, durationMs: Date.now() - started });
      return { ...r, cash: true };
    }
    if (ship0.paymentStatus !== SHIPMENT_WHOLESALE_REFUND_PENDING) return { skipped: `shipment_${ship0.paymentStatus || 'none'}` };
    // ── HAMYON usuli: relay eskrou → buyurtma eskrousi ──
    const amount = Number(ship0.escrowAmount);
    if (!isPosInt(amount) || amount !== (ship0.priceSnapshot || {}).customerPrice) return anomaly0('amount_invalid');
    const key = chainExpiredKey(orderId);
    try {
      const res = await settlementLedger.postEntry(db, {
        idempotencyKey: key,
        kind: 'wholesale_chain_expired_return',
        refType: 'wholesale_order',
        refId: orderId,
        postedBy: 'system',
        postedRole: 'system',
        legs: [
          { account: shipmentEscrowAccount(String(shipmentId)), dr: amount },
          { account: escrowAccount(orderId), cr: amount },
        ],
      }, {
        mirrorBonus: false,
        meta: { module: 'wholesale', shipmentId: String(shipmentId), deliveryFee: amount, reason: CHAIN_EXPIRED_REASON },
        precheck: async (tx) => {
          const [os, ss] = await Promise.all([tx.get(orderRef), tx.get(shipRef)]);
          const o = os.data() || {};
          const s = ss.data() || {};
          if (o.status !== STATUS.IN_DELIVERY) throw skipErr(`status_${o.status || 'none'}`);
          if (String((o.shipment || {}).shipmentId || '') !== String(shipmentId)) throw anomalyErr('shipment_mismatch');
          if ((o.payment || {}).deliveryFunded !== true || o.deliveryFee !== amount) throw anomalyErr('order_not_funded');
          if (s.paymentStatus !== SHIPMENT_WHOLESALE_REFUND_PENDING) throw skipErr(`shipment_${s.paymentStatus || 'none'}`);
          return { o };
        },
        assert: ({ accounts }) => {
          const e = accounts.get(shipmentEscrowAccount(String(shipmentId)));
          if (!e || e.next !== 0) throw anomalyErr('shipment_escrow_not_exact', { escrow: e ? e.prev : null });
        },
        onCommit: (tx, { pre }) => {
          tx.update(shipRef, {
            paymentStatus: 'refunded', refundedAt: when, refundEntryId: key, refundTarget: 'wholesale_order', updatedAt: when,
          });
          const seq = (isInt(pre.o.historySeq) ? pre.o.historySeq : 0) + 1;
          tx.update(orderRef, cancelPatch(pre.o, seq, {
            'payment.deliveryFunded': false,
            'payment.deliveryReturnedAt': when,
            'payment.deliveryReturnEntryId': key,
          }));
          history(tx, pre.o, seq, { shipmentId: String(shipmentId), deliveryFeeReturned: amount, entryId: key });
        },
      });
      log('chainExpired', { orderId, shipmentId, result: res.idempotent ? 'already' : 'ok', amount, durationMs: Date.now() - started });
      return { cancelled: true, returned: amount, idempotent: res.idempotent === true };
    } catch (e) {
      if (e && e.wholesaleSkip) return { skipped: e.reason };
      if (e && e.wholesaleAnomaly) return anomaly0(e.reason, e.extra);
      throw e;
    }
  }

  // ── 3b: QAYTISH — sotuvchi hamyonidan haq (yetmasa qarz), jo'natma to'lanadi, yetganda qoldiq ──
  /**
   * `refused` (AVA ulushi allaqachon qaytarilgan: `refundStatus === done`) + qaytish jo'natmasi
   * bog'langan (demand) → 1) HOLD: Dr passenger_credit:{sotuvchi} / Cr escrow:wholesale_return:{id}
   * (`bonus:wholesaleReturnHold:{id}`) — balans yetmasa MANFIYGA TUSHMAYDI: `returnDebt` +
   * `wholesale_seller_stats/{sotuvchi}` (`cardBlocked`, `debtOrderIds`); 2) FUND: Dr
   * escrow:wholesale_return:{id} / Cr escrow:{qaytishShipmentId} (`wholesaleReturnFund:{id}`) +
   * jo'natma `escrow_funded`/`ready` + buyurtma refused → returning (+ qarz yopiladi, blok yechiladi).
   * Har qadam idempotent; ikkisi orasida yiqilsa — reconcile davom ettiradi.
   */
  async function fundReturn(orderId) {
    const started = Date.now();
    const orderRef = db.collection(ORDERS).doc(orderId);
    const s0 = await orderRef.get();
    if (!s0.exists) return { skipped: 'order_missing' };
    const o0 = s0.data() || {};
    if (o0.status !== STATUS.REFUSED) return { skipped: `status_${o0.status || 'none'}` };
    // S57: naqd — qaytish haqini xaridor eshik oldida to'lagan / AVA qoplagan (relay_cash); ushlanma YO'Q.
    if (isCashDelivery(o0)) return markCashReturnFunded(orderId);
    // Hamyon + bank (2026-11-14): qaytish haqi aybdordan (xaridor / mas'ul kuryer) — `holdReturnWallet`.
    const isWallet = buyerPaysDelivery(o0);
    if (o0.refundStatus !== REFUND_STATUS.DONE) return { skipped: 'refund_pending' };
    const rs = o0.returnShipment || {};
    const returnShipmentId = String(rs.shipmentId || '');
    if (!returnShipmentId) return { skipped: 'no_return_shipment' };
    if ((o0.returnPayment || {}).status === 'funded') return { skipped: 'already_funded' };
    const fee = rs.fee;
    const anomaly0 = async (reason) => {
      logError('returnFund', { orderId, returnShipmentId, errorCode: `WHOLESALE_RETURN_${reason.toUpperCase()}` });
      await markAnomaly(orderId, 'returnAnomaly', reason);
      return { skipped: reason, anomaly: true };
    };
    if (!isPosInt(fee)) return anomaly0('fee_invalid');
    const sellerKey = canonicalUid(o0.sellerId || '');
    const statsRef = db.collection(SELLER_STATS).doc(/^998\d{9}$/.test(sellerKey) ? sellerKey : '_');
    const shipRef = db.collection(SHIPMENTS).doc(returnShipmentId);
    const holdEsc = returnEscrowAccount(orderId);
    const when = now();

    // 1) HOLD (yoki qarz). Hamyon buyurtmasi — to'lovchi xaridor yoki mas'ul kuryer (`holdReturnWallet`).
    let h;
    if (isWallet) {
      h = await holdReturnWallet(orderId, o0, { returnShipmentId, fee, holdEsc, when });
      if (h.anomaly) return anomaly0(h.anomaly);
    } else {
      const sellerWalletUid = /^998\d{9}$/.test(sellerKey) ? await walletUidOf(sellerKey) : null;
      if (!sellerWalletUid) return anomaly0('seller_wallet_missing');
      h = await holdReturnCard(orderId, { sellerKey, sellerWalletUid, statsRef, returnShipmentId, fee, holdEsc, when });
    }
    if (h.skip) return { skipped: h.skip };
    if (h.debt) {
      const amount = isWallet ? h.amount : fee;
      log('returnFund', {
        orderId, returnShipmentId, result: 'debt', amount, attempts: h.attempts, ...(isWallet ? { payer: h.payer } : {}), durationMs: Date.now() - started,
      });
      if (h.first) {
        logError('returnFund', {
          orderId, returnShipmentId, errorCode: isWallet ? `WHOLESALE_RETURN_${String(h.payer).toUpperCase()}_DEBT` : 'WHOLESALE_RETURN_SELLER_DEBT', amount,
        });
      }
      return isWallet ? {
        debt: true, amount, attempts: h.attempts, payer: h.payer,
      } : { debt: true, amount: fee, attempts: h.attempts };
    }
    return fundReturnEscrow(orderId, {
      returnShipmentId, fee, holdEsc, statsRef, shipRef, sellerKey, when, started, card: !isWallet,
    });
  }

  /**
   * Hamyon rad: qaytish haqi ushlanmasi (tepadagi bo'lim). To'lovchi: `walletRefusal.fault` — xaridor
   * (`buyerWalletUid`) yoki mas'ul kuryer (`refusal.by` → hamyon hujjati). Birinchi ushlanma QISMAN bo'lishi
   * mumkin (min(qolgan, balans), `wholesaleReturnHold`), keyingisi — FAQAT to'liq qolgan qism
   * (`wholesaleReturnHoldRest`). Balans manfiyga TUSHMAYDI; yetmasa — `returnDebt {payer}` (reconcile qayta urinadi).
   * @returns {{held?:true, debt?:true, amount?:number, attempts?:number, first?:boolean, payer?:string, skip?:string, anomaly?:string}}
   */
  async function holdReturnWallet(orderId, o0, { returnShipmentId, fee, holdEsc, when }) {
    const orderRef = db.collection(ORDERS).doc(orderId);
    const wr = o0.walletRefusal || {};
    const fault = wr.fault;
    if (fault !== 'buyer' && fault !== 'courier') return { anomaly: 'wallet_refusal_invalid' };
    let payerWalletUid = '';
    let courierId = null;
    if (fault === 'buyer') {
      payerWalletUid = String(o0.buyerWalletUid || '');
    } else {
      courierId = canonicalUid(String((o0.refusal || {}).by || ''));
      payerWalletUid = /^998\d{9}$/.test(courierId) ? ((await walletUidOf(courierId)) || '') : '';
    }
    if (!payerWalletUid) return { anomaly: fault === 'courier' ? 'courier_wallet_missing' : 'buyer_wallet_missing' };
    // Kuryer qarzi hisobi (ega, 2026-11-01): yo'qolish precedenti bilan AYNI manba — `users/{12|9}.accountId`
    // (demand `adminMarkShipmentLost` shu yerdan oladi) → `provider_capabilities/{accountId}.debt.logistics`.
    const courierAccountId = fault === 'courier' ? await courierAccountIdOf(courierId) : '';
    const r = await db.runTransaction(async (t) => {
      const os = await t.get(orderRef);
      const o = os.data() || {};
      if (o.status !== STATUS.REFUSED) return { skip: `status_${o.status || 'none'}` };
      if (String((o.returnShipment || {}).shipmentId || '') !== returnShipmentId) return { skip: 'return_shipment_changed' };
      const rp = o.returnPayment || {};
      if (rp.status === 'held' || rp.status === 'funded') return { held: true, already: true };
      if (rp.amount != null && rp.amount !== fee) return { anomaly: 'return_fee_changed' };
      // Kuryer ulushi va qarz allaqachon yozilgan — faqat AVA qoplamasi qolgan (yiqilgandan keyin davom).
      if (rp.avaCoverStatus === 'pending') return { cover: rp.avaCover, held: rp.held };
      const held = isInt(rp.held) && rp.held > 0 ? rp.held : 0;
      const need = fee - held;
      if (need <= 0) return { anomaly: 'return_hold_inconsistent' };
      const key = held > 0 ? returnHoldRestKey(orderId) : returnHoldKey(orderId);
      const ledger = await settlementLedger.prepareBonusInTx(t, db, payerWalletUid, { fundingAccount: holdEsc, idempotencyKey: key });
      // Jurnal va buyurtma belgisi bitta tranzaksiyada — jurnal bor, belgi yo'q bo'lishi mumkin emas.
      if (ledger.jExists) return { anomaly: 'return_hold_journal_exists' };
      if (ledger.fundPrev !== held) return { anomaly: 'return_escrow_mismatch' };
      const avail = Math.max(0, ledger.pcPrev);
      // Kuryer (ega, 2026-11-01): borini oladi (qisman ham), qolgani — kuryer qarzi + AVA vaqtincha qoplaydi.
      // Xaridor: birinchisi qisman, keyingisi faqat to'liq (o'zgarmagan).
      const take = held > 0 && fault !== 'courier' ? (avail >= need ? need : 0) : Math.min(need, avail);
      const gap = fault === 'courier' ? need - take : 0;
      if (gap > 0 && !courierAccountId) return { anomaly: 'courier_account_missing' };
      if (take > 0) {
        settlementLedger.commitBonusInTx(t, ledger, {
          delta: -take,
          kind: 'wholesale_return_hold',
          refType: 'wholesale_order',
          refId: orderId,
          meta: {
            module: 'wholesale', returnShipmentId, payer: fault, fee, part: held > 0 ? 'rest' : 'first', reasonCode: wr.reasonCode || null,
          },
          postedBy: 'system',
          postedRole: 'system',
        });
        mirrorWallet(t, payerWalletUid, -take, 'wholesale_return_hold', orderId, when, { returnShipmentId, fee, payer: fault });
      }
      const newHeld = held + take;
      const outstanding = fee - newHeld;
      const patch = {
        returnPayment: {
          status: outstanding === 0 ? 'held' : 'partial',
          amount: fee,
          held: newHeld,
          payer: fault,
          payerWalletUid,
          heldAt: rp.heldAt || when,
          escrowAccount: holdEsc,
          holdEntryId: rp.holdEntryId || (held === 0 && take > 0 ? `bonus:${returnHoldKey(orderId)}` : null),
          restEntryId: held > 0 && take > 0 ? `bonus:${returnHoldRestKey(orderId)}` : (rp.restEntryId || null),
        },
        'walletRefusal.returnFee': fee,
        'walletRefusal.returnFeeCharged': newHeld,
        'walletRefusal.returnFeeOutstanding': outstanding,
        updatedAt: when,
      };
      if (gap > 0) {
        // Qarz — relay `writeLossFinalize` / `settleLost` bilan AYNI maydon (increment; holat shu tranzaksiyada
        // tekshirilgan — takror ishga tushishda ikkinchi marta qo'shilmaydi). Qaytish KUTMAYDI: AVA qoplaydi.
        t.set(db.collection(PROVIDER_CAPS).doc(courierAccountId), { debt: { logistics: inc(gap) }, updatedAt: when }, { merge: true });
        const seq = (isInt(o.historySeq) ? o.historySeq : 0) + 1;
        t.update(orderRef, {
          ...patch,
          returnPayment: {
            ...patch.returnPayment, avaCover: gap, avaCoverStatus: 'pending', courierAccountId,
          },
          'walletRefusal.returnFeeOutstanding': 0,
          'walletRefusal.returnFeeCourierDebt': gap,
          'walletRefusal.returnFeeAvaCovered': gap,
          courierReturnDebt: {
            amount: gap, courierId, accountId: courierAccountId, coveredBy: 'ava', returnFee: fee, chargedFromWallet: newHeld, at: when,
          },
          returnDebt: null,
          historySeq: seq,
        });
        t.set(orderRef.collection(HISTORY).doc(String(seq)), {
          seq, from: o.status, to: o.status, event: 'return_fee_courier_debt', actor: 'system', actorId: null, reason: '',
          meta: {
            returnShipmentId, fee, chargedFromWallet: newHeld, courierDebt: gap, courierAccountId, coveredBy: 'ava',
          },
          at: when,
        });
        return { cover: gap, held: newHeld };
      }
      if (outstanding > 0) {
        const prev = o.returnDebt || null;
        const attempts = (prev && isInt(prev.attempts) ? prev.attempts : 0) + 1;
        patch.returnDebt = {
          amount: outstanding, payer: fault, ...(courierId ? { courierId } : {}), at: (prev && prev.at) || when, attempts, lastTriedAt: when,
        };
        patch.returnStatus = RETURN_STATUS.AWAITING_PAYMENT;
        t.update(orderRef, patch);
        return {
          debt: true, amount: outstanding, attempts, first: !prev, payer: fault,
        };
      }
      t.update(orderRef, patch);
      return { held: true };
    });
    if (r.cover > 0) return coverReturnByAva(orderId, { amount: r.cover, fee, holdEsc, when });
    return r;
  }

  /** `users/{12|9}.accountId` (yo'q — bo'sh). Demand `adminMarkShipmentLost` bilan AYNI manba. */
  async function courierAccountIdOf(uid12) {
    if (!/^998\d{9}$/.test(String(uid12 || ''))) return '';
    for (const id of [uid12, uid12.slice(3)]) {
      const s = await db.collection('users').doc(id).get();
      const a = s.exists ? (s.data() || {}).accountId : null;
      if (typeof a === 'string' && a.trim()) return a.trim();
    }
    return '';
  }

  /**
   * AVA kuryer qarzini VAQTINCHA qoplaydi (ega, 2026-11-01): Dr admin_clearing / Cr escrow:wholesale_return:{id}
   * (`prepareBonusInTx` standart moliyalash hisobi — kompaniya puli; yangi hisob turi YO'Q), kalit
   * `wholesaleReturnAvaCover:{id}`. Eskrou AYNAN qaytish narxiga yetishi shart (aks holda anomaliya, pul yo'q).
   * Kim nimani qopladi — history `return_fee_ava_covered` + `logistics_audit` (AYNI tranzaksiya).
   */
  async function coverReturnByAva(orderId, { amount, fee, holdEsc, when }) {
    const orderRef = db.collection(ORDERS).doc(orderId);
    const key = returnAvaCoverKey(orderId);
    try {
      await settlementLedger.postEntry(db, {
        idempotencyKey: key,
        kind: 'wholesale_return_ava_cover',
        refType: 'wholesale_order',
        refId: orderId,
        postedBy: 'system',
        postedRole: 'system',
        legs: [{ account: AVA_COVER_ACCOUNT, dr: amount }, { account: holdEsc, cr: amount }],
      }, {
        mirrorBonus: false,
        meta: { module: 'wholesale', reason: 'courier_return_fee_shortfall', amount, fee },
        precheck: async (tx) => {
          const s = await tx.get(orderRef);
          const o = s.data() || {};
          const rp = o.returnPayment || {};
          if (o.status !== STATUS.REFUSED) throw skipErr(`status_${o.status || 'none'}`);
          if (rp.avaCoverStatus !== 'pending' || rp.avaCover !== amount || rp.amount !== fee) throw anomalyErr('ava_cover_state');
          return { o, rp };
        },
        assert: ({ accounts }) => {
          const e = accounts.get(holdEsc);
          if (!e || e.next !== fee) throw anomalyErr('return_escrow_not_exact', { escrow: e ? e.prev : null });
        },
        onCommit: (tx, { pre }) => {
          const seq = (isInt(pre.o.historySeq) ? pre.o.historySeq : 0) + 1;
          tx.update(orderRef, {
            'returnPayment.status': 'held',
            'returnPayment.avaCoverStatus': 'posted',
            'returnPayment.avaCoverEntryId': key,
            'returnPayment.avaCoveredAt': when,
            historySeq: seq,
            updatedAt: when,
          });
          tx.set(orderRef.collection(HISTORY).doc(String(seq)), {
            seq, from: pre.o.status, to: pre.o.status, event: 'return_fee_ava_covered', actor: 'system', actorId: null, reason: '',
            meta: { amount, fee, entryId: key, courierAccountId: pre.rp.courierAccountId || null },
            at: when,
          });
          tx.set(db.collection(LOGISTICS_AUDIT).doc(`wholesale_return_ava_cover_${orderId}`), {
            kind: 'wholesale_return_ava_cover', orderId, amount, fee, courierAccountId: pre.rp.courierAccountId || null, entryId: key, by: 'system', at: when,
          });
        },
      });
      return { held: true };
    } catch (e) {
      if (e && e.wholesaleSkip) return { skip: e.reason };
      if (e && e.wholesaleAnomaly) return { anomaly: e.reason };
      throw e;
    }
  }

  /** Karta rad: qaytish haqi SOTUVCHI hamyonidan (yetmasa — qarz + karta bloki). O'zgarmagan mantiq. */
  async function holdReturnCard(orderId, {
    sellerKey, sellerWalletUid, statsRef, returnShipmentId, fee, holdEsc, when,
  }) {
    const orderRef = db.collection(ORDERS).doc(orderId);
    return db.runTransaction(async (t) => {
      const [os, ss] = await Promise.all([t.get(orderRef), t.get(statsRef)]);
      const o = os.data() || {};
      if (o.status !== STATUS.REFUSED) return { skip: `status_${o.status || 'none'}` };
      if (String((o.returnShipment || {}).shipmentId || '') !== returnShipmentId) return { skip: 'return_shipment_changed' };
      const ledger = await settlementLedger.prepareBonusInTx(t, db, sellerWalletUid, {
        fundingAccount: holdEsc, idempotencyKey: returnHoldKey(orderId),
      });
      if (ledger.jExists) return { held: true, already: true };
      if (ledger.pcPrev < fee) {
        const prev = o.returnDebt || null;
        const attempts = (prev && isInt(prev.attempts) ? prev.attempts : 0) + 1;
        t.update(orderRef, {
          returnDebt: { amount: fee, at: (prev && prev.at) || when, attempts, lastTriedAt: when },
          returnStatus: RETURN_STATUS.AWAITING_PAYMENT,
          updatedAt: when,
        });
        const st = ss.exists ? (ss.data() || {}) : {};
        const ids = Array.isArray(st.debtOrderIds) ? st.debtOrderIds : [];
        t.set(statsRef, {
          sellerId: sellerKey,
          cardBlocked: true,
          debtOrderIds: ids.includes(orderId) ? ids : [...ids, orderId],
          updatedAt: when,
        }, { merge: true });
        return { debt: true, attempts, first: !prev };
      }
      settlementLedger.commitBonusInTx(t, ledger, {
        delta: -fee,
        kind: 'wholesale_return_hold',
        refType: 'wholesale_order',
        refId: orderId,
        meta: { module: 'wholesale', returnShipmentId, payer: 'seller' },
        postedBy: 'system',
        postedRole: 'system',
      });
      mirrorWallet(t, sellerWalletUid, -fee, 'wholesale_return_hold', orderId, when, { returnShipmentId });
      t.update(orderRef, {
        returnPayment: {
          status: 'held',
          amount: fee,
          payer: 'seller',
          payerWalletUid: sellerWalletUid,
          heldAt: when,
          escrowAccount: holdEsc,
          holdEntryId: `bonus:${returnHoldKey(orderId)}`,
        },
        updatedAt: when,
      });
      return { held: true };
    });
  }

  /** 2) FUND → relay eskrou + jo'natma to'landi + refused → returning (karta va hamyon uchun BIR XIL). */
  async function fundReturnEscrow(orderId, {
    returnShipmentId, fee, holdEsc, statsRef, shipRef, sellerKey, when, started, card,
  }) {
    const orderRef = db.collection(ORDERS).doc(orderId);
    const key = returnFundKey(orderId);
    try {
      const res = await settlementLedger.postEntry(db, {
        idempotencyKey: key,
        kind: 'wholesale_return_fund',
        refType: 'wholesale_order',
        refId: orderId,
        postedBy: 'system',
        postedRole: 'system',
        legs: [{ account: holdEsc, dr: fee }, { account: shipmentEscrowAccount(returnShipmentId), cr: fee }],
      }, {
        mirrorBonus: false,
        meta: { module: 'wholesale', returnShipmentId, fee },
        precheck: async (tx) => {
          const [os, ss, sts] = await Promise.all([tx.get(orderRef), tx.get(shipRef), tx.get(statsRef)]);
          const o = os.data() || {};
          if (o.status !== STATUS.REFUSED) throw skipErr(`status_${o.status || 'none'}`);
          if (String((o.returnShipment || {}).shipmentId || '') !== returnShipmentId) throw anomalyErr('return_shipment_changed');
          if (!ss.exists) throw anomalyErr('return_shipment_missing');
          const s = ss.data() || {};
          if (s.source !== RETURN_SOURCE || s.wholesaleOrderId !== orderId) throw anomalyErr('shipment_not_return');
          if (s.status !== 'awaiting_payment' || s.paymentStatus !== 'pending') {
            throw anomalyErr('return_shipment_not_payable', { status: s.status || null, paymentStatus: s.paymentStatus || null });
          }
          if ((s.priceSnapshot || {}).customerPrice !== fee) throw anomalyErr('return_fee_mismatch');
          return { o, stats: sts.exists ? (sts.data() || {}) : {} };
        },
        assert: ({ accounts }) => {
          const e = accounts.get(holdEsc);
          if (!e || e.next !== 0) throw anomalyErr('return_escrow_not_exact', { escrow: e ? e.prev : null });
        },
        onCommit: (tx, { pre }) => {
          tx.update(shipRef, {
            paymentStatus: 'escrow_funded', status: 'ready', fundedAt: when,
            escrowEntryId: key, escrowAmount: fee, updatedAt: when,
          });
          const seq = (isInt(pre.o.historySeq) ? pre.o.historySeq : 0) + 1;
          const hadDebt = !!pre.o.returnDebt;
          tx.update(orderRef, {
            status: STATUS.RETURNING,
            statusUpdatedAt: when,
            updatedAt: when,
            historySeq: seq,
            returnStatus: RETURN_STATUS.IN_TRANSIT,
            'returnPayment.status': 'funded',
            'returnPayment.fundedAt': when,
            'returnPayment.fundEntryId': key,
            returnDebt: null,
            returnDebtSettledAt: hadDebt ? when : null,
            returnAnomaly: null,
          });
          tx.set(orderRef.collection(HISTORY).doc(String(seq)), {
            seq, from: STATUS.REFUSED, to: STATUS.RETURNING, event: 'return_funded', actor: 'system', actorId: null,
            reason: '', meta: { returnShipmentId, fee, debtSettled: hadDebt }, at: when,
          });
          const ids = Array.isArray(pre.stats.debtOrderIds) ? pre.stats.debtOrderIds : [];
          // Sotuvchi karta bloki — faqat karta buyurtmasining qarzi (hamyon rad qarzi sotuvchiniki emas).
          if (ids.includes(orderId) || (card && pre.stats.cardBlocked === true)) {
            const rest = ids.filter((x) => x !== orderId);
            tx.set(statsRef, {
              sellerId: sellerKey, debtOrderIds: rest, cardBlocked: rest.length > 0, updatedAt: when,
            }, { merge: true });
          }
        },
      });
      log('returnFund', {
        orderId, returnShipmentId, result: res.idempotent ? 'already' : 'ok', amount: fee, durationMs: Date.now() - started,
      });
      return { funded: fee, returnShipmentId, idempotent: res.idempotent === true };
    } catch (e) {
      if (e && e.wholesaleSkip) return { skipped: e.reason };
      if (e && e.wholesaleAnomaly) {
        logError('returnFund', { orderId, returnShipmentId, errorCode: `WHOLESALE_RETURN_${e.reason.toUpperCase()}`, ...e.extra });
        await markAnomaly(orderId, 'returnAnomaly', e.reason);
        return { skipped: e.reason, anomaly: true };
      }
      throw e;
    }
  }

  /**
   * Qaytish jo'natmasi sotuvchiga yetdi (custody `deliversShipment`, relay `confirmDelivery`):
   * returning → returned + qoldiq +N (FAQAT shu yerda — ega, 2026-10-31). Pul yo'q (relay o'z
   * RELEASE'ida escrow:{qaytishShipmentId} ni kuryerga yopadi). Idempotent (holat tranzaksiyada).
   */
  async function completeReturn(orderId, returnShipmentId) {
    const started = Date.now();
    const orderRef = db.collection(ORDERS).doc(orderId);
    const shipRef = db.collection(SHIPMENTS).doc(returnShipmentId);
    const when = now();
    const out = await db.runTransaction(async (t) => {
      const [os, ss] = await Promise.all([t.get(orderRef), t.get(shipRef)]);
      if (!os.exists) return { skipped: 'order_missing' };
      const o = os.data() || {};
      if (o.status === STATUS.RETURNED) return { skipped: 'already_returned' };
      if (o.status !== STATUS.RETURNING) return { skipped: `status_${o.status || 'none'}` };
      if (String((o.returnShipment || {}).shipmentId || '') !== returnShipmentId) return { skipped: 'return_shipment_mismatch', anomaly: true };
      const s = ss.exists ? (ss.data() || {}) : {};
      if (s.source !== RETURN_SOURCE || s.wholesaleOrderId !== orderId) return { skipped: 'shipment_not_return', anomaly: true };
      if (!isShipmentDelivered(s)) return { skipped: `shipment_${s.status || 'none'}` };
      const { so, restore } = stockToRestore(o);
      const stockRef = db.collection(STOCK).doc(String(o.productId || ''));
      const sSnap = restore ? await t.get(stockRef) : null;
      if (restore) writeStockRestore(t, stockRef, sSnap, { ...o, __id: orderId }, so, when, 'order_return');
      const seq = (isInt(o.historySeq) ? o.historySeq : 0) + 1;
      t.update(orderRef, {
        status: STATUS.RETURNED,
        returnedAt: when,
        statusUpdatedAt: when,
        updatedAt: when,
        historySeq: seq,
        returnStatus: RETURN_STATUS.RETURNED,
        'stock.restored': restore || so.restored === true,
        'stock.restoredAt': restore ? when : (so.restoredAt || null),
      });
      t.set(orderRef.collection(HISTORY).doc(String(seq)), {
        seq, from: STATUS.RETURNING, to: STATUS.RETURNED, event: 'goods_returned', actor: 'system', actorId: null,
        reason: '', meta: { returnShipmentId, stockRestored: restore }, at: when,
      });
      return { returned: true, stockRestored: restore };
    });
    if (out.anomaly) logError('completeReturn', { orderId, returnShipmentId, errorCode: `WHOLESALE_RETURN_${out.skipped.toUpperCase()}` });
    else log('completeReturn', { orderId, returnShipmentId, result: out.returned ? 'ok' : 'skipped', skipped: out.skipped || null, durationMs: Date.now() - started });
    return out;
  }

  // ── YO'QOLGAN POSILKA: xaridor tomoni (sotuvchini kuryer relay `settleLoss` da qoplagan) ──
  /**
   * Chiqish jo'natmasi relay'da `loss_settled` (kuryer kompensatsiyasi hisoblandi, eskrou yopildi)
   * → BITTA tranzaksiyada: (hamyon) eskrou qoldig'i goodsTotal → xaridor; (karta, to'lanmagan)
   * avaFee → sotuvchi; (karta, to'lov bildirilgan) pul yo'q — `lost_review`; buyurtma → `lost` +
   * history `lost_settled`. Qoldiq tiklanmaydi. Eskrou AYNAN kutilgan summa bo'lmasa — anomaliya,
   * pul YO'Q. Idempotent: holat tranzaksiyada + `bonus:wholesaleLost:{id}` (trigger takrori /
   * reconcile bir vaqtda — bir marta). Jo'natma hujjatiga TEGILMAYDI (relay egaligi).
   */
  async function settleLost(orderId) {
    const started = Date.now();
    const orderRef = db.collection(ORDERS).doc(String(orderId || ''));
    const s0 = await orderRef.get();
    if (!s0.exists) return { skipped: 'order_missing' };
    const o0 = s0.data() || {};
    if (o0.status === STATUS.LOST) return { skipped: 'already_lost' };
    if (!LOST_FROM_STATUSES.includes(o0.status)) return { skipped: `status_${o0.status || 'none'}` };
    const shipmentId = String((o0.shipment || {}).shipmentId || '');
    if (!shipmentId) return { skipped: 'no_shipment' };
    // S57 naqd yetkazish haqi (ega CONFIRMED 2026-11-14): relay `settleCashLoss` sotuvchini mas'ul kuryer hisobidan
    // qoplagan, xaridor naqd TO'LAMAGAN (yo'qolish yetkazishdan oldin) — yetkazish haqi bo'yicha xaridorga hech narsa
    // qaytmaydi va undan hech narsa olinmaydi. Tovar puli odatdagi qoida: hamyon — eskroudan xaridorga; bank —
    // ilovada pul yo'q; S6 yangi karta — sotuvchining AVA ulushi ushlanmasi sotuvchiga (review bo'lmasa).
    const cash = isCashDelivery(o0);
    const shipRef = db.collection(SHIPMENTS).doc(shipmentId);
    const ss0 = await shipRef.get();
    const ship0 = ss0.exists ? (ss0.data() || {}) : {};
    if (ship0.paymentStatus !== SHIPMENT_LOSS_SETTLED) return { skipped: `shipment_${ship0.paymentStatus || 'none'}` };
    const when = now();
    // Yetkazish haqi (ega, 2026-10-31): faqat HAMYON buyurtmasi (xaridor haqni AVA orqali to'lagan). To'lovchi —
    // mas'ul kuryer: relay incident `logistics_incidents/{shipmentId}.courier` (relay `settleLoss` bilan bir xil
    // manba); hamyon ID — `users/{12}`, bo'lmasa `users/{9}`, bo'lmasa kanon (relay `usersDocIdOf` qoidasi).
    let feeSrc = null;
    // Bank o'tkazmasi ham (2026-11-14): yetkazish haqini xaridor hamyonidan to'lagan — o'sha qoida.
    // Naqd: xaridor yetkazish haqini AVA orqali to'lamagan — kuryerdan xaridorga qaytariladigan haq yo'q.
    if (!cash && buyerPaysDelivery(o0) && isPosInt(o0.deliveryFee)) {
      const incSnap = await db.collection(LOSS_INCIDENTS).doc(shipmentId).get();
      const c = (incSnap.exists ? (incSnap.data() || {}) : {}).courier || {};
      const accountId = String(c.accountId || '');
      const courierUid = canonicalUid(c.uid || '');
      feeSrc = !incSnap.exists || !accountId || !courierUid
        ? { problem: 'fee_incident_invalid' }
        : { accountId, courierWalletUid: (await walletUidOf(courierUid)) || courierUid };
    }

    const out = await db.runTransaction(async (t) => {
      // ── READ fazasi ──
      const [os, ss] = await Promise.all([t.get(orderRef), t.get(shipRef)]);
      if (!os.exists) return { skipped: 'order_missing' };
      const o = os.data() || {};
      if (o.status === STATUS.LOST) return { skipped: 'already_lost' };
      if (!LOST_FROM_STATUSES.includes(o.status)) return { skipped: `status_${o.status || 'none'}` };
      if (String((o.shipment || {}).shipmentId || '') !== shipmentId) return { skipped: 'shipment_mismatch', anomaly: true };
      const s = ss.exists ? (ss.data() || {}) : {};
      if (s.source !== 'wholesale' || s.wholesaleOrderId !== orderId) return { skipped: 'shipment_not_wholesale', anomaly: true };
      if (s.paymentStatus !== SHIPMENT_LOSS_SETTLED) return { skipped: `shipment_${s.paymentStatus || 'none'}` };
      const pay = o.payment || {};
      if (cash) {
        // Naqd: relay jo'natmasi ochilgan bo'lishi va jo'natma AYNAN naqd bo'lishi shart (eskrou yetkazish haqisiz).
        if (!deliveryStarted(o)) return { skipped: 'delivery_not_funded', anomaly: true };
        if ((s.deliveryPayment || {}).method !== DELIVERY_CASH) return { skipped: 'shipment_not_cash', anomaly: true };
      } else if (pay.deliveryFunded !== true) return { skipped: 'delivery_not_funded', anomaly: true };
      const isCard = methodOf(o) === PAYMENT_METHOD.CARD;
      // S6 yangi karta: yetkazish haqi xaridor hamyonidan (hamyon qoidasi — mas'ul kuryerdan qaytadi), eskrouda
      // sotuvchining AVA ulushi ushlanmasi qolgan (u — sotuvchiga, eski karta qoidasi bilan bir xil).
      const newCard = isNewCard(o);
      const buyerUid = String(o.buyerWalletUid || '');
      // Karta: xaridor to'lovni bildirgan (chek / tasdiq / nizo) — u sotuvchi kartasiga to'lagan bo'lishi
      // mumkin, sotuvchi esa kuryerdan G ham oladi. Kim kimga qaytaradi — ADMIN (pul YO'Q, eskrou qoladi).
      const review = isCard && (o.status === STATUS.PAYMENT_DISPUTE
        || (o.cardPayment || {}).status !== CARD_PAYMENT.AWAITING);
      let amount = 0;
      let payeeWalletUid = '';
      let ledger = null;
      if (!review && cash) {
        // Naqd buyurtma ushlanmasi (settleCashRefusalInTx bilan AYNI shakl): hamyon — `held`, amount = goodsTotal;
        // S6 yangi karta — `held`, amount 0 + sellerFeeHold; bank — `none`, amount 0. Boshqasi — anomaliya, pul YO'Q.
        const m = methodOf(o);
        if (m === PAYMENT_METHOD.WALLET) {
          if (pay.status !== 'held' || !isPosInt(o.goodsTotal) || pay.amount !== o.goodsTotal) return { skipped: 'payment_invalid', anomaly: true };
          amount = o.goodsTotal;
          payeeWalletUid = buyerUid;
        } else if (newCard) {
          const sfh = pay.sellerFeeHold || null;
          amount = sfh && isPosInt(sfh.amount) ? sfh.amount : 0;
          payeeWalletUid = amount > 0 ? String(sfh.payerWalletUid || '') : buyerUid;
          if (pay.status !== 'held' || pay.amount !== 0) return { skipped: 'payment_invalid', anomaly: true };
        } else if (m === PAYMENT_METHOD.BANK) {
          if (pay.status !== PAYMENT_NONE || pay.amount !== 0) return { skipped: 'payment_invalid', anomaly: true };
          amount = 0;
          payeeWalletUid = buyerUid;
        } else {
          return { skipped: 'payment_invalid', anomaly: true };
        }
        if (!isInt(amount) || amount < 0 || !payeeWalletUid) return { skipped: 'amount_invalid', anomaly: true };
        ledger = await settlementLedger.prepareBonusInTx(t, db, payeeWalletUid, {
          fundingAccount: escrowAccount(orderId), idempotencyKey: lostKey(orderId),
        });
        if (!ledger.jExists && ledger.fundPrev !== amount) {
          return { skipped: 'escrow_mismatch', anomaly: true, escrow: ledger.fundPrev };
        }
      } else if (!review) {
        if (pay.status !== (isCard && !newCard ? 'held_seller' : 'held')) return { skipped: 'payment_invalid', anomaly: true };
        if (newCard) {
          const sfh = pay.sellerFeeHold || null;
          amount = sfh && isPosInt(sfh.amount) ? sfh.amount : 0;
          // AVA ulushi 0 — pul yo'q; kontekst faqat eskrou 0 tekshiruvi uchun (xaridor hisobida o'qiladi).
          payeeWalletUid = amount > 0 ? String(sfh.payerWalletUid || '') : buyerUid;
          if (pay.amount !== o.deliveryFee) return { skipped: 'amount_invalid', anomaly: true };
        } else {
          amount = pay.amount - o.deliveryFee;
          payeeWalletUid = isCard ? String(pay.payerWalletUid || '') : buyerUid;
        }
        if (!isInt(amount) || amount < 0 || !payeeWalletUid) return { skipped: 'amount_invalid', anomaly: true };
        // Hamyon: eskrouda AYNAN tovar summasi qolgan bo'lishi shart (yetkazish haqi SHIP_FUND da ketgan).
        // Bank (ega, 2026-11-14): tovar puli ilovada YO'Q — ushlanma = yetkazish haqi, eskrou AYNAN 0, refund yo'q.
        const expectedLeft = methodOf(o) === PAYMENT_METHOD.BANK ? 0 : o.goodsTotal;
        if (!isCard && amount !== expectedLeft) return { skipped: 'amount_invalid', anomaly: true };
        ledger = await settlementLedger.prepareBonusInTx(t, db, payeeWalletUid, {
          fundingAccount: escrowAccount(orderId), idempotencyKey: lostKey(orderId),
        });
        if (!ledger.jExists && ledger.fundPrev !== amount) {
          return { skipped: 'escrow_mismatch', anomaly: true, escrow: ledger.fundPrev };
        }
      }
      // Yetkazish haqi (faqat hamyon): take = min(haq, kuryer hamyoni) — balans SHU tranzaksiyada o'qiladi
      // (manfiyga tushmaydi, parallel yechim bilan poyga yo'q); qolgani — kuryer qarzi (relay mexanizmi).
      let fee = null;
      // Yetkazish haqi xaridorga: hamyon/bank — review'siz; S6 yangi karta — HAR DOIM (haqni xaridor AVA orqali
      // to'lagan; tovar puli bo'yicha review bunga ta'sir qilmaydi).
      const feeApplies = feeSrc && (isCard ? newCard : !review);
      // Kuryer hisobi = tovar puli oluvchisi (yangi karta: sotuvchi o'zi kuryer bo'lgan chekka holat) — balans zanjiri.
      let courierIsGoodsPayee = false;
      if (feeApplies) {
        const feeAmount = o.deliveryFee;
        if (feeSrc.problem) {
          fee = { amount: feeAmount, take: 0, outstanding: feeAmount, debt: 0, anomaly: feeSrc.problem };
        } else if (settlementLedger.passengerCreditAccount(feeSrc.courierWalletUid)
          === settlementLedger.passengerCreditAccount(buyerUid)) {
          // Kuryer = xaridor: o'zidan o'ziga pul yo'q (relay `LOSS_SAME_ACCOUNT` bilan bir xil).
          fee = { amount: feeAmount, take: 0, outstanding: 0, debt: 0, anomaly: 'fee_same_account' };
        } else {
          const fctx = await settlementLedger.prepareBonusInTx(t, db, buyerUid, {
            fundingAccount: settlementLedger.passengerCreditAccount(feeSrc.courierWalletUid),
            idempotencyKey: lostFeeKey(orderId),
          });
          // Jurnal bor, buyurtma esa hali lost emas — bitta tranzaksiyada bo'lishi mumkin emas: anomaliya, pul YO'Q.
          if (fctx.jExists) return { skipped: 'fee_journal_exists', anomaly: true };
          courierIsGoodsPayee = !review && amount > 0 && payeeWalletUid !== buyerUid
            && fctx.fundingAccount === settlementLedger.passengerCreditAccount(payeeWalletUid);
          const avail = fctx.fundPrev + (courierIsGoodsPayee && !ledger.jExists ? amount : 0);
          const take = Math.min(feeAmount, Math.max(0, avail));
          fee = {
            amount: feeAmount, take, outstanding: feeAmount - take, debt: feeAmount - take, anomaly: null, ctx: fctx,
          };
        }
      }

      // ── WRITE fazasi ──
      const refundTo = review || amount === 0 ? null : (isCard ? 'seller' : 'buyer');
      const posted = !review && amount > 0;
      let goodsCommit = null;
      if (posted && !ledger.jExists) {
        goodsCommit = settlementLedger.commitBonusInTx(t, ledger, {
          delta: amount,
          kind: 'wholesale_lost_refund',
          refType: 'wholesale_order',
          refId: orderId,
          meta: {
            module: 'wholesale', status: o.status, shipmentId, paymentMethod: methodOf(o), payee: refundTo,
            incidentId: String(s.lossIncidentId || shipmentId),
          },
          postedBy: 'system',
          postedRole: 'system',
        });
        mirrorWallet(t, payeeWalletUid, amount, 'wholesale_lost_refund', orderId, when, { shipmentId, payee: refundTo });
      }
      const incidentId = String(s.lossIncidentId || shipmentId);
      if (fee && fee.take > 0) {
        // Xaridor hisobi shu tranzaksiyada ikkinchi marta: oldingi yozuvdan keyingi balansdan davom etadi
        // (hamyon/bank: tovar puli oluvchisi = xaridor). Yangi karta: tovar puli oluvchisi sotuvchi — agar u
        // mas'ul kuryer hisobining o'zi bo'lsa, kuryer (funding) balansi davom etadi.
        if (goodsCommit && payeeWalletUid === buyerUid) fee.ctx.pcPrev = goodsCommit.pcBalance;
        if (goodsCommit && courierIsGoodsPayee) fee.ctx.fundPrev = goodsCommit.pcBalance;
        settlementLedger.commitBonusInTx(t, fee.ctx, {
          delta: fee.take,
          kind: 'wholesale_lost_fee_refund',
          refType: 'wholesale_order',
          refId: orderId,
          meta: {
            module: 'wholesale', shipmentId, incidentId, courierAccountId: feeSrc.accountId,
            deliveryFee: fee.amount, outstanding: fee.outstanding,
          },
          postedBy: 'system',
          postedRole: 'system',
        });
        mirrorWallet(t, buyerUid, fee.take, 'wholesale_lost_fee_refund', orderId, when, { shipmentId, deliveryFee: fee.amount });
        mirrorWallet(t, feeSrc.courierWalletUid, -fee.take, 'wholesale_lost_fee_charge', orderId, when, { shipmentId, deliveryFee: fee.amount });
      }
      if (fee && fee.debt > 0) {
        // Relay `writeLossFinalize` bilan AYNAN bir xil qarz maydoni (server kaliti, increment — holat
        // tekshiruvi shu tranzaksiyada, takror ishga tushishda ikkinchi marta qo'shilmaydi).
        t.set(db.collection(PROVIDER_CAPS).doc(feeSrc.accountId), {
          debt: { logistics: inc(fee.debt) }, updatedAt: when,
        }, { merge: true });
      }
      // Buyurtmadagi haq holati: karta (xaridor AVA orqali to'lamagan) / haq 0 — 0; review — admin hal qiladi (null).
      const feeFields = review && !newCard
        ? { deliveryFeeRefunded: null, deliveryFeeOutstanding: null }
        : {
          deliveryFee: fee ? fee.amount : 0,
          deliveryFeeRefunded: fee ? fee.take : 0,
          deliveryFeeOutstanding: fee ? fee.outstanding : 0,
          deliveryFeePaidTotal: 0,
          deliveryFeeEntryId: fee && fee.take > 0 ? `bonus:${lostFeeKey(orderId)}` : null,
          deliveryFeeAnomaly: fee ? fee.anomaly : null,
          courierAccountId: fee && feeSrc && feeSrc.accountId ? feeSrc.accountId : null,
        };
      const seq = (isInt(o.historySeq) ? o.historySeq : 0) + 1;
      t.update(orderRef, {
        status: STATUS.LOST,
        lostAt: when,
        statusUpdatedAt: when,
        updatedAt: when,
        historySeq: seq,
        lost: {
          shipmentId,
          incidentId,
          refundTo,
          refunded: amount,
          review,
          shipmentLostAt: s.lostAt || null,
          lossSettledAt: s.lossSettledAt || null,
          ...feeFields,
          // Naqd: xaridor yetkazish haqini to'lamagan va to'lamaydi (yo'qolish yetkazishdan oldin).
          ...(cash ? { deliveryPaymentMethod: DELIVERY_CASH, buyerCashPaid: 0, buyerOwes: 0 } : {}),
        },
        ...(cash ? { 'cashDelivery.status': 'lost', 'cashDelivery.closedAt': when } : {}),
        'payment.status': review ? LOST_PAYMENT.REVIEW : LOST_PAYMENT.REFUNDED,
        'payment.lostRefund': amount,
        'payment.lostRefundEntryId': posted ? `bonus:${lostKey(orderId)}` : null,
        'payment.lostFeeRefund': fee ? fee.take : 0,
        ...(review ? {} : { 'payment.refundedAt': when, refundStatus: REFUND_STATUS.DONE, refundedAt: when }),
      });
      t.set(orderRef.collection(HISTORY).doc(String(seq)), {
        seq, from: o.status, to: STATUS.LOST, event: 'lost_settled', actor: 'system', actorId: null, reason: '',
        meta: {
          shipmentId, incidentId, paymentMethod: methodOf(o), refundTo, refunded: amount, review,
          ...(cash ? { deliveryPaymentMethod: DELIVERY_CASH } : {}),
          cardPaymentStatus: isCard ? ((o.cardPayment || {}).status || null) : null, stockRestored: false,
          deliveryFeeRefunded: feeFields.deliveryFeeRefunded, deliveryFeeOutstanding: feeFields.deliveryFeeOutstanding,
          deliveryFeeAnomaly: feeFields.deliveryFeeAnomaly || null,
        },
        at: when,
      });
      return {
        lost: true, refunded: amount, refundTo, review, ledgerExisted: !!(ledger && ledger.jExists), from: o.status,
        feeRefunded: fee ? fee.take : 0, feeOutstanding: fee ? fee.outstanding : 0, feeDebt: fee ? fee.debt : 0,
        feeAnomaly: fee ? fee.anomaly : null,
      };
    });
    if (out.anomaly) {
      logError('lost', {
        orderId, shipmentId, errorCode: `WHOLESALE_LOST_${String(out.skipped).toUpperCase()}`,
        ...(out.escrow !== undefined ? { escrow: out.escrow } : {}),
      });
      await markAnomaly(orderId, 'lostAnomaly', out.skipped);
    } else {
      log('lost', {
        orderId, shipmentId, result: out.lost ? 'ok' : 'skipped', skipped: out.skipped || null, from: out.from || null,
        amount: out.refunded || 0, refundTo: out.refundTo || null, review: !!out.review,
        feeRefunded: out.feeRefunded || 0, feeOutstanding: out.feeOutstanding || 0, durationMs: Date.now() - started,
      });
      if (out.lost && out.feeAnomaly) {
        // Pul yo'q (yoki faqat qisman) — admin ko'radi (demand xabari `ws_lost_fee_admin`); PII yo'q.
        logError('lostFee', { orderId, shipmentId, errorCode: `WHOLESALE_LOST_${String(out.feeAnomaly).toUpperCase()}` });
      }
    }
    return out;
  }

  /**
   * `adminRecordWholesaleLostFeePayment({ orderId, amount, opId, note? })` — faqat admin/superadmin.
   * Relay `adminRecordLostParcelPayment` naqshining AYNAN nusxasi (o'sha callable jo'natma EGASIGA —
   * Ulgurjida sotuvchiga — va faqat tovar qiymati G gacha yozadi, shuning uchun yetkazish haqi qoldig'i
   * uchun alohida): kuryer qarzni O'ZI to'laydi, admin olingan summani yozadi:
   *   Dr admin_cash / Cr admin_clearing  +  Dr admin_clearing / Cr passenger_credit:{xaridor}
   * bitta ATOMAR yozuvda; buyurtma `lost.deliveryFeeOutstanding` va kuryer qarzi `debt.logistics` AYNI
   * tranzaksiyada kamayadi; history + `logistics_audit`. Idempotent (opId), qoldiqdan oshmaydi.
   */
  async function recordLostFeePayment(data, context) {
    if (typeof requireCallerRoles !== 'function') throw fail('internal', 'Server sozlanmagan', 'roles_unavailable');
    const adminUid = await requireCallerRoles(context, ['admin', 'superadmin'], 'Faqat admin yoki superadmin');
    const d = data || {};
    const orderId = String(d.orderId || '').trim();
    const amount = d.amount;
    const opId = String(d.opId || '').trim();
    const note = String(d.note || '').trim().slice(0, 300);
    if (!/^[A-Za-z0-9_-]{1,128}$/.test(orderId)) throw fail('invalid-argument', 'orderId majburiy', 'order_required');
    if (typeof amount !== 'number' || !Number.isSafeInteger(amount) || amount <= 0) {
      throw fail('invalid-argument', 'amount musbat butun so\'m bo\'lishi kerak', 'bad_amount');
    }
    if (!/^[A-Za-z0-9_-]{6,64}$/.test(opId)) {
      throw fail('invalid-argument', 'opId (6-64 belgi: harf, raqam, _ -)', 'bad_op_id');
    }
    const key = lostFeePaymentKey(orderId, opId);
    const orderRef = db.collection(ORDERS).doc(orderId);

    // Idempotent qayta chaqiruv HOLAT tekshiruvidan OLDIN (to'liq to'langandan keyin ham shu opId rad etilmasin).
    const prior = await db.collection(settlementLedger.COL_JOURNAL).doc(key).get();
    if (prior.exists) {
      if (Number(((prior.data() || {}).meta || {}).amount) !== amount) {
        throw fail('failed-precondition', 'Bu opId boshqa summa bilan ishlatilgan', 'op_id_reused');
      }
      const l0 = ((await orderRef.get()).data() || {}).lost || {};
      return { ok: true, idempotent: true, orderId, amount, outstanding: l0.deliveryFeeOutstanding, paidTotal: l0.deliveryFeePaidTotal };
    }

    const s0 = await orderRef.get();
    if (!s0.exists) throw fail('not-found', 'Buyurtma topilmadi', 'order_missing');
    const o0 = s0.data() || {};
    const l0 = o0.lost || {};
    if (o0.status !== STATUS.LOST) throw fail('failed-precondition', 'Buyurtma yo\'qolgan holatda emas', 'not_lost');
    const out0 = isInt(l0.deliveryFeeOutstanding) ? l0.deliveryFeeOutstanding : 0;
    if (out0 <= 0) throw fail('failed-precondition', 'To\'lanadigan qarz qolmagan', 'nothing_outstanding');
    if (amount > out0) throw fail('failed-precondition', 'Summa qarzdan oshib ketdi', 'exceeds_outstanding', { outstanding: out0 });
    const accountId = String(l0.courierAccountId || '');
    const buyerWalletUid = String(o0.buyerWalletUid || '');
    if (!accountId || l0.deliveryFeeAnomaly || !buyerWalletUid) {
      throw fail('failed-precondition', 'Kuryer qarzi yozilmagan', 'fee_debt_not_recorded');
    }
    const pcBuyer = settlementLedger.passengerCreditAccount(buyerWalletUid);
    const capRef = db.collection(PROVIDER_CAPS).doc(accountId);
    const when = now();

    try {
      const res = await settlementLedger.postEntry(db, {
        idempotencyKey: key,
        kind: 'wholesale_lost_fee_payment',
        refType: 'wholesale_order',
        refId: orderId,
        postedBy: adminUid,
        postedRole: 'admin',
        legs: [
          { account: 'admin_cash', dr: amount },
          { account: 'admin_clearing', cr: amount },
          { account: 'admin_clearing', dr: amount },
          { account: pcBuyer, cr: amount },
        ],
      }, {
        mirrorBonus: true,
        walletLedgerType: 'wholesale_lost_fee_payment',
        meta: { module: 'wholesale', orderId, opId, amount, courierAccountId: accountId },
        // READ fazasi — holat tranzaksiya ichida QAYTA tekshiriladi (parallel to'lovlar).
        precheck: async (tx) => {
          const [os, c] = await Promise.all([tx.get(orderRef), tx.get(capRef)]);
          const o = os.exists ? (os.data() || {}) : {};
          const l = o.lost || {};
          const why = (reason, extra) => Object.assign(new Error(reason), { reason, ...(extra || {}) });
          if (o.status !== STATUS.LOST) throw why('not_lost');
          const outstanding = isInt(l.deliveryFeeOutstanding) ? l.deliveryFeeOutstanding : 0;
          if (outstanding <= 0) throw why('nothing_outstanding');
          if (amount > outstanding) throw why('exceeds_outstanding', { outstanding });
          const debt = Number((((c.data() || {}).debt) || {}).logistics) || 0;
          if (debt < amount) throw why('debt_mismatch', { debt });
          return {
            outstanding, paidTotal: isInt(l.deliveryFeePaidTotal) ? l.deliveryFeePaidTotal : 0, debt,
            refundedNow: isInt(l.deliveryFeeRefunded) ? l.deliveryFeeRefunded : 0,
            seq: (isInt(o.historySeq) ? o.historySeq : 0) + 1,
          };
        },
        onCommit: (tx, { pre }) => {
          const left = pre.outstanding - amount;
          tx.update(orderRef, {
            'lost.deliveryFeeOutstanding': left,
            'lost.deliveryFeePaidTotal': pre.paidTotal + amount,
            'lost.deliveryFeeLastPaymentAt': when,
            // Xaridorga qaytgan yetkazish haqi jami = settleLost dagi take + admin yozgan to'lovlar.
            'payment.lostFeeRefund': pre.refundedNow + pre.paidTotal + amount,
            historySeq: pre.seq,
            updatedAt: when,
          });
          tx.set(orderRef.collection(HISTORY).doc(String(pre.seq)), {
            seq: pre.seq, from: STATUS.LOST, to: STATUS.LOST, event: 'lost_fee_payment', actor: 'admin', actorId: adminUid,
            reason: note, meta: { amount, opId, entryId: key, outstandingAfter: left, courierAccountId: accountId }, at: when,
          });
          tx.set(capRef, { debt: { logistics: pre.debt - amount }, updatedAt: when }, { merge: true });
          tx.set(db.collection(LOGISTICS_AUDIT).doc(`wholesale_lost_fee_payment_${orderId}_${opId}`), {
            kind: 'wholesale_lost_fee_payment', orderId, shipmentId: l0.shipmentId || null, amount, opId, by: adminUid, note, at: when,
          });
        },
      });
      if (res.idempotent) {
        const l1 = ((await orderRef.get()).data() || {}).lost || {};
        return { ok: true, idempotent: true, orderId, amount, outstanding: l1.deliveryFeeOutstanding, paidTotal: l1.deliveryFeePaidTotal };
      }
      const left = res.pre.outstanding - amount;
      log('lostFeePayment', { orderId, result: 'ok', accountId, amount, outstanding: left });
      return { ok: true, idempotent: false, orderId, amount, outstanding: left, paidTotal: res.pre.paidTotal + amount };
    } catch (e) {
      if (e && e.reason) {
        logError('lostFeePayment', { orderId, errorCode: e.reason });
        throw fail('failed-precondition', 'To\'lovni yozib bo\'lmadi', e.reason, { outstanding: e.outstanding, debt: e.debt });
      }
      throw e;
    }
  }

  /**
   * `shipments/{id}` onUpdate (YANGI trigger — relay `onLogisticsShipmentUpdate` O'ZGARMAYDI):
   * faqat Ulgurji chiqish jo'natmasi `paymentStatus` → `loss_settled` bo'lganda. O'qishsiz filtr
   * (boshqa jo'natmalar uchun bitta ham Firestore o'qishi yo'q). Yiqilsa — reconcile.
   */
  async function onShipmentLossUpdate(before, after) {
    const b = before || {};
    const a = after || {};
    if (a.paymentStatus !== SHIPMENT_LOSS_SETTLED || b.paymentStatus === SHIPMENT_LOSS_SETTLED) return { skipped: 'not_loss_settled' };
    if (a.source !== 'wholesale' || typeof a.wholesaleOrderId !== 'string' || !a.wholesaleOrderId) return { skipped: 'not_wholesale' };
    try {
      return await settleLost(a.wholesaleOrderId);
    } catch (e) {
      logError('lost', {
        orderId: a.wholesaleOrderId, errorCode: 'WHOLESALE_LOST_FAILED', message: String((e && e.message) || e).slice(0, 200),
      });
      return { skipped: 'failed' };
    }
  }

  /**
   * Jo'natma yetkazilgan (`deliversShipment` custody hodisasi) va Ulgurji buyurtmasiniki
   * bo'lsa — tovar puli. Oddiy jo'natma — tegmaydi. Relay o'z RELEASE'ini o'zining
   * `onLogisticsCustodyEvent` triggerida qiladi (bu yerdan mustaqil, boshqa eskrou).
   * 3b: QAYTISH jo'natmasi (`source: wholesale_return`) — `completeReturn` (pulsiz).
   */
  async function onShipmentDelivered(shipmentId) {
    const s = await db.collection(SHIPMENTS).doc(String(shipmentId || '')).get();
    if (!s.exists) return { skipped: 'shipment_missing' };
    const ship = s.data() || {};
    const orderId = typeof ship.wholesaleOrderId === 'string' ? ship.wholesaleOrderId : '';
    if (!orderId) return { skipped: 'not_wholesale' };
    if (!isShipmentDelivered(ship)) return { skipped: `shipment_${ship.status || 'none'}` };
    if (ship.source === RETURN_SOURCE) return completeReturn(orderId, String(shipmentId));
    return releaseGoods(orderId);
  }

  /**
   * `custody_events/{id}` onCreate (alohida trigger — relay `onLogisticsCustodyEvent`
   * O'ZGARMAYDI). Faqat `deliversShipment === true`; qolgan hodisalar o'qishsiz o'tadi.
   * Yiqilsa — `wholesaleOrdersReconcile` qayta urinadi (idempotent `wholesaleRelease:{id}`).
   */
  async function onCustodyEvent(event) {
    const ev = event || {};
    if (ev.deliversShipment !== true || !ev.shipmentId) return { skipped: 'not_delivery' };
    try {
      return await onShipmentDelivered(String(ev.shipmentId));
    } catch (e) {
      logError('release', {
        shipmentId: String(ev.shipmentId), errorCode: 'WHOLESALE_RELEASE_FAILED',
        message: String((e && e.message) || e).slice(0, 200),
      });
      return { skipped: 'failed' };
    }
  }

  /**
   * wholesale_orders onUpdate:
   *   - `placed` + `shipment` bog'langan (demand triggeri yozadi) + haq hali o'tmagan → SHIP_FUND;
   *   - cancelled + refundStatus=pending → qaytarish.
   */
  async function onStatusChange(before, after, orderId) {
    const a = after || {};
    // S4: o'z yetkazishi — sotuvchi xaridor kodini kiritdi (demand `selfDelivery.status: completed`) → RELEASE.
    // Anomaliya belgisi bo'lsa trigger qayta urinmaydi (reconcile C).
    if (a.status === STATUS.IN_DELIVERY && isSelf(a) && (a.selfDelivery || {}).status === SELF_STATUS.COMPLETED && !a.releaseAnomaly) {
      try {
        return await releaseGoods(orderId);
      } catch (e) {
        logError('release', { orderId, errorCode: 'WHOLESALE_SELF_RELEASE_FAILED', message: String((e && e.message) || e).slice(0, 200) });
        return { skipped: 'failed' };
      }
    }
    // `shipFundAnomaly` bor bo'lsa trigger QAYTA urinmaydi (belgi yozuvi shu triggerni
    // yana chaqiradi — cheksiz aylanish bo'lmasin); qayta urinish — reconcile.
    if (a.status === STATUS.PLACED && a.shipment && a.shipment.shipmentId && !isCashDelivery(a)
      && (a.payment || {}).deliveryFunded !== true && !a.shipFundAnomaly) {
      try {
        return await shipFund(orderId);
      } catch (e) {
        // Reconcile qayta urinadi; har qadam idempotent.
        logError('shipFund', { orderId, errorCode: 'WHOLESALE_SHIP_FUND_FAILED', message: String((e && e.message) || e).slice(0, 200) });
        return { skipped: 'failed' };
      }
    }
    // 3b: rad etilgan karta buyurtmasi — AVA ulushi qaytgach, CHIQISH jo'natmasini relay kalitlari bilan
    // yopish (kuryer haqi kuryerlarga). Anomaliya belgisi bo'lsa trigger qayta urinmaydi (reconcile).
    // Hamyon buyurtmasi (ega, 2026-11-01) — o'sha qoida; xaridor qaytarishini (qaytish narxini) KUTMAYDI:
    // kuryer haqi qaytish jo'natmasiga bog'liq bo'lmasin.
    if (OUTBOUND_SETTLE_STATUSES.includes(a.status)
      && (buyerPaysDelivery(a) || a.refundStatus === REFUND_STATUS.DONE) && (a.shipment || {}).shipmentId
      && (a.outboundSettlement || {}).status !== 'settled' && !a.outboundAnomaly) {
      try {
        return await settleOutboundOnRefusal(orderId);
      } catch (e) {
        logError('outboundSettle', { orderId, errorCode: 'WHOLESALE_OUTBOUND_SETTLE_FAILED', message: String((e && e.message) || e).slice(0, 200) });
        return { skipped: 'failed' };
      }
    }
    // 3b: rad etilgan karta buyurtmasi — AVA ulushi qaytgach + qaytish jo'natmasi bog'langach →
    // sotuvchi hamyonidan qaytish haqi. `returnDebt` / `returnAnomaly` bo'lsa trigger qayta
    // URINMAYDI (belgi yozuvi triggerni yana chaqiradi — aylanish bo'lmasin); qayta urinish — reconcile.
    // S57: naqd — qaytish jo'natmasi relay_cash orqali to'lanadi; xaridor qarzi (`returnDebt`) bo'lsa ham kutmaydi.
    if (a.status === STATUS.REFUSED && isCashDelivery(a) && a.refundStatus === REFUND_STATUS.DONE
      && (a.returnShipment || {}).shipmentId && (a.returnPayment || {}).status !== 'funded' && !a.returnAnomaly) {
      try {
        return await markCashReturnFunded(orderId);
      } catch (e) {
        logError('returnFund', { orderId, errorCode: 'WHOLESALE_CASH_RETURN_FAILED', message: String((e && e.message) || e).slice(0, 200) });
        return { skipped: 'failed' };
      }
    }
    if (a.status === STATUS.REFUSED && a.refundStatus === REFUND_STATUS.DONE
      && (a.returnShipment || {}).shipmentId && (a.returnPayment || {}).status !== 'funded'
      && !a.returnDebt && !a.returnAnomaly) {
      try {
        return await fundReturn(orderId);
      } catch (e) {
        logError('returnFund', { orderId, errorCode: 'WHOLESALE_RETURN_FUND_FAILED', message: String((e && e.message) || e).slice(0, 200) });
        return { skipped: 'failed' };
      }
    }
    if (!REFUND_STATUSES.includes(a.status) || a.refundStatus !== REFUND_STATUS.PENDING) {
      return { skipped: 'no_refund_needed' };
    }
    try {
      return await refundOrder(orderId);
    } catch (e) {
      // Reconcile (har 10 daqiqa) qayta urinadi; har qadam idempotent.
      logError('refund', { orderId, errorCode: 'WHOLESALE_REFUND_FAILED', message: String((e && e.message) || e).slice(0, 200) });
      return { skipped: 'failed' };
    }
  }

  /**
   * Qotib qolganlar (trigger yiqilgan / o'tkazib yuborilgan), har biri 10 daqiqadan eski:
   *   A) `pending` qaytarishlar;
   *   B) jo'natma bog'langan, lekin yetkazish haqi o'tmagan (`placed`) → SHIP_FUND;
   *   C) jo'natma yetkazilgan, buyurtma hali `in_delivery` → RELEASE;
   *   F) jo'natma `loss_settled`, buyurtma hali `in_delivery`/`payment_dispute` → settleLost.
   * Har yozuv idempotent — trigger bilan bir vaqtda ishlash xavfsiz. Tenglik
   * filtrlari bitta maydonda (yangi indeks kerak emas).
   */
  async function reconcile({ limit = RECONCILE_LIMIT, minAgeMs = RECONCILE_MIN_AGE_MS } = {}) {
    const nowMs = now().getTime();
    const out = {
      checked: 0, refunded: 0, skipped: 0, failed: 0, shipFundChecked: 0, shipFunded: 0, releaseChecked: 0, released: 0,
    };
    const snap = await db.collection(ORDERS).where('refundStatus', '==', REFUND_STATUS.PENDING).limit(limit).get();
    for (const d of snap.docs) {
      const o = d.data() || {};
      const at = msOf(o.statusUpdatedAt) || msOf(o.updatedAt) || 0;
      if (nowMs - at < minAgeMs) continue; // trigger hali ishlayotgan bo'lishi mumkin
      out.checked += 1;
      try {
        const r = await refundOrder(d.id);
        if (r && (r.refunded || r.refusal || r.noMoney)) out.refunded += 1; else out.skipped += 1;
      } catch (e) {
        out.failed += 1;
        logError('reconcile', { orderId: d.id, errorCode: 'WHOLESALE_RECONCILE_FAILED', message: String((e && e.message) || e).slice(0, 200) });
      }
    }
    // B) SHIP_FUND qotgan. FAQAT jo'natma bog'langan `placed` buyurtmalar (ega savoli, 2026-11-14): avvalgi
    //    `status == placed` + limit 100 so'rovini sotuvchi qarorini (2 ish kuni) / bank to'lovini (5 ish kuni)
    //    kutayotgan buyurtmalar to'ldirib, qotgan SHIP_FUND ni siqib chiqarishi mumkin edi. `shipment.shipmentId > ''`
    //    (satr oralig'i) `shipment: null` va maydonsiz hujjatlarni o'tkazib yuboradi — o'qish ≈ haqiqatan qotganlar
    //    soni (odatda 0: trigger darhol to'laydi). Kompozit indeks: wholesale_orders (status ASC, shipment.shipmentId ASC).
    //    Indeks hali deploy qilinmagan bo'lsa (FAILED_PRECONDITION) — reconcile'ning qolgan qismlari to'xtamasin:
    //    avvalgi so'rovga qaytiladi + xato log (deploy tartibi: indeks → funksiya).
    let placed;
    try {
      placed = await db.collection(ORDERS)
        .where('status', '==', STATUS.PLACED)
        .where('shipment.shipmentId', '>', '')
        .limit(limit)
        .get();
    } catch (e) {
      logError('reconcile', { errorCode: 'WHOLESALE_RECONCILE_SHIP_FUND_QUERY_FALLBACK', message: String((e && e.message) || e).slice(0, 200) });
      placed = await db.collection(ORDERS).where('status', '==', STATUS.PLACED).limit(limit).get();
    }
    for (const d of placed.docs) {
      const o = d.data() || {};
      const sh = o.shipment || null;
      if (!sh || !sh.shipmentId || (o.payment || {}).deliveryFunded === true || isCashDelivery(o)) continue;
      if (nowMs - (msOf(sh.createdAt) || msOf(o.updatedAt) || 0) < minAgeMs) continue;
      out.shipFundChecked += 1;
      try {
        const r = await shipFund(d.id);
        if (r && r.funded && !r.idempotent) out.shipFunded += 1;
      } catch (e) {
        out.failed += 1;
        logError('reconcile', { orderId: d.id, errorCode: 'WHOLESALE_RECONCILE_SHIP_FUND_FAILED', message: String((e && e.message) || e).slice(0, 200) });
      }
    }
    // F) Yo'qolgan posilka: jo'natma `loss_settled`, buyurtma hali in_delivery / payment_dispute
    //    (trigger yiqilgan), 10 daqiqadan eski. Anomaliya belgisi bo'lsa — admin ko'radi (o'tkaziladi).
    out.lostChecked = 0; out.lostSettled = 0;
    const tryLost = async (d, o, ship) => {
      if (o.lostAnomaly) return;
      if (nowMs - (msOf(ship.lossSettledAt) || msOf(ship.updatedAt) || 0) < minAgeMs) return;
      out.lostChecked += 1;
      try {
        const r = await settleLost(d.id);
        if (r && r.lost) out.lostSettled += 1;
      } catch (e) {
        out.failed += 1;
        logError('reconcile', { orderId: d.id, errorCode: 'WHOLESALE_RECONCILE_LOST_FAILED', message: String((e && e.message) || e).slice(0, 200) });
      }
    };
    // C) RELEASE qotgan (jo'natma yetkazilgan, buyurtma in_delivery). F) shu o'qishda.
    const inDel = await db.collection(ORDERS).where('status', '==', STATUS.IN_DELIVERY).limit(limit).get();
    out.selfReleaseChecked = 0;
    for (const d of inDel.docs) {
      const o = d.data() || {};
      // S4: o'z yetkazishi — kod tasdiqlangan (completed), RELEASE trigger yiqilgan bo'lsa.
      if (isSelf(o)) {
        const sd = o.selfDelivery || {};
        if (sd.status !== SELF_STATUS.COMPLETED || o.releaseAnomaly) continue;
        if (nowMs - (msOf(sd.completedAt) || msOf(o.updatedAt) || 0) < minAgeMs) continue;
        out.selfReleaseChecked += 1;
        try {
          const r = await releaseGoods(d.id);
          if (r && r.self && !r.idempotent) out.released += 1;
        } catch (e) {
          out.failed += 1;
          logError('reconcile', { orderId: d.id, errorCode: 'WHOLESALE_RECONCILE_SELF_RELEASE_FAILED', message: String((e && e.message) || e).slice(0, 200) });
        }
        continue;
      }
      const shipmentId = String((o.shipment || {}).shipmentId || '');
      if (!shipmentId) continue;
      try {
        const s = await db.collection(SHIPMENTS).doc(shipmentId).get();
        const ship = s.exists ? (s.data() || {}) : {};
        if (ship.paymentStatus === SHIPMENT_LOSS_SETTLED) { await tryLost(d, o, ship); continue; }
        // S57: relay zanjiri yig'ilmadi (trigger yiqilgan) → bekor + qaytarish. Anomaliya — admin.
        if ((ship.chain || {}).state === 'expired' && !o.chainExpiredAnomaly) {
          if (nowMs - (msOf((ship.chain || {}).expiredAt) || msOf(ship.updatedAt) || 0) < minAgeMs) continue;
          out.chainExpiredChecked = (out.chainExpiredChecked || 0) + 1;
          const r = await onChainExpired(shipmentId);
          if (r && r.cancelled && !r.idempotent) out.chainExpiredCancelled = (out.chainExpiredCancelled || 0) + 1;
          continue;
        }
        if (!isShipmentDelivered(ship)) continue;
        if (nowMs - (msOf(ship.deliveredAt) || msOf(ship.updatedAt) || 0) < minAgeMs) continue;
        out.releaseChecked += 1;
        const r = await releaseGoods(d.id);
        if (r && (r.released || r.bank) && !r.idempotent) out.released += 1;
      } catch (e) {
        out.failed += 1;
        logError('reconcile', { orderId: d.id, errorCode: 'WHOLESALE_RECONCILE_RELEASE_FAILED', message: String((e && e.message) || e).slice(0, 200) });
      }
    }
    // F) karta nizosidagi (payment_dispute) buyurtma jo'natmasi yo'qolgan.
    const disputed = await db.collection(ORDERS).where('status', '==', STATUS.PAYMENT_DISPUTE).limit(limit).get();
    for (const d of disputed.docs) {
      const o = d.data() || {};
      const shipmentId = String((o.shipment || {}).shipmentId || '');
      if (!shipmentId) continue;
      try {
        const s = await db.collection(SHIPMENTS).doc(shipmentId).get();
        const ship = s.exists ? (s.data() || {}) : {};
        if (ship.paymentStatus === SHIPMENT_LOSS_SETTLED) await tryLost(d, o, ship);
      } catch (e) {
        out.failed += 1;
        logError('reconcile', { orderId: d.id, errorCode: 'WHOLESALE_RECONCILE_LOST_FAILED', message: String((e && e.message) || e).slice(0, 200) });
      }
    }
    // D) 3b: rad etilgan karta buyurtmasi — qaytish haqi (qarz bo'lsa HAR aylanishda, ya'ni
    //    sotuvchi hamyonni to'ldirgach; aks holda trigger yiqilgan bo'lsa, 10 daqiqadan keyin).
    out.returnFundChecked = 0; out.returnFunded = 0; out.returnDebts = 0;
    out.outboundChecked = 0; out.outboundSettled = 0;
    // Chiqish jo'natmasi yopilmagan rad etilgan / qaytayotgan buyurtmalar (trigger yiqilgan).
    const needOutbound = (o) => (buyerPaysDelivery(o) || o.refundStatus === REFUND_STATUS.DONE)
      && (o.shipment || {}).shipmentId && (o.outboundSettlement || {}).status !== 'settled' && !o.outboundAnomaly
      && nowMs - (msOf(o.refundedAt) || msOf(o.statusUpdatedAt) || msOf(o.updatedAt) || 0) >= minAgeMs;
    const settleOut = async (d) => {
      out.outboundChecked += 1;
      try {
        const r = await settleOutboundOnRefusal(d.id);
        if (r && r.settled && !r.idempotent) out.outboundSettled += 1;
      } catch (e) {
        out.failed += 1;
        logError('reconcile', { orderId: d.id, errorCode: 'WHOLESALE_RECONCILE_OUTBOUND_FAILED', message: String((e && e.message) || e).slice(0, 200) });
      }
    };
    const refused = await db.collection(ORDERS).where('status', '==', STATUS.REFUSED).limit(limit).get();
    for (const d of refused.docs) {
      const o = d.data() || {};
      if (needOutbound(o)) await settleOut(d);
      const rs = o.returnShipment || {};
      if (o.refundStatus !== REFUND_STATUS.DONE || !rs.shipmentId || (o.returnPayment || {}).status === 'funded') continue;
      if (o.returnAnomaly) continue; // admin ko'radi (pul o'ylab topilmaydi)
      if (!o.returnDebt && nowMs - (msOf(rs.createdAt) || msOf(o.updatedAt) || 0) < minAgeMs) continue;
      out.returnFundChecked += 1;
      try {
        const r = await fundReturn(d.id);
        if (r && r.funded && !r.idempotent) out.returnFunded += 1;
        else if (r && r.debt) out.returnDebts += 1;
      } catch (e) {
        out.failed += 1;
        logError('reconcile', { orderId: d.id, errorCode: 'WHOLESALE_RECONCILE_RETURN_FUND_FAILED', message: String((e && e.message) || e).slice(0, 200) });
      }
    }
    // E) 3b: qaytish jo'natmasi yetkazilgan, buyurtma hali `returning` → returned + qoldiq.
    out.returnChecked = 0; out.returned = 0;
    const returning = await db.collection(ORDERS).where('status', '==', STATUS.RETURNING).limit(limit).get();
    for (const d of returning.docs) {
      const o = d.data() || {};
      if (needOutbound(o)) await settleOut(d);
      const rsId = String((o.returnShipment || {}).shipmentId || '');
      if (!rsId) continue;
      try {
        const s = await db.collection(SHIPMENTS).doc(rsId).get();
        const ship = s.exists ? (s.data() || {}) : {};
        if (!isShipmentDelivered(ship)) continue;
        if (nowMs - (msOf(ship.deliveredAt) || msOf(ship.updatedAt) || 0) < minAgeMs) continue;
        out.returnChecked += 1;
        const r = await completeReturn(d.id, rsId);
        if (r && r.returned) out.returned += 1;
      } catch (e) {
        out.failed += 1;
        logError('reconcile', { orderId: d.id, errorCode: 'WHOLESALE_RECONCILE_RETURN_FAILED', message: String((e && e.message) || e).slice(0, 200) });
      }
    }
    log('reconcile', { result: 'ok', ...out });
    return out;
  }

  // ── XARIDOR QARZINI HAMYONDAN TO'LASH (ega CONFIRMED 2026-11-15, A varianti; `buyerDebtPayKey` izohi) ──
  const DEBT_ADMIN_ROLES = Object.freeze(['admin', 'superadmin']);
  const DEBT_ADMIN_LIMIT = 20;
  const insufficient = (amount, balance) => fail('failed-precondition', 'Hamyonda mablag\' yetarli emas', 'insufficient_balance', {
    amount, balance: isInt(balance) ? balance : 0,
  });
  const debtAnomaly = (orderId, code, extra) => {
    logError('buyerDebtPay', { orderId, errorCode: `WHOLESALE_BUYER_DEBT_${String(code).toUpperCase()}`, ...(extra || {}) });
    return fail('failed-precondition', 'Qarzni hozir to\'lab bo\'lmaydi. Qo\'llab-quvvatlashga yozing', code);
  };
  async function ledgerBalance(accountId) {
    const s = await db.collection(settlementLedger.COL_ACCOUNTS).doc(accountId).get();
    return s.exists ? (Number((s.data() || {}).balance) || 0) : 0;
  }

  /**
   * Bildirishnoma (3 til, `notif_i18n`) — inbox `admin_news` deterministik ID (`create`: takror — jim) + push.
   * Pul allaqachon o'tgan: xato faqat log (to'lovni buzmaydi). Matnda telefon yo'q.
   */
  async function notifyDebtNews(uid, key, params, orderId) {
    const id = canonicalUid(uid);
    if (!/^998\d{9}$/.test(id)) return;
    const m = i18n.render(key, await i18n.langOfPhone(db, id), params);
    try {
      await db.collection('admin_news').doc(`wholesale_${orderId}_${key}_${id}`).create({
        title: m.title, body: m.body, category: 'order', audience: 'user', targetUserId: id, source: 'wholesale_orders',
        dataType: key, orderId, priority: 7, pushDirect: true, createdAt: now(),
      });
    } catch (e) {
      if (e && (e.code === 6 || /already exists/i.test(String(e.message)))) return; // takror chaqiruv — xabar bor
      throw e;
    }
    let token = '';
    let tokenRef = null; // токен ўқилган ҳужжат — ўлик токенни тозалаш учун (эга 2026-12-14)
    for (const docId of [id, id.slice(3)]) {
      const u = await db.collection('users').doc(docId).get();
      if (u.exists) { token = String((u.data() || {}).fcmToken || ''); tokenRef = u.ref; break; }
    }
    if (!token) return;
    try {
      await admin.messaging().send({
        token,
        notification: { title: m.title, body: m.body.slice(0, 120) },
        data: { type: 'wholesale_order', event: key, orderId, screen: 'wholesale_order' },
        android: { priority: 'high' },
      });
    } catch (e) {
      logError('buyerDebtNotify', { orderId, key, errorCode: 'PUSH_FAILED' });
      await fcmCleanup.afterSendError(e, { token, refs: [tokenRef], source: 'wholesaleDebtNotify' });
    }
  }

  async function notifyDebtPaid(orderId, o, amount) {
    try {
      await notifyDebtNews(o.buyerId, 'ws_debt_paid_buyer', { amount, product: String(o.productTitle || '').slice(0, 60) }, orderId);
      const admins = await db.collection('users').where('role', 'in', DEBT_ADMIN_ROLES).limit(DEBT_ADMIN_LIMIT).get();
      for (const d of admins.docs) {
        try {
          await notifyDebtNews(d.id, 'ws_debt_paid_admin', { amount, orderId }, orderId);
        } catch (e) {
          logError('buyerDebtNotify', { orderId, key: 'ws_debt_paid_admin', errorCode: 'NOTIFY_FAILED' });
        }
      }
    } catch (e) {
      logError('buyerDebtNotify', { orderId, errorCode: 'NOTIFY_FAILED', message: String((e && e.message) || e).slice(0, 160) });
    }
  }

  /** Naqd rad qarzi (`kind: cash_refusal`) — BITTA `postEntry` (kalit `wholesaleBuyerDebtPay:{id}`). */
  async function payCashBuyerDebt({
    orderId, orderRef, o0, debt, uid, buyerWalletUid,
  }) {
    if (!relayCash || typeof relayCash.userOf !== 'function' || typeof relayCash.serviceFeeOf !== 'function') {
      throw fail('unavailable', 'Qarzni hozir to\'lab bo\'lmaydi. Keyinroq urinib ko\'ring', 'debt_payment_unavailable');
    }
    const amount = debt.amount;
    if (!isCashDelivery(o0)) throw debtAnomaly(orderId, 'debt_kind_mismatch');
    const shipmentId = String((o0.shipment || {}).shipmentId || '');
    if (!shipmentId || (debt.shipmentId && String(debt.shipmentId) !== shipmentId)) throw debtAnomaly(orderId, 'debt_shipment_mismatch');
    const shipRef = db.collection(SHIPMENTS).doc(shipmentId);
    const [ss, is] = await Promise.all([shipRef.get(), shipRef.collection(PRIVATE).doc('internal').get()]);
    if (!ss.exists) throw debtAnomaly(orderId, 'debt_shipment_mismatch', { shipmentId });
    const ship = ss.data() || {};
    if (ship.wholesaleOrderId !== orderId) throw debtAnomaly(orderId, 'debt_shipment_mismatch', { shipmentId });
    const dp = ship.deliveryPayment || {};
    const bd = dp.buyerDebt || null;
    const st = dp.settlement || {};
    // relay_cash C yo'li (AVA oldingi kuryerlar + qaytishni qoplashi) tugamagan — AVA hali to'lamagan narsani
    // qaytarib bo'lmaydi: kuting (reconcile 15 daqiqa).
    if (!bd || !st.outbound || st.outbound.kind !== 'refusal_unpaid' || !st.return || !st.return.entryId) {
      throw fail('failed-precondition', 'Qarz hisobi hali yakunlanmadi. Birozdan keyin urinib ko\'ring', 'debt_not_ready');
    }
    if (bd.status !== 'open') throw debtAnomaly(orderId, 'debt_state_mismatch', { shipmentId });
    const r = dp.refusal || {};
    if (bd.amount !== amount || bd.deliveryFee !== debt.deliveryFee || bd.returnFee !== debt.returnFee
      || r.deliveryFee !== bd.deliveryFee || r.returnFee !== bd.returnFee) {
      throw debtAnomaly(orderId, 'debt_components_mismatch', { shipmentId });
    }
    const internal = is.exists ? (is.data() || {}) : {};
    const buyerAccount = settlementLedger.passengerCreditAccount(buyerWalletUid);
    let plan;
    let fee;
    let collector = null;
    try {
      fee = await relayCash.serviceFeeOf(bd.owedToCollector);
      if (isPosInt(bd.owedToCollector) && bd.owedToCollector - fee.fee > 0) {
        collector = await relayCash.userOf(r.collectorId);
        if (!collector) throw Object.assign(new Error('collector_wallet_missing'), { cashAnomaly: true, code: 'collector_wallet_missing' });
      }
      plan = planBuyerDebtPayment({
        amount,
        deliveryFee: r.deliveryFee,
        returnFee: r.returnFee,
        platformShare: internal.platformShare,
        providerPool: internal.providerPool,
        keep: dp.collectorLegPayout,
        avaCovered: bd.avaCovered,
        owedToCollector: bd.owedToCollector,
        serviceFee: fee.fee,
        buyerAccount,
        collectorAccount: collector ? settlementLedger.passengerCreditAccount(collector.walletUid) : null,
      });
    } catch (e) {
      if (e && e.cashAnomaly) throw debtAnomaly(orderId, e.code, { shipmentId });
      throw e;
    }
    const balance = await ledgerBalance(buyerAccount);
    if (balance < amount) throw insufficient(amount, balance);
    const key = buyerDebtPayKey(orderId);
    const when = now();
    const components = {
      avaCovered: plan.avaCovered, collectorNet: plan.collectorNet, serviceFee: plan.serviceFee, platformShare: plan.platformShare,
    };
    try {
      const res = await settlementLedger.postEntry(db, {
        idempotencyKey: key,
        kind: 'wholesale_buyer_debt_payment',
        refType: 'wholesale_order',
        refId: orderId,
        postedBy: uid,
        postedRole: 'client',
        legs: plan.legs,
      }, {
        // passenger_credit (xaridor −, yig'uvchi +) → bonusBalance AYNI tranzaksiyada; wallet_ledger — onCommit (har biriga o'z turi).
        mirrorBonus: true,
        walletLedgerType: null,
        meta: {
          module: 'wholesale', kind: DEBT_KIND_CASH, shipmentId, amount, ...components, feeBps: fee.feeBps, feeVersion: fee.feeVersion,
          legId: dp.collectorLegId || null,
        },
        precheck: async (tx) => {
          const [os, sh] = await Promise.all([tx.get(orderRef), tx.get(shipRef)]);
          const o = os.exists ? (os.data() || {}) : {};
          const d = o.returnDebt || null;
          if (!d || d.payer !== 'buyer' || d.kind !== DEBT_KIND_CASH || d.amount !== amount || (d.status && d.status !== 'open')) {
            throw skipErr('debt_changed');
          }
          const b = ((sh.exists ? (sh.data() || {}) : {}).deliveryPayment || {}).buyerDebt || {};
          if (b.status !== 'open' || b.amount !== amount) throw skipErr('debt_changed');
          return { o, d };
        },
        assert: ({ accounts }) => {
          const w = accounts.get(buyerAccount);
          if (!w || w.prev < amount || w.next < 0) {
            throw Object.assign(new Error('insufficient_balance'), { debtInsufficient: true, balance: w ? w.prev : 0 });
          }
        },
        onCommit: (tx, { pre }) => {
          const seq = (isInt(pre.o.historySeq) ? pre.o.historySeq : 0) + 1;
          tx.update(orderRef, {
            returnDebt: null,
            returnDebtSettledAt: when,
            returnDebtPaid: {
              ...pre.d, status: 'paid', paidAt: when, paidEntryId: key, paidBy: 'buyer', paidFrom: 'wallet', components,
            },
            historySeq: seq,
            updatedAt: when,
          });
          tx.set(orderRef.collection(HISTORY).doc(String(seq)), {
            seq, from: pre.o.status || null, to: pre.o.status || null, event: 'buyer_debt_paid', actor: 'buyer', actorId: uid, reason: '',
            meta: { kind: DEBT_KIND_CASH, amount, entryId: key, shipmentId, ...components },
            at: when,
          });
          tx.update(shipRef, {
            'deliveryPayment.buyerDebt.status': 'paid',
            'deliveryPayment.buyerDebt.paidAt': when,
            'deliveryPayment.buyerDebt.paidEntryId': key,
            updatedAt: when,
          });
          tx.set(db.collection(LOGISTICS_AUDIT).doc(`cash_buyer_debt_paid_${shipmentId}`), {
            kind: 'cash_buyer_debt_paid', shipmentId, wholesaleOrderId: orderId, amount, ...components,
            feeBps: fee.feeBps, feeVersion: fee.feeVersion, entryId: key, by: 'buyer', at: when,
          });
          const wl = (walletUid, type, delta) => tx.set(db.collection('users').doc(walletUid).collection('wallet_ledger').doc(), {
            type, amount: delta, module: 'wholesale', refType: 'wholesale_order', refId: orderId,
            meta: { kind: DEBT_KIND_CASH, shipmentId }, createdAt: when, createdBy: 'server',
          });
          wl(buyerWalletUid, 'wholesale_debt_payment', -amount);
          if (collector && plan.collectorNet > 0) wl(collector.walletUid, 'logistics_cash_debt_payout', plan.collectorNet);
        },
      });
      return { idempotent: res.idempotent === true, entryId: key, components };
    } catch (e) {
      if (e && e.debtInsufficient) throw insufficient(amount, e.balance);
      if (e && e.wholesaleSkip) {
        const cur = (await orderRef.get()).data() || {};
        if (!cur.returnDebt && cur.returnDebtPaid && cur.returnDebtPaid.status === 'paid') {
          return { idempotent: true, entryId: cur.returnDebtPaid.paidEntryId || key, components: cur.returnDebtPaid.components || null };
        }
        throw fail('aborted', 'Qayta urinib ko\'ring', 'debt_changed');
      }
      throw e;
    }
  }

  /**
   * Hamyon/bank/yangi karta radidagi qaytish haqi qoldig'i — MAVJUD `fundReturn` (reconcile shu ishni hamyon
   * to'ldirilgach 10 daqiqada qiladi; bu yerda darhol). Kreditor — qaytish eskrousi → qaytish jo'natmasi.
   */
  async function payWalletBuyerDebt({ orderId, orderRef, o0, debt, buyerWalletUid }) {
    const amount = debt.amount;
    if (isCashDelivery(o0) || (o0.walletRefusal || {}).fault !== 'buyer') throw debtAnomaly(orderId, 'debt_kind_mismatch');
    const rp0 = o0.returnPayment || {};
    if (o0.status !== STATUS.REFUSED || o0.refundStatus !== REFUND_STATUS.DONE || !(o0.returnShipment || {}).shipmentId
      || (rp0.payer && rp0.payer !== 'buyer')) {
      throw fail('failed-precondition', 'Qarz hisobi hali yakunlanmadi. Birozdan keyin urinib ko\'ring', 'debt_not_ready');
    }
    const buyerAccount = settlementLedger.passengerCreditAccount(buyerWalletUid);
    const balance = await ledgerBalance(buyerAccount);
    if (balance < amount) throw insufficient(amount, balance);
    let r;
    try {
      r = await fundReturn(orderId);
    } catch (e) {
      // Parallel bosish / reconcile bilan to'qnashuv (tranzaksiya yopildi): pul faqat jurnal kaliti bilan bir marta —
      // holatni qayta o'qib, to'langan bo'lsa idempotent natija, aks holda xato (mijoz qayta bosadi).
      const after = (await orderRef.get()).data() || {};
      const ap = after.returnPayment || {};
      if (!after.returnDebt && (ap.status === 'held' || ap.status === 'funded')) {
        return { idempotent: true, entryId: ap.restEntryId || ap.holdEntryId || null };
      }
      logError('buyerDebtPay', { orderId, errorCode: 'WHOLESALE_BUYER_DEBT_FUND_RETRY', message: String((e && e.message) || e).slice(0, 160) });
      throw fail('aborted', 'Qayta urinib ko\'ring', 'debt_changed');
    }
    const cur = (await orderRef.get()).data() || {};
    const rp = cur.returnPayment || {};
    const entryId = rp.restEntryId || rp.holdEntryId || null;
    if (r && r.funded) return { idempotent: r.idempotent === true, entryId };
    if (r && r.skipped === 'already_funded') return { idempotent: true, entryId };
    if (r && r.debt) throw insufficient(isPosInt(r.amount) ? r.amount : amount, await ledgerBalance(buyerAccount));
    // Ushlanma o'tdi, lekin qaytish eskrousi o'tmadi (anomaliya — admin/reconcile): xaridor to'lagan.
    if (rp.status === 'held' || rp.status === 'funded') return { idempotent: false, entryId, pendingFund: true };
    throw debtAnomaly(orderId, (r && r.skipped) || 'debt_payment_failed');
  }

  async function payBuyerDebt(data, context) {
    const started = Date.now();
    if (!context || !context.auth) throw fail('unauthenticated', 'Telefon bilan kiring', 'auth_required');
    const uid = canonicalUid(callerPhone(context));
    if (!/^998\d{9}$/.test(uid)) throw fail('unauthenticated', 'Telefon bilan kiring', 'phone_token_required');
    const orderId = String((data || {}).orderId || '').trim();
    if (!/^[A-Za-z0-9_-]{1,128}$/.test(orderId)) throw fail('invalid-argument', 'Buyurtma topilmadi', 'order_required');
    const orderRef = db.collection(ORDERS).doc(orderId);
    const s0 = await orderRef.get();
    if (!s0.exists) throw fail('not-found', 'Buyurtma topilmadi', 'order_not_found');
    const o0 = s0.data() || {};
    if (canonicalUid(o0.buyerId || '') !== uid) throw fail('permission-denied', 'Bu buyurtma sizniki emas', 'not_order_party');
    const debt = o0.returnDebt || null;
    if (!debt || debt.payer !== 'buyer') {
      // Takror bosish (birinchisi to'ladi) — xato emas, o'sha natija.
      const paid = o0.returnDebtPaid || null;
      if (paid && paid.status === 'paid') {
        return { ok: true, paid: true, idempotent: true, kind: paid.kind || null, amount: isInt(paid.amount) ? paid.amount : null };
      }
      if (o0.returnDebtSettledAt) return { ok: true, paid: true, idempotent: true, kind: null, amount: null };
      throw fail('failed-precondition', 'Bu buyurtmada to\'lanadigan qarz yo\'q', 'debt_not_open');
    }
    if (!isPosInt(debt.amount) || !Number.isSafeInteger(debt.amount)) throw debtAnomaly(orderId, 'debt_amount_invalid');
    const buyerWalletUid = String(o0.buyerWalletUid || '');
    if (!buyerWalletUid) throw debtAnomaly(orderId, 'buyer_wallet_missing');
    const kind = debt.kind === DEBT_KIND_CASH ? DEBT_KIND_CASH : 'return_fee';
    const args = {
      orderId, orderRef, o0, debt, uid, buyerWalletUid,
    };
    const res = kind === DEBT_KIND_CASH ? await payCashBuyerDebt(args) : await payWalletBuyerDebt(args);
    log('buyerDebtPay', {
      orderId, kind, amount: debt.amount, result: res.idempotent ? 'already' : 'ok', pendingFund: res.pendingFund === true, durationMs: Date.now() - started,
    });
    if (!res.idempotent) await notifyDebtPaid(orderId, o0, debt.amount);
    return {
      ok: true, paid: true, idempotent: res.idempotent === true, kind, amount: debt.amount, entryId: res.entryId || null,
      ...(res.pendingFund ? { pendingFund: true } : {}),
    };
  }

  exportsObj.payWholesaleBuyerDebt = functions.https.onCall(payBuyerDebt);
  exportsObj.placeWholesaleOrder = functions.https.onCall(place);
  exportsObj.onWholesaleOrderStatusChange = functions.runWith(fnCaps.trigger()).firestore
    .document(`${ORDERS}/{orderId}`)
    .onUpdate(async (change, context) => {
      await onStatusChange(change.before.data() || {}, change.after.data() || {}, context.params.orderId);
      return null;
    });
  exportsObj.onWholesaleCustodyEvent = functions.runWith(fnCaps.trigger()).firestore
    .document('custody_events/{eventId}')
    .onCreate(async (snap) => { await onCustodyEvent(snap.data() || {}); return null; });
  // Yo'qolgan posilka (ega, 2026-10-31): relay `loss_settled` dan keyin xaridor tomoni.
  exportsObj.onWholesaleShipmentLoss = functions.runWith(fnCaps.trigger()).firestore
    .document(`${SHIPMENTS}/{shipmentId}`)
    .onUpdate(async (change, context) => {
      const b = change.before.data() || {};
      const a = change.after.data() || {};
      await onShipmentLossUpdate(b, a);
      // S57: relay zanjiri yig'ilmadi (`chain.state` → expired) — Ulgurji buyurtmasi bekor + qaytarish.
      if (a.wholesaleOrderId && (b.chain || {}).state !== 'expired' && (a.chain || {}).state === 'expired') {
        try {
          await onChainExpired(context.params.shipmentId);
        } catch (e) {
          logError('chainExpired', { shipmentId: context.params.shipmentId, errorCode: 'WHOLESALE_CHAIN_EXPIRED_FAILED', message: String((e && e.message) || e).slice(0, 200) });
        }
      }
      return null;
    });
  // Yo'qolish, yetkazish haqi qoldig'i (ega, 2026-10-31): kuryer to'lagan summani admin yozadi → xaridor hamyoni.
  exportsObj.adminRecordWholesaleLostFeePayment = functions.https.onCall(recordLostFeePayment);
  // 3b: har 10 daqiqa (ega, 2026-10-31: qaytish qarzi hamyon to'ldirilgach 10 daqiqada yopilsin).
  exportsObj.wholesaleOrdersReconcile = fnCaps.schedule(functions.runWith(fnCaps.scheduler()).pubsub, 'every 10 minutes')
    .onRun(async () => { await reconcile(); return null; });

  return {
    place, refundOrder, onStatusChange, reconcile, shipFund, releaseGoods, onShipmentDelivered, onCustodyEvent,
    fundReturn, completeReturn, settleOutboundOnRefusal, settleLost, onShipmentLossUpdate, recordLostFeePayment,
    onChainExpired, markCashReturnFunded, payBuyerDebt,
  };
}

module.exports = {
  ORDERS,
  QUOTES,
  STATUS,
  REFUND_STATUSES,
  REFUND_STATUS,
  AVA_FEE_ACCOUNT,
  escrowAccount,
  shipmentEscrowAccount,
  holdKey,
  refundKey,
  shipFundKey,
  releaseKey,
  refusedKey,
  returnHoldKey,
  returnFundKey,
  returnEscrowAccount,
  returnHoldRestKey,
  returnAvaCoverKey,
  AVA_COVER_ACCOUNT,
  WALLET_REFUSAL_FAULT,
  lostKey,
  lostFeeKey,
  lostFeePaymentKey,
  LOSS_INCIDENTS,
  PROVIDER_CAPS,
  LOST_FROM_STATUSES,
  LOST_PAYMENT,
  SHIPMENT_LOSS_SETTLED,
  relayEarnedKey,
  relayReleaseKey,
  RELAY_ACCRUAL_ACCOUNT,
  RELAY_FEE_ACCOUNT,
  PAYMENT_METHOD,
  DELIVERY_PAYMENT_METHODS,
  DELIVERY_CASH,
  isCashDelivery,
  deliveryStarted,
  chainExpiredKey,
  buyerDebtPayKey,
  DEBT_KIND_CASH,
  CHAIN_EXPIRED_REASON,
  buyerPaysDelivery,
  DELIVERY_PAID_BY,
  isNewCard,
  DELIVERY_METHOD,
  deliveryMethodOf,
  isSelf,
  SELF_STATUS,
  SELF_COVERAGES,
  SELF_DROPOFFS,
  selfDeliverySnapshot,
  PAYMENT_NONE,
  sellerFeeHoldKey,
  sellerFeeRefundKey,
  CARD_PAYMENT,
  CARD_REFUSAL_LIMIT,
  RETURN_STATUS,
  HELD_STATUSES,
  RETURN_SOURCE,
  methodOf,
  quoteAmountsOk,
  currentPackUnitPrice,
  payoutDocHasCard,
  attachWholesaleOrders,
};
