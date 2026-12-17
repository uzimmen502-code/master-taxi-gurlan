'use strict';

/**
 * AVA: ТАЛАБ → ТАКЛИФ ЯДРОСИ — codebase kirish nuqtasi.
 *
 * Deploy:  firebase deploy --only functions:demand
 *          ^ mavjud 226 funksiyaga TEGMAYDI. Bu codebase darajasidagi
 *            kill switch: muammo bo'lsa faqat shu to'plam qaytariladi.
 *
 * REGION: `europe-west1`.
 *   Firestore `eur3` (Yevropa) — 2026-10-03 auditida aniqlangan.
 *   Mavjud 226 funksiya `us-central1`da, ya'ni ular Firestore bilan
 *   boshqa qit'ada (har o'qishda ~100-150 ms qo'shimcha). Yangi yadro
 *   bu xatoni takrorlamaydi.
 *   Repoda naqsh allaqachon bor: `functions/index.js:5355`
 *   (`authFunctions = functions.region('europe-west1')`) va klient
 *   tomonda `lib/core/firebase_functions_client.dart`.
 *
 * TIL: oddiy JavaScript (CommonJS). Konsepsiya TypeScript degan edi,
 * lekin repoda TS qurilishi yo'q va `functions/index.js` 690 KB oddiy
 * JS. Ikkinchi til qo'shish deploy quvurini murakkablashtirardi.
 */

const functions = require('firebase-functions');
const admin = require('firebase-admin');

admin.initializeApp();

const db = admin.firestore();
const messaging = admin.messaging();

const REGION = 'europe-west1';
// Эга 2026-12-04: ҳар чақирувда ЯНГИ builder. firebase-functions v1 да `runWith` builder'ни ўзгартиради (mutate) —
// умумий `functions.region(...)` нусхаси adminMigrateTaxiDrivers'нинг 540 с тайм-аутини ва таҳлил функцияларининг
// 512 MB хотирасини кейин эълон қилинган ҳамма demand функцияга юқтирарди. Энди ҳар функция фақат ўз созламасини олади.
// Эга 2026-12-06: maxInstances ҳам шу ерда, тури бўйича (https → CALLABLE, pubsub → SCHEDULER, firestore → TRIGGER;
// қийматлар core/function_caps.js). Сайтда аниқ `maxInstances` берилса — ўшаниси (тест чегарадан ошишига йўл қўймайди).
// Эга 2026-12-06 (2): `pubsub.schedule(…)` эскирган тик қоровулидан ўтади (core/scheduler_guard.js) — тез жадвал
// (≤ 15 дақ) тиги max(3 × оралиқ, 5 дақ) дан эски бўлса иш бажарилмайди (тўлов узилишидан кейинги навбат).
const { MAX_INSTANCES } = require('./core/function_caps');
const schedulerGuard = require('./core/scheduler_guard');
const fnRegion = (opts) => functions.region(REGION).runWith(opts);
const fnWith = (opts) => Object.freeze({
  get https() { return fnRegion({ maxInstances: MAX_INSTANCES.CALLABLE, ...opts }).https; },
  get pubsub() { return schedulerGuard.pubsub(fnRegion({ maxInstances: MAX_INSTANCES.SCHEDULER, ...opts }).pubsub); },
  get firestore() { return fnRegion({ maxInstances: MAX_INSTANCES.TRIGGER, ...opts }).firestore; },
});
const fn = Object.freeze({
  runWith: (opts) => fnWith(opts),
  get https() { return fnWith().https; },
  get pubsub() { return fnWith().pubsub; },
  get firestore() { return fnWith().firestore; },
});
// Жадвал бўйича тозаловчилар — 540 с аниқ (аввал мерос эди; 30 кунда энг узуни 22.6 с, маълумот ўсса 60 с етмаслиги мумкин).
const SWEEPER_OPTS = Object.freeze({ timeoutSeconds: 540 });

// ── Yadro modullari ──────────────────────────────────────────────────
const keywords = require('./core/keywords');
const taxonomy = require('./core/seed/taxonomy_services.json');
const { makeModeration } = require('./core/moderation');
const { makeCreateDemand } = require('./api/create_demand');
const offersApi = require('./api/offers');
const maintenance = require('./api/maintenance');
const capabilitiesApi = require('./api/capabilities');
const agreementsApi = require('./api/agreements');
const adminCapsApi = require('./api/admin_capabilities');
const logisticsApi = require('./api/logistics');
const wholesaleAdminApi = require('./api/wholesale_admin');
const coreConfigAdminApi = require('./api/core_config_admin');
const wholesaleStockApi = require('./api/wholesale_stock');
const wholesaleOrdersApi = require('./api/wholesale_orders');
const wholesaleCardApi = require('./api/wholesale_card');
const wholesaleEventsApi = require('./api/wholesale_events');
const wholesaleFailedApi = require('./api/wholesale_failed');
const wholesaleBankApi = require('./api/wholesale_bank');
const wholesaleSelfApi = require('./api/wholesale_self');
const wholesaleFeeStatementApi = require('./api/wholesale_fee_statement');
const wholesaleOrdersAdminApi = require('./api/wholesale_orders_admin');
const { makeDispatchNotifications } = require('./notify/dispatch');
const trustEventsApi = require('./trust/events');
const { getModuleConfig, ALL_REGION } = require('./core/config');
const caps = require('./core/capabilities');
const { toCanonicalId } = require('./core/ids');
const { enabledModules } = require('./core/registry');

/**
 * Kalit so'z indeksi — sovuq startda BIR MARTA quriladi.
 *
 * 40 kategoriya x 655 sinonim ustida har chaqiruvda aylanish qimmat,
 * shuning uchun modul darajasida saqlanadi.
 *
 * DIQQAT: hozir urug' fayldan quriladi. `taxonomy` kolleksiyasi admin
 * panelda tahrirlangandan keyin haqiqat manbai Firestore bo'ladi
 * (13.6.1) — o'sha paytda shu yer o'zgaradi.
 */
const keywordIndex = keywords.buildIndex(taxonomy);

const moderation = makeModeration(db);
const dispatchNotifications = makeDispatchNotifications({ db, messaging, keywordIndex });
const afterAccept = offersApi.makeAfterAccept({ db, messaging });

/** Callable xatolarini Firebase HttpsError'ga aylantiradi. */
function wrapCallable(handler) {
  return async (data, context) => {
    try {
      return await handler(data, context);
    } catch (e) {
      const known = new Set([
        'unauthenticated', 'invalid-argument', 'permission-denied',
        'not-found', 'already-exists', 'failed-precondition',
        'resource-exhausted', 'unavailable', 'unimplemented',
      ]);
      if (known.has(e.code)) {
        // `details` (masalan `{reason: 'agreement_required'}`) klientga
        // yetib boradi — UI sabab bo'yicha matn tanlaydi (25-qoida).
        throw new functions.https.HttpsError(e.code, e.message, e.details);
      }
      // Kutilmagan xato: foydalanuvchiga tafsilot BERILMAYDI, logga tushadi.
      console.error(`kutilmagan xato: ${e.stack || e.message}`);
      throw new functions.https.HttpsError('internal', 'Ichki xato');
    }
  };
}

// ═══════════════════════════════════════════════════════════════════════
// CALLABLE'LAR
// ═══════════════════════════════════════════════════════════════════════

/** 13.2.2 — talab yaratish. */
exports.createDemand = fn.https.onCall(wrapCallable(
  makeCreateDemand({
    db, admin, keywordIndex, moderation,
    notify: dispatchNotifications,
  }),
));

/** 13.2.6 — taklif berish. */
exports.submitOffer = fn.https.onCall(wrapCallable(
  offersApi.makeSubmitOffer({ db }),
));

/** 13.2.6 — taklifni qaytarib olish. */
exports.withdrawOffer = fn.https.onCall(wrapCallable(
  offersApi.makeWithdrawOffer({ db }),
));

/** 13.2.7 — taklifni qabul qilish (birinchi g'olib). */
exports.acceptOffer = fn.https.onCall(wrapCallable(
  offersApi.makeAcceptOffer({ db, onAccepted: afterAccept }),
));

/** 13.2.8 — mijoz bekor qiladi. */
exports.cancelDemand = fn.https.onCall(wrapCallable(
  offersApi.makeCancelDemand({ db }),
));

/** 13.2.8 — ijrochi bekor qiladi, talab qayta ochiladi. */
exports.cancelAssignment = fn.https.onCall(wrapCallable(
  // Relay zanjiri (2026-11-07): yig'ish paytida bo'shatilgan LEG qayta matching.
  // Boshqa talablar uchun `onLegReopened` hech narsa qilmaydi (not_chain_leg).
  offersApi.makeCancelAssignment({
    db,
    onReopened: (info) => logisticsApi.makeOnLegReopened({ db, keywordIndex, notify: dispatchNotifications })(info),
  }),
));

/** 13.2.10 — baho. */
exports.submitRating = fn.https.onCall(wrapCallable(
  maintenance.makeSubmitRating({ db }),
));

/**
 * D-12…D-16 — «men shu xizmatni ko'rsatmoqchiman».
 *
 * Natija: xizmatning boshlang'ich holati (`LIFECYCLES[x].initial`):
 * kuryer `applied` (D-15.5 — admin tasdig'igacha ishlamaydi; `auto`
 * rejimda darhol `approved`), taksi `starter`, qolganlari `enabled`.
 * `approved` ni faqat admin (yoki u yoqqan `auto` siyosat) beradi (D-14),
 * shuning uchun `status` ni klient qoidasi umuman yozolmaydi.
 */
exports.requestCapability = fn.https.onCall(wrapCallable(
  capabilitiesApi.makeRequestCapability({ db }),
));

/** D-SERVICE-2, D-TAXI-24 — xizmat kelishuvini qabul qilish (faqat joriy versiya). */
exports.acceptServiceAgreement = fn.https.onCall(wrapCallable(
  agreementsApi.makeAcceptServiceAgreement({ db }),
));

/**
 * ADMIN — capability statusi (D-TAXI-4: `verified` faqat admin) + audit
 * (41-qoida). O'tish `canTransition(..., 'admin')` bilan tekshiriladi.
 */
exports.adminSetCapabilityStatus = fn.https.onCall(wrapCallable(
  adminCapsApi.makeAdminSetCapabilityStatus({ db }),
));

/**
 * ADMIN — telefon bo'yicha xizmat qo'shish (kuryer: darhol `approved`,
 * ega qarori 2026-10-07). Faqat `not_registered` dan; har qadam audit.
 */
exports.adminGrantCapability = fn.https.onCall(wrapCallable(
  adminCapsApi.makeAdminGrantCapability({ db }),
));

/**
 * ADMIN — kuryer arizasini tasdiqlash rejimi (D-15.3): `manual` (sinov,
 * admin tasdiqlaydi; standart) | `auto` (ariza → darhol approved). Audit.
 */
exports.adminSetCourierApprovalMode = fn.https.onCall(wrapCallable(
  adminCapsApi.makeAdminSetCourierApprovalMode({ db }),
));

/**
 * ADMIN — T-6 migratsiyasi: `drivers.approved` → taxi `verified` +
 * 4 oylik billing grace. `dryRun` standart TRUE; `{dryRun:false}` yozadi.
 */
exports.adminMigrateTaxiDrivers = fn
  .runWith({ timeoutSeconds: 540 })
  .https.onCall(wrapCallable(adminCapsApi.makeAdminMigrateTaxiDrivers({ db })));

// ═══════════════════════════════════════════════════════════════════════
// AVA LOGISTICS (RELAY) — D-2…D-11 (docs/relay_delivery_architecture_uz.md)
// ═══════════════════════════════════════════════════════════════════════
//
// LEG = mavjud `demands` hujjati; ORDER/SHIPMENT/custody shu yerda. PUL
// (eskrou) — `functions/relay_escrow.js` (default codebase, ledger o'sha
// yerda); ikkisi `shipments.paymentStatus` orqali bog'lanadi.

const logisticsDeps = { db, keywordIndex, notify: dispatchNotifications };

/** Narx — pulsiz, faol tarif bo'yicha (D-8). */
exports.quoteLogisticsOrder = fn.https.onCall(wrapCallable(
  logisticsApi.makeQuoteLogisticsOrder({ db }),
));

/** Ilova kirishi: shu foydalanuvchiga «Jo'natma» ochiqmi (INTERNAL bosqich, 42-band). */
exports.getLogisticsAccess = fn.https.onCall(wrapCallable(
  logisticsApi.makeGetLogisticsAccess({ db }),
));

/** ORDER + SHIPMENT'lar + sirlar + marshrut v1 + LEG(draft). To'lovsiz LEG ochilmaydi. */
exports.createLogisticsOrder = fn.https.onCall(wrapCallable(
  logisticsApi.makeCreateLogisticsOrder({ db }),
));

/** Ijrochi LEG'ni oladi — birinchi qabul g'olib (taklif yo'q, narx tarifdan). */
exports.acceptLeg = fn.https.onCall(wrapCallable(logisticsApi.makeAcceptLeg({ db })));

/** Custody: oldi (QR/kod + rasm) — bitta tranzaksiya (7.4). Keyingi LEG ochiladi. */
exports.scanHandover = fn.https.onCall(wrapCallable(logisticsApi.makeScanHandover(logisticsDeps)));

/** Oxirgi LEG → qabul qiluvchi (yetkazish kodi). */
exports.confirmDelivery = fn.https.onCall(wrapCallable(logisticsApi.makeConfirmDelivery({ db })));

/** Custody boshlanmagan bo'lsa — bekor; eskrou → refund_pending. */
exports.cancelLogisticsOrder = fn.https.onCall(wrapCallable(logisticsApi.makeCancelLogisticsOrder({ db })));

/** QR payload va kodlar — egasi (hammasi) / joriy custodian (yetkazish kodisiz). */
exports.getShipmentSecrets = fn.https.onCall(wrapCallable(logisticsApi.makeGetShipmentSecrets({ db })));

/**
 * Qabul qiluvchi xarita nuqtasi (ega 2026-11-29): o'qish — jo'natuvchi / bog'langan qabul
 * qiluvchi / oxirgi LEG ijrochisi (olgach) / admin; o'zgartirish — jo'natuvchi yoki bog'langan
 * qabul qiluvchi, oxirgi LEG olinmaguncha. Koordinata `shipments/{id}/private/recipient_location`.
 */
exports.getRecipientLocation = fn.https.onCall(wrapCallable(logisticsApi.makeGetRecipientLocation({ db })));
exports.setRecipientLocation = fn.https.onCall(wrapCallable(logisticsApi.makeSetRecipientLocation({ db })));

/**
 * Ega 2026-11-29: jo'natuvchi + qabul qiluvchi nuqtalari (jo'natuvchi/admin — ikkalasi;
 * bog'langan qabul qiluvchi — faqat o'ziniki) va qabul qiluvchining «Менга келаётган посилкалар»
 * ro'yxati (holat + oxirgi LEG yo'lda bo'lsa kuryer joyi `provider_presence`dan; lazy bog'lash).
 */
exports.getShipmentPins = fn.https.onCall(wrapCallable(logisticsApi.makeGetShipmentPins({ db })));
exports.listIncomingParcels = fn.https.onCall(wrapCallable(logisticsApi.makeListIncomingParcels({ db })));

/**
 * Эга 2026-12-17: кузатув занжири (ҳар LEG — ҳолат, курьер исми/машина/рақам, вақтлар; ТЕЛЕФОНСИЗ) —
 * жўнатувчи / боғланган қабул қилувчи / админ. Қабул қилувчи худди шуни `listIncomingParcels({shipmentId})` дан ҳам олади.
 */
exports.getShipmentTracking = fn.https.onCall(wrapCallable(logisticsApi.makeGetShipmentTracking({ db })));

/**
 * «Қўнғироқ» (эга 2026-12-17): жўнатувчи ёки боғланган қабул қилувчига — ФАҚАТ шу посилканинг ФАОЛ LEG
 * (бириктирилган … топширгунча) курьери телефони; бошқалар — permission-denied. Аудит, логда рақам йўқ.
 */
exports.getParcelCourierPhone = fn.https.onCall(wrapCallable(logisticsApi.makeGetParcelCourierPhone({ db })));

/** ADMIN — tarif qoralamasi; faol/eski versiya o'zgarmas (9-band). */
exports.adminUpsertLogisticsTariff = fn.https.onCall(wrapCallable(
  logisticsApi.makeAdminUpsertLogisticsTariff({ db }),
));

/** ADMIN — tarifni faol qilish: narxlar TO'LIQ bo'lishi shart. */
exports.adminActivateLogisticsTariff = fn.https.onCall(wrapCallable(
  logisticsApi.makeAdminActivateLogisticsTariff({ db }),
));

/** ADMIN — marshrutni qayta rejalash (D-9 versiyalar, D-10 bosqichlar). */
exports.adminPlanShipmentRoute = fn.https.onCall(wrapCallable(
  logisticsApi.makeAdminPlanShipmentRoute(logisticsDeps),
));

/** ADMIN — muddati tugagan LEG'ni qayta ochish (matching qaytadan, payout o'zgarmaydi). */
exports.adminReactivateLeg = fn.https.onCall(wrapCallable(
  logisticsApi.makeAdminReactivateLeg(logisticsDeps),
));

/**
 * ADMIN — qulflangan zanjirda (assemble_all) kuryer tushib qoldi (2026-11-07):
 * shu LEG qayta ochiladi (matching + push), qolgan LEG'lar kuryerini saqlaydi,
 * zanjir `locked`da qoladi. Idempotent, `logistics_audit`.
 * Эга 2026-12-17: жўнатувчи ва қабул қилувчига «курьер алмашмоқда» (ҳодиса учун бир марта).
 */
exports.adminReopenChainLeg = fn.https.onCall(wrapCallable(
  logisticsApi.makeAdminReopenChainLeg(logisticsDeps),
));

/**
 * Курьер «Қайта топшираман» (эга 2026-12-17): LEG'ни олган, лекин посилкани ҲАЛИ ОЛМАГАН курьер уни
 * жазосиз қайтаради (қулфланган занжирда ҳам — админ билан АЙНИ мантиқ). LEG бошқаларга қайта очилади
 * (мавжуд matcher + push), жўнатувчи ва қабул қилувчига «курьер алмашмоқда». Идемпотент, транзакцияда.
 */
exports.releaseLogisticsLeg = fn.https.onCall(wrapCallable(
  logisticsApi.makeReleaseLogisticsLeg(logisticsDeps),
));

/**
 * ADMIN — posilka YO'QOLDI (D1, ega qarori 2026-10-16): faqat admin/superadmin.
 * Bitta tranzaksiya: jo'natma `lost` + `loss_pending`, LEG `disputed`, incident, audit.
 * Pulni (G mijozga, kuryer hamyonidan) default codebase trigger/reconcile hisoblaydi.
 */
exports.adminMarkShipmentLost = fn.https.onCall(wrapCallable(
  logisticsApi.makeAdminMarkShipmentLost({ db }),
));

/**
 * ADMIN — ishga tushirish bosqichi (off | internal | pilot | public) va sinovchilar
 * (D8, ega qarori 2026-10-16): `tools/set_logistics_stage.js` ning callable shakli.
 * Faqat admin/superadmin; `logistics_audit` (41-band); kuchga kirishi ≤ 60 s.
 */
exports.adminSetLogisticsStage = fn.https.onCall(wrapCallable(
  logisticsApi.makeAdminSetLogisticsStage({ db }),
));

// ═══════════════════════════════════════════════════════════════════════
// TALAB YADROSI — admin: hudud bo'yicha yoqish va push chegarasi
// ═══════════════════════════════════════════════════════════════════════

/**
 * ADMIN — hududni yoqish/o'chirish (off | shadow | push) va `push.minScore`
 * (ega 2026-10-20). Faqat admin/superadmin. Server tekshiradi: hududda
 * ishlay oladigan taklifchi >= 5; push uchun chegara o'lchab qo'yilgan bo'lishi
 * shart. Har o'zgarish `admin_audit`ga (41-qoida), konfig bilan bir tranzaksiyada.
 */
exports.adminSetCoreConfig = fn.https.onCall(wrapCallable(
  coreConfigAdminApi.makeAdminSetCoreConfig({ db }),
));

/** ADMIN (o'qish: admin/superadmin; dispatcher EMAS — ega 2026-12-07) — hududlar holati, taklifchilar, audit. */
exports.adminGetCoreOverview = fn.https.onCall(wrapCallable(
  coreConfigAdminApi.makeAdminGetCoreOverview({ db }),
));

// ═══════════════════════════════════════════════════════════════════════
// ULGURJI / XITOY BOZORI — admin
// ═══════════════════════════════════════════════════════════════════════

/**
 * ADMIN — mahsulotni Ulgurji ↔ Xitoy bozoriga ko'chirish (2026-10-07).
 * Rules `market`ni hech kimga o'zgartirtirmaydi (ataylab); bu yerda admin
 * tekshiruvi, tranzaksiya, idempotentlik va `wholesale_market_audit`
 * (41-qoida). Valyutali narxni so'mli Ulgurjiga o'tkazish RAD etiladi.
 */
exports.adminSetWholesaleProductMarket = fn.https.onCall(wrapCallable(
  wholesaleAdminApi.makeAdminSetWholesaleProductMarket({
    db,
    deleteField: () => admin.firestore.FieldValue.delete(),
  }),
));

// Ulgurji: qadoqlar bo'yicha qoldiq — faqat mahsulot egasi, tranzaksiya + history (2026-10-31).
exports.setWholesaleStock = fn.https.onCall(wrapCallable(
  wholesaleStockApi.makeSetWholesaleStock({ db }),
));

// Ulgurji buyurtma zanjiri, 2-bosqich (docs/ulgurji_buyurtma_zanjiri_uz.md):
// kvota (narx serverda, muhrlanadi), sotuvchi rad / xaridor bekor (faqat holat —
// pul va qoldiqni default codebase triggeri qaytaradi), admin AVA ulushi.
exports.quoteWholesaleOrder = fn.https.onCall(wrapCallable(
  wholesaleOrdersApi.makeQuoteWholesaleOrder({ db }),
));
exports.cancelWholesaleOrder = fn.https.onCall(wrapCallable(
  wholesaleOrdersApi.makeCancelWholesaleOrder({ db }),
));
exports.setWholesaleOrderSettings = fn.https.onCall(wrapCallable(
  wholesaleOrdersApi.makeSetWholesaleOrderSettings({ db }),
));

// Sotuvchi qabuli / radi (ega, 2026-11-13): faqat buyurtma sotuvchisi, `placed` + `pending`,
// 2 ish kuni ichida. Rad — placed → cancelled, pul/qoldiq default trigger orqali (xaridor bekor qilgandek).
exports.acceptWholesaleOrder = fn.https.onCall(wrapCallable(
  wholesaleOrdersApi.makeAcceptWholesaleOrder({ db }),
));
exports.rejectWholesaleOrder = fn.https.onCall(wrapCallable(
  wholesaleOrdersApi.makeRejectWholesaleOrder({ db }),
));
// Ulgurji buyurtma, 5-bosqich (admin): darvoza `module_config/wholesale_orders_all`
// {enabled, stage, testerIds} — faqat admin/superadmin, tranzaksiya, admin_audit.
exports.adminGetWholesaleOrdersStage = fn.https.onCall(wrapCallable(
  wholesaleOrdersAdminApi.makeAdminGetWholesaleOrdersStage({ db }),
));
exports.adminSetWholesaleOrdersStage = fn.https.onCall(wrapCallable(
  wholesaleOrdersAdminApi.makeAdminSetWholesaleOrdersStage({ db }),
));

/**
 * Qaror muddati (`acceptDeadlineAt`) o'tgan `pending` buyurtmalar → cancelled (system, `seller_timeout`).
 * Kompozit indeks: wholesale_orders (status, sellerDecision, acceptDeadlineAt).
 */
exports.wholesaleSellerDecisionSweeper = fn.runWith(SWEEPER_OPTS).pubsub
  .schedule('every 15 minutes')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    await wholesaleOrdersApi.runWholesaleSellerDecisionSweep({ db });
    return null;
  });

// Sotuvchining o'z yetkazishi (S4, ega 2026-11-13/14; api/wholesale_self.js): jo'natma yo'q, yetkazish narxi
// tovar ichida. Boshlash → xaridor kodi bilan yakunlash (pul/«delivered» — default `releaseSelf`) | rad → tovar qaytdi.
exports.startWholesaleSelfDelivery = fn.https.onCall(wrapCallable(
  wholesaleSelfApi.makeStartWholesaleSelfDelivery({ db }),
));
exports.completeWholesaleSelfDelivery = fn.https.onCall(wrapCallable(
  wholesaleSelfApi.makeCompleteWholesaleSelfDelivery({ db }),
));
exports.markWholesaleSelfDeliveryRefused = fn.https.onCall(wrapCallable(
  wholesaleSelfApi.makeMarkWholesaleSelfDeliveryRefused({ db }),
));
exports.completeWholesaleSelfReturn = fn.https.onCall(wrapCallable(
  wholesaleSelfApi.makeCompleteWholesaleSelfReturn({ db }),
));

// Bank o'tkazmasi (ega, 2026-11-13/14; api/wholesale_bank.js): tovar puli ilovadan tashqarida.
// Sotuvchi «Пул тушди» → jo'natma ochiladi; 5 ish kunida tasdiqlanmasa — bekor (yetkazish haqi xaridorga).
exports.confirmWholesaleBankPayment = fn.https.onCall(wrapCallable(
  wholesaleBankApi.makeConfirmWholesaleBankPayment({ db }),
));
/** Kompozit indeks: wholesale_orders (bankPayment.status ASC, bankPayDeadlineAt ASC). */
exports.wholesaleBankPaymentSweeper = fn.runWith(SWEEPER_OPTS).pubsub
  .schedule('every 15 minutes')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    await wholesaleBankApi.runWholesaleBankPaymentSweep({ db });
    return null;
  });
// AVA ulushi hisoboti (ega: «ҳар 10 кунда ... 2% ҳисоботи»; api/wholesale_fee_statement.js) — qat'iy admin.
exports.adminGetWholesaleFeeStatement = fn.https.onCall(wrapCallable(
  wholesaleFeeStatementApi.makeAdminGetWholesaleFeeStatement({ db }),
));
exports.adminGetWholesaleOrdersReport = fn.https.onCall(wrapCallable(
  wholesaleFeeStatementApi.makeAdminGetWholesaleOrdersReport({ db }),
));
exports.adminMarkWholesaleFeeCollected = fn.https.onCall(wrapCallable(
  wholesaleFeeStatementApi.makeAdminMarkWholesaleFeeCollected({ db }),
));

/**
 * Ulgurji buyurtma, 3-bosqich: relay jo'natmasi. Ega, 2026-11-13: yangi buyurtmada onCreate
 * faqat qaror belgisini (`sellerDecision: pending` + `acceptDeadlineAt`) yozadi va sotuvchiga
 * xabar beradi; jo'natma — qabuldan keyin (onWholesaleOrderUpdated). Narx — kvotada muhrlangan;
 * idempotent (`demand_idempotency/wholesale_ship_{orderId}`). Holat o'zgarmaydi —
 * `in_delivery` ga default codebase o'tkazadi (yetkazish haqi eskrouga o'tganda).
 * Logistika jo'natuvchi darvozasi bu yerda YO'Q (Ulgurji darvozasi kvotada); LEG
 * ochilishi/matching/push — `module_config/logistics_all` ga bo'ysunadi.
 */
exports.onWholesaleOrderCreated = fn.firestore
  .document('wholesale_orders/{orderId}')
  .onCreate(async (snap, context) => {
    try {
      await wholesaleOrdersApi.onWholesaleOrderCreated({ db, messaging }, snap.data() || {}, context.params.orderId);
    } catch (e) {
      // `ensureWholesaleShipment` xatoni o'zi yozadi; bu yer — kutilmagan holat. Reconcile qayta urinadi.
      console.error(JSON.stringify({
        module: 'wholesale_orders', action: 'onWholesaleOrderCreated', result: 'failed',
        orderId: context.params.orderId, errorCode: 'WHOLESALE_SHIPMENT_TRIGGER_FAILED',
        message: String((e && e.message) || e).slice(0, 200),
      }));
    }
    return null;
  });

/**
 * Xaridor (faqat `order.buyerId`) — Ulgurji jo'natmasining YETKAZISH kodi (Q-5: kuryer
 * shu kodni kiritganda pul sotuvchiga). Relay `getShipmentSecrets`ga tegilmaydi.
 */
exports.getWholesaleDeliveryCode = fn.https.onCall(wrapCallable(
  wholesaleOrdersApi.makeGetWholesaleDeliveryCode({ db }),
));

// ── Ulgurji 3b: «yetkazilganda karta orqali» (ega, 2026-10-31; docs/ulgurji_buyurtma_zanjiri_uz.md).
// Pul — default codebase (ledger). Bu yerda: karta, chek, «Pul tushdi», rad, nizo, qaytish jo'natmasi, xabarlar.
// Sotuvchi kartasi Cloud KMS bilan shifrlanadi (ega, 2026-10-31): kalit — env
// WHOLESALE_CARD_KMS_KEY yoki core/card_crypto.js DEFAULT_KEY_NAME; token/HTTP — kechiktirilgan.
const wholesaleCardCrypto = require('./core/card_crypto').createCardCrypto();
exports.setWholesaleSellerCard = fn.https.onCall(wrapCallable(
  wholesaleCardApi.makeSetWholesaleSellerCard({ db, cardCrypto: wholesaleCardCrypto }),
));
exports.getWholesaleCardPaymentInfo = fn.https.onCall(wrapCallable(
  wholesaleCardApi.makeGetWholesaleCardPaymentInfo({ db, cardCrypto: wholesaleCardCrypto }),
));
exports.submitWholesaleCardReceipt = fn.https.onCall(wrapCallable(
  // Standart bucket — loyiha konfiguratsiyasidan (FIREBASE_CONFIG.storageBucket), kechiktirilgan.
  wholesaleCardApi.makeSubmitWholesaleCardReceipt({ db, getBucket: () => admin.storage().bucket() }),
));
exports.confirmWholesaleCardPayment = fn.https.onCall(wrapCallable(
  wholesaleCardApi.makeConfirmWholesaleCardPayment({ db }),
));
// «Етказилмади» харидор тасдиғи билан (ega, 2026-11-01; api/wholesale_failed.js): эски ном —
// эски курьер APK шуни чақиради; энди дарҳол rad ЭМАС, харидор тасдиғи сўрови.
exports.markWholesaleBuyerRefused = fn.https.onCall(wrapCallable(
  wholesaleCardApi.makeMarkWholesaleBuyerRefused({ db, messaging }),
));
exports.respondWholesaleDeliveryFailed = fn.https.onCall(wrapCallable(
  wholesaleFailedApi.makeRespondWholesaleDeliveryFailed({ db, messaging }),
));
exports.resolveWholesaleDeliveryFailed = fn.https.onCall(wrapCallable(
  wholesaleFailedApi.makeResolveWholesaleDeliveryFailed({ db, messaging }),
));
exports.listWholesaleDeliveryFailedPending = fn.https.onCall(wrapCallable(
  wholesaleFailedApi.makeListWholesaleDeliveryFailedPending({ db }),
));
exports.getWholesaleDeliveryFailedState = fn.https.onCall(wrapCallable(
  wholesaleFailedApi.makeGetWholesaleDeliveryFailedState({ db }),
));
/** Харидор `failedTimeoutMin` (стандарт 15) ичида жавоб бермаса — қарор сотувчи/админга (ҳар дақиқа). */
exports.wholesaleDeliveryFailedSweeper = fn.runWith(SWEEPER_OPTS).pubsub
  .schedule('every 1 minutes')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    await wholesaleFailedApi.runWholesaleDeliveryFailedSweep({ db, messaging });
    return null;
  });
exports.adminResolveWholesaleCardDispute = fn.https.onCall(wrapCallable(
  wholesaleCardApi.makeAdminResolveWholesaleCardDispute({ db }),
));
exports.getWholesaleReturnHandoverCode = fn.https.onCall(wrapCallable(
  wholesaleCardApi.makeGetWholesaleReturnHandoverCode({ db }),
));
/** Chek RECEIPT_TIMEOUT_MS (30 daq) tasdiqlanmasa → payment_dispute (aynan bir marta). */
exports.wholesaleCardDisputeSweeper = fn.runWith(SWEEPER_OPTS).pubsub
  .schedule('every 5 minutes')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    await wholesaleCardApi.runWholesaleCardDisputeSweep({ db });
    return null;
  });
/**
 * `wholesale_orders` onUpdate: rad etilsa — qaytish jo'natmasi (LEG-1 posilka qo'lidagi
 * kuryerga); holat/to'lov o'tishlari bo'yicha xabarlar (in-app + push, 3 til, idempotent).
 */
exports.onWholesaleOrderUpdated = fn.firestore
  .document('wholesale_orders/{orderId}')
  .onUpdate(async (change, context) => {
    try {
      // S57: `logisticsDeps` (keywordIndex + notify) — naqd jo'natma `openCashShipment` LEG'larni shu yerda ochadi
      // (matching + push relay `onShipmentFunded` bilan AYNI bog'liqliklar bilan).
      await wholesaleEventsApi.onWholesaleOrderUpdated(
        { ...logisticsDeps, messaging }, change.before.data() || {}, change.after.data() || {}, context.params.orderId,
      );
    } catch (e) {
      console.error(JSON.stringify({
        module: 'wholesale_orders', action: 'onWholesaleOrderUpdated', result: 'failed',
        orderId: context.params.orderId, errorCode: 'WHOLESALE_ORDER_UPDATE_TRIGGER_FAILED',
        message: String((e && e.message) || e).slice(0, 200),
      }));
    }
    return null;
  });

/** Yiqilgan/o'tkazib yuborilgan jo'natma yaratish — qayta urinish (eng ko'pi 5, keyin admin). */
exports.wholesaleShipmentReconcile = fn.runWith(SWEEPER_OPTS).pubsub
  .schedule('every 10 minutes')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    await wholesaleOrdersApi.reconcileWholesaleShipments({ ...logisticsDeps, messaging });
    return null;
  });

/**
 * Eskrou tushdi (default codebase yozadi) → LEG-1 ochiladi + matching.
 * Idempotent: faqat `pending → escrow_funded` o'tishida, LEG draft bo'lsa.
 */
exports.onShipmentFunded = fn.firestore
  .document('shipments/{shipmentId}')
  .onUpdate(async (change, context) => {
    const run = logisticsApi.makeOnShipmentFunded(logisticsDeps);
    try {
      await run(change.before.data() || {}, change.after.data() || {}, context.params.shipmentId);
    } catch (e) {
      console.error(`onShipmentFunded xatosi (${context.params.shipmentId}): ${e.message}`);
    }
    return null;
  });

// ═══════════════════════════════════════════════════════════════════════
// REJALI ISHLAR (Т-5: Cloud Tasks o'rniga sweeper)
// ═══════════════════════════════════════════════════════════════════════

/**
 * 13.2.9 — muddati o'tgan talablar.
 *
 * Har 5 daqiqada. Repoda ayni shu naqsh ishlab turibdi
 * (`expirePendingTrips`, `releaseStaleReservations`).
 */
exports.expireDemandsSweeper = fn.runWith(SWEEPER_OPTS).pubsub
  .schedule('every 5 minutes')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    const run = maintenance.makeExpireSweeper({ db });
    return run();
  });

/**
 * Relay zanjiri qotib qolmasin (audit L3c): to'langan jo'natmaning draft
 * LEG'ini (eskrou triggeri / scanHandover / qayta rejalash ochmay qolgan)
 * mavjud idempotent activateLeg bilan ochadi. Har 10 daqiqada; chegarali.
 * 2026-11-07: `assemble_all` yig'ish muddati o'tgan zanjirni bekor qiladi
 * (refund_pending) — kompozit indeks `shipments(chain.state, chain.deadlineAt)`.
 */
exports.legChainSweeper = fn.runWith(SWEEPER_OPTS).pubsub
  .schedule('every 10 minutes')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    const run = logisticsApi.makeLegChainSweeper(logisticsDeps);
    return run();
  });

/** Т-19.1 — qabul qilindi, lekin ish boshlanmadi. */
exports.reopenStaleAssignments = fn.runWith(SWEEPER_OPTS).pubsub
  .schedule('every 10 minutes')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    const run = maintenance.makeReopenStaleAssignments({ db });
    return run();
  });

/**
 * 13.6.3 — eskirgan `provider_presence` yozuvlari.
 *
 * Har 2 daqiqada: chegara `maxLocationAgeSec` (120 s), ya'ni sweep undan
 * tez-tez ishlashi kerak, aks holda yolg'on «onlayn» oynasi chegaradan
 * kattaroq bo'ladi. Eski `cleanupStaleDrivers` ham aynan shu qadamda
 * ishlaydi (`functions/index.js:9564`) — bir xil naqsh.
 */
exports.presenceSweeper = fn.runWith(SWEEPER_OPTS).pubsub
  .schedule('every 2 minutes')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    const run = maintenance.makePresenceSweeper({ db });
    return run();
  });

/**
 * D-15.1 — SINOV MUDDATI.
 *
 *   trial         --3 kun-->  trial_expired (BIR MARTALIK 5 kun grace)
 *   trial_expired --5 kun-->  suspended
 *
 * Har SOATDA: muddat kunlar bilan o'lchanadi, ya'ni daqiqalik aniqlik
 * kerak emas va soatlik qadam 24x arzonroq. Eng yomon holatda odam
 * muddat tugagach 1 soat ko'proq ishlaydi — bu ataylab: chegara
 * «yumshoq» bo'lishi ega qarori (D-15.1).
 */
exports.capabilitySweeper = fn.runWith(SWEEPER_OPTS).pubsub
  .schedule('every 60 minutes')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    // D-TAXI-24.1: starter tugaganda inbox xabari + push (kelishuv taqdimi).
    const run = capabilitiesApi.makeCapabilitySweeper({ db, messaging });
    return run();
  });

/**
 * 13.5.2 — SHADOW MODE ANALITIKASI (kunlik).
 *
 * Ega ro'yxatidagi 9 ko'rsatkich, modul x hudud kesimida.
 * KECHAGI kun hisoblanadi: bugungi kun hali tugamagan va uning hisobi
 * chala bo'lardi.
 *
 * 02:30 — kechasi, Asia/Tashkent. Tinch soat ichida, ya'ni hisob
 * foydalanuvchi faolligi bilan to'qnashmaydi.
 */
exports.aggregateDemandAnalytics = fn
  .runWith({ timeoutSeconds: 540, memory: '512MB' })
  .pubsub
  .schedule('30 2 * * *')
  .timeZone('Asia/Tashkent')
  .onRun(async () => {
    const { aggregateDay } = require('./analytics/aggregate');
    return aggregateDay({ db });
  });

/**
 * Qo'lda chaqirish — shadow mode kuzatuvi uchun.
 *
 * Kunlik ish 02:30 da ishlaydi, lekin shadow mode davomida natijani
 * KUN ICHIDA ko'rish kerak bo'ladi. `dryRun: true` bilan hech narsa
 * yozilmaydi — faqat hisob qaytariladi.
 */
exports.runDemandAnalytics = fn
  .runWith({ timeoutSeconds: 540, memory: '512MB' })
  .https.onCall(wrapCallable(async (data, context) => {
    const { assertAnalyticsAdmin } = require('./analytics/access');
    await assertAnalyticsAdmin(db, context);
    const { aggregateDay } = require('./analytics/aggregate');
    return aggregateDay({
      db,
      dateStr: data && data.date ? String(data.date) : undefined,
      dryRun: data ? data.dryRun === true : false,
    });
  }));

// ═══════════════════════════════════════════════════════════════════════
// TRIGGERLAR
// ═══════════════════════════════════════════════════════════════════════

/**
 * 13.2.11 — trust qayta hisoblash.
 *
 * `trust_events` o'zgarmas jurnal, shuning uchun faqat `onCreate`.
 */
exports.recomputeTrust = fn.firestore
  .document('trust_events/{eventId}')
  .onCreate(async (snap) => {
    const e = snap.data() || {};
    if (!e.subjectId) return null;
    try {
      // Konfig modul bo'yicha, lekin trust GLOBAL — shuning uchun
      // pilot modulining UMUMIY (`service_all`) konfigi ishlatiladi: hech bir
      // hududga bog'lanmaydi (ega 2026-10-20: qoidalar butun respublikada).
      const config = await getModuleConfig(db, 'service', ALL_REGION);
      await trustEventsApi.recompute(db, e.subjectId, config);
    } catch (err) {
      console.error(`recomputeTrust xatosi (${e.subjectId}): ${err.message}`);
    }
    return null;
  });

/**
 * 13.2.12 — teskari matching.
 *
 * Taklifchi imkoniyat qo'shganda unga mos AKTIV talablar qaytadan
 * hisoblanadi. Avval push olganlarga qayta push KETMAYDI
 * (`demand_push_log` idempotentligi).
 */
exports.onProviderAvailable = fn.firestore
  .document('provider_capabilities/{accountId}')
  .onWrite(async (change) => {
    const after = change.after.exists ? (change.after.data() || {}) : null;
    if (!after) return null;
    const before = change.before.exists ? (change.before.data() || {}) : null;

    /**
     * KIMLIK — server yozgan `identity.primaryUid` (18-qoida). Kalit
     * endi barqaror `accountId` (T-1a), matching esa kanon telefon bilan
     * ishlaydi; `identity` SERVER_KEYS ichida, klient unga tegolmaydi.
     */
    const providerId = toCanonicalId(caps.identityOf(after).primaryUid);
    if (!providerId) return null;

    /**
     * D-13: bitta hujjatda bir nechta capability. Shuning uchun QAYSI
     * xizmat o'zgarganini aniqlash kerak — aks holda `taxi` ni
     * yangilash `courier` matching'ini ham bekorga qayta ishga
     * tushirardi.
     *
     * Faqat adapteri BOR xizmatlar qaraladi: qolganlari uchun yadro
     * hali nomzod izlamaydi.
     */
    const run = maintenance.makeOnProviderAvailable({
      db, keywordIndex, notify: dispatchNotifications,
    });
    const live = new Set(enabledModules());

    for (const service of caps.SERVICES) {
      if (!live.has(service)) continue;
      // Huquq + xohish: ikkisi ham bo'lmasa teskari matching yo'q.
      if (!caps.isEligible(after, service)) continue;
      // Haqiqiy o'zgarish shart: `updatedAt` yangilanishi yetarli emas.
      if (before && !capabilityChangedFor(before, after, service)) continue;

      try {
        await run(providerId, service);
      } catch (e) {
        console.error(`onProviderAvailable xatosi (${providerId}/${service}): ${e.message}`);
      }
    }
    return null;
  });

/** Shu xizmat uchun MA'NOLI o'zgarish bo'ldimi. */
function capabilityChangedFor(before, after, service) {
  const b = before[service] || {};
  const a = after[service] || {};
  const list = (v) => JSON.stringify(Array.isArray(v) ? v : []);
  return b.active !== a.active
    || list(b.categoryIds) !== list(a.categoryIds)
    || list(b.categoryGroups) !== list(a.categoryGroups)
    || list(b.regionIds) !== list(a.regionIds)
    || list(b.districtIds) !== list(a.districtIds)
    // Status o'zgarishi ham ma'noli: `trial` -> `approved` bo'lgan odam
    // aktiv talablarni DARHOL ko'rishi kerak.
    || caps.statusOf(before, service) !== caps.statusOf(after, service);
}

// ═══════════════════════════════════════════════════════════════════════
// DIAGNOSTIKA
// ═══════════════════════════════════════════════════════════════════════

/**
 * Yadroning holati — shadow mode kuzatuvi va deploy tekshiruvi uchun.
 * Hech qanday maxfiy ma'lumot qaytarmaydi.
 */
exports.demandCoreStatus = fn.https.onCall(wrapCallable(async () => {
  // `enabledModules` modul boshida import qilingan (47-qator).
  return {
    region: REGION,
    modules: enabledModules(),
    taxonomyVersion: taxonomy.version,
    categoryCount: (taxonomy.categories || []).length,
    keywordCount: keywordIndex.byKeyword.size,
  };
}));
